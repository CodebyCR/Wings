#if canImport(JavaScriptCore)
import Foundation
import JavaScriptCore
import Testing
@testable import Wings

/// Property tests for everything Wings turns into JavaScript (after Tauri's quickcheck tests in
/// `format_callback.rs`): random, deliberately nasty strings go through the generated script or
/// reply, run in a real JavaScript engine, and must come back unchanged.
///
/// Reproducible: fixed seed by default, `WINGS_PROPERTY_SEED=<n>` to try another one. Every failure
/// names the seed and the case number.
@Suite("Escaping properties")
struct EscapingPropertyTests {
    static let iterations = 500
    static let seed: UInt64 = ProcessInfo.processInfo.environment["WINGS_PROPERTY_SEED"].flatMap(UInt64.init) ?? 0x5749_4E47_5321

    struct Payload: Codable, Equatable {
        var text: String
        var list: [String]
        var number: Double
        var nested: [String: String]
    }

    // MARK: Properties

    @Test func eventScriptDeliversNameAndPayloadUnchanged() throws {
        var random = SeededRandom(seed: Self.seed)
        for index in 0..<Self.iterations {
            let name = random.nastyString()
            let payload = Payload(
                text: random.nastyString(),
                list: (0..<random.int(in: 0...3)).map { _ in random.nastyString() },
                number: random.double(),
                nested: [random.nastyString(): random.nastyString()]
            )
            let context = try Self.context()
            try context.run("""
                var window = { wings: { _emit(event, payload) {
                    globalThis.receivedName = event;
                    globalThis.receivedPayload = JSON.stringify(payload);
                } } };
                """)
            let script = try BridgeMessage.eventScript(name, payload: payload)
            try context.run(script, case: index)

            let receivedName = context.objectForKeyedSubscript("receivedName")?.toString()
            #expect(receivedName == name, "seed \(Self.seed), case \(index): name \(name.debugDescription)")
            let receivedJSON = try #require(context.objectForKeyedSubscript("receivedPayload")?.toString())
            let received = try JSONDecoder().decode(Payload.self, from: Data(receivedJSON.utf8))
            #expect(received == payload, "seed \(Self.seed), case \(index): payload \(payload)")
        }
    }

    @Test func eventScriptForStringPayloadsKeepsEveryScalar() throws {
        var random = SeededRandom(seed: Self.seed &+ 1)
        for index in 0..<Self.iterations {
            let text = random.nastyString()
            let context = try Self.context()
            try context.run("var window = { wings: { _emit(e, p) { globalThis.received = p; } } };")
            try context.run(try BridgeMessage.eventScript("e", payload: text), case: index)
            let received = context.objectForKeyedSubscript("received")?.toString() ?? ""
            // Compare scalars, not `String ==`: canonical equivalence would hide changed normalization.
            #expect(Array(received.unicodeScalars) == Array(text.unicodeScalars),
                    "seed \(Self.seed), case \(index): \(text.debugDescription)")
        }
    }

    @Test func repliesParseBackToTheCommandResult() async throws {
        let registry = CommandRegistry()
        registry.register("echo") { (payload: Payload) in payload }
        registry.register("fail") { (payload: Payload) async throws -> Int in
            throw CommandError(code: payload.text, message: payload.list.joined())
        }
        var random = SeededRandom(seed: Self.seed &+ 2)
        for index in 0..<Self.iterations {
            let payload = Payload(
                text: random.nastyString(), list: [random.nastyString()], number: random.double(), nested: [:]
            )
            let arguments = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
            let context = try Self.context()

            // Success: the bridge script does `JSON.parse(reply).value`.
            let ok = await BridgeMessage.reply(command: "echo", argumentsJSON: arguments, registry: registry)
            context.setObject(ok, forKeyedSubscript: "reply" as NSString)
            let value = try context.run("const r = JSON.parse(reply); r.ok === true ? JSON.stringify(r.value) : null", case: index)
            let echoed = try JSONDecoder().decode(Payload.self, from: Data(try #require(value.toString()).utf8))
            #expect(echoed == payload, "seed \(Self.seed), case \(index)")

            // Failure: `{ ok: false, error: { code, message } }` with arbitrary text.
            let failed = await BridgeMessage.reply(command: "fail", argumentsJSON: arguments, registry: registry)
            context.setObject(failed, forKeyedSubscript: "failed" as NSString)
            let code = try context.run("JSON.parse(failed).error.code", case: index).toString()
            let message = try context.run("JSON.parse(failed).error.message", case: index).toString()
            #expect(code == payload.text, "seed \(Self.seed), case \(index)")
            #expect(message == payload.list.joined(), "seed \(Self.seed), case \(index)")
        }
    }

    @Test func bridgeScriptSendsTheInvokeKeyUnchanged() throws {
        var random = SeededRandom(seed: Self.seed &+ 3)
        let keys = [Dispatcher.makeInvokeKey()] + (0..<100).map { _ in random.nastyString() }
        for (index, key) in keys.enumerated() {
            let context = try Self.context()
            try context.run("""
                var window = { webkit: { messageHandlers: { wings: { postMessage(body) {
                    globalThis.sentKey = body.key;
                    return Promise.resolve('{"ok":true,"value":1}');
                } } } } };
                """)
            try context.run(BridgeMessage.bridgeScript(invokeKey: key), case: index)
            try context.run("window.wings.invoke('x')", case: index)
            let sent = context.objectForKeyedSubscript("sentKey")?.toString() ?? ""
            #expect(Array(sent.unicodeScalars) == Array(key.unicodeScalars),
                    "seed \(Self.seed), case \(index): \(key.debugDescription)")
            // Page code must not be able to read it.
            #expect(try context.run("Object.keys(window.wings).join()", case: index).toString() == "invoke,invokeBinary,stream,emit,listen,_emit")
        }
    }

    @Test func eventNameRuleIsTheSameInSwiftAndJavaScript() throws {
        var random = SeededRandom(seed: Self.seed &+ 4)
        let context = try Self.context()
        try context.run("var window = {};")
        try context.run(BridgeMessage.bridgeScript(invokeKey: "k"))
        try context.run("""
            function accepts(name) {
                try { window.wings.listen(name, () => {}); return true; } catch (e) { return false; }
            }
            """)
        let alphabet = Array("Az09-/:_ .ä\u{2028}<\"\\🪽\n")
        var names = ["", "a", "a b", "app:ready", "files/changed"]
        for _ in 0..<Self.iterations {
            names.append(random.int(in: 0...1) == 0
                ? random.nastyString()
                : String((0..<random.int(in: 0...6)).map { _ in alphabet[random.int(in: 0...(alphabet.count - 1))] }))
        }
        let accepts = try #require(context.objectForKeyedSubscript("accepts"))
        for (index, name) in names.enumerated() {
            let javaScript = accepts.call(withArguments: [name])?.toBool()
            #expect(javaScript == EventName.isValid(name),
                    "seed \(Self.seed), case \(index): \(name.debugDescription) – JS \(String(describing: javaScript)), Swift \(EventName.isValid(name))")
        }
    }

    // MARK: Helpers

    static func context() throws -> JSContext {
        try #require(JSContext())
    }
}

