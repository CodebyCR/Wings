import JavaScriptKit
import Testing
@testable import WingsClient

/// Encodes with JSValueEncoder, turns the JS value into JSON in JavaScript and compares the text, then
/// decodes it back with JavaScriptKit's JSValueDecoder (round trip in the real JavaScript engine).
@Suite struct JSValueEncoderTests {
    struct Inner: Codable, Equatable { var flag: Bool; var ratio: Double }
    enum Mode: String, Codable { case fast, careful }
    struct Everything: Codable, Equatable {
        var text: String
        var number: Int
        var negative: Int64
        var small: UInt8
        var list: [Int]
        var nested: Inner
        var nestedList: [[String]]
        var optionalSet: String?
        var optionalNil: String?
        var mode: Mode
        var map: [String: Int]
    }

    func json(_ value: JSValue) -> String {
        JSObject.global.JSON.object!.stringify!(value).string!
    }

    @Test func encodesNestedValues() throws {
        let value = Everything(
            text: "héllo \"🪽\"\n", number: 42, negative: -7, small: 255, list: [1, 2, 3],
            nested: Inner(flag: true, ratio: 0.5), nestedList: [["a"], [], ["b", "c"]],
            optionalSet: "x", optionalNil: nil, mode: .careful, map: ["k": 1]
        )
        let encoded = try JSValueEncoder().encode(value)
        #expect(json(encoded) == #"{"text":"héllo \"🪽\"\n","number":42,"negative":-7,"small":255,"list":[1,2,3],"nested":{"flag":true,"ratio":0.5},"nestedList":[["a"],[],["b","c"]],"optionalSet":"x","mode":"careful","map":{"k":1}}"#)
        #expect(try JSValueDecoder().decode(Everything.self, from: encoded) == value)
    }

    @Test func encodesTopLevelPrimitivesAndCollections() throws {
        #expect(json(try JSValueEncoder().encode("hi")) == #""hi""#)
        #expect(json(try JSValueEncoder().encode(3.25)) == "3.25")
        #expect(json(try JSValueEncoder().encode([true, false])) == "[true,false]")
        #expect(json(try JSValueEncoder().encode(["a", nil] as [String?])) == #"["a",null]"#)
        #expect(json(try JSValueEncoder().encode(NoOutput())) == "null")
    }

    @Test func encodesEmptyStructsAsObjects() throws {
        struct Empty: Codable {}
        #expect(json(try JSValueEncoder().encode(Empty())) == "{}")
    }
}
