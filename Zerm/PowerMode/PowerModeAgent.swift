import AppKit
import CoreFoundation

/// Narrow local API. No URL handler, network listener, credentials, prompts or transcript data.
struct PowerModeAgent {
    struct Request: Decodable {
        enum Action: String, Decodable { case list, create, update }
        let action: Action
        var id: UUID?
        var name: String?
        var enabled: Bool?
        var output: DictationOutputMode?
        var tokenEfficiency: Bool?
        var apps: [String]?
        var addApps: [String]?
        var removeApps: [String]?
        var addWebsites: [String]?
        var removeWebsites: [String]?
        var localModel: String?
    }

    struct Summary: Encodable {
        let id: UUID
        let name: String
        let enabled: Bool
        let isDefault: Bool
        let output: String
        let tokenEfficiency: Bool
        let apps: [String]
        let websites: [String]
        let provider: String
        let autoSend: String
        let contextAwareness: String
        let localModel: String?

        init(_ mode: PowerModeConfig) {
            id = mode.id
            name = mode.name
            enabled = mode.isEnabled
            isDefault = mode.isDefault
            output = mode.outputMode?.rawValue ?? "inherit"
            tokenEfficiency = mode.tokenEfficiency
            apps = mode.appConfigs?.map(\.bundleIdentifier) ?? []
            websites = mode.urlConfigs?.compactMap { URLConfig.website($0.url) } ?? []
            provider = mode.selectedAIProvider ?? "inherit"
            autoSend = mode.autoSendKey.rawValue
            contextAwareness = mode.contextAwareness.map { $0 ? "on" : "off" } ?? "inherit"
            localModel = mode.selectedAIProvider == AIProvider.localLLM.rawValue ? mode.selectedAIModel : nil
        }
    }

    struct Review: Encodable {
        let previous: Summary?
        let proposed: Summary
    }

    struct Snapshot: Encodable {
        let globalOutput: String
        let installedModels: [String]
        let modes: [Summary]
    }

    enum Failure: String, Error {
        case invalidRequest, unknownMode, invalidName, invalidApp, missingModel, duplicateTriggerOrName
        case invalidWebsite, triggerNotFound, conflictingTriggers
        case cancelled, busy, settingsChanged, accessDisabled
    }

    static func decode(_ data: Data) throws -> Request {
        let keys: Set<String> = [
            "action", "id", "name", "enabled", "output", "tokenEfficiency", "apps", "localModel",
            "addApps", "removeApps", "addWebsites", "removeWebsites",
        ]
        guard data.count <= 8192,
            let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            Set(fields.keys).isSubset(of: keys), !fields.values.contains(where: { $0 is NSNull }),
            let request = try? JSONDecoder().decode(Request.self, from: data),
            (request.action == .update) == (request.id != nil),
            request.action != .list || fields.count == 1,
            request.action != .update || fields.count > 2
        else { throw Failure.invalidRequest }
        return request
    }

    private static func changedTriggers(
        current: [String], replace: [String]?, add: [String]?,
        remove: [String]?, normalize: (String) throws -> String
    ) throws -> [String] {
        let additions = try (replace ?? add ?? []).map(normalize)
        let removals = try (remove ?? []).map(normalize)
        guard Set(additions).count == additions.count, Set(removals).count == removals.count,
            Set(additions).isDisjoint(with: removals)
        else { throw Failure.conflictingTriggers }
        guard Set(removals).isSubset(of: current) else { throw Failure.triggerNotFound }
        let kept = replace == nil ? current.filter { !removals.contains($0) } : []
        guard Set(kept).isDisjoint(with: additions) else { throw Failure.conflictingTriggers }
        guard kept.count + additions.count <= max(32, current.count) else { throw Failure.invalidRequest }
        return kept + additions
    }

