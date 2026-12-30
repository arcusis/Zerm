import Darwin
import Foundation
import os
import Security

/// Verifies the identity and Apple Developer ID code signature of a local Unix domain
/// socket peer before Zerm sends or receives any bytes over the Shaar IPC link.
///
/// Every check runs off the main thread with a bounded timeout and fails closed on any
/// syscall, Security.framework, or timeout error. No fallback or weaker retry exists.
enum ShaarPeerVerifier {
    /// Strict Developer ID designated requirement for signed Shaar builds.
    static let shaarDesignatedRequirement =
        #"identifier "com.arcusis.browser" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = F9Z784RA6D"#

    static let defaultTimeout: TimeInterval = 0.15

    enum RejectionReason: Equatable, Sendable {
        case invalidDescriptor
        case peerIdentityUnavailable(Int32)
        case uidMismatch
        case auditTokenUnavailable(Int32)
        case guestCodeLookupFailed(OSStatus)
        case invalidRequirement(OSStatus)
        case codeSignatureRejected(OSStatus)
        case timedOut
    }

    enum Verdict: Equatable, Sendable {
        case allowed
        case rejected(RejectionReason)

        var isAllowed: Bool {
            self == .allowed
        }
    }

    private static let logger = Logger(subsystem: "com.arcusis.zerm", category: "ShaarPeerVerifier")

    /// Verifies that the peer connected to `fd` belongs to the current user and satisfies
    /// the strict Developer ID requirement for `com.arcusis.browser` (Team `F9Z784RA6D`).
    ///
    /// Runs off the main thread and fails closed with `.rejected(.timedOut)` if `timeout`
    /// elapses before verification completes.
    static func verify(fd: Int32, timeout: TimeInterval = defaultTimeout) async -> Verdict {
        await runWithTimeout(timeout) {
            verifySynchronously(fd: fd, requirementString: shaarDesignatedRequirement)
        }
    }

    #if DEBUG
        /// Test-only hook for exercising custom requirements in unit tests.
        /// Compiled out of all Release builds (never gated on `LOCAL_BUILD`).
        static func debugCheck(
            fd: Int32,
            requirement: String,
            timeout: TimeInterval = defaultTimeout
        ) async -> Verdict {
            await runWithTimeout(timeout) {
                verifySynchronously(fd: fd, requirementString: requirement)
            }
        }
    #endif

    // MARK: - Private

    private static func runWithTimeout(
        _ timeout: TimeInterval,
        work: @escaping @Sendable () -> Verdict
    ) async -> Verdict {
        guard timeout > 0 else {
            return .rejected(.timedOut)
        }

        return await withCheckedContinuation { continuation in
            let settled = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Verdict) -> Void = { verdict in
                let alreadySettled = settled.withLock { done -> Bool in
                    defer { done = true }
                    return done
                }
                guard !alreadySettled else { return }
                continuation.resume(returning: verdict)
            }

            let queue = DispatchQueue.global(qos: .userInitiated)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                timer.cancel()
                logger.error("Shaar peer verification timed out after \(timeout, privacy: .public)s")
                finish(.rejected(.timedOut))
            }
            timer.resume()

            queue.async {
                let verdict = work()
                timer.cancel()
                finish(verdict)
            }
        }
    }

    private static func verifySynchronously(fd: Int32, requirementString: String) -> Verdict {
        guard fd >= 0 else {
            return .rejected(.invalidDescriptor)
        }

        var peerUID: uid_t = 0
        var peerGID: gid_t = 0
        guard getpeereid(fd, &peerUID, &peerGID) == 0 else {
            return .rejected(.peerIdentityUnavailable(errno))
        }
        guard peerUID == geteuid() else {
            return .rejected(.uidMismatch)
        }

        var auditToken = audit_token_t()
        var tokenLength = socklen_t(MemoryLayout<audit_token_t>.size)
        let optResult = withUnsafeMutableBytes(of: &auditToken) { buffer -> Int32 in
            guard let baseAddress = buffer.baseAddress else { return -1 }
            return getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, baseAddress, &tokenLength)
        }
        guard optResult == 0, Int(tokenLength) == MemoryLayout<audit_token_t>.size else {
            return .rejected(.auditTokenUnavailable(optResult == 0 ? EMSGSIZE : errno))
        }

        let tokenData = withUnsafeBytes(of: &auditToken) { Data($0) }
        let attributes: [CFString: Any] = [
            kSecGuestAttributeAudit: tokenData
        ]
        var guestCode: SecCode?
        let guestStatus = SecCodeCopyGuestWithAttributes(
            nil,
            attributes as CFDictionary,
            [],
            &guestCode
        )
        guard guestStatus == errSecSuccess, let guestCode else {
            return .rejected(.guestCodeLookupFailed(guestStatus))
        }

        var requirement: SecRequirement?
        let reqStatus = SecRequirementCreateWithString(
            requirementString as CFString,
            [],
            &requirement
        )
        guard reqStatus == errSecSuccess, let requirement else {
            return .rejected(.invalidRequirement(reqStatus))
        }

        var validationError: Unmanaged<CFError>?
        let validityStatus = SecCodeCheckValidityWithErrors(
            guestCode,
            [],
            requirement,
            &validationError
        )
        validationError?.release()

        guard validityStatus == errSecSuccess else {
            return .rejected(.codeSignatureRejected(validityStatus))
        }

        return .allowed
    }
}
