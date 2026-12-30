import AppKit
import Darwin
import Foundation
import os

/// Persistent, mutually-authenticated Unix domain socket client for Shaar (`com.arcusis.browser`).
///
/// Connects and verifies Shaar's Developer ID signature in the background when Shaar launches
/// or activates so dictation start pays 0 ms for peer verification. If no verified connection
/// is ready yet, queries return `nil` immediately and Zerm falls back to its existing behavior.
/// On EOF, I/O error, or Shaar termination/relaunch, the socket is dropped and the next
/// connection is re-verified before any byte is exchanged.
///
/// Active-tab URLs are never written to logs.
final class ShaarLinkClient: @unchecked Sendable {
    static let shared = ShaarLinkClient()
    static let shaarBundleIdentifier = "com.arcusis.browser"

    struct PageContext: Equatable, Sendable {
        let url: String?
        let tabID: String?
    }

    private struct RequestEnvelope: Encodable {
        let v: Int = 1
        let id: String
        let method: String
    }

    private struct ResponseEnvelope: Decodable {
        struct Payload: Decodable {
            let url: String?
            let tabID: String?

            enum CodingKeys: String, CodingKey {
                case url
                case tabID = "tab_id"
            }
        }

        let id: String?
        let ok: Bool?
        let url: String?
        let tabID: String?
        let result: Payload?

        enum CodingKeys: String, CodingKey {
            case id
            case ok
            case url
            case tabID = "tab_id"
            case result
        }
    }

    private struct ConnectionState {
        var fd: Int32 = -1
        var isConnecting = false
        var readBuffer = Data()
        var isMonitoring = false
        var observers: [NSObjectProtocol] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: ConnectionState())
    private let ioQueue = DispatchQueue(label: "com.arcusis.zerm.shaar-link", qos: .userInitiated)
    private let socketPathProvider: @Sendable () -> String?
    private let peerVerifier: @Sendable (Int32) async -> ShaarPeerVerifier.Verdict
    private let logger = Logger(subsystem: "com.arcusis.zerm", category: "ShaarLinkClient")

    init(
        socketPathProvider: @escaping @Sendable () -> String? = { ShaarLinkClient.defaultSocketPath() },
        peerVerifier: @escaping @Sendable (Int32) async -> ShaarPeerVerifier.Verdict = { fd in
            await ShaarPeerVerifier.verify(fd: fd)
        }
    ) {
        self.socketPathProvider = socketPathProvider
        self.peerVerifier = peerVerifier
    }

    deinit {
        disconnect()
        let observers = state.withLock { state -> [NSObjectProtocol] in
            let current = state.observers
            state.observers.removeAll()
            return current
        }
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers {
            center.removeObserver(observer)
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
            self?.disconnect()
            self?.triggerBackgroundConnect()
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

    /// Initiates a non-blocking background connect + peer verification if not already connected.
    func triggerBackgroundConnect() {
        let shouldConnect = state.withLock { state -> Bool in
            guard state.fd < 0, !state.isConnecting else { return false }
            state.isConnecting = true
            return true
        }
        guard shouldConnect else { return }

        Task.detached(priority: .utility) { [weak self] in
            await self?.connectAndVerify()
        }
    }

    /// Closes any active verified connection.
    func disconnect() {
        let oldFD = state.withLock { state -> Int32 in
            let current = state.fd
            state.fd = -1
            state.readBuffer.removeAll(keepingCapacity: false)
            return current
        }
        if oldFD >= 0 {
            close(oldFD)
        }
    }

    /// Queries Shaar for the active page over the already-verified persistent connection.
    ///
    /// Never blocks to establish a new connection on the dictation hot path: if no verified
    /// connection is ready yet, kicks off a background connect and returns `nil` immediately.
    func currentPage(timeout: TimeInterval) async -> PageContext? {
        let hasConnection = state.withLock { $0.fd >= 0 }
        guard hasConnection else {
            triggerBackgroundConnect()
            return nil
        }

        let requestID = UUID().uuidString
        guard let lineData = encodeRequest(RequestEnvelope(id: requestID, method: "current_page")) else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                let result = self.performLineExchange(
                    requestData: lineData,
                    expectedID: requestID,
                    timeout: timeout
                )
                continuation.resume(returning: result)
            }
        }
    }

