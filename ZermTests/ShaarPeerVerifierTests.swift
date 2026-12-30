import Darwin
import Foundation
import Security
import Testing

@testable import Zerm

struct ShaarPeerVerifierTests {
    @Test func defaultTimeoutIsOneSecond() {
        #expect(ShaarPeerVerifier.defaultTimeout == 1.0)
    }

    @Test func rejectsInvalidFileDescriptors() async {
        let negative = await ShaarPeerVerifier.verify(fd: -1)
        #expect(negative == .rejected(.invalidDescriptor))

        let unopened = await ShaarPeerVerifier.verify(fd: 999_999)
        switch unopened {
        case .rejected(.peerIdentityUnavailable):
            break
        default:
            Issue.record("Expected peerIdentityUnavailable for closed fd, got \(unopened)")
        }
    }

    @Test func rejectsPipeNonSocketDescriptor() async throws {
        var fds: [Int32] = [-1, -1]
        try #require(pipe(&fds) == 0)
        defer {
            close(fds[0])
            close(fds[1])
        }

        let verdict = await ShaarPeerVerifier.verify(fd: fds[0])
        switch verdict {
        case .rejected(.peerIdentityUnavailable):
            break
        default:
            Issue.record("Expected peerIdentityUnavailable for pipe fd, got \(verdict)")
        }
    }

    @Test func liveVerifierRejectsNonShaarHostOverRealUnixSocket() async throws {
        var fds: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer {
            close(fds[0])
            close(fds[1])
        }

        let verdict = await ShaarPeerVerifier.verify(fd: fds[0])
        switch verdict {
        case .rejected(.codeSignatureRejected):
            break
        default:
            Issue.record("Expected codeSignatureRejected for non-Shaar test host, got \(verdict)")
        }
    }

    @Test func rejectsWrongIdentifierWithRightTeamOverRealUnixSocket() async throws {
        var fds: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer {
            close(fds[0])
            close(fds[1])
        }

        let wrongIdentifierReq =
            #"identifier "com.arcusis.not-shaar" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] /* exists */ and certificate leaf[field.1.2.840.113635.100.6.1.13] /* exists */ and certificate leaf[subject.OU] = F9Z784RA6D"#

        let verdict = await ShaarPeerVerifier.debugCheck(
            fd: fds[0],
            requirement: wrongIdentifierReq
        )
        switch verdict {
        case .rejected(.codeSignatureRejected):
            break
        default:
            Issue.record("Expected codeSignatureRejected for wrong identifier, got \(verdict)")
        }
    }

    @Test func rejectsMalformedRequirement() async throws {
        var fds: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer {
            close(fds[0])
            close(fds[1])
        }

        let verdict = await ShaarPeerVerifier.debugCheck(
            fd: fds[0],
            requirement: "not a valid ((( requirement"
        )
        switch verdict {
        case .rejected(.invalidRequirement):
            break
        default:
            Issue.record("Expected invalidRequirement, got \(verdict)")
        }
    }

    @Test func allowsPeerMatchingOwnDesignatedRequirement() async throws {
        var fds: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer {
            close(fds[0])
            close(fds[1])
        }

        var selfCode: SecCode?
        try #require(SecCodeCopySelf([], &selfCode) == errSecSuccess)
        let unwrappedSelf = try #require(selfCode)

        var staticCode: SecStaticCode?
        try #require(SecCodeCopyStaticCode(unwrappedSelf, [], &staticCode) == errSecSuccess)
        let unwrappedStatic = try #require(staticCode)

        var designated: SecRequirement?
        try #require(SecCodeCopyDesignatedRequirement(unwrappedStatic, [], &designated) == errSecSuccess)
        let unwrappedReq = try #require(designated)

        var requirementCFString: CFString?
        try #require(SecRequirementCopyString(unwrappedReq, [], &requirementCFString) == errSecSuccess)
        let ownRequirement = try #require(requirementCFString as String?)

        let verdict = await ShaarPeerVerifier.debugCheck(
            fd: fds[0],
            requirement: ownRequirement
        )
        #expect(verdict == .allowed)
    }

    @Test func liveVerifierRejectsAdHocSignedHelperClaimingShaarBundleIdentifier() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerm-shaar-peer-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let socketURL = tempDir.appendingPathComponent("test.sock")
        let sourceURL = tempDir.appendingPathComponent("peer.c")
        let helperURL = tempDir.appendingPathComponent("peer-helper")

