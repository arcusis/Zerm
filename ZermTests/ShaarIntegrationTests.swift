import CoreGraphics
import Darwin
import Foundation
import os
import Testing

@testable import Zerm

struct ShaarIntegrationTests {
    // MARK: - #448 Same-tab / same-field unit tests (all 3 cases + positive match)

    @Test func tabChangedAbortsPasteAndOffersCopy() {
        let startField = ShaarFieldFingerprint(
            role: "AXTextArea",
            domIdentifier: "composer",
            frame: CGRect(x: 100, y: 200, width: 400, height: 80),
            isEditable: true
        )
        let start = ShaarDictationTarget(pid: 42, tabID: "tab-1", field: startField)

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-2",
            currentField: startField
        )

        #expect(outcome == .tabChanged)
        #expect(outcome.shouldAbortPaste)
    }

    @Test func sameTabClearlyDifferentFieldAbortsPaste() {
        let startField = ShaarFieldFingerprint(
            role: "AXTextField",
            domIdentifier: "search-input",
            frame: CGRect(x: 40, y: 60, width: 300, height: 32),
            isEditable: true
        )
        let start = ShaarDictationTarget(pid: 42, tabID: "tab-1", field: startField)

        // Different DOM identifier
        let differentDOM = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: "comment-body",
                frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                isEditable: true
            )
        )
        #expect(differentDOM == .fieldChanged)
        #expect(differentDOM.shouldAbortPaste)

        // Different role
        let differentRole = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: nil,
                frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                isEditable: true
            )
        )
        #expect(differentRole == .fieldChanged)
        #expect(differentRole.shouldAbortPaste)

        // Editable -> non-editable (clicked outside input)
        let nonEditable = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: "search-input",
                frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                isEditable: false
            )
        )
        #expect(nonEditable == .fieldChanged)
        #expect(nonEditable.shouldAbortPaste)

        // Far-away frame when DOM ID is unavailable
        let movedField = ShaarDictationTargetGuard.compare(
            start: ShaarDictationTarget(
                pid: 42,
                tabID: "tab-1",
                field: ShaarFieldFingerprint(
                    role: "AXTextField",
                    domIdentifier: nil,
                    frame: CGRect(x: 40, y: 60, width: 300, height: 32),
                    isEditable: true
                )
            ),
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextField",
                domIdentifier: nil,
                frame: CGRect(x: 40, y: 420, width: 300, height: 32),
                isEditable: true
            )
        )
        #expect(movedField == .fieldChanged)
        #expect(movedField.shouldAbortPaste)
    }

    @Test func sameTabUncertainFieldFallsBackToPastingAsToday() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            field: ShaarFieldFingerprint(
                role: "AXWebArea",
                domIdentifier: nil,
                frame: nil,
                isEditable: true
            )
        )

        // Sparse AX attributes (no DOM ID, no frame)
        let sparseOutcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXWebArea",
                domIdentifier: nil,
                frame: nil,
                isEditable: true
            )
        )
        #expect(sparseOutcome == .uncertain)
        #expect(!sparseOutcome.shouldAbortPaste)

        // Missing AX snapshot altogether
        let missingAXOutcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: nil
        )
        #expect(missingAXOutcome == .uncertain)
        #expect(!missingAXOutcome.shouldAbortPaste)
    }

    @Test func sameTabAndMatchingFieldAllowsPaste() {
        let start = ShaarDictationTarget(
            pid: 42,
            tabID: "tab-1",
            field: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: "reply-box",
                frame: CGRect(x: 100, y: 200, width: 400, height: 80),
                isEditable: true
            )
        )

        let outcome = ShaarDictationTargetGuard.compare(
            start: start,
            currentTabID: "tab-1",
            currentField: ShaarFieldFingerprint(
                role: "AXTextArea",
                domIdentifier: "reply-box",
                frame: CGRect(x: 100, y: 210, width: 400, height: 95),
                isEditable: true
            )
        )

        #expect(outcome == .sameTarget)
        #expect(!outcome.shouldAbortPaste)
    }

    // MARK: - Persistent verified connection + reconnect re-verification

    @Test func persistentConnectionReusesVerifiedSocketAndReverifiesAfterDisconnect() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerm-shaar-link-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketPath = tempDir.appendingPathComponent("zerm-link.sock").path
        let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(serverFD >= 0)
        defer { close(serverFD) }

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
        try #require(listen(serverFD, 4) == 0)

        let serverQueue = DispatchQueue(label: "test.shaar.mock.server")
        let serverTask = Task.detached {
            // Connection 1: serve two requests on the same socket, then close to simulate Shaar quit/restart.
            let conn1 = accept(serverFD, nil, nil)
            if conn1 >= 0 {
                Self.serveSingleRequest(fd: conn1, url: "https://example.com/one", tabID: "tab-1")
                Self.serveSingleRequest(fd: conn1, url: "https://example.com/two", tabID: "tab-2")
                close(conn1)
            }
            // Connection 2: serve one request after reconnect.
            let conn2 = accept(serverFD, nil, nil)
            if conn2 >= 0 {
                Self.serveSingleRequest(fd: conn2, url: "https://example.com/three", tabID: "tab-3")
                close(conn2)
            }
        }
        defer { serverTask.cancel() }
        _ = serverQueue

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
        // Give state update a brief moment after verifier returns.
        try await Task.sleep(nanoseconds: 30_000_000)

        let page1 = await client.currentPage(timeout: 0.5)
        let page2 = await client.currentPage(timeout: 0.5)
        #expect(page1 == ShaarLinkClient.PageContext(url: "https://example.com/one", tabID: "tab-1"))
        #expect(page2 == ShaarLinkClient.PageContext(url: "https://example.com/two", tabID: "tab-2"))
        // Peer verifier ran ONCE across both requests on the persistent connection.
        #expect(verifyCount.withLock { $0 } == 1)

        // Next call hits EOF from closed conn1, drops socket, and triggers background reconnect + re-verify.
        let afterEOF = await client.currentPage(timeout: 0.5)
        #expect(afterEOF == nil)

        try await waitUntil { verifyCount.withLock { $0 } >= 2 }
        try await Task.sleep(nanoseconds: 30_000_000)

        let page3 = await client.currentPage(timeout: 0.5)
        #expect(page3 == ShaarLinkClient.PageContext(url: "https://example.com/three", tabID: "tab-3"))
        #expect(verifyCount.withLock { $0 } == 2)
    }

    // MARK: - Helpers

    private static func serveSingleRequest(fd: Int32, url: String, tabID: String) {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 1024)
        while !buffer.contains(0x0A) {
            let n = recv(fd, &chunk, chunk.count, 0)
            guard n > 0 else { return }
            buffer.append(contentsOf: chunk[0..<n])
        }
        let line = Data(buffer.prefix { $0 != 0x0A })
        let reqID =
            (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["id"] as? String ?? ""
        let response = "{\"v\":1,\"id\":\"\(reqID)\",\"ok\":true,\"url\":\"\(url)\",\"tab_id\":\"\(tabID)\"}\n"
        let responseData = Data(response.utf8)
        responseData.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            _ = send(fd, base, responseData.count, 0)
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
