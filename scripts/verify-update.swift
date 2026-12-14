import CryptoKit
import Foundation

guard CommandLine.arguments.count == 4,
      let rawKey = Data(base64Encoded: CommandLine.arguments[1]),
      let signature = Data(base64Encoded: CommandLine.arguments[2]) else {
    FileHandle.standardError.write(Data("Expected public key, signature and update archive.\n".utf8))
    exit(1)
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: rawKey)
let archive = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3]), options: .mappedIfSafe)
guard key.isValidSignature(signature, for: archive) else {
    FileHandle.standardError.write(Data("Update signature does not match the app public key and archive.\n".utf8))
    exit(1)
}
