import CoreAudio
import Darwin
import Foundation
import os
import Testing

@testable import Zerm

struct ShaarAudioDuckingTests {
    // MARK: - CoreAudio Process Classifier (#449)

    @Test func classifyAudioOutputProcesses() {
        #expect(
            CoreAudioProcessInspector.classify(
                activeOutputBundleIDs: [],
                selfBundleID: "com.arcusis.zerm"
            ) == .none
        )

        #expect(
            CoreAudioProcessInspector.classify(
                activeOutputBundleIDs: ["com.arcusis.zerm"],
                selfBundleID: "com.arcusis.zerm"
            ) == .none
        )

        #expect(
            CoreAudioProcessInspector.classify(
                activeOutputBundleIDs: [
                    "com.arcusis.browser",
                    "com.arcusis.browser.helper.audio",
                    "com.arcusis.zerm",
                ],
                selfBundleID: "com.arcusis.zerm"
            ) == .shaarOnly
        )

        #expect(
            CoreAudioProcessInspector.classify(
                activeOutputBundleIDs: ["com.arcusis.browser", "com.spotify.client"],
                selfBundleID: "com.arcusis.zerm"
            ) == .otherApps
        )

        // Unknown / empty bundle ID fails safe to .otherApps.
        #expect(
            CoreAudioProcessInspector.classify(
                activeOutputBundleIDs: ["com.arcusis.browser", ""],
                selfBundleID: "com.arcusis.zerm"
            ) == .otherApps
        )
    }

    // MARK: - ShaarLinkClient Ducking RPCs over Fake Unix Socket

    @Test func shaarLinkClientSendsDuckingStartPingAndEndOverSocket() async throws {
        let (tempDir, socketPath, serverFD) = try makeListeningSocket()
        defer {
            close(serverFD)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let receivedOps = OSAllocatedUnfairLock(initialState: [String]())

        let serverTask = Task.detached {
            let clientFD = accept(serverFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { close(clientFD) }

            while let req = Self.readRequest(fd: clientFD) {
                receivedOps.withLock { $0.append(req.op) }
                Self.sendEmptyOK(fd: clientFD, id: req.id)
                if req.op == "dictation_end" { break }
            }
        }

        let client = ShaarLinkClient(
            socketPathProvider: { socketPath },
            peerVerifier: { _ in .allowed },
            launchRetryDelays: []
        )
        defer { client.disconnect() }

        client.triggerBackgroundConnect()
        try await waitUntil { client.isConnectedForTesting }

        let started = await client.startDictationDucking(timeout: 1.0)
        let pinged = await client.pingDictationDucking(timeout: 1.0)
        let ended = await client.endDictationDucking(timeout: 1.0)

        #expect(started)
        #expect(pinged)
        #expect(ended)

        await serverTask.value
        let ops = receivedOps.withLock { $0 }
        #expect(ops == ["dictation_start", "dictation_ping", "dictation_end"])
    }

    // MARK: - MediaController Coordination (#449)

    @Test func shaarOnlyOnSpeakersDucksShaarWithKeepaliveAndLeavesSystemUnmuted() async throws {
        let (tempDir, socketPath, serverFD) = try makeListeningSocket()
        defer {
            close(serverFD)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let receivedOps = OSAllocatedUnfairLock(initialState: [String]())
        let serverTask = Task.detached {
            let clientFD = accept(serverFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { close(clientFD) }

            while let req = Self.readRequest(fd: clientFD) {
                receivedOps.withLock { $0.append(req.op) }
                Self.sendEmptyOK(fd: clientFD, id: req.id)
                if req.op == "dictation_end" { break }
            }
        }

        let client = ShaarLinkClient(
            socketPathProvider: { socketPath },
            peerVerifier: { _ in .allowed },
            launchRetryDelays: []
        )
        defer { client.disconnect() }

        client.triggerBackgroundConnect()
        try await waitUntil { client.isConnectedForTesting }

        let muteSpy = FakeSystemMuteSpy()
        let controller = MediaController(
            isSystemMuteEnabled: true,
            audioResumptionDelay: 0.0,
            skipMuteWithHeadphones: true,
            audioProcessInspector: FixedProcessInspector(.shaarOnly),
            shaarDuckingClient: client,
            shaarConfirmTimeout: 0.5,
            duckKeepaliveInterval: 0.06,
            headphonesCheck: { false },
            systemMuteAdapter: muteSpy.adapter
        )

        let muted = await controller.muteSystemAudio()
        #expect(muted)
        #expect(muteSpy.muteCalls.isEmpty)

        // Wait for at least one keepalive ping to arrive.
        try await waitUntil {
            receivedOps.withLock { $0.contains("dictation_ping") }
        }

        await controller.unmuteSystemAudio()
        await serverTask.value

        let ops = receivedOps.withLock { $0 }
        #expect(ops.first == "dictation_start")
        #expect(ops.contains("dictation_ping"))
        #expect(ops.last == "dictation_end")
        #expect(muteSpy.muteCalls.isEmpty)
    }

    @Test func otherAppPlayingMutesSystemAudioWithoutDuckingShaar() async {
        let fakeClient = FakeDuckingClient(startResult: true)
        let muteSpy = FakeSystemMuteSpy()
        let controller = MediaController(
            isSystemMuteEnabled: true,
            audioResumptionDelay: 0.0,
            skipMuteWithHeadphones: true,
            audioProcessInspector: FixedProcessInspector(.otherApps),
            shaarDuckingClient: fakeClient,
            headphonesCheck: { false },
            systemMuteAdapter: muteSpy.adapter
        )

        let muted = await controller.muteSystemAudio()
        #expect(muted)
        #expect(fakeClient.events.isEmpty)
        #expect(muteSpy.muteCalls == [true])

        await controller.unmuteSystemAudio()
        #expect(fakeClient.events.isEmpty)
        #expect(muteSpy.muteCalls == [true, false])
    }

    @Test func shaarNotConfirmingFallsBackToSystemMute() async {
        let fakeClient = FakeDuckingClient(startResult: false)
        let muteSpy = FakeSystemMuteSpy()
        let controller = MediaController(
            isSystemMuteEnabled: true,
            audioResumptionDelay: 0.0,
            skipMuteWithHeadphones: true,
            audioProcessInspector: FixedProcessInspector(.shaarOnly),
            shaarDuckingClient: fakeClient,
            headphonesCheck: { false },
            systemMuteAdapter: muteSpy.adapter
        )

        let muted = await controller.muteSystemAudio()
        #expect(muted)
        #expect(fakeClient.events == ["start"])
        #expect(muteSpy.muteCalls == [true])

        await controller.unmuteSystemAudio()
        #expect(muteSpy.muteCalls == [true, false])
    }

    @Test func headphonesSkipBothMuteAndShaarDucking() async {
        let fakeClient = FakeDuckingClient(startResult: true)
        let muteSpy = FakeSystemMuteSpy()
        let controller = MediaController(
            isSystemMuteEnabled: true,
            audioResumptionDelay: 0.0,
            skipMuteWithHeadphones: true,
            audioProcessInspector: FixedProcessInspector(.shaarOnly),
            shaarDuckingClient: fakeClient,
            headphonesCheck: { true },
            systemMuteAdapter: muteSpy.adapter
        )

        let muted = await controller.muteSystemAudio()
        #expect(!muted)
        #expect(fakeClient.events.isEmpty)
        #expect(muteSpy.muteCalls.isEmpty)
    }

    @Test func disabledMuteSettingSkipsBothMuteAndShaarDucking() async {
        let fakeClient = FakeDuckingClient(startResult: true)
        let muteSpy = FakeSystemMuteSpy()
        let controller = MediaController(
            isSystemMuteEnabled: false,
            audioResumptionDelay: 0.0,
            skipMuteWithHeadphones: false,
            audioProcessInspector: FixedProcessInspector(.shaarOnly),
            shaarDuckingClient: fakeClient,
            headphonesCheck: { false },
            systemMuteAdapter: muteSpy.adapter
        )

        let muted = await controller.muteSystemAudio()
        #expect(!muted)
        #expect(fakeClient.events.isEmpty)
        #expect(muteSpy.muteCalls.isEmpty)
    }

    @Test func cancelPendingMuteStopsKeepaliveAndEndsShaarDucking() async throws {
        let fakeClient = FakeDuckingClient(startResult: true)
        let muteSpy = FakeSystemMuteSpy()
        let controller = MediaController(
            isSystemMuteEnabled: true,
            audioResumptionDelay: 0.0,
            skipMuteWithHeadphones: false,
            audioProcessInspector: FixedProcessInspector(.shaarOnly),
            shaarDuckingClient: fakeClient,
            duckKeepaliveInterval: 0.5,
            headphonesCheck: { false },
            systemMuteAdapter: muteSpy.adapter
        )

        let muted = await controller.muteSystemAudio()
        #expect(muted)

        controller.cancelPendingMute()
        try await waitUntil { fakeClient.events.contains("end") }
        #expect(muteSpy.muteCalls.isEmpty)
    }

    // MARK: - Helpers

    private struct FixedProcessInspector: AudioProcessInspecting {
        let value: AudioPlaybackSources
        init(_ value: AudioPlaybackSources) { self.value = value }
        func classifyActiveOutput() -> AudioPlaybackSources { value }
    }

    private final class FakeDuckingClient: ShaarDuckingClient, @unchecked Sendable {
        let startResult: Bool
        private let lock = OSAllocatedUnfairLock(initialState: [String]())

        init(startResult: Bool) { self.startResult = startResult }

        var events: [String] { lock.withLock { $0 } }

        func startDictationDucking(timeout: TimeInterval) async -> Bool {
            lock.withLock { $0.append("start") }
            return startResult
        }

        func pingDictationDucking(timeout: TimeInterval) async -> Bool {
            lock.withLock { $0.append("ping") }
            return true
        }

        func endDictationDucking(timeout: TimeInterval) async -> Bool {
            lock.withLock { $0.append("end") }
            return true
        }
    }

    private final class FakeSystemMuteSpy: @unchecked Sendable {
        private struct State {
            var isMuted = false
            var calls: [Bool] = []
        }
        private let lock = OSAllocatedUnfairLock(initialState: State())

        var muteCalls: [Bool] { lock.withLock { $0.calls } }

        var adapter: MediaController.SystemMuteAdapter {
            MediaController.SystemMuteAdapter(
                getDefaultOutputDevice: { AudioDeviceID(42) },
                isSystemAudioMuted: { [weak self] _ in
                    self?.lock.withLock { $0.isMuted } ?? false
                },
                setSystemMuted: { [weak self] muted, _ in
                    self?.lock.withLock { state in
                        state.isMuted = muted
                        state.calls.append(muted)
                    }
                    return true
                }
            )
        }
    }

    private struct DecodedRequest {
        let id: String
        let op: String
    }

    private func makeListeningSocket() throws -> (URL, String, Int32) {
        let shortID = String(UUID().uuidString.prefix(8))
        let tempDir = URL(fileURLWithPath: "/tmp/zerm-dk-\(shortID)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let socketPath = tempDir.appendingPathComponent("s.sock").path
        let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(serverFD >= 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        try #require(bytes.count < MemoryLayout.size(ofValue: addr.sun_path))
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (index, byte) in bytes.enumerated() {
                raw[index] = byte
            }
            raw[bytes.count] = 0
        }
        let bindStatus = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(bindStatus == 0)
        try #require(listen(serverFD, 16) == 0)
        return (tempDir, socketPath, serverFD)
    }

    private static func readRequest(fd: Int32) -> DecodedRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 1024)
        while !buffer.contains(0x0A) {
            let n = recv(fd, &chunk, chunk.count, 0)
            guard n > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<n])
        }
        let line = Data(buffer.prefix { $0 != 0x0A })
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let id = obj["id"] as? String,
            let op = obj["op"] as? String
        else { return nil }
        return DecodedRequest(id: id, op: op)
    }

    private static func sendEmptyOK(fd: Int32, id: String) {
        let response = "{\"version\":1,\"id\":\"\(id)\",\"ok\":true,\"result\":{}}\n"
        let data = Data(response.utf8)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            _ = send(fd, base, data.count, 0)
        }
    }

    private func waitUntil(
        timeout: TimeInterval = 2.0,
        condition: @escaping () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        Issue.record("Timed out waiting for condition")
    }
}
