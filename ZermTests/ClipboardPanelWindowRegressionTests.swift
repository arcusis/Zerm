import AppKit
import XCTest

@testable import Zerm

@MainActor
final class ClipboardPanelWindowRegressionTests: XCTestCase {
    func testForegroundWindowUsesFrontmostEligibleWindowAndBeatsPointer() {
        let screens = [
            CGRect(x: -1_440, y: 0, width: 1_440, height: 900),
            CGRect(x: 0, y: 0, width: 1_920, height: 1_080),
        ]
        let smallForegroundWindow = CGRect(x: -1_300, y: 80, width: 600, height: 500)

        XCTAssertEqual(
            ClipboardHistoryPanelController.preferredScreenIndex(
                foregroundWindow: smallForegroundWindow,
                pointer: CGPoint(x: 400, y: 300),
                screens: screens
            ),
            0
        )
    }

    func testFrontToBackResolverSkipsIneligibleWindowsWithoutChoosingLargest() {
        let owner: Int32 = 42
        let candidates: [ClipboardHistoryPanelController.ForegroundWindowCandidate] = [
            .init(ownerProcessID: owner, layer: 0, alpha: 1, quartzFrame: CGRect(x: 10, y: 20, width: 40, height: 40)),
            .init(
                ownerProcessID: owner, layer: 0, alpha: 1,
                quartzFrame: CGRect(x: -1_000, y: 100, width: 640, height: 480)),
            .init(
                ownerProcessID: owner, layer: 0, alpha: 1, quartzFrame: CGRect(x: 0, y: 0, width: 1_800, height: 1_000)),
        ]

        XCTAssertEqual(
            ClipboardHistoryPanelController.foregroundWindowFrame(fromFrontToBack: candidates, ownerProcessID: owner),
            candidates[1].quartzFrame
        )
    }

    func testQuartzConversionHandlesUpperScreenAndNegativeOrigin() {
        let primary = CGRect(x: 0, y: 0, width: 1_440, height: 900)
        let quartz = CGRect(x: -1_200, y: -180, width: 1_000, height: 500)

        XCTAssertEqual(
            ClipboardHistoryPanelController.appKitFrame(fromQuartz: quartz, primaryScreenFrame: primary),
            CGRect(x: -1_200, y: 580, width: 1_000, height: 500)
        )
    }

    func testPointerChoosesDisplayWhenForegroundWindowUnavailable() {
        let screens = [
            CGRect(x: -1_440, y: 0, width: 1_440, height: 900),
            CGRect(x: 0, y: 0, width: 1_920, height: 1_080),
        ]

        XCTAssertEqual(
            ClipboardHistoryPanelController.preferredScreenIndex(
                foregroundWindow: nil,
                pointer: CGPoint(x: -800, y: 450),
                screens: screens
            ),
            0
        )
    }

    func testFrameClampsSizeAndOriginInsideSmallNegativeOriginDisplay() {
        let visible = CGRect(x: -800, y: -300, width: 700, height: 400)
        let proposed = CGRect(x: -1_200, y: -500, width: 820, height: 444)

        XCTAssertEqual(ClipboardHistoryPanelController.clampedFrame(proposed, to: visible), visible)
    }

    func testRestoredFrameRaisesLegacySizeBeforeClamping() {
        let visible = CGRect(x: -1_000, y: -200, width: 1_400, height: 800)
        let undersized = CGRect(x: -900, y: -100, width: 200, height: 100)

        XCTAssertEqual(
            ClipboardHistoryPanelController.restoredFrame(
                undersized,
                within: visible,
                minimumSize: CGSize(width: 740, height: 420)
            ),
            CGRect(x: -900, y: -100, width: 740, height: 420)
        )
    }

    func testDisplaySelectionReturnsNilWithoutScreens() {
        XCTAssertNil(
            ClipboardHistoryPanelController.preferredScreenIndex(
                foregroundWindow: CGRect(x: 0, y: 0, width: 100, height: 100),
                pointer: .zero,
                screens: []
            )
        )
    }