    static func proposal(_ request: Request, existing: PowerModeConfig?, installed: [String]) throws -> PowerModeConfig
    {
        guard request.action == .create || (request.action == .update && existing != nil && existing?.id == request.id)
        else { throw Failure.unknownMode }
        var mode =
            existing
            ?? PowerModeConfig(
                name: "", emoji: "⌘", selectedAIProvider: AIProvider.localLLM.rawValue, contextAwareness: false)
        if let name = request.name { mode.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard (1...80).contains(mode.name.count),
            !mode.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw Failure.invalidName }
        if request.apps != nil && (request.addApps != nil || request.removeApps != nil) {
            throw Failure.conflictingTriggers
        }
        if request.apps != nil || request.addApps != nil || request.removeApps != nil {
            let existingApps = mode.appConfigs ?? []
            let ids = try changedTriggers(
                current: existingApps.map(\.bundleIdentifier),
                replace: request.apps, add: request.addApps, remove: request.removeApps
            ) { id in
                guard id.count <= 180, id.wholeMatch(of: #/[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/#) != nil
                else { throw Failure.invalidApp }
                return id
            }
            mode.appConfigs = ids.map { id in
                existingApps.first { $0.bundleIdentifier == id } ?? AppConfig(bundleIdentifier: id, appName: id)
            }
        }
        if request.addWebsites != nil || request.removeWebsites != nil {
            let existingSites = mode.urlConfigs ?? []
            let current = existingSites.compactMap { URLConfig.website($0.url) }
            let sites = try changedTriggers(
                current: current, replace: nil,
                add: request.addWebsites, remove: request.removeWebsites
            ) { input in
                guard let site = URLConfig.website(input) else { throw Failure.invalidWebsite }
                return site
            }
            // Leave legacy patterns outside the API unchanged, in their original order.
            mode.urlConfigs =
                existingSites.filter { entry in
                    URLConfig.website(entry.url).map(sites.contains) ?? true
                } + sites.filter { !current.contains($0) }.map { URLConfig(url: $0) }
        }
        if let model = request.localModel {
            guard installed.contains(model) else { throw Failure.missingModel }
            mode.selectedAIProvider = AIProvider.localLLM.rawValue
            mode.selectedAIModel = model
        }
        if let enabled = request.enabled { mode.isEnabled = enabled }
        if let output = request.output { mode.outputMode = output }
        if let compact = request.tokenEfficiency { mode.tokenEfficiency = compact }
        return mode
    }
}

@MainActor
final class PowerModeAgentPort {
    static let shared = PowerModeAgentPort()
    static let key = "AllowLocalPowerModeAgents"
    private var port: CFMessagePort?
    private var pending = false

    func configure(enabled: Bool) {
        if let port { CFMessagePortInvalidate(port) }
        port = nil
        guard enabled, let identifier = Bundle.main.bundleIdentifier else { return }
        let name = identifier + ".power-modes.v1"
        guard
            let listener = CFMessagePortCreateLocal(
                nil, name as CFString,
                { _, _, payload, _ in
                    guard let payload else { return nil }
                    let reply = MainActor.assumeIsolated { PowerModeAgentPort.shared.respond(payload as Data) }
                    return Unmanaged.passRetained(reply as CFData)
                }, nil, nil)
        else {
            UserDefaults.standard.set(false, forKey: Self.key)
            return
        }
        port = listener
        CFMessagePortSetDispatchQueue(listener, .main)
    }

    private func respond(_ data: Data) -> Data {
        do {
            guard UserDefaults.standard.bool(forKey: Self.key) else { throw PowerModeAgent.Failure.accessDisabled }
            guard !pending else { throw PowerModeAgent.Failure.busy }
            let request = try PowerModeAgent.decode(data)
            let manager = PowerModeManager.shared
            let installed = LocalLLMModelManager.packages(for: .enhancement)
                .filter { LocalLLMModelManager.isDownloaded($0) }.map(\.displayName)
            if request.action == .list {
                return try JSONEncoder().encode(
                    PowerModeAgent.Snapshot(
                        globalOutput: DictationOutputMode.current.rawValue, installedModels: installed,
                        modes: manager.configurations.map(PowerModeAgent.Summary.init)))
            }
            let original = request.id.flatMap { manager.getConfiguration(with: $0) }
            let mode = try PowerModeAgent.proposal(request, existing: original, installed: installed)
            let validator = PowerModeValidator(powerModeManager: manager)
            guard validator.validateForSave(config: mode, mode: original.map(ConfigurationMode.edit) ?? .add).isEmpty
            else { throw PowerModeAgent.Failure.duplicateTriggerOrName }

            pending = true
            defer { pending = false }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let before = try encoder.encode(manager.configurations)
            let reply = try encoder.encode(PowerModeAgent.Summary(mode))
            let alert = NSAlert()
            alert.messageText =
                original == nil
                ? String(localized: "Allow local agent to create Power Mode?")
                : String(localized: "Allow local agent to update Power Mode?")
            // Show the requested delta alongside the resulting settings. A removal
            // must be visible even though it no longer appears in the final list.
            let details = try encoder.encode(
                PowerModeAgent.Review(
                    previous: original.map(PowerModeAgent.Summary.init), proposed: PowerModeAgent.Summary(mode)))
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 280))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let text = NSTextView(frame: CGRect(origin: .zero, size: scroll.contentSize))
            text.isEditable = false
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            text.textContainer?.widthTracksTextView = true
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.string = String(decoding: details, as: UTF8.self)
            scroll.documentView = text
            alert.accessoryView = scroll
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.addButton(withTitle: String(localized: "Apply"))
            guard alert.runModal() == .alertSecondButtonReturn else { throw PowerModeAgent.Failure.cancelled }
            guard UserDefaults.standard.bool(forKey: Self.key), try encoder.encode(manager.configurations) == before
            else { throw PowerModeAgent.Failure.settingsChanged }
            if original == nil { manager.addConfiguration(mode) } else { manager.updateConfiguration(mode) }
            return reply
        } catch {
            let reason = (error as? PowerModeAgent.Failure) ?? .invalidRequest
            return Data("{\"error\":\"\(reason.rawValue)\"}".utf8)
        }
    }
}
