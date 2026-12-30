import AppKit
import ApplicationServices
import Carbon
import Foundation

/// Lightweight, Sendable fingerprint of the focused editable field in Shaar.
///
/// Chromium can hand back a fresh `AXUIElement` handle for the same DOM field across
/// frames, so identity is evaluated using reliable AX properties (`AXDOMIdentifier`,
/// `role`, and non-overlapping frame size difference) rather than `CFEqual` alone.
struct ShaarFieldFingerprint: Equatable, Sendable {
    let role: String?
    let domIdentifier: String?
    let frame: CGRect?
    let isEditable: Bool
}

/// Snapshot of the Shaar tab, URL, and focused field captured once when dictation begins.
struct ShaarDictationTarget: Equatable, Sendable {
    let pid: pid_t
    let tabID: String?
    let url: String?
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
    static let startCaptureTimeout: TimeInterval = 0.35
    static let prePasteTimeout: TimeInterval = 0.15
    private static let axMessagingTimeout: Float = 0.15
    private static let frameSizeTolerance: CGFloat = 24.0
    private static let domIdentifierAttribute = "AXDOMIdentifier"

    /// Captures the active Shaar tab, URL, and focused field ONCE when dictation starts.
    /// Returns `nil` immediately when Shaar is not the frontmost application.
    @MainActor
    static func captureStartTarget(
        client: ShaarLinkClient = .shared,
        timeout: TimeInterval = startCaptureTimeout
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
        return ShaarDictationTarget(
            pid: pid,
            tabID: page?.tabID,
            url: page?.url,
            field: field
        )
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

    /// Pure comparison logic following exact precedence:
    /// (a) `tab_id` changed -> `.tabChanged` (do not paste, offer Copy).
    /// (b) Same tab + both have non-empty `AXDOMIdentifier` -> DOM id decides first (even if role changed).
    /// (c) Else compare `role` (both present and different -> `.fieldChanged`).
    /// (d) Else frame counts as different ONLY if size clearly differs AND the two frames do NOT overlap.
    /// (e) Everything else is `.uncertain` (paste as today).
    static func compare(
        start: ShaarDictationTarget,
        currentTabID: String?,
        currentField: ShaarFieldFingerprint?
    ) -> ShaarTargetCheckOutcome {
        // (a) tab_id changed
        if let startTab = normalizedNonEmpty(start.tabID),
            let endTab = normalizedNonEmpty(currentTabID),
            startTab != endTab
        {
            return .tabChanged
        }

        guard let startField = start.field, let endField = currentField else {
            return .uncertain
        }

        // (b) Both sides have a non-empty AXDOMIdentifier -> DOM id decides first
        let startDOM = normalizedNonEmpty(startField.domIdentifier)
        let endDOM = normalizedNonEmpty(endField.domIdentifier)
        if let startDOM, let endDOM {
            return startDOM == endDOM ? .sameTarget : .fieldChanged
        }

        // (c) Compare role when both present
        if let startRole = normalizedNonEmpty(startField.role),
            let endRole = normalizedNonEmpty(endField.role),
            startRole != endRole
        {
            return .fieldChanged
        }

        // (d) Frame counts as different ONLY if size clearly differs AND frames do NOT overlap
        if let startFrame = startField.frame, let endFrame = endField.frame {
            let sizeClearlyDiffers =
                abs(startFrame.width - endFrame.width) > frameSizeTolerance
                || abs(startFrame.height - endFrame.height) > frameSizeTolerance
            if sizeClearlyDiffers && !startFrame.intersects(endFrame) {
                return .fieldChanged
            }
        }

        // (e) Everything else is uncertain -> paste as today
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
        let domID = AXTextAnchorCapture.copyString(element, domIdentifierAttribute)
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
