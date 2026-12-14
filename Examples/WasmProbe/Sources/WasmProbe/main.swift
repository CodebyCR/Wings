// Exercises what a Wings frontend will need first: strings, collections, Codable, async.
import FoundationEssentials  // not Foundation: that adds ~40 MB of ICU data to the .wasm

struct Greeting: Codable, Equatable {
    var text: String
    var numbers: [Int]
}

let greeting = Greeting(text: "Hello from Swift on WebAssembly 🪽", numbers: (1...5).map { $0 * $0 })
let json = try JSONEncoder().encode(greeting)
let decoded = try JSONDecoder().decode(Greeting.self, from: json)
precondition(decoded == greeting, "Codable round trip failed")

func sum(_ values: [Int]) async -> Int { values.reduce(0, +) }
let total = await sum(greeting.numbers)

print(String(decoding: json, as: UTF8.self))
print("sum: \(total)")
print("WASM PROBE OK")