private extension JSContext {
    /// Evaluates `script`; a JavaScript exception becomes a thrown error with the case number.
    @discardableResult
    func run(_ script: String, case index: Int = -1) throws -> JSValue {
        exception = nil
        let value = evaluateScript(script)
        if let exception {
            throw CommandError(
                code: "js_exception",
                message: "seed \(EscapingPropertyTests.seed), case \(index): \(exception) in \(script.prefix(300).debugDescription)"
            )
        }
        return value ?? JSValue(undefinedIn: self)
    }
}

/// SplitMix64: tiny, fast and identical on every platform, so a seed always gives the same cases.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func double() -> Double {
        // Finite values only: JSON has no NaN/Infinity.
        let values: [Double] = [0, -0.0, 1, -1, 0.1, 1e21, -1e-7, Double(Int32.max), 9_007_199_254_740_992]
        return int(in: 0...3) == 0 ? values[int(in: 0...(values.count - 1))] : Double(Int64(bitPattern: next())) / 1e6
    }

    /// Strings built from pieces that broke escaping somewhere before, plus random scalars.
    mutating func nastyString() -> String {
        var result = ""
        for _ in 0..<int(in: 0...12) {
            switch int(in: 0...3) {
            case 0, 1:
                result += Self.pieces[int(in: 0...(Self.pieces.count - 1))]
            case 2:
                result.unicodeScalars.append(randomScalar())
            default:
                result += String(UnicodeScalar(UInt8(int(in: 0x20...0x7E))))
            }
        }
        return result
    }

    private mutating func randomScalar() -> UnicodeScalar {
        while true {
            let value: UInt32 = switch int(in: 0...3) {
            case 0: UInt32(int(in: 0...0x1F))          // control characters incl. NUL
            case 1: UInt32(int(in: 0x80...0x7FF))
            case 2: UInt32(int(in: 0x800...0xFFFF))    // BMP (surrogates skipped below)
            default: UInt32(int(in: 0x10000...0x10FFFF))
            }
            if let scalar = UnicodeScalar(value) { return scalar }
        }
    }

    static let pieces = [
        "\"", "'", "`", "\\", "\\\\", "\\u0000", "\\n", "${", "${x}", "\u{2028}", "\u{2029}", "\u{0}",
        "</script>", "<!--", "-->", "<script>", "]]>", "\r\n", "\t", "\u{FEFF}", "\u{200B}", "\u{7F}",
        "🪽", "👩🏽‍💻", "🇩🇪", "e\u{301}", "é", "\u{10FFFF}", "\u{FFFD}", "{\"ok\":true}", "\"});alert(1);//",
        "'); alert(1); //", "*/", "/*", "null", "undefined", "__proto__", "constructor",
    ]
}
#endif
