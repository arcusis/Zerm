import Foundation

/// Component digests for immutable repository revisions. Publish only complete packages.
struct SpeechModelPackage: Sendable {
    let name: String
    let source: String
    let files: [(path: String, digest: String, size: Int)]

    var directory: URL {
        return AppStoragePaths.root.appendingPathComponent("SpeechModels").appendingPathComponent(name)
    }

    func installed(at folder: URL) -> Bool {
        files.allSatisfy { file in
            (try? folder.appendingPathComponent(file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize)
                == file.size
        }
    }

    /// Verify actual bytes off the main actor on first use and whenever a
    /// component changes. Catalog rendering only performs the cheap size check.
    func verifyForInference(at directory: URL) async throws {
        try await PackageVerifier.shared.verify(self, at: directory)
    }

    private func stagingDirectory(for target: URL) -> URL {
        target.deletingLastPathComponent().appendingPathComponent(".\(name).partial")
    }

    func discardPartial(at target: URL) {
        try? FileManager.default.removeItem(at: stagingDirectory(for: target))
    }

    func download(to target: URL, progress: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        let manager = FileManager.default
        let stage = stagingDirectory(for: target)
        let total = Double(files.reduce(0) { $0 + $1.size })
        var received = 0
        for file in files {
            try Task.checkCancellation()
            let path = stage.appendingPathComponent(file.path)
            if manager.fileExists(atPath: path.path) {
                if ModelIntegrity.verify(fileURL: path, expectedSHA256: file.digest) {
                    received += file.size
                    await progress(Double(received) / total)
                    continue
                }
                try manager.removeItem(at: path)
            }
            let url = URL(string: source + file.path)!
            let delegate = ComponentProgress(offset: received, total: total, update: progress)
            let (temporary, response) = try await URLSession.shared.download(from: url, delegate: delegate)
            defer { try? manager.removeItem(at: temporary) }
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                ModelIntegrity.verify(fileURL: temporary, expectedSHA256: file.digest)
            else {
                throw URLError(.cannotDecodeContentData)
            }
            try Task.checkCancellation()
            try manager.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.moveItem(at: temporary, to: path)
            received += file.size
            await progress(Double(received) / total)
        }
        try Task.checkCancellation()
        if manager.fileExists(atPath: target.path) {
            _ = try manager.replaceItemAt(target, withItemAt: stage)
        } else {
            try manager.moveItem(at: stage, to: target)
        }
    }

    static let packages: [String: SpeechModelPackage] = [
        "cohere-2": SpeechModelPackage(
            name: "cohere-2",
            source:
                "https://huggingface.co/FluidInference/cohere-transcribe-2.0-coreml/resolve/3f6bb6d6f043ce1b3f642a1e879f3aea01ece01c/f16/",
            files: [
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin",
                    "7814dded2fa1a5524e30dd2e87934ec579a8c0b5fb3341d291a5f90503e48330", 243
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin",
                    "2461fb31228666b2549d11e941bee7ce44c573ea67d35d9edf1d27d129b615ba", 1623
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/metadata.json",
                    "a198213d7a1073798dc459314c8e88659749b090f3caff2efee2b46baefefc1e", 13796
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/model.mil",
                    "bd8c92dc04b7ec56b48af6f34590939ac11b424853c1db406d408357d7703394", 375594
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin",
                    "d71006f19f7e9cd97f866df295583a691e7613a2de032f30d108628291e433b0", 302_232_128
                ),
                (
                    "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin",
                    "699b1f2afbe09908a18ef8687ef5a1eeb1cee9904fe6cb2a8a703e8e82168c0c", 243
                ),
                (
                    "cohere_encoder_v3.mlmodelc/coremldata.bin",
                    "cf06615b0fd4142d70ad106540b98c46118774275a802baa4276d3ee1e16df14", 758
                ),
                (
                    "cohere_encoder_v3.mlmodelc/metadata.json",
                    "14acc0ede98484a08d9a41ebae8251a156cf6ed187ab6ce73167db42152c5a53", 3548
                ),
                (
                    "cohere_encoder_v3.mlmodelc/model.mil",
                    "fa911ab22e2bd70f261a1ed79114acce9f7dea8184dcde4b22316ecec6dcd6c1", 2_272_105
                ),
                (
                    "cohere_encoder_v3.mlmodelc/weights/weight.bin",
                    "60d281eac35b82692881902d0bdb6cb2eeadd0ccd9d56268f69a350f764fac25", 3_949_896_320
                ),
                ("vocab.json", "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076", 322131),
            ]),
        "cohere-nano": SpeechModelPackage(
            name: "cohere-nano",
            source:
                "https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml/resolve/79acae34e5ca9a7f6c21615788db8fd67305423e/q8/",
            files: [
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/analytics/coremldata.bin",
                    "a41164899ccfa5303fe62d87796f4bf5df43bb415d72abc46f7b88c8b9d0cb08", 243
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/coremldata.bin",
                    "00c43be36ed504cc3a3b32c1e7b16e8ed41c9d8e55fdcf4a16f7def5a191cbba", 1127
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/metadata.json",
                    "75d4b5b4eaa8b5f590ec34092cb14fbf9b48de09f726930c09ddceb14c357008", 8703
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/model.mil",
                    "e01bc229146924fb5a8f5aa72f104dfd263ebe360189cc4a99815296ce29d386", 193766
                ),
                (
                    "cohere_decoder_cache_external_v4.mlmodelc/weights/weight.bin",
                    "466109cd7329c4c821a9dcd6fe100280aa07a64c7f2882a40788243d6403417f", 167_981_120
                ),
                (
                    "cohere_encoder_v3.mlmodelc/analytics/coremldata.bin",
                    "c467108ec9242bedfdc18019cd433fd7af1aeaeee579b1ca7282f7cb78cc0287", 243
                ),
                (
                    "cohere_encoder_v3.mlmodelc/coremldata.bin",
                    "a8a91233101c67e7cf5b20651960075b78cb84ddfefe5ddcbf2ff364c1505192", 758
                ),
                (
                    "cohere_encoder_v3.mlmodelc/metadata.json",
                    "35483b73da322692e7900ed793e8aa8430a89da6bc436f021fee4d32a2e4a5ab", 3600
                ),
                (
                    "cohere_encoder_v3.mlmodelc/model.mil",
                    "f3e39a468d1056b3aaab655dc1d4a56fc51052c50f5ca75c647e4e72e7b1461a", 1_276_775
                ),
                (
                    "cohere_encoder_v3.mlmodelc/weights/weight.bin",
                    "6c7432dab450c7ada136c3b7efaceaac68cbddfba32c0cf664b07e79c8229475", 359_977_728
                ),
                ("vocab.json", "43439bf10b6818ed8df748a119abd0c8bd8d4d783baf5fa470d3a16903311076", 322131),
            ]),
        "phonon-2.5": SpeechModelPackage(
            name: "phonon-2.5",
            source:
                "https://huggingface.co/ferdinandl007/phonon-2.5-ane-coreml/resolve/4d5f810d67bedd1dd7053bf0a5c23ebb96ee4028/",
            files: [
                (
                    "Decoder.mlmodelc/analytics/coremldata.bin",
                    "5b2525c711f8783b795b9f27224a49145c434ce09b95a344ef5b6aecc15ea08e", 243
                ),
                (
                    "Decoder.mlmodelc/coremldata.bin",
                    "a9a6b4564de276924dd979a0428a898d9ff7333866e59210043fffb436c0b354", 554
                ),
                (
                    "Decoder.mlmodelc/model.mil", "94e9364518669746d02ddc9eee45d33438f603bf2730da5e9a9fc7ca353f8d6b",
                    13106
                ),
                (
                    "Decoder.mlmodelc/weights/weight.bin",
                    "05181616ed1af70b2aad0463d08d1d73a245af4ccb6159df79994f28c135d9d6", 23_604_992
                ),
                (
                    "Encoder.mlmodelc/analytics/coremldata.bin",
                    "5812eb31d490f9d410534f980670ae801fba4d6e5ecacc8b37e6379871f7c851", 243
                ),
                (
                    "Encoder.mlmodelc/coremldata.bin",
                    "a7ddf1f4460ad25300a5e195af40c1c96f8aa6ef4ccd55bd9075c9bf72fbd428", 542
                ),
                (
                    "Encoder.mlmodelc/model.mil", "4e8a1662c6c088072109f834468fef140074ed9093f192d393266aac4f4c9184",
                    1_060_999
                ),
                (
                    "Encoder.mlmodelc/weights/weight.bin",
                    "6c9789b02f98ae93203b780725c71d82dc67199e50eaedbc2ce15f9bd8a92dbe", 320_127_488
                ),
                (
                    "JointDecisionv3.mlmodelc/analytics/coremldata.bin",
                    "3458cd1aa9d45e6585a226bfc551ac546b4c92b95af9931134ba034a74ea8665", 243
                ),
                (
                    "JointDecisionv3.mlmodelc/coremldata.bin",
                    "5cdf3d930943ad5eb2021bd2382a73eaa1626e9cc64d54474e7711afca5d9679", 586
                ),
                (
                    "JointDecisionv3.mlmodelc/model.mil",
                    "e57be293aab524b7f4a4ab7bc572d3a69b04dcb44b277429f699a76425c8a1eb", 11773
                ),
                (
                    "JointDecisionv3.mlmodelc/weights/weight.bin",
                    "5f922e335bc57174645fd6ede581395f1ae846f7227898301b5a1a7585f4ab45", 12_642_764
                ),
                (
                    "Preprocessor.mlmodelc/analytics/coremldata.bin",
                    "c9beeb989c8d66f8be11df59bc6df277ec76cee404f6865b46243835ef562f6d", 243
                ),
                (
                    "Preprocessor.mlmodelc/coremldata.bin",
                    "dbde3f2300842c1fd51ef3ff948a0bcffe65ffd2dca10707f2509f32c1d65b1d", 486
                ),
                (
                    "Preprocessor.mlmodelc/metadata.json",
                    "2a98699e22d279dd37fa1d238aeb1c6db1df0d6fad687775324157689d8f3acf", 2841
                ),
                (
                    "Preprocessor.mlmodelc/model.mil",
                    "4b8518a956450fec57f06c2a21bdffc26973f7f1fa6842fb38fe917f896b6b93", 28181
                ),
                (
                    "Preprocessor.mlmodelc/weights/weight.bin",
                    "129b76e3aeafa8afa3ea76d995b964b145fe83700d579f6ff42c4c38fa0968ea", 491072
                ),
                ("parakeet_vocab.json", "3c278905d679b4b3e6b7be337edb8f9c0fce73a3708d5fe7a4a3bc7a12e719e1", 143080),
            ]),
        "zipformer-he": SpeechModelPackage(
            name: "zipformer-he",
            source:
                "https://huggingface.co/ivrit-ai/zipformer2-66m-streaming-he/resolve/ee769a2a13b887f91572eec349458bfb0fe79e7a/sherpa-onnx/",
            files: [
                ("decoder.int8.onnx", "feb03e7c8aa761593a9284a6fa1e91259be3702de75f630062256c1a59c5a906", 1_049_105),
                ("encoder.int8.onnx", "6c6febcb74a09435315a1d872a6539f6e7fc2c333533f14c74edc0e85c49ffcd", 70_478_964),
                ("joiner.int8.onnx", "1d2c6d8e6dabc5eb52de52e95718e9bdfbffbfe7ead3808fb5ffd74e83bd9cae", 771805),
                ("tokens.txt", "e4ebb5e72a6aeef47437a55fa2308ebbedb7c51c557de7a89bf965c23ea9af4a", 17086),
            ]),
    ]
}

