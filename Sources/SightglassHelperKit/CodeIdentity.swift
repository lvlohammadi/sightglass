import Darwin
import Foundation
import Security

/// The code-signing identity of the process on the other end of a socket.
public enum CodeIdentity {
    /// The caller's code-signing identifier from its audit token, if its signature is valid.
    /// The audit token, unlike a pid, cannot be reused by another process.
    @Sendable public static func signingIdentifier(_ token: audit_token_t?) -> String? {
        guard var token else { return nil }
        let data = Data(bytes: &token, count: MemoryLayout<audit_token_t>.size)
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: data] as CFDictionary, [], &code) == errSecSuccess,
              let code, SecCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        return identifier(of: code)
    }

    /// This process's own identifier (tests compare it with what the socket reports).
    public static func ownIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        return identifier(of: code)
    }

    private static func identifier(of code: SecCode) -> String? {
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoIdentifier as String] as? String
    }
}
