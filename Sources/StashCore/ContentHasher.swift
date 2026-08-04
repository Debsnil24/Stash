import CryptoKit
import Foundation

/// SHA-256, rendered as lowercase hex. Used as the dedupe key for every item.
public enum ContentHasher {
    public static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func hash(_ string: String) -> String {
        hash(Data(string.utf8))
    }
}