    // MARK: - Private

    private static func isShaarNotification(_ notification: Notification) -> Bool {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        return app?.bundleIdentifier == shaarBundleIdentifier
    }

    private func connectAndVerify() async {
        defer {
            state.withLock { $0.isConnecting = false }
        }

        guard let socketPath = socketPathProvider(), !socketPath.isEmpty else { return }
        guard let fd = Self.openConnectedUnixSocket(path: socketPath) else { return }

        let verdict = await peerVerifier(fd)
        guard verdict.isAllowed else {
            logger.error("Rejected Shaar link peer: \(String(describing: verdict), privacy: .public)")
            close(fd)
            return
        }

        let previousFD = state.withLock { state -> Int32 in
            let old = state.fd
            state.fd = fd
            state.readBuffer.removeAll(keepingCapacity: false)
            return old
        }
        if previousFD >= 0 {
            close(previousFD)
        }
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

    private func performLineExchange(
        requestData: Data,
        expectedID: String,
        timeout: TimeInterval
    ) -> PageContext? {
        let fd = state.withLock { $0.fd }
        guard fd >= 0 else { return nil }

        let deadline = Date().addingTimeInterval(max(timeout, 0.01))
        guard writeAll(fd: fd, data: requestData, deadline: deadline) else {
            handleConnectionFailure(failedFD: fd)
            return nil
        }

        guard let responseLine = readLine(fd: fd, deadline: deadline) else {
            handleConnectionFailure(failedFD: fd)
            return nil
        }

        guard let envelope = try? JSONDecoder().decode(ResponseEnvelope.self, from: responseLine) else {
            return nil
        }
        if let responseID = envelope.id, responseID != expectedID {
            return nil
        }
        if envelope.ok == false {
            return nil
        }
        let url = envelope.result?.url ?? envelope.url
        let tabID = envelope.result?.tabID ?? envelope.tabID
        return PageContext(url: url, tabID: tabID)
    }

    private func handleConnectionFailure(failedFD: Int32) {
        let closed = state.withLock { state -> Int32 in
            guard state.fd == failedFD else { return -1 }
            state.fd = -1
            state.readBuffer.removeAll(keepingCapacity: false)
            return failedFD
        }
        if closed >= 0 {
            close(closed)
        }
        triggerBackgroundConnect()
    }

    private func writeAll(fd: Int32, data: Data, deadline: Date) -> Bool {
        var sent = 0
        let total = data.count
        while sent < total {
            let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            guard remainingMs > 0 else { return false }

            var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
            let ready = poll(&pfd, 1, remainingMs)
            guard ready > 0, (pfd.revents & Int16(POLLOUT)) != 0 else { return false }

            let written = data.withUnsafeBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return send(fd, base.advanced(by: sent), total - sent, 0)
            }
            if written <= 0 {
                if errno == EINTR { continue }
                return false
            }
            sent += written
        }
        return true
    }

    private func readLine(fd: Int32, deadline: Date) -> Data? {
        var buffer = state.withLock { state -> Data in
            let existing = state.readBuffer
            state.readBuffer.removeAll(keepingCapacity: true)
            return existing
        }

        let maxLineBytes = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            if let newlineIndex = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[..<newlineIndex])
                let remainderStart = buffer.index(after: newlineIndex)
                let remainder = remainderStart < buffer.endIndex ? Data(buffer[remainderStart...]) : Data()
                state.withLock { state in
                    if state.fd == fd {
                        state.readBuffer = remainder
                    }
                }
                return line
            }

            guard buffer.count < maxLineBytes else { return nil }

            let remainingMs = Int32(max(0, deadline.timeIntervalSinceNow * 1000))
            guard remainingMs > 0 else { return nil }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, remainingMs)
            guard ready > 0 else { return nil }
            if (pfd.revents & Int16(POLLERR | POLLNVAL)) != 0 { return nil }

            let count = recv(fd, &chunk, chunk.count, 0)
            if count > 0 {
                buffer.append(contentsOf: chunk[0..<count])
            } else if count == 0 {
                return nil  // EOF
            } else {
                if errno == EINTR { continue }
                return nil
            }
        }
    }
}