private final class ComponentProgress: NSObject, URLSessionDownloadDelegate {
    let offset: Int
    let total: Double
    let update: @MainActor @Sendable (Double) -> Void

    init(offset: Int, total: Double, update: @escaping @MainActor @Sendable (Double) -> Void) {
        self.offset = offset
        self.total = total
        self.update = update
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        let fraction = min(1, (Double(offset) + Double(totalBytesWritten)) / total)
        Task { @MainActor in update(fraction) }
    }
}

private actor PackageVerifier {
    static let shared = PackageVerifier()

    private struct Fingerprint: Equatable {
        let path: String
        let digest: String
        let inode: ino_t
        let seconds: Int
        let nanoseconds: Int

        init(_ url: URL, expected: String, size: Int) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                info.st_size == size
            else { throw ZermEngineError.modelLoadFailed }
            path = url.path
            digest = expected
            inode = info.st_ino
            seconds = info.st_ctimespec.tv_sec
            nanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    private var verified: [String: Fingerprint] = [:]

    func verify(_ package: SpeechModelPackage, at folder: URL) throws {
        for file in package.files {
            try Task.checkCancellation()
            let url = folder.appendingPathComponent(file.path)
            let stamp = try Fingerprint(url, expected: file.digest, size: file.size)
            if verified[url.path] == stamp { continue }
            guard !file.digest.isEmpty, ModelIntegrity.verify(fileURL: url, expectedSHA256: file.digest),
                try Fingerprint(url, expected: file.digest, size: file.size) == stamp
            else {
                throw ZermEngineError.modelLoadFailed
            }
            verified[url.path] = stamp
        }
    }
}
