#!/usr/bin/env swift
import Foundation
import CoreFoundation

// Run with no arguments to list settings, or pass a single JSON argument.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
guard CommandLine.arguments.count <= 2 else { fail("Usage: zermctl.swift '[JSON object]'") }
let input = CommandLine.arguments.dropFirst().first ?? #"{"action":"list"}"#
guard input.utf8.count <= 8192 else { fail("Request exceeds 8192 bytes") }
guard let port = CFMessagePortCreateRemote(nil, "com.arcusis.zerm.power-modes.v1" as CFString)
else { fail("Open Zerm and enable Local agent access in Power Modes.") }
var response: Unmanaged<CFData>?
let status = CFMessagePortSendRequest(port, 1, Data(input.utf8) as CFData, 2, 90, CFRunLoopMode.defaultMode.rawValue, &response)
guard status == kCFMessagePortSuccess, let response else { fail("No response. Check Zerm before retrying.") }
let data = response.takeRetainedValue() as Data
print(String(decoding: data, as: UTF8.self))
if let result = try? JSONSerialization.jsonObject(with: data) as? [String: Any], result["error"] != nil { exit(1) }
