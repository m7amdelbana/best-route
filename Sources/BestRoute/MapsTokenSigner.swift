import CryptoKit
import Foundation

struct MapsTokenSigner: Sendable {
    private static let lifetime = 600

    let teamID: String
    let keyID: String
    let privateKey: String

    func token(at date: Date) throws -> String {
        guard let der = Self.der(privateKey), let key = try? P256.Signing.PrivateKey(derRepresentation: der) else {
            throw RouteError.badCredentials("The private key isn't a valid .p8 key.")
        }
        let issuedAt = Int(date.timeIntervalSince1970)
        let header = #"{"alg":"ES256","kid":"\#(Self.escaped(keyID))","typ":"JWT"}"#
        let claims = #"{"iss":"\#(Self.escaped(teamID))","iat":\#(issuedAt),"exp":\#(issuedAt + Self.lifetime),"scope":"server_api"}"#
        let signingInput = Self.base64URL(Data(header.utf8)) + "." + Self.base64URL(Data(claims.utf8))
        let signature = try key.signature(for: Data(signingInput.utf8))
        return signingInput + "." + Self.base64URL(signature.rawRepresentation)
    }

    private static func der(_ key: String) -> Data? {
        let base64 = key
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "-----(BEGIN|END) [A-Z ]+-----", with: "", options: .regularExpression)
            .filter { !$0.isWhitespace }
        return Data(base64Encoded: base64)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
