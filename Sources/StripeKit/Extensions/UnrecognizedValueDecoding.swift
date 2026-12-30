import Foundation

/// String enums whose optional properties decode unrecognized values as `nil` instead of throwing.
///
/// Stripe adds enum values over time. Conforming enums stay source-compatible (no catch-all case is added),
/// while a single unrecognized value no longer fails decoding of the whole object.
protocol UnrecognizedValueDecodesAsNil: RawRepresentable, Decodable where RawValue == String {}

extension KeyedDecodingContainer {
    func decodeIfPresent<T: UnrecognizedValueDecodesAsNil>(_ type: T.Type, forKey key: Key) throws -> T? {
        guard let rawValue = try decodeIfPresent(String.self, forKey: key) else { return nil }
        return T(rawValue: rawValue)
    }
}
