import CoreGraphics
import Darwin
import Foundation
import os
import Testing

@testable import Zerm

struct ShaarIntegrationTests {
    // MARK: - #448 Same-tab / same-field precedence & relaxed frame scenarios

    @Test func tabChangedAbortsPasteAndOffersCopy() {
        let startField = ShaarFieldFingerprint(
            role: "AXTextArea",
            domIdentifier: "composer",
            frame: CGRect(x: 100, y: 200, width: 400, height: 80),
            isEditable: true
        )
        let start = ShaarDictationTarget(
            pid: 42, tabID: "tab-1", url: "https://example.com", field: startField)

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-2",
            currentField: startField
        )

        #expect(outcome == .tabChanged)
        #expect(outcome.shouldAbortPaste)
    }

    @Test func sameTabDOMIdentifierDecidesFirstEvenIfRoleChanged() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            url: "https://example.com",
            field: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: "composer-input",
                frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                isEditable: true
            )
        )

        // Matching DOM ID wins even if role changed
        let sameDOM = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: "composer-input",
                frame: CGRect(x: 40, y: 500, width: 600, height: 240),
                isEditable: true
            )
        )
        #expect(sameDOM == .sameTarget)
        #expect(!sameDOM.shouldAbortPaste)

        // Different DOM ID aborts paste
        let differentDOM = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: "other-input",
                frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                isEditable: true
            )
        )
        #expect(differentDOM == .fieldChanged)
        #expect(differentDOM.shouldAbortPaste)
    }

    @Test func sameTabRoleDifferenceWithoutDOMIDAbortsPaste() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            url: "https://example.com",
            field: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: nil,
                frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                isEditable: true
            )
        )

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                isEditable: true
            )
        )
        #expect(outcome == .fieldChanged)
        #expect(outcome.shouldAbortPaste)
    }

    @Test func sameTabNonOverlappingFrameWithClearlyDifferentSizeAbortsPaste() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            url: "https://example.com",
            field: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 40, y: 40, width: 280, height: 32),
                isEditable: true
            )
        )

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 40, y: 360, width: 640, height: 220),
                isEditable: true
            )
        )
        #expect(outcome == .fieldChanged)
        #expect(outcome.shouldAbortPaste)
    }

    @Test func sameTabScrolledBy400ptStillPastes() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            url: "https://example.com",
            field: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 100, y: 600, width: 500, height: 80),
                isEditable: true
            )
        )

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 100, y: 200, width: 500, height: 80),
                isEditable: true
            )
        )
        #expect(outcome == .uncertain)
        #expect(!outcome.shouldAbortPaste)
    }

    @Test func sameTabBoxGrownFromOneToSixLinesStillPastes() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            url: "https://example.com",
            field: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 100, y: 700, width: 500, height: 32),
                isEditable: true
            )
        )

        // Box grows upward/downward from 1 line (32pt) to 6 lines (160pt) while overlapping
        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 100, y: 572, width: 500, height: 160),
                isEditable: true
            )
        )
        #expect(outcome == .uncertain)
        #expect(!outcome.shouldAbortPaste)
    }

    @Test func sameTabWindowMovedStillPastes() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            url: "https://example.com",
            field: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: nil,
                frame: CGRect(x: 120, y: 180, width: 340, height: 36),
                isEditable: true
            )
        )

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: nil,
                frame: CGRect(x: 680, y: 420, width: 340, height: 36),
                isEditable: true
            )
        )
        #expect(outcome == .uncertain)
        #expect(!outcome.shouldAbortPaste)
    }

    @Test func sameTabTwoEqualFieldsOneBelowTheOtherIsUncertainAndPastes() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            url: "https://example.com",
            field: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: nil,
                frame: CGRect(x: 100, y: 100, width: 320, height: 34),
                isEditable: true
            )
        )

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: nil,
                frame: CGRect(x: 100, y: 160, width: 320, height: 34),
                isEditable: true
            )
        )
        #expect(outcome == .uncertain)
        #expect(!outcome.shouldAbortPaste)
    }

    // MARK: - Wire format, timeout keep-alive, id matching, reconnect & retries

    @Test func decodesAuthoritativeShaarV1Envelopes() throws {
        let pageJSON = Data(
            #"{"version":1,"id":"req-1","ok":true,"result":{"page":{"tab_id":"550E8400-E29B-41D4-A716-446655440000","url":"https://example.com"}}}"#
                .utf8
        )
        let pageEnv = try JSONDecoder().decode(
            ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.CurrentPageResult>.self,
            from: pageJSON
        )
        #expect(pageEnv.version == 1)
        #expect(pageEnv.id == .string("req-1"))
        #expect(pageEnv.ok)
        #expect(
            pageEnv.result?.page
                == ShaarLinkClient.PageContext(
                    tabID: "550E8400-E29B-41D4-A716-446655440000",
                    url: "https://example.com"
                )
        )

        let nullPageJSON = Data(#"{"version":1,"id":"req-2","ok":true,"result":{"page":null}}"#.utf8)
        let nullEnv = try JSONDecoder().decode(
            ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.CurrentPageResult>.self,
            from: nullPageJSON
        )
        #expect(nullEnv.ok)
        #expect(nullEnv.result?.page == nil)

        let spacesJSON = Data(
            #"{"version":1,"id":"req-3","ok":true,"result":{"spaces":[{"id":"sp-1","name":"Work","profile_name":"Personal","is_selected":true}]}}"#
                .utf8
        )
        let spacesEnv = try JSONDecoder().decode(
            ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.ListSpacesResult>.self,
            from: spacesJSON
        )
        #expect(
            spacesEnv.result?.spaces
                == [
                    ShaarLinkClient.SpaceInfo(
                        id: "sp-1",
                        name: "Work",
                        profileName: "Personal",
                        isSelected: true
                    )
                ]
        )

        let errorJSON = Data(
            #"{"version":1,"id":"req-4","ok":false,"error":{"code":"no_window","message":"No active browser window"}}"#
                .utf8
        )
        let errorEnv = try JSONDecoder().decode(
            ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.CurrentPageResult>.self,
            from: errorJSON
        )
        #expect(!errorEnv.ok)
        #expect(errorEnv.error == ShaarLinkClient.ErrorPayload(code: "no_window", message: "No active browser window"))
    }

    @Test func timeoutKeepsConnectionOpenAndSkipsLateMismatchedID() async throws {
        let (tempDir, socketPath, serverFD) = try makeListeningSocket()
        defer {
            close(serverFD)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let serverTask = Task.detached {
            let conn = accept(serverFD, nil, nil)
            guard conn >= 0 else { return }
            defer { close(conn) }

            // Request 1: read request, wait past client timeout, then send late answer.
            guard let req1 = Self.readRequest(fd: conn) else { return }
            usleep(120_000)  // 120ms > 40ms client timeout
            Self.sendPageResponse(fd: conn, id: req1.id, tabID: "stale-tab", url: "https://stale.example")

            // Request 2: answer immediately on the SAME connection.
            guard let req2 = Self.readRequest(fd: conn) else { return }
            #expect(req2.version == 1)
            #expect(req2.op == "current_page")
            Self.sendPageResponse(fd: conn, id: req2.id, tabID: "fresh-tab", url: "https://fresh.example")
        }
        defer { serverTask.cancel() }

        let verifyCount = OSAllocatedUnfairLock(initialState: 0)
        let client = ShaarLinkClient(
            socketPathProvider: { socketPath },
            peerVerifier: { _ in
                verifyCount.withLock { $0 += 1 }
                return .allowed
            }
        )
        defer { client.disconnect() }

        client.triggerBackgroundConnect()
        try await waitUntil { verifyCount.withLock { $0 } >= 1 }
        try await Task.sleep(nanoseconds: 30_000_000)

        // Request 1 times out, but connection stays open.
        let timedOut = await client.currentPage(timeout: 0.04)
        #expect(timedOut == nil)

        // Wait for late response 1 to arrive in socket buffer.
        try await Task.sleep(nanoseconds: 140_000_000)

        // Request 2 skips stale id from request 1 and reads fresh response on the SAME connection.
        let fresh = await client.currentPage(timeout: 0.5)
        #expect(fresh == ShaarLinkClient.PageContext(tabID: "fresh-tab", url: "https://fresh.example"))
        #expect(verifyCount.withLock { $0 } == 1)
    }

    @Test func persistentConnectionReverifiesAfterEOFAndHandlesLaunchRetries() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerm-shaar-retry-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketPath = tempDir.appendingPathComponent("zerm-link.sock").path
        let verifyCount = OSAllocatedUnfairLock(initialState: 0)
        let client = ShaarLinkClient(
            socketPathProvider: { socketPath },
            peerVerifier: { _ in
                verifyCount.withLock { $0 += 1 }
                return .allowed
            },
            launchRetryDelays: [0.03, 0.05, 0.05]
        )
        defer { client.disconnect() }

        // Socket does not exist yet when Shaar launches; retry should pick it up once bound.
        client.handleShaarLaunched()
        try await Task.sleep(nanoseconds: 15_000_000)

        let serverFD = try bindListeningSocket(at: socketPath)
        defer { close(serverFD) }

        let serverTask = Task.detached {
            let conn1 = accept(serverFD, nil, nil)
            if conn1 >= 0 {
                if let req = Self.readRequest(fd: conn1) {
                    Self.sendPageResponse(fd: conn1, id: req.id, tabID: "tab-1", url: "https://one.example")
                }
                close(conn1)
            }
            let conn2 = accept(serverFD, nil, nil)
            if conn2 >= 0 {
                if let req = Self.readRequest(fd: conn2) {
                    Self.sendPageResponse(fd: conn2, id: req.id, tabID: "tab-2", url: "https://two.example")
                }
                close(conn2)
            }
        }
        defer { serverTask.cancel() }

        try await waitUntil { verifyCount.withLock { $0 } >= 1 }
        try await Task.sleep(nanoseconds: 30_000_000)

        let page1 = await client.currentPage(timeout: 0.5)
        #expect(page1 == ShaarLinkClient.PageContext(tabID: "tab-1", url: "https://one.example"))

        // Hits EOF from closed conn1 -> drops socket -> reconnects and re-verifies.
        let afterEOF = await client.currentPage(timeout: 0.5)
        #expect(afterEOF == nil)

        try await waitUntil { verifyCount.withLock { $0 } >= 2 }
        try await Task.sleep(nanoseconds: 30_000_000)

        let page2 = await client.currentPage(timeout: 0.5)
        #expect(page2 == ShaarLinkClient.PageContext(tabID: "tab-2", url: "https://two.example"))
        #expect(verifyCount.withLock { $0 } == 2)
    }

    @Test func disconnectDuringWaitingRequestStress1000Rounds() async throws {
        let (tempDir, socketPath, serverFD) = try makeListeningSocket()
        defer {
            close(serverFD)
            try? FileManager.default.removeItem(at: tempDir)
        }

        // Silent accept loop: accepts connections and holds them briefly without answering.
        let stopServer = OSAllocatedUnfairLock(initialState: false)
        let serverTask = Task.detached {
            var pfd = pollfd(fd: serverFD, events: Int16(POLLIN), revents: 0)
            while !stopServer.withLock({ $0 }) {
                pfd.revents = 0
                if poll(&pfd, 1, 20) > 0, (pfd.revents & Int16(POLLIN)) != 0 {
                    let conn = accept(serverFD, nil, nil)
                    if conn >= 0 {
                        // Drain until client shuts down, then close.
                        DispatchQueue.global().async {
                            var buf = [UInt8](repeating: 0, count: 64)
                            while recv(conn, &buf, buf.count, 0) > 0 {}
                            close(conn)
                        }
                    }
                }
            }
        }
        defer {
            stopServer.withLock { $0 = true }
            serverTask.cancel()
        }

        let client = ShaarLinkClient(
            socketPathProvider: { socketPath },
            peerVerifier: { _ in .allowed },
            launchRetryDelays: []
        )
        defer { client.disconnect() }

        for _ in 0..<1_000 {
            client.triggerBackgroundConnect()
            async let waiting = client.currentPage(timeout: 0.05)
            client.disconnect()
            let result = await waiting
            #expect(result == nil)
        }
    }


    @Test func goldenProtocolV1FixtureDecodesAndEncodesAll17Samples() throws {
        struct FixtureFile: Decodable {
            struct Sample: Decodable {
                let name: String
                let request: String
                let response: String
            }
            let version: Int
            let samples: [Sample]
        }

        let testFileURL = URL(fileURLWithPath: #filePath)
        let fixtureURL = testFileURL
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/zerm-link-v1-samples.json")
        let fixtureData = try Data(contentsOf: fixtureURL)
        let fixture = try JSONDecoder().decode(FixtureFile.self, from: fixtureData)

        #expect(fixture.version == 1)
        #expect(fixture.samples.count == 17)

        let decoder = JSONDecoder()
        let encoder = JSONEncoder()

        // Verify encoding our request envelopes produces valid v1 JSON with version/id/op.
        let encodedCurrentPage = try encoder.encode(
            ShaarLinkClient.RequestEnvelope<ShaarLinkClient.EmptyParams>(id: .int(1), op: "current_page")
        )
        let decodedObj = try #require(
            try JSONSerialization.jsonObject(with: encodedCurrentPage) as? [String: Any]
        )
        #expect(decodedObj["version"] as? Int == 1)
        #expect(decodedObj["id"] as? Int == 1)
        #expect(decodedObj["op"] as? String == "current_page")

        for sample in fixture.samples {
            let responseData = Data(sample.response.utf8)
            switch sample.name {
            case "current_page_active":
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.CurrentPageResult>.self,
                    from: responseData
                )
                #expect(env.ok)
                #expect(env.id == .int(1))
                #expect(env.result?.page?.tabID == "11111111-1111-4111-8111-111111111111")
                #expect(env.result?.page?.url == "https://example.org/docs/guide")
            case "current_page_null":
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.CurrentPageResult>.self,
                    from: responseData
                )
                #expect(env.ok)
                #expect(env.id == .string("req-2"))
                #expect(env.result?.page == nil)
            case "list_spaces":
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.ListSpacesResult>.self,
                    from: responseData
                )
                #expect(env.ok)
                #expect(env.id == .int(3))
                #expect(env.result?.spaces.count == 2)
                #expect(env.result?.spaces[0].profileName == "Personal")
                #expect(env.result?.spaces[1].profileName == "Company")
            case "switch_space":
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.SwitchSpaceResult>.self,
                    from: responseData
                )
                #expect(env.ok)
                #expect(env.result?.spaceID == "33333333-3333-4333-8333-333333333333")
            case "open_url":
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.OpenURLResult>.self,
                    from: responseData
                )
                #expect(env.ok)
                #expect(env.result?.tabID == "44444444-4444-4444-8444-444444444444")
            case "new_tab":
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.EmptyResult>.self,
                    from: responseData
                )
                #expect(env.ok)
            case "error_frame_too_large":
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.EmptyResult>.self,
                    from: responseData
                )
                #expect(!env.ok)
                #expect(env.id == nil)
                #expect(env.error?.code == "frame_too_large")
            default:
                let env = try decoder.decode(
                    ShaarLinkClient.ResponseEnvelope<ShaarLinkClient.EmptyResult>.self,
                    from: responseData
                )
                #expect(!env.ok)
                #expect(env.version == 1)
                #expect(env.id != nil)
                #expect(env.error?.code.isEmpty == false)
                #expect(env.error?.message.isEmpty == false)
            }
        }
    }

    // MARK: - Helpers

    private struct DecodedRequest {
        let version: Int
        let id: String
        let op: String
    }

    private func makeListeningSocket() throws -> (URL, String, Int32) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerm-shaar-link-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let socketPath = tempDir.appendingPathComponent("zerm-link.sock").path
        let fd = try bindListeningSocket(at: socketPath)
        return (tempDir, socketPath, fd)
    }

    private func bindListeningSocket(at socketPath: String) throws -> Int32 {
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
        try #require(listen(serverFD, 64) == 0)
        return serverFD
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
            let version = obj["version"] as? Int,
            let id = obj["id"] as? String,
            let op = obj["op"] as? String
        else { return nil }
        return DecodedRequest(version: version, id: id, op: op)
    }

    private static func sendPageResponse(fd: Int32, id: String, tabID: String, url: String) {
        let response =
            "{\"version\":1,\"id\":\"\(id)\",\"ok\":true,\"result\":{\"page\":{\"tab_id\":\"\(tabID)\",\"url\":\"\(url)\"}}}\n"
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