    func testCloseAndReopenReusesPanelModelAndRefreshesPasteTarget() async throws {
        let suiteName = "ClipboardPanelWindowRegressionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = try ClipboardHistoryStore(
            directoryURL: directory, keyData: Data(repeating: 7, count: 32), defaults: defaults)
        let items = try (0..<102).map { index -> ClipboardItem in
            try XCTUnwrap(
                ClipboardItem.capture(
                    representations: [
                        ClipboardRepresentation(
                            type: "public.utf8-plain-text",
                            data: Data("Panel history item \(index)".utf8)
                        )
                    ],
                    sourceApp: ClipboardSourceApp(bundleIdentifier: "test.panel", name: "Panel Test")
                ))
        }
        _ = try await store.captureBatch(items)

        let controller = ClipboardHistoryPanelController(defaults: defaults)
        controller.show(store: store, frontmostApplication: nil, present: false)
        let firstPanel = try XCTUnwrap(controller.panel)
        let model = try XCTUnwrap(controller.model)
        await model.loadItems()
        await model.loadMore()
        XCTAssertEqual(model.items.count, items.count)
        model.query = "Panel history"
        try await Task.sleep(for: .milliseconds(180))
        await model.loadItems()
        await model.loadMore()
        XCTAssertEqual(model.items.count, items.count)
        model.select(try XCTUnwrap(model.items.last))
        model.commandQuery = "stale command"
        model.commandSelectionID = "paste"
        model.isCommandPaletteVisible = true
        let firstPresentationID = model.presentationID
        let selectedIDs = model.selectedIDs

        controller.close()
        XCTAssertFalse(firstPanel.isVisible)
        XCTAssertEqual(model.query, "Panel history")
        XCTAssertEqual(model.commandQuery, "")
        XCTAssertNil(model.commandSelectionID)
        XCTAssertFalse(model.isCommandPaletteVisible)

        let refreshedTarget = NSRunningApplication.current
        controller.show(store: store, frontmostApplication: refreshedTarget, present: false)
        XCTAssertTrue(controller.panel === firstPanel)
        XCTAssertTrue(controller.model === model)
        XCTAssertEqual(controller.targetApplicationProcessIdentifier, refreshedTarget.processIdentifier)
        await model.loadItems(preservingLoadedPage: true)
        XCTAssertEqual(model.query, "Panel history")
        XCTAssertEqual(model.items.count, items.count)
        XCTAssertEqual(model.selectedIDs, selectedIDs)
        XCTAssertGreaterThan(model.presentationID, firstPresentationID)