        let cSource = """
        #include <sys/socket.h>
        #include <sys/un.h>
        #include <string.h>
        #include <unistd.h>
        int main(int argc, char **argv) {
            if (argc < 2) return 2;
            int fd = socket(AF_UNIX, SOCK_STREAM, 0);
            if (fd < 0) return 3;
            struct sockaddr_un addr;
            memset(&addr, 0, sizeof(addr));
            addr.sun_family = AF_UNIX;
            strncpy(addr.sun_path, argv[1], sizeof(addr.sun_path) - 1);
            if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) return 4;
            char buf[1];
            (void)read(fd, buf, 1);
            close(fd);
            return 0;
        }
        """
        try cSource.write(to: sourceURL, atomically: true, encoding: .utf8)

        let compile = try runProcess(
            "/usr/bin/clang",
            arguments: ["-O0", sourceURL.path, "-o", helperURL.path]
        )
        try #require(compile.status == 0)

        let sign = try runProcess(
            "/usr/bin/codesign",
            arguments: ["--force", "--sign", "-", "--identifier", "com.arcusis.browser", helperURL.path]
        )
        try #require(sign.status == 0)

        let serverFD = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(serverFD >= 0)
        defer { close(serverFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketURL.path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        try #require(pathBytes.count < maxLen)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (index, byte) in pathBytes.enumerated() {
                raw[index] = byte
            }
            raw[pathBytes.count] = 0
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                bind(serverFD, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(bindResult == 0)
        try #require(listen(serverFD, 1) == 0)

        let helper = Process()
        helper.executableURL = helperURL
        helper.arguments = [socketURL.path]
        try helper.run()
        defer {
            if helper.isRunning { helper.terminate() }
            helper.waitUntilExit()
        }

        let acceptedFD = accept(serverFD, nil, nil)
        try #require(acceptedFD >= 0)
        defer { close(acceptedFD) }

        let verdict = await ShaarPeerVerifier.verify(fd: acceptedFD)
        switch verdict {
        case .rejected(.codeSignatureRejected):
            break
        default:
            Issue.record("Expected codeSignatureRejected for ad-hoc com.arcusis.browser helper, got \(verdict)")
        }
    }

    @Test func timeoutFailsClosed() async throws {
        var fds: [Int32] = [-1, -1]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
        defer {
            close(fds[0])
            close(fds[1])
        }

        let verdict = await ShaarPeerVerifier.verify(fd: fds[0], timeout: 0)
        #expect(verdict == .rejected(.timedOut))
    }

    @Test func releaseBuildExcludesDebugVerificationHooks() throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let verifierURL = repoRoot.appendingPathComponent("Zerm/Services/Shaar/ShaarPeerVerifier.swift")
        let releaseScriptURL = repoRoot.appendingPathComponent("scripts/release.sh")

        try #require(FileManager.default.fileExists(atPath: verifierURL.path))
        let verifierSource = try String(contentsOf: verifierURL, encoding: .utf8)

        // Never gate test hooks on LOCAL_BUILD because scripts/release.sh compiles Release with LOCAL_BUILD.
        #expect(!verifierSource.contains("LOCAL_BUILD"))
        #expect(verifierSource.contains("#if DEBUG"))

        if FileManager.default.fileExists(atPath: releaseScriptURL.path) {
            let releaseScript = try String(contentsOf: releaseScriptURL, encoding: .utf8)
            #expect(!releaseScript.contains("-DDEBUG"))
        }

        let sdk = try runProcess("/usr/bin/xcrun", arguments: ["--sdk", "macosx", "--show-sdk-path"])
        try #require(sdk.status == 0)
        let sdkPath = sdk.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

        // Counter-check: source-only Release (+LOCAL_BUILD) compile succeeds.
        let sourceOnly = try runProcess(
            "/usr/bin/swiftc",
            arguments: ["-typecheck", "-sdk", sdkPath, "-DLOCAL_BUILD", verifierURL.path]
        )
        #expect(sourceOnly.status == 0)

        // Negative probe: compiling WITHOUT -DDEBUG (even with -DLOCAL_BUILD) must fail and name debugCheck.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("zerm-release-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let probeURL = tempDir.appendingPathComponent("ReleaseProbe.swift")
        let probeSource = """
        import Foundation
        func probeReleaseSurface() async {
            _ = await ShaarPeerVerifier.debugCheck(fd: -1, requirement: "")
        }
        """
        try probeSource.write(to: probeURL, atomically: true, encoding: .utf8)

        let probeResult = try runProcess(
            "/usr/bin/swiftc",
            arguments: ["-typecheck", "-sdk", sdkPath, "-DLOCAL_BUILD", verifierURL.path, probeURL.path]
        )
        #expect(probeResult.status != 0)
        #expect(probeResult.stderr.contains("debugCheck"))
    }

    // MARK: - Helpers

    private struct ProcessResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private func runProcess(_ executable: String, arguments: [String]) throws -> ProcessResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return ProcessResult(status: process.terminationStatus, stdout: stdout, stderr: stderr)
    }
}
