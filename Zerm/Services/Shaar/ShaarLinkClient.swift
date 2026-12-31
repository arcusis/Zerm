import AppKit
import Darwin
import Foundation
import os

/// Persistent, mutually-authenticated Unix domain socket client for Shaar (`com.arcusis.browser`).
///
/// Connects and verifies Shaar's Developer ID signature in the background when Shaar launches
/// or activates (with 1s, 3s, 10s post-launch retries) so dictation start pays 0 ms for peer
/// verification. If no verified connection is ready yet, queries return `nil` immediately and
/// Zerm falls back to its existing behavior.
///
/// Descriptor lifetime is strictly serialized on `ioQueue`: `disconnect()` only calls
/// `shutdown(fd, SHUT_RDWR)` to wake any blocked `poll`/`recv`, and `close(fd)` runs
/// exclusively on `ioQueue` once I/O exits, eliminating fd-reuse races.
///
/// Active-tab URLs are never written to logs.
/// Protocol for dictation audio-ducking RPCs over the verified Shaar local link (#449).
protocol ShaarDuckingClient: Sendable {
    func startDictationDucking(timeout: TimeInterval) async -> Bool
    func pingDictationDucking(timeout: TimeInterval) async -> Bool
    func endDictationDucking(timeout: TimeInterval) async -> Bool
}

/// Command transport abstraction over `ShaarLinkClient` so voice command execution can be unit-tested
/// without sockets or launching Shaar.
protocol ShaarLinkCommandTransport: Sendable {
    func ensureConnected() async -> Bool
    func listSpaces(timeout: TimeInterval) async -> [ShaarLinkClient.SpaceInfo]?
    func switchSpace(id: String, timeout: TimeInterval) async -> Bool
    func openURL(_ url: String, timeout: TimeInterval) async -> Bool
    func newTab(timeout: TimeInterval) async -> Bool
}

final class ShaarLinkClient: ShaarDuckingClient, ShaarLinkCommandTransport, @unchecked Sendable {
    static let shared = ShaarLinkClient()
    static let shaarBundleIdentifier = "com.arcusis.browser"
    static let protocolVersion = 1
    static let defaultLaunchRetryDelays: [TimeInterval] = [1.0, 3.0, 10.0]

    struct PageContext: Equatable, Sendable, Decodable {
        let tabID: String
        let url: String

        enum CodingKeys: String, CodingKey {
            case tabID = "tab_id"
            case url
        }
    }

    struct SpaceInfo: Equatable, Sendable, Decodable {
        let id: String
        let name: String
        let profileName: String
        let isSelected: Bool

        enum CodingKeys: String, CodingKey {
            case id
            case name
            case profileName = "profile_name"
            case isSelected = "is_selected"
        }
    }

    struct ErrorPayload: Equatable, Sendable, Decodable {
        let code: String
        let message: String
    }