        let replacementStore = try ClipboardHistoryStore(
            directoryURL: directory.appendingPathComponent("replacement", isDirectory: true),
            keyData: Data(repeating: 9, count: 32),
            defaults: defaults
        )
        controller.close()
        controller.show(store: replacementStore, frontmostApplication: nil, present: false)
        XCTAssertFalse(controller.panel === firstPanel)
        XCTAssertFalse(controller.model === model)
        controller.close()
    }

    private func makeTestStore() throws -> (UserDefaults, String, URL, ClipboardHistoryStore) {
        let suiteName = "ClipboardPanelWindowRegressionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        let store = try ClipboardHistoryStore(
            directoryURL: directory, keyData: Data(repeating: 7, count: 32), defaults: defaults)
        return (defaults, suiteName, directory, store)
    }

    func testErrorAndAttachedSheetSurviveResignKeyAndCleanUpOnReopen() async throws {
        let (defaults, suiteName, directory, store) = try makeTestStore()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let controller = ClipboardHistoryPanelController(defaults: defaults)
        controller.show(store: store, frontmostApplication: nil, present: false)
        let panel = try XCTUnwrap(controller.panel)
        let model = try XCTUnwrap(controller.model)

        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        model.errorMessage = "Could not paste into target app"
        panel.testAttachedSheet = sheet

        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        XCTAssertEqual(panel.orderOutCount, 0, "Resigning key while a sheet is attached must not close the panel")

        controller.close()
        XCTAssertNil(panel.attachedSheet)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(panel.endedSheets.count, 1)

        // Even if stale sheet/error state somehow existed before show(), show() clears it.
        panel.testAttachedSheet = sheet
        model.errorMessage = "Stale error"
        controller.show(store: store, frontmostApplication: nil, present: false)
        XCTAssertNil(panel.attachedSheet)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.isClearConfirmationVisible)
        XCTAssertFalse(model.isTextEditorVisible)
        controller.close()
    }

    func testClearConfirmationSurvivesResignKeyAndCleansUpOnCloseAndReopen() async throws {
        let (defaults, suiteName, directory, store) = try makeTestStore()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let controller = ClipboardHistoryPanelController(defaults: defaults)
        controller.show(store: store, frontmostApplication: nil, present: false)
        let panel = try XCTUnwrap(controller.panel)
        let model = try XCTUnwrap(controller.model)

        model.isClearConfirmationVisible = true
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        XCTAssertEqual(panel.orderOutCount, 0, "Resigning key while Clear confirmation is visible must not close panel")

        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        panel.testAttachedSheet = sheet
        controller.windowDidResignKey(Notification(name: NSWindow.didResignKeyNotification, object: panel))
        XCTAssertEqual(panel.orderOutCount, 0)

        controller.close()
        XCTAssertNil(panel.attachedSheet)
        XCTAssertFalse(model.isClearConfirmationVisible)

        model.isClearConfirmationVisible = true
        model.isTextEditorVisible = true
        controller.show(store: store, frontmostApplication: nil, present: false)
        XCTAssertNil(panel.attachedSheet)
        XCTAssertFalse(model.isClearConfirmationVisible)
        XCTAssertFalse(model.isTextEditorVisible)
        controller.close()
    }

    func testRapidShortcutTogglesTwentyTimesStayCleanAndUsable() async throws {
        let (defaults, suiteName, directory, store) = try makeTestStore()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let item = try XCTUnwrap(
            ClipboardItem.capture(
                representations: [
                    ClipboardRepresentation(type: "public.utf8-plain-text", data: Data("Reusable item".utf8))
                ],
                sourceApp: ClipboardSourceApp(bundleIdentifier: "test.panel", name: "Panel Test")
            ))
        _ = try await store.captureBatch([item])

        let controller = ClipboardHistoryPanelController(defaults: defaults)
        for index in 0..<20 {
            controller.show(store: store, frontmostApplication: NSRunningApplication.current, present: false)
            let panel = try XCTUnwrap(controller.panel)
            let model = try XCTUnwrap(controller.model)
            if index.isMultiple(of: 3) {
                model.errorMessage = "Transient error \(index)"
                panel.testAttachedSheet = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: 160, height: 80),
                    styleMask: [.titled],
                    backing: .buffered,
                    defer: true
                )
            } else if index.isMultiple(of: 5) {
                model.isClearConfirmationVisible = true
            }
            controller.close()
            XCTAssertNil(panel.attachedSheet)
            XCTAssertNil(model.errorMessage)
            XCTAssertFalse(model.isClearConfirmationVisible)
            XCTAssertFalse(model.isTextEditorVisible)
        }

        controller.show(store: store, frontmostApplication: NSRunningApplication.current, present: false)
        let panel = try XCTUnwrap(controller.panel)
        let model = try XCTUnwrap(controller.model)
        await model.loadItems()
        XCTAssertNil(panel.attachedSheet)
        XCTAssertNil(model.errorMessage)
        XCTAssertFalse(model.isClearConfirmationVisible)
        XCTAssertEqual(model.items.count, 1)
        controller.close()
    }

    func testEscapeDismissesConfirmationAndErrorBeforeClosingPanel() async throws {
        let (defaults, suiteName, directory, store) = try makeTestStore()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let controller = ClipboardHistoryPanelController(defaults: defaults)
        controller.show(store: store, frontmostApplication: nil, present: false)
        let panel = try XCTUnwrap(controller.panel)
        let model = try XCTUnwrap(controller.model)

        let sheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        model.isClearConfirmationVisible = true
        panel.testAttachedSheet = sheet
        model.errorMessage = "Paste target unavailable"

        XCTAssertTrue(controller.handleEscape())
        XCTAssertFalse(model.isClearConfirmationVisible)
        XCTAssertNil(panel.attachedSheet)
        XCTAssertEqual(panel.orderOutCount, 0, "First Escape should dismiss confirmation, not close panel")

        XCTAssertTrue(controller.handleEscape())
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(panel.orderOutCount, 0, "Second Escape should dismiss error banner, not close panel")

        XCTAssertTrue(controller.handleEscape())
        XCTAssertEqual(panel.orderOutCount, 1, "Third Escape should close the panel")
    }

    func testWaitForTargetActivationPollsUntilTargetBecomesFrontmost() async throws {
        var polls = 0
        let activated = try await ClipboardHistoryPanelController.waitForTargetActivation(
            targetProcessIdentifier: 4242,
            timeoutNanoseconds: 200_000_000,
            pollIntervalNanoseconds: 5_000_000,
            isTargetTerminated: { false },
            frontmostProcessIdentifier: {
                polls += 1
                return polls >= 4 ? 4242 : 1111
            }
        )
        XCTAssertTrue(activated)
        XCTAssertEqual(polls, 4)
    }

    func testWaitForTargetActivationAbortsWhenAnotherAppStaysFrontmost() async throws {
        let activated = try await ClipboardHistoryPanelController.waitForTargetActivation(
            targetProcessIdentifier: 4242,
            timeoutNanoseconds: 40_000_000,
            pollIntervalNanoseconds: 10_000_000,
            isTargetTerminated: { false },
            frontmostProcessIdentifier: { 9999 }
        )
        XCTAssertFalse(activated)
    }

    func testWaitForTargetActivationAbortsImmediatelyIfTargetTerminates() async throws {
        var polls = 0
        let activated = try await ClipboardHistoryPanelController.waitForTargetActivation(
            targetProcessIdentifier: 4242,
            timeoutNanoseconds: 200_000_000,
            pollIntervalNanoseconds: 10_000_000,
            isTargetTerminated: { polls >= 1 },
            frontmostProcessIdentifier: {
                polls += 1
                return 1111
            }
        )
        XCTAssertFalse(activated)
        XCTAssertEqual(polls, 1)
    }

    func testToggleWhileTextEditorVisibleBringsPanelToFrontWithoutDiscardingEdits() async throws {
        let (defaults, suiteName, directory, store) = try makeTestStore()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let controller = ClipboardHistoryPanelController(defaults: defaults)
        controller.show(store: store, frontmostApplication: nil, present: false)
        let panel = try XCTUnwrap(controller.panel)
        let model = try XCTUnwrap(controller.model)
        panel.suppressOrderFrontForTesting = true

        let editorSheet = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        model.isTextEditorVisible = true
        model.textBeingEdited = "Unsaved clipboard edit draft"
        panel.testAttachedSheet = editorSheet

        controller.toggle()
        XCTAssertEqual(panel.orderFrontCount, 1, "Shortcut toggle while editing should bring panel to front")
        XCTAssertEqual(panel.orderOutCount, 0, "Shortcut toggle while editing must not close the panel")
        XCTAssertTrue(model.isTextEditorVisible)
        XCTAssertEqual(model.textBeingEdited, "Unsaved clipboard edit draft")
        XCTAssertTrue(panel.attachedSheet === editorSheet)

        controller.close()
    }

    func testRenderInlineErrorStripSnapshotsWhenEnabled() async throws {
        try XCTSkipUnless(RenderSnapshots.isEnabled, "Set ZERM_RENDER_SNAPSHOTS=1 to capture offscreen PNGs")
        let (defaults, suiteName, directory, store) = try makeTestStore()
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let sampleItems = try [
            "Release checklist for Friday",
            "https://zerm.arcusis.com",
            "Inline error strip regression sample",
        ].map { text -> ClipboardItem in
            try XCTUnwrap(
                ClipboardItem.capture(
                    representations: [
                        ClipboardRepresentation(type: "public.utf8-plain-text", data: Data(text.utf8))
                    ],
                    sourceApp: ClipboardSourceApp(bundleIdentifier: "test.editor", name: "Notes")
                ))
        }
        _ = try await store.captureBatch(sampleItems)
        let model = ClipboardHistoryPanelModel(store: store, defaults: defaults)
        await model.loadItems()
        model.errorMessage = "Could not paste into target application."

        let outputDir = URL(fileURLWithPath: "/tmp/zerm-456-screenshots", isDirectory: true)
        let size = NSSize(width: 820, height: 444)
        try await ClipboardHistoryRenderSupport.render(
            ClipboardHistoryPanelView(model: model),
            name: "clipboard-error-strip-light.png",
            size: size,
            appearance: .aqua,
            locale: Locale(identifier: "en"),
            in: outputDir
        )
        try await ClipboardHistoryRenderSupport.render(
            ClipboardHistoryPanelView(model: model),
            name: "clipboard-error-strip-dark.png",
            size: size,
            appearance: .darkAqua,
            locale: Locale(identifier: "en"),
            in: outputDir
        )
    }
}
