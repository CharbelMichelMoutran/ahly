import Foundation

/// Timestamped diagnostics, read from the Mac with `xcrun devicectl device process launch --console`.
enum Log {
    private static let start = Date()

    static func event(_ message: String) {
        print(String(format: "[%7.2f] ", Date().timeIntervalSince(start)) + message)
    }
}
