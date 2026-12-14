//
//  JSValueEncoder.swift
//  WingsClient
//
//  Encodable → JavaScript value, the counterpart of JavaScriptKit's `JSValueDecoder`. Lets typed
//  arguments go straight into `wings.invoke` as objects, without JSON strings or Foundation.
//  Numbers become JavaScript numbers (exact up to 2^53, like JSON in the page).
//

// WingsClient runs in WebAssembly only; on other platforms the module is empty.
#if os(WASI)
import JavaScriptKit

public struct JSValueEncoder {
    public init() {}

    public func encode(_ value: some Encodable) throws -> JSValue {
        let encoder = JSValueEncoding(codingPath: [])
        try value.encode(to: encoder)
        return encoder.value ?? .undefined
    }
}

/// One encoding position. `write` stores the finished value into the parent (key, array slot).
final class JSValueEncoding: Encoder {
    let codingPath: [any CodingKey]
    let userInfo: [CodingUserInfoKey: Any] = [:]
    private let write: ((JSValue) -> Void)?
    private(set) var value: JSValue?

    init(codingPath: [any CodingKey], write: ((JSValue) -> Void)? = nil) {
        self.codingPath = codingPath
        self.write = write
    }

    func set(_ newValue: JSValue) {
        value = newValue
        write?(newValue)
    }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        let object: JSObject
        if let existing = value?.object {
            object = existing
        } else {
            object = JSObject()
            set(.object(object))
        }
        return KeyedEncodingContainer(KeyedContainer<Key>(object: object, codingPath: codingPath))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        let array: JSObject
        if let existing = value?.object {
            array = existing
        } else {
            array = JSObject.global.Array.object!.new()
            set(.object(array))
        }
        return UnkeyedContainer(array: array, codingPath: codingPath)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer {
        SingleValueContainer(encoding: self)
    }
}

/// Converts primitives; everything else goes through `Encodable.encode(to:)`.
private func encodeValue(_ value: some Encodable, at codingPath: [any CodingKey], write: @escaping (JSValue) -> Void) throws {
    switch value {
    case let value as String: write(.string(value))
    case let value as Bool: write(.boolean(value))
    case let value as Double: write(.number(value))
    case let value as Float: write(.number(Double(value)))
    case let value as Int: write(.number(Double(value)))
    case let value as Int8: write(.number(Double(value)))
    case let value as Int16: write(.number(Double(value)))
    case let value as Int32: write(.number(Double(value)))
    case let value as Int64: write(.number(Double(value)))
    case let value as UInt: write(.number(Double(value)))
    case let value as UInt8: write(.number(Double(value)))
    case let value as UInt16: write(.number(Double(value)))
    case let value as UInt32: write(.number(Double(value)))
    case let value as UInt64: write(.number(Double(value)))
    default:
        let child = JSValueEncoding(codingPath: codingPath, write: write)
        try value.encode(to: child)
        if child.value == nil { write(.object(JSObject())) } // a type that encoded nothing → {}
    }
}

private struct KeyedContainer<Key: CodingKey>: KeyedEncodingContainerProtocol {
    let object: JSObject
    let codingPath: [any CodingKey]

    private func put(_ key: Key) -> (JSValue) -> Void {
        let object = object
        return { object[key.stringValue] = $0 }
    }

    mutating func encodeNil(forKey key: Key) throws { object[key.stringValue] = .null }

    mutating func encode<T: Encodable>(_ value: T, forKey key: Key) throws {
        try encodeValue(value, at: codingPath + [key], write: put(key))
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type, forKey key: Key) -> KeyedEncodingContainer<NestedKey> {
        JSValueEncoding(codingPath: codingPath + [key], write: put(key)).container(keyedBy: keyType)
    }

    mutating func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer {
        JSValueEncoding(codingPath: codingPath + [key], write: put(key)).unkeyedContainer()
    }

    mutating func superEncoder() -> any Encoder {
        JSValueEncoding(codingPath: codingPath, write: { [object] in object["super"] = $0 })
    }

    mutating func superEncoder(forKey key: Key) -> any Encoder {
        JSValueEncoding(codingPath: codingPath + [key], write: put(key))
    }
}

private struct IndexKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(_ index: Int) { stringValue = String(index); intValue = index }
    init?(stringValue: String) { nil }
    init?(intValue: Int) { self.init(intValue) }
}

private struct UnkeyedContainer: UnkeyedEncodingContainer {
    let array: JSObject
    let codingPath: [any CodingKey]
    private(set) var count = 0

    init(array: JSObject, codingPath: [any CodingKey]) {
        self.array = array
        self.codingPath = codingPath
    }

    /// Reserves the next slot and returns a writer for it (nested values may be set later).
    private mutating func slot() -> (JSValue) -> Void {
        let index = count
        count += 1
        let array = array
        array[index] = .undefined
        return { array[index] = $0 }
    }

    mutating func encodeNil() throws { slot()(.null) }

    mutating func encode<T: Encodable>(_ value: T) throws {
        let key = IndexKey(count)
        try encodeValue(value, at: codingPath + [key], write: slot())
    }

    mutating func nestedContainer<NestedKey: CodingKey>(keyedBy keyType: NestedKey.Type) -> KeyedEncodingContainer<NestedKey> {
        let key = IndexKey(count)
        return JSValueEncoding(codingPath: codingPath + [key], write: slot()).container(keyedBy: keyType)
    }

    mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer {
        let key = IndexKey(count)
        return JSValueEncoding(codingPath: codingPath + [key], write: slot()).unkeyedContainer()
    }

    mutating func superEncoder() -> any Encoder {
        let key = IndexKey(count)
        return JSValueEncoding(codingPath: codingPath + [key], write: slot())
    }
}

private struct SingleValueContainer: SingleValueEncodingContainer {
    let encoding: JSValueEncoding
    var codingPath: [any CodingKey] { encoding.codingPath }

    mutating func encodeNil() throws { encoding.set(.null) }

    mutating func encode<T: Encodable>(_ value: T) throws {
        try encodeValue(value, at: codingPath) { [encoding] in encoding.set($0) }
    }
}
#endif
