import Foundation

/// Decodes to nil instead of throwing, so one entry that cannot be read costs
/// that entry and not the list it stands in.
public struct Lossy<Value: Decodable>: Decodable {
    public let value: Value?

    public init(from decoder: Decoder) throws {
        // Through a container, so the decoder's own date strategy applies.
        value = try? decoder.singleValueContainer().decode(Value.self)
    }
}

extension KeyedDecodingContainer {
    /// The entries of a list that can be read. Empty when the key is missing or
    /// is not a list.
    public func readable<Value: Decodable>(_ key: Key) -> [Value] {
        let entries = (try? decodeIfPresent([Lossy<Value>].self, forKey: key)) ?? nil
        return entries?.compactMap(\.value) ?? []
    }

    public func readable<Value: Decodable>(_ key: Key) -> [String: Value] {
        let entries = (try? decodeIfPresent([String: Lossy<Value>].self, forKey: key)) ?? nil
        return entries?.compactMapValues(\.value) ?? [:]
    }

    public func readable<Value: Decodable & Hashable>(_ key: Key) -> Set<Value> {
        Set(readable(key) as [Value])
    }
}
