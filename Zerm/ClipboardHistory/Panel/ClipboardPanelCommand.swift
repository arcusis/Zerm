import Foundation

struct ClipboardPanelCommand: Identifiable {
    let id: String
    let title: String
    let shortcut: String?
    let isEnabled: ([ClipboardItem]) -> Bool
    let perform: ([ClipboardItem]) -> Void

    init(
        id: String,
        title: String,
        shortcut: String? = nil,
        isEnabled: @escaping ([ClipboardItem]) -> Bool = { _ in true },
        perform: @escaping ([ClipboardItem]) -> Void
    ) {
        self.id = id
        self.title = title
        self.shortcut = shortcut
        self.isEnabled = isEnabled
        self.perform = perform
    }
}

@MainActor
final class ClipboardPanelCommandRegistry {
    private(set) var commands: [ClipboardPanelCommand] = []

    func register(_ command: ClipboardPanelCommand) {
        commands.removeAll { $0.id == command.id }
        commands.append(command)
    }

    func available(for selection: [ClipboardItem]) -> [ClipboardPanelCommand] {
        commands.filter { $0.isEnabled(selection) }
    }

    func command(withID id: String, for selection: [ClipboardItem]) -> ClipboardPanelCommand? {
        available(for: selection).first { $0.id == id }
    }

    func removeCommands(withPrefix prefix: String) {
        commands.removeAll { $0.id.hasPrefix(prefix) }
    }
}