    enum RequestID: Equatable, Hashable, Sendable, Codable {
        case int(Int)
        case string(String)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let intVal = try? container.decode(Int.self) {
                self = .int(intVal)
            } else if let strVal = try? container.decode(String.self), !strVal.isEmpty {
                self = .string(strVal)
            } else {
                throw DecodingError.typeMismatch(
                    RequestID.self,
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "Expected integer or non-empty string request id"
                    )
                )
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .int(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            }
        }
    }

    struct CurrentPageResult: Equatable, Sendable, Decodable {
        let page: PageContext?
    }

    struct ListSpacesResult: Equatable, Sendable, Decodable {
        let spaces: [SpaceInfo]
    }

    struct SwitchSpaceResult: Equatable, Sendable, Decodable {
        let spaceID: String

        enum CodingKeys: String, CodingKey {
            case spaceID = "space_id"
        }
    }

    struct OpenURLResult: Equatable, Sendable, Decodable {
        let tabID: String

        enum CodingKeys: String, CodingKey {
            case tabID = "tab_id"
        }
    }

    struct EmptyResult: Equatable, Sendable, Decodable {}

    struct RequestEnvelope<Params: Encodable>: Encodable {
        let version: Int = ShaarLinkClient.protocolVersion
        let id: RequestID
        let op: String
        let params: Params?

        init(id: RequestID, op: String, params: Params? = nil) {
            self.id = id
            self.op = op
            self.params = params
        }
    }

    struct EmptyParams: Encodable {}

    struct SwitchSpaceParams: Encodable {
        let spaceID: String
        enum CodingKeys: String, CodingKey {
            case spaceID = "space_id"
        }
    }

    struct OpenURLParams: Encodable {
        let url: String
    }

    struct ResponseEnvelope<ResultPayload: Decodable>: Decodable {
        let version: Int
        let id: RequestID?
        let ok: Bool
        let result: ResultPayload?
        let error: ErrorPayload?
    }

    private struct ResponseHeader: Decodable {
        let version: Int?
        let id: RequestID?
        let ok: Bool?
    }

    private enum ReadLineOutcome {
        case line(Data)
        case timedOut
        case connectionError
    }

    private enum WriteOutcome {
        case written
        case timedOut
        case connectionError
    }

    /// Synchronized state for non-blocking checks and `shutdown()` wakeup.
    /// `activeFD` ownership and `close(fd)` belong EXCLUSIVELY to `ioQueue`.
    private struct SharedState {
        var interruptibleFD: Int32 = -1
        var isConnecting = false
        var isMonitoring = false
        var observers: [NSObjectProtocol] = []
        var launchRetryTask: Task<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: SharedState())
    private let ioQueue = DispatchQueue(label: "com.arcusis.zerm.shaar-link", qos: .userInitiated)
    private var ioActiveFD: Int32 = -1
    private var ioReadBuffer = Data()

    private let socketPathProvider: @Sendable () -> String?
    private let peerVerifier: @Sendable (Int32) async -> ShaarPeerVerifier.Verdict
    private let launchRetryDelays: [TimeInterval]
    private let logger = Logger(subsystem: "com.arcusis.zerm", category: "ShaarLinkClient")

    init(
        socketPathProvider: @escaping @Sendable () -> String? = { ShaarLinkClient.defaultSocketPath() },
        peerVerifier: @escaping @Sendable (Int32) async -> ShaarPeerVerifier.Verdict = { fd in
            await ShaarPeerVerifier.verify(fd: fd)
        },
        launchRetryDelays: [TimeInterval] = ShaarLinkClient.defaultLaunchRetryDelays
    ) {
        self.socketPathProvider = socketPathProvider
        self.peerVerifier = peerVerifier
        self.launchRetryDelays = launchRetryDelays
    }

    deinit {
        cancelLaunchRetries()
        let observers = state.withLock { state -> [NSObjectProtocol] in
            let current = state.observers
            state.observers.removeAll()
            return current
        }
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers {
            center.removeObserver(observer)
        }
        let fdToWake = state.withLock { state -> Int32 in
            let fd = state.interruptibleFD
            state.interruptibleFD = -1
            return fd
        }
        if fdToWake >= 0 {
            _ = shutdown(fdToWake, SHUT_RDWR)
        }
        let remainingFD = ioActiveFD
        ioActiveFD = -1
        if remainingFD >= 0 {
            close(remainingFD)
        }
    }

    /// Resolves `<DARWIN_USER_CACHE_DIR>/shaar/zerm-link.sock`.
    static func defaultSocketPath() -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_CACHE_DIR, &buffer, buffer.count)
        let baseDirectory: URL
        if length > 0, length < buffer.count {
            let path = String(cString: buffer)
            baseDirectory = URL(fileURLWithPath: path, isDirectory: true)
        } else if let fallback = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            baseDirectory = fallback
        } else {
            return nil
        }
        return baseDirectory
            .appendingPathComponent("shaar", isDirectory: true)
            .appendingPathComponent("zerm-link.sock", isDirectory: false)
            .path
    }

    /// Begins background pre-connection monitoring for Shaar launch, activation, and termination.
    func startMonitoring() {
        let shouldStart = state.withLock { state -> Bool in
            guard !state.isMonitoring else { return false }
            state.isMonitoring = true
            return true
        }
        guard shouldStart else { return }

        let center = NSWorkspace.shared.notificationCenter
        let launchObserver = center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard Self.isShaarNotification(notification) else { return }
            self?.handleShaarLaunched()
        }
        let activateObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard Self.isShaarNotification(notification) else { return }
            self?.triggerBackgroundConnect()
        }
        let terminateObserver = center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard Self.isShaarNotification(notification) else { return }
            self?.cancelLaunchRetries()
            self?.disconnect()
        }

        state.withLock { state in
            state.observers = [launchObserver, activateObserver, terminateObserver]
        }

        if NSWorkspace.shared.runningApplications.contains(where: {
            $0.bundleIdentifier == Self.shaarBundleIdentifier
        }) {
            triggerBackgroundConnect()
        }
    }

    /// Handles a Shaar launch by dropping any stale socket and retrying pre-connect after
    /// 1s, 3s, and 10s (since Shaar's socket may not exist immediately on launch).
    func handleShaarLaunched() {
        disconnect()
        cancelLaunchRetries()

        let delays = launchRetryDelays
        let retryTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            if await self.connectAndVerifyIfNeeded() {
                return
            }
            for delay in delays {
                guard !Task.isCancelled else { return }
                let ns = UInt64(max(0, delay) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                guard !Task.isCancelled else { return }
                if await self.connectAndVerifyIfNeeded() {
                    return
                }
            }
        }

        state.withLock { state in
            state.launchRetryTask = retryTask
        }
    }

    /// Initiates a non-blocking background connect + peer verification if not already connected.
    func triggerBackgroundConnect() {
        let alreadyConnected = state.withLock { $0.interruptibleFD >= 0 || $0.isConnecting }
        guard !alreadyConnected else { return }

        Task.detached(priority: .utility) { [weak self] in
            _ = await self?.connectAndVerifyIfNeeded()
        }
    }

    #if DEBUG
        var isConnectedForTesting: Bool {
            state.withLock { $0.interruptibleFD >= 0 }
        }
    #endif

    /// Signals any active connection to shut down without closing the descriptor off `ioQueue`.
    ///
    /// Only calls `shutdown(fd, SHUT_RDWR)` immediately; `close(fd)` runs exclusively on `ioQueue`
    /// once any in-flight `poll`/`recv` exits, preventing fd-reuse races.
    func disconnect() {
        let fd = state.withLock { state -> Int32 in
            let current = state.interruptibleFD
            state.interruptibleFD = -1
            return current
        }
        guard fd >= 0 else { return }
        _ = shutdown(fd, SHUT_RDWR)
        ioQueue.async { [weak self] in
            self?.closeOnIOQueue(matching: fd)
        }
    }

    /// Queries Shaar for the active page over the already-verified persistent connection.
    ///
    /// Never blocks to establish a new connection on the dictation hot path: if no verified
    /// connection is ready yet, kicks off a background connect and returns `nil` immediately.
    func currentPage(timeout: TimeInterval) async -> PageContext? {
        let result: CurrentPageResult? = await performRequest(
            op: "current_page",
            params: Optional<EmptyParams>.none,
            timeout: timeout
        )
        return result?.page
    }

    /// Establishes and peer-verifies a connection to Shaar if not already connected.
    func ensureConnected() async -> Bool {
        await connectAndVerifyIfNeeded()
    }

    /// Lists all Spaces in Shaar over the verified persistent connection.
    func listSpaces(timeout: TimeInterval = 2.0) async -> [SpaceInfo]? {
        let result: ListSpacesResult? = await performRequest(
            op: "list_spaces",
            params: Optional<EmptyParams>.none,
            timeout: timeout
        )
        return result?.spaces
    }

    /// Switches Shaar to the Space identified by `id`.
    func switchSpace(id: String, timeout: TimeInterval = 2.0) async -> Bool {
        let result: SwitchSpaceResult? = await performRequest(
            op: "switch_space",
            params: SwitchSpaceParams(spaceID: id),
            timeout: timeout
        )
        return result?.spaceID == id
    }

    /// Opens an `http` or `https` URL in Shaar.
    func openURL(_ url: String, timeout: TimeInterval = 2.0) async -> Bool {
        let result: OpenURLResult? = await performRequest(
            op: "open_url",
            params: OpenURLParams(url: url),
            timeout: timeout
        )
        return result != nil
    }

    /// Opens a new tab in Shaar.
    func newTab(timeout: TimeInterval = 2.0) async -> Bool {
        let result: EmptyResult? = await performRequest(
            op: "new_tab",
            params: Optional<EmptyParams>.none,
            timeout: timeout
        )
        return result != nil
    }

    private func performRequest<Params: Encodable, ResultPayload: Decodable>(
        op: String,
        params: Params?,
        timeout: TimeInterval
    ) async -> ResultPayload? {
        let hasConnection = state.withLock { $0.interruptibleFD >= 0 }
        guard hasConnection else {
            triggerBackgroundConnect()
            return nil
        }

        let requestID = RequestID.string(UUID().uuidString)
        let envelope = RequestEnvelope<Params>(id: requestID, op: op, params: params)
        guard let lineData = encodeRequest(envelope) else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                let result: ResultPayload? = self.performExchangeOnIOQueue(
                    requestData: lineData,
                    expectedID: requestID,
                    timeout: timeout
                )
                continuation.resume(returning: result)
            }
        }
    }

    /// Notifies Shaar that dictation has started on speakers so Shaar can duck its own tabs.
    ///
    /// Returns `true` only if Shaar confirms `ok: true` within `timeout`; otherwise returns
    /// `false` so Zerm falls back to system mute immediately.
    func startDictationDucking(timeout: TimeInterval = 0.25) async -> Bool {
        await sendEmptyOp("dictation_start", timeout: timeout)
    }

    /// Sends a keepalive ping (every 2s during dictation) to refresh Shaar's 5s failsafe timer.
    func pingDictationDucking(timeout: TimeInterval = 0.5) async -> Bool {
        await sendEmptyOp("dictation_ping", timeout: timeout)
    }

    /// Notifies Shaar that dictation ended so Shaar restores its ducked tabs immediately.
    func endDictationDucking(timeout: TimeInterval = 0.5) async -> Bool {
        await sendEmptyOp("dictation_end", timeout: timeout)
    }

    private func sendEmptyOp(_ op: String, timeout: TimeInterval) async -> Bool {
        let hasConnection = state.withLock { $0.interruptibleFD >= 0 }
        guard hasConnection else {
            triggerBackgroundConnect()
            return false
        }

        let requestID = RequestID.string(UUID().uuidString)
        let envelope = RequestEnvelope<EmptyParams>(id: requestID, op: op)
        guard let lineData = encodeRequest(envelope) else {
            return false
        }

        return await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: false)
                    return
                }
                let result: EmptyResult? = self.performExchangeOnIOQueue(
                    requestData: lineData,
                    expectedID: requestID,
                    timeout: timeout
                )
                continuation.resume(returning: result != nil)
            }
        }
    }

    // MARK: - Private

    private static func isShaarNotification(_ notification: Notification) -> Bool {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == shaarBundleIdentifier
    }

    private func cancelLaunchRetries() {
        let task = state.withLock { state -> Task<Void, Never>? in
            let existing = state.launchRetryTask
            state.launchRetryTask = nil
            return existing
        }
        task?.cancel()
    }

    @discardableResult
    private func connectAndVerifyIfNeeded() async -> Bool {
        let shouldAttempt = state.withLock { state -> Bool in
            if state.interruptibleFD >= 0 { return false }
            guard !state.isConnecting else { return false }
            state.isConnecting = true
            return true
        }
        if !shouldAttempt {
            return state.withLock { $0.interruptibleFD >= 0 }
        }
        defer {
            state.withLock { $0.isConnecting = false }
        }

        guard let socketPath = socketPathProvider(), !socketPath.isEmpty else { return false }
        guard let fd = Self.openConnectedUnixSocket(path: socketPath) else { return false }

        let verdict = await peerVerifier(fd)
        guard verdict.isAllowed else {
            logger.error("Rejected Shaar link peer: \(String(describing: verdict), privacy: .public)")
            close(fd)
            return false
        }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            ioQueue.async { [weak self] in
                defer { continuation.resume() }
                guard let self else {
                    close(fd)
                    return
                }
                if self.ioActiveFD >= 0 {
                    close(self.ioActiveFD)
                }
                self.ioActiveFD = fd
                self.ioReadBuffer.removeAll(keepingCapacity: false)
                self.state.withLock { $0.interruptibleFD = fd }
            }
        }
        return true
    }

    private static func openConnectedUnixSocket(path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < maxLen else {
            close(fd)
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (index, byte) in bytes.enumerated() {
                raw[index] = byte
            }
            raw[bytes.count] = 0
        }

        let connectResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    private func encodeRequest<T: Encodable>(_ payload: T) -> Data? {
        guard var data = try? JSONEncoder().encode(payload) else { return nil }
        data.append(0x0A)  // '\n'
        return data
    }

    private func closeOnIOQueue(matching targetFD: Int32) {
        dispatchPrecondition(condition: .onQueue(ioQueue))
        guard ioActiveFD == targetFD, targetFD >= 0 else { return }
        ioActiveFD = -1
        ioReadBuffer.removeAll(keepingCapacity: false)
        state.withLock { state in
            if state.interruptibleFD == targetFD {
                state.interruptibleFD = -1
            }
        }
        close(targetFD)
    }

    private func dropAndReconnectOnIOQueue(failedFD: Int32) {
        dispatchPrecondition(condition: .onQueue(ioQueue))
        closeOnIOQueue(matching: failedFD)
        triggerBackgroundConnect()
    }

    private func performExchangeOnIOQueue<ResultPayload: Decodable>(
        requestData: Data,
        expectedID: RequestID,
        timeout: TimeInterval
    ) -> ResultPayload? {
        dispatchPrecondition(condition: .onQueue(ioQueue))
        let fd = ioActiveFD
        guard fd >= 0 else { return nil }

        let deadline = Date().addingTimeInterval(max(timeout, 0.01))
        switch writeAllOnIOQueue(fd: fd, data: requestData, deadline: deadline) {
        case .written:
            break
        case .timedOut:
            // Keep connection open on timeout if no bytes were partially written.
            return nil
        case .connectionError:
            dropAndReconnectOnIOQueue(failedFD: fd)
            return nil
        }

        // Loop to skip late responses belonging to earlier timed-out request IDs.
        while true {
            switch readLineOnIOQueue(fd: fd, deadline: deadline) {
            case .timedOut:
                // Keep the persistent connection open on timeout; a late answer with an old id
                // will be skipped by the next request.
                return nil
            case .connectionError:
                dropAndReconnectOnIOQueue(failedFD: fd)
                return nil
            case .line(let line):
                guard let header = try? JSONDecoder().decode(ResponseHeader.self, from: line),
                    header.version == Self.protocolVersion,
                    let responseID = header.id,
                    header.ok != nil
                else {
                    // Malformed framing or missing required id -> drop and re-verify on reconnect.
                    dropAndReconnectOnIOQueue(failedFD: fd)
                    return nil
                }

                if responseID != expectedID {
                    // Stale response from a previous timed-out request; skip and wait for ours.
                    continue
                }

                guard let envelope = try? JSONDecoder().decode(ResponseEnvelope<ResultPayload>.self, from: line) else {
                    dropAndReconnectOnIOQueue(failedFD: fd)
                    return nil
                }
                guard envelope.ok else {
                    return nil
                }
                return envelope.result
            }
        }
    }

    private func writeAllOnIOQueue(fd: Int32, data: Data, deadline: Date) -> WriteOutcome {
        dispatchPrecondition(condition: .onQueue(ioQueue))
        var sent = 0
        let total = data.count
        while sent < total {
            let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            guard remainingMs > 0 else {
                return sent == 0 ? .timedOut : .connectionError
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&pfd, 1, remainingMs)
            if ready == 0 {
                return sent == 0 ? .timedOut : .connectionError
            }
            if ready < 0 {
                if errno == EINTR { continue }
                return .connectionError
            }
            if (pfd.revents & Int16(POLLERR | POLLHUP | POLLNVAL)) != 0 {
                return .connectionError
            }
            guard (pfd.revents & Int16(POLLOUT)) != 0 else {
                return .connectionError
            }

            let written = data.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return send(fd, base.advanced(by: sent), total - sent, 0)
            }
            if written <= 0 {
                if errno == EINTR { continue }
                return .connectionError
            }
            sent += written
        }
        return .written
    }

    private func readLineOnIOQueue(fd: Int32, deadline: Date) -> ReadLineOutcome {
        dispatchPrecondition(condition: .onQueue(ioQueue))
        let maxLineBytes = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            if let newlineIndex = ioReadBuffer.firstIndex(of: 0x0A) {
                let line = Data(ioReadBuffer[..<newlineIndex])
                let remainderStart = ioReadBuffer.index(after: newlineIndex)
                if remainderStart < ioReadBuffer.endIndex {
                    ioReadBuffer = Data(ioReadBuffer[remainderStart...])
                } else {
                    ioReadBuffer.removeAll(keepingCapacity: true)
                }
                return .line(line)
            }

            guard ioReadBuffer.count < maxLineBytes else {
                return .connectionError
            }

            let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            guard remainingMs > 0 else {
                return .timedOut
            }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, remainingMs)
            if ready == 0 {
                return .timedOut
            }
            if ready < 0 {
                if errno == EINTR { continue }
                return .connectionError
            }
            if (pfd.revents & Int16(POLLERR | POLLNVAL)) != 0 {
                return .connectionError
            }

            let count = recv(fd, &chunk, chunk.count, 0)
            if count > 0 {
                ioReadBuffer.append(contentsOf: chunk[0..<count])
            } else if count == 0 {
                return .connectionError  // EOF
            } else {
                if errno == EINTR { continue }
                return .connectionError
            }
        }
    }
}
