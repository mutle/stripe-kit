import Foundation
import AsyncHTTPClient
import Crypto
import NIO
import NIOFoundationCompat
import NIOHTTP1

extension StripeClient {
    /// Verify a signature from Stripe
    /// - Parameters:
    ///   - payload: The JSON payload as `Data`
    ///   - header: The `Stripe-Signature` HTTP-Header value
    ///   - secret: The secret associated with the webhook
    ///   - tolerance: In seconds the time difference tolerance to prevent replay attacks: Default 300 seconds
    static public func verifySignature(payload: Data, header: String, secret: String, tolerance: Double = 300) throws {
        let signaturePairs = header.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }

        let signatures = signaturePairs.compactMap { component -> String? in
            let kvPair = component.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard kvPair.count == 2, kvPair[0] == "v1" else { return nil }
            return String(kvPair[1])
        }

        guard let timestamp = signaturePairs
            .first(where: { $0.hasPrefix("t=") })
            .map({ String($0.dropFirst(2)) }),
            !timestamp.isEmpty
            else {
                throw StripeSignatureError.unableToParseHeader
        }

        // Sign the raw payload bytes so bodies that aren't valid UTF-8 can't crash verification.
        var signedPayload = Data(timestamp.utf8)
        signedPayload.append(UInt8(ascii: "."))
        signedPayload.append(payload)

        let secretKey = SymmetricKey(data: Data(secret.utf8))

        let result = signatures.map { signature -> Bool in
            guard let data = signature.data(using: .hexadecimal) else {
                return false
            }

            return HMAC<SHA256>.isValidAuthenticationCode(data, authenticating: signedPayload, using: secretKey)
        }

        guard result.contains(true) else {
            throw StripeSignatureError.noMatchingSignatureFound
        }
        
        guard let time = Double(timestamp) else {
                throw StripeSignatureError.unableToParseHeader
        }
        
        let timeDifference = Date().timeIntervalSince(Date(timeIntervalSince1970: time))
        
        if tolerance > 0 && timeDifference > tolerance {
            throw StripeSignatureError.timestampNotTolerated
        }
    }
}
