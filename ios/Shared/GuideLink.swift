import Foundation

/// The local link between the screen broadcast extension and the app, over a TCP socket on this phone only.
/// A socket needs no App Group or shared keychain, which a free Apple ID may not provide.
/// The extension sends frames as a 4-byte big-endian length followed by JPEG bytes.
/// The app sends one byte back to end the broadcast.
enum GuideLink {
    static let port: UInt16 = 48151
    static let extensionBundleID = "com.charbelmoutran.elder.broadcast"
    static let stopSignal: UInt8 = 1

    static func frame(_ jpeg: Data) -> Data {
        var length = UInt32(jpeg.count).bigEndian
        return Data(bytes: &length, count: 4) + jpeg
    }
}
