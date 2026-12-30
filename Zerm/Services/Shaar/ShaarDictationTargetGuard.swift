import AppKit
import ApplicationServices
import Carbon
import Foundation

/// Lightweight, Sendable fingerprint of the focused editable field in Shaar.
///
/// Chromium can hand back a fresh `AXUIElement` handle for the same DOM field across
/// frames, so identity is evaluated using reliable AX properties (`role`, DOM identifier,
/// and frame) rather than `CFEqual` alone.
struct ShaarFieldFingerprint: Equatable, Sendable {
    let role: String?
    let domIdentifier: String?
    let frame: CGRect?
    let isEditable: Bool
}

/// Snapshot of the Shaar tab and focused field captured when dictation begins.
struct ShaarDictationTarget: Equatable, Sendable {
    let pid: pid_t
    let tabID: String?
    let field: ShaarFieldFingerprint?
}

enum ShaarTargetCheckOutcome: Equatable, Sendable {
    case sameTarget
    case tabChanged
    case fieldChanged
    case uncertain

    /// Only abort auto-paste when we have positive evidence the user moved to a different
    /// tab or a clearly different field. When uncertain, paste as today.
    var shouldAbortPaste: Bool {
        self == .tabChanged || self == .fieldChanged
    }
}

enum ShaarDictationTargetGuard {
    static let prePasteTimeout: TimeInterval = 0.15
    private static let axMessagingTimeout: Float = 0.15
    private static let frameDriftTolerance: CGFloat = 24.0
    private static let domIdentifierAttribute = "AXDOMIdentifier"

    /// Captures the active Shaar tab and focused field when dictation starts.
    /// Returns `nil` immediately when Shaar is not the frontmost application.
    @MainActor
    static func captureStartTarget(
        client: ShaarLinkClient = .shared,
        timeout: TimeInterval = prePasteTimeout
    ) async -> ShaarDictationTarget? {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
            frontmost.bundleIdentifier == ShaarLinkClient.shaarBundleIdentifier
        else {
            return nil
        }

        let pid = frontmost.processIdentifier
        let fieldTask = Task.detached(priority: .userInitiated) {
            captureFieldFingerprint(expectedPID: pid)
        }
        let page = await client.currentPage(timeout: timeout)
        let field = await fieldTask.value
        return ShaarDictationTarget(pid: pid, tabID: page?.tabID, field: field)
    }

    /// Re-checks whether Shaar is still on the same tab and field right before pasting.
    ///
    /// Runs ONLY when Shaar is the frontmost application (0 ms added for every other app).
    @MainActor
    static func verifyBeforePaste(
        start: ShaarDictationTarget,
        client: ShaarLinkClient = .shared,
        timeout: TimeInterval = prePasteTimeout
    ) async -> ShaarTargetCheckOutcome {
        guard let frontmost = NSWorkspace.shared.frontmostApplication,
            frontmost.bundleIdentifier == ShaarLinkClient.shaarBundleIdentifier
        else {
            return .uncertain
        }

        let pid = frontmost.processIdentifier
        let fieldTask = Task.detached(priority: .userInitiated) {
            captureFieldFingerprint(expectedPID: pid)
        }
        let page = await client.currentPage(timeout: timeout)
        let currentField = await fieldTask.value

        return compare(
            start: start,
            currentTabID: page?.tabID,
            currentField: currentField
        )
    }

    /// Pure comparison logic for unit testing and pre-paste gating.
    static func compare(
        start: ShaarDictationTarget,
        currentTabID: String?,
        currentField: ShaarFieldFingerprint?
    ) -> ShaarTargetCheckOutcome {
        if let startTab = normalizedNonEmpty(start.tabID),
            let endTab = normalizedNonEmpty(currentTabID),
            startTab != endTab
        {
            return .tabChanged
        }

        guard let startField = start.field, let endField = currentField else {
            return .uncertain
        }

        if startField.isEditable && !endField.isEditable {
            return .fieldChanged
        }

        if let startRole = normalizedNonEmpty(startField.role),
            let endRole = normalizedNonEmpty(endField.role),
            startRole != endRole
        {
            return .fieldChanged
        }

        let startDOM = normalizedNonEmpty(startField.domIdentifier)
        let endDOM = normalizedNonEmpty(endField.domIdentifier)
        if let startDOM, let endDOM {
            return startDOM == endDOM ? .sameTarget : .fieldChanged
        }

        if let startFrame = startField.frame, let endFrame = endField.frame {
            let dx = abs(startFrame.midX - endFrame.midX)
            let dy = abs(startFrame.midY - endFrame.midY)
            if dx <= frameDriftTolerance && dy <= frameDriftTolerance {
                return .sameTarget
            }
            return .fieldChanged
        }

        return .uncertain
    }

    static func captureFieldFingerprint(expectedPID: pid_t) -> ShaarFieldFingerprint? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { return nil }

        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, axMessagingTimeout)

        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let focused, CFGetTypeID(focused) == AXUIElementGetTypeID()
        else { return nil }

        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, axMessagingTimeout)

        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == expectedPID else {
            return nil
        }

        let role = AXTextAnchorCapture.copyString(element, kAXRoleAttribute)
        let domID =
            AXTextAnchorCapture.copyString(element, domIdentifierAttribute)
            ?? AXTextAnchorCapture.copyString(element, kAXIdentifierAttribute)
        let frame = copyFrame(element)
        let isEditable =
            AXTextAnchorCapture.isSettable(element, kAXValueAttribute as String)
            || AXTextAnchorCapture.isSettable(element, kAXSelectedTextRangeAttribute as String)

        return ShaarFieldFingerprint(
            role: role,
            domIdentifier: domID,
            frame: frame,
            isEditable: isEditable
        )
    }

    // MARK: - Private

    private static func normalizedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func copyFrame(_ element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
            AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
            let posRef, let sizeRef,
            CFGetTypeID(posRef) == AXValueGetTypeID(),
            CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }

        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &origin),
            AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
        else { return nil }

        return CGRect(origin: origin, size: size)
    }
}
