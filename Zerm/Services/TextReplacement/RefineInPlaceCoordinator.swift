import AppKit
import ApplicationServices
import Foundation
import SwiftData
import os

/// Runs AI enhancement *after* the raw transcript has already been pasted, then swaps the
/// two over in place if — and only if — that can be done without disturbing anything the
/// user has done since.
///
/// Structurally this mirrors `AutoLearnVocabularyService`: capture an element, watch it
/// for value changes, bail the moment the user switches apps, and give up on a timer.
@MainActor
final class RefineInPlaceCoordinator {
    static let shared = RefineInPlaceCoordinator()

    private let logger = Logger(subsystem: "com.arcusis.zerm", category: "RefineInPlace")

    /// Hard ceiling on a single refine, independent of the enhancement timeout, so no
    /// observer or task can outlive the moment the result stops being useful.
    private static let hardDeadline: TimeInterval = 10

    /// Set by `ZermEngine`. Read Aloud and refine both queue on the same on-device model
    /// actor, and Read Aloud is something the user just asked for, so refine yields.
    var shouldYield: (() -> Bool)?

    private(set) var isRefining = false

    private var generation = 0
    private var task: Task<Void, Never>?
    private var axObserver: AXObserver?
    private var workspaceObserver: NSObjectProtocol?
    private var targetWasEdited = false
    private var appWasSwitched = false

    private init() {}

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
        teardownObservers()
        isRefining = false
    }

    /// - Parameters:
    ///   - snapshot: Focused-element reading taken just before the paste, or nil when the
    ///     target exposes no usable accessibility text — refine still runs, it just goes
    ///     straight to the fallback.
    ///   - pastedText: Exactly what was pasted, trailing space included.
    ///   - request: Built before the recorder dismissed, so nothing the dismissal resets can
    ///     change what the refine sends.
    ///   - textCleanup: The recording's preferences, re-applied to the refined text.
    ///   - isSuperseded: True once a newer recording has started. A stale refine writing
    ///     into a field that now holds a *newer* transcript would be the worst outcome
    ///     this whole design can produce, so it is checked at every step.
    func start(
        snapshot: AXTextAnchorCapture.PrePasteSnapshot?,
        pastedText: String,
        request: EnhancementRequest,
        textCleanup: TextCleanupPreferences,
        transcription: Transcription,
        modelContext: ModelContext,
        enhancementService: AIEnhancementService,
        isSuperseded: @escaping @MainActor @Sendable () -> Bool
    ) {
        cancel()

        isRefining = true
        targetWasEdited = false
        appWasSwitched = false

        let recordID = transcription.persistentModelID
        let started = Date()

        let run = generation
        task = Task { [weak self] in
            guard let self, run == self.generation else { return }
            defer {
                if self.generation == run {
                    self.teardownObservers()
                    self.isRefining = false
                    self.task = nil
                }
            }

            let isStale: @MainActor @Sendable () -> Bool = { [weak self] in
                guard let self else { return true }
                return run != self.generation || (self.task?.isCancelled ?? true)
                    || isSuperseded()
                    || (self.shouldYield?() ?? false)
                    || Date().timeIntervalSince(started) > Self.hardDeadline
            }
            guard !isStale() else { return }
            // Anchor confirmation and inference are independent. The final write still
            // requires an unchanged field, the original application and the current run.
            async let pending = enhancementService.perform(request, isCancelled: isStale)
            var anchor: AXTextAnchor?
            if let snapshot {
                anchor = await AXTextAnchorCapture.confirm(snapshot, pastedText: pastedText)
                guard !isStale() else { return }
                if let anchor { self.observe(anchor) }
            }
            let outcome = await pending

            guard outcome != .cancelled, !Task.isCancelled, !isStale() else {
                self.logger.notice("Refine cancelled or superseded")
                return
            }

            // Persist regardless of whether the swap happens. This is lossless and free,
            // and it is what makes History and the "paste last enhancement" shortcut work
            // even in apps that can never be written to.
            self.persist(outcome, of: request, textCleanup: textCleanup, recordID: recordID, modelContext: modelContext)
            EnhancementNotifier.shared.report(outcome, purpose: .refine)

            guard case .enhanced = outcome,
                let record = modelContext.model(for: recordID) as? Transcription,
                let refined = record.enhancedText
            else { return }
            await self.apply(refined: refined, pastedText: pastedText, anchor: anchor)
        }
    }

    // MARK: - Applying

    private func apply(refined: String, pastedText: String, anchor: AXTextAnchor?) async {
        // Identical text is not a failure and needs neither a write nor a notification.
        guard let replacement = AXTextReplacer.replacement(forPasted: pastedText, refined: refined) else {
            logger.notice("Refine returned the text already pasted")
            return
        }
        guard let anchor else { return offerWithoutReplacing(refined) }
        guard !targetWasEdited, !appWasSwitched else {
            logger.notice("Target changed during refine — leaving the pasted text alone")
            return offerWithoutReplacing(refined)
        }
        // The frontmost-app check has to be read here, on the main actor, before handing
        // the rest off.
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard frontmostPID == anchor.pid else {
            logger.notice("Refine declined: appChanged")
            return offerWithoutReplacing(refined)
        }

        let strategy = await TargetAppCapabilities.shared.verdict(for: anchor)

        // Clipboard-paste replacement is a second copy. Instant + Refine may only
        // rewrite through a direct accessibility write; everything else leaves the
        // raw paste alone.
        guard strategy == .directAccessibility else {
            logger.notice("Refine declined: \(String(describing: strategy), privacy: .public)")
            return offerWithoutReplacing(refined)
        }

        // Gate checks and the write are both synchronous IPC into the target process.
        // Bounded by the 150 ms messaging timeout, but that is still far too long to spend
        // on the main thread, so the whole exchange happens off it.
        let outcome = await Task.detached(priority: .userInitiated) { () -> Refusal? in
            if let refusal = AXTextReplacer.canReplace(anchor, with: replacement) { return refusal }
            return AXTextReplacer.replace(anchor, with: replacement) ? nil : .writeFailed
        }.value

        guard let outcome else { return }
        logger.notice("Refine declined: \(outcome.rawValue, privacy: .public)")
        guard outcome != .nothingToDo else { return }
        offerWithoutReplacing(refined)
    }

    private typealias Refusal = AXTextReplacer.Refusal

    /// The fallback for terminals, secure fields, changed targets, and editors that expose no
    /// exact settable text range. The
    /// refined text is never put on the clipboard without being asked for — silently
    /// replacing the user's clipboard is exactly the surprise `restoreClipboardAfterPaste`
    /// exists to avoid.
    private func offerWithoutReplacing(_ enhanced: String) {
        NotificationManager.shared.showNotification(
            title: String(localized: "Zerem kept the original text to avoid editing the wrong content."),
            type: .warning,
            duration: 6.0,
            actionButton: (
                label: String(localized: "Copy Refined Text"),
                action: {
                    _ = ClipboardManager.copyToClipboard(enhanced)
                }
            )
        )
    }

    private func persist(
        _ outcome: EnhancementOutcome,
        of request: EnhancementRequest,
        textCleanup: TextCleanupPreferences,
        recordID: PersistentIdentifier,
        modelContext: ModelContext
    ) {
        // The record can have been deleted by a cancellation path while we were away.
        guard let record = modelContext.model(for: recordID) as? Transcription else { return }
        record.record(outcome, of: request, finalize: textCleanup.applyPreferences(to:))
        try? modelContext.save()

        if case .enhanced(_, let duration) = outcome {
            UsageStatsService.shared.recordDeferredEnhancement(seconds: duration)
        }
    }

    // MARK: - Observers

    private func observe(_ anchor: AXTextAnchor) {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.appWasSwitched = true }
        }

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let coordinator = Unmanaged<RefineInPlaceCoordinator>.fromOpaque(refcon).takeUnretainedValue()
            // Accessibility observer sources are attached to the main run loop below, so
            // this callback is already running on the main actor.
            MainActor.assumeIsolated { coordinator.targetWasEdited = true }
        }

        guard AXObserverCreate(anchor.pid, callback, &observer) == .success, let observer else { return }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard
            AXObserverAddNotification(
                observer,
                anchor.element,
                kAXValueChangedNotification as CFString,
                refcon
            ) == .success
        else { return }

        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        axObserver = observer
    }

    private func teardownObservers() {
        if let axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .defaultMode)
            self.axObserver = nil
        }
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
    }
}
