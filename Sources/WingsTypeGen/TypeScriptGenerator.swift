//
//  TypeScriptGenerator.swift
//  WingsTypeGen
//
//  Reads the Swift sources of a shared module and writes `wings.d.ts`: the commands of every
//  `@WingsAPI` protocol, every `WingsEvent`, and the structs and enums they use, so JavaScript and
//  TypeScript frontends get typed `wings.invoke/emit/listen`. A source reader rather than a macro,
//  because the TypeScript needs the fields of result types, which a macro on the protocol can't see.
//
//  The shapes follow what Foundation's JSONEncoder/JSONDecoder produce for synthesized Codable:
//  optionals may be missing or null, Date is a number, Data is a base64 string, enums with String or
//  Int raw values are their raw values. Anything else becomes `unknown` with a warning.
//

import SwiftParser
import SwiftSyntax

public struct TypeScriptGenerator {
    public struct Result: Equatable {
        public var typeScript: String
        public var warnings: [String]
    }

    public init() {}

    /// - Parameter sources: (file name, contents) of the shared module.
    public func generate(sources: [(name: String, text: String)], moduleName: String) -> Result {
        let collector = DeclarationCollector(viewMode: .sourceAccurate)
        for source in sources {
            collector.file = source.name
            collector.walk(Parser.parse(source: source.text))
        }
        var emitter = Emitter(declarations: collector)
        return emitter.emit(moduleName: moduleName)
    }
}

// MARK: - Declarations

struct Property {
    var name: String          // JSON key
    var type: TypeSyntax?     // nil if it has no annotation
    var optional: Bool
}

struct StructInfo {
    var name: String
    var properties: [Property]
    var eventName: String?    // `static let name = "…"` in a WingsEvent
    var conformances: Set<String>
}

struct EnumInfo {
    var name: String
    var rawType: String?      // String, Int, …
    var cases: [(name: String, rawValue: String?)]
    var hasAssociatedValues: Bool
}

struct CommandInfo {
    var name: String
    var parameters: [(name: String, type: TypeSyntax)]
    var output: TypeSyntax?   // nil for Void
    var api: String
}

final class DeclarationCollector: SyntaxVisitor {
    var file = ""
    var structs: [String: StructInfo] = [:]
    var enums: [String: EnumInfo] = [:]
    var commands: [CommandInfo] = []
    var warnings: [String] = []

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        let isAPI = node.attributes.contains { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "WingsAPI" }
        guard isAPI else { return .skipChildren }
        for member in node.memberBlock.members {
            guard let function = member.decl.as(FunctionDeclSyntax.self) else { continue }
            let parameters = function.signature.parameterClause.parameters.map {
                (name: ($0.secondName ?? $0.firstName).text, type: $0.type)
            }
            var output = function.signature.returnClause?.type
            if let text = output?.trimmedDescription, text == "Void" || text == "()" { output = nil }
            commands.append(CommandInfo(name: function.name.text, parameters: parameters, output: output, api: node.name.text))
        }
        return .skipChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        let conformances = Set(node.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? [])
        var properties: [Property] = []
        var eventName: String?
        var codingKeys: [String: String] = [:]

        for member in node.memberBlock.members {
            if let variable = member.decl.as(VariableDeclSyntax.self) {
                let isStatic = variable.modifiers.contains { $0.name.tokenKind == .keyword(.static) }
                for binding in variable.bindings {
                    guard let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { continue }
                    if isStatic {
                        if identifier == "name", let literal = binding.initializer?.value.as(StringLiteralExprSyntax.self) {
                            eventName = literal.segments.trimmedDescription
                        }
                        continue
                    }
                    // Computed properties aren't encoded.
                    if let accessors = binding.accessorBlock?.accessors {
                        if accessors.is(CodeBlockItemListSyntax.self) { continue }
                        if let list = accessors.as(AccessorDeclListSyntax.self),
                           list.contains(where: { ["get", "_read", "unsafeAddress"].contains($0.accessorSpecifier.text) }) { continue }
                    }
                    // `let x = value` isn't decoded and is a constant; leave it out.
                    if variable.bindingSpecifier.tokenKind == .keyword(.let), binding.initializer != nil { continue }
                    let type = binding.typeAnnotation?.type
                    if type == nil {
                        warnings.append("\(file): \(node.name.text).\(identifier) has no type annotation; typed as unknown.")
                    }
                    properties.append(Property(name: identifier, type: type, optional: type.map(isOptional) ?? false))
                }
            } else if let keys = member.decl.as(EnumDeclSyntax.self), keys.name.text == "CodingKeys" {
                for caseMember in keys.memberBlock.members {
                    guard let caseDecl = caseMember.decl.as(EnumCaseDeclSyntax.self) else { continue }
                    for element in caseDecl.elements {
                        let raw = element.rawValue?.value.as(StringLiteralExprSyntax.self)?.segments.trimmedDescription
                        codingKeys[element.name.text] = raw ?? element.name.text
                    }
                }
            }
        }
        if !codingKeys.isEmpty {
            properties = properties.compactMap { property in
                guard let key = codingKeys[property.name] else { return nil } // not in CodingKeys → not coded
                var renamed = property
                renamed.name = key
                return renamed
            }
        }
        structs[node.name.text] = StructInfo(name: node.name.text, properties: properties, eventName: eventName, conformances: conformances)
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.name.text != "CodingKeys" else { return .skipChildren }
        let inherited = node.inheritanceClause?.inheritedTypes.map { $0.type.trimmedDescription } ?? []
        let rawType = inherited.first { ["String", "Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64", "Double", "Float"].contains($0) }
        var cases: [(String, String?)] = []
        var associated = false
        for member in node.memberBlock.members {
            guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
            for element in caseDecl.elements {
                if element.parameterClause != nil { associated = true }
                let raw = element.rawValue.map { value -> String in
                    if let string = value.value.as(StringLiteralExprSyntax.self) { return string.segments.trimmedDescription }
                    return value.value.trimmedDescription
                }
                cases.append((element.name.text, raw))
            }
        }
        enums[node.name.text] = EnumInfo(name: node.name.text, rawType: rawType, cases: cases, hasAssociatedValues: associated)
        return .visitChildren
    }

    private func isOptional(_ type: TypeSyntax) -> Bool {
        if type.is(OptionalTypeSyntax.self) || type.is(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return true }
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == "Optional" { return true }
        return false
    }
}

// MARK: - TypeScript

struct Emitter {
    let declarations: DeclarationCollector
    var needed: [String] = []           // user types to declare, in first-use order
    var warnings: [String] = []

    init(declarations: DeclarationCollector) {
        self.declarations = declarations
        self.warnings = declarations.warnings
    }

    mutating func emit(moduleName: String) -> TypeScriptGenerator.Result {
        var commandLines: [String] = []
        for command in declarations.commands.sorted(by: { $0.name < $1.name }) {
            let args = command.parameters.isEmpty
                ? "Record<string, never>"
                : "{ " + command.parameters.map { "\(quote($0.name))\(optionalMark($0.type)): \(ts(unwrapOptional($0.type)))\(nullSuffix($0.type))" }.joined(separator: "; ") + " }"
            let result = command.output.map { ts($0) } ?? "null"
            commandLines.append("  \(quote(command.name)): { args: \(args); result: \(result) }; // \(command.api).\(command.name)")
        }

        var eventLines: [String] = []
        for info in declarations.structs.values.sorted(by: { $0.name < $1.name }) where info.conformances.contains("WingsEvent") {
            guard let name = info.eventName else {
                warnings.append("\(info.name) is a WingsEvent without a literal `static let name`; left out.")
                continue
            }
            eventLines.append("  \(quote(name)): \(ts(name: info.name));")
        }

        // Declare every user type reached so far; declaring may reach more.
        var declared: [String] = []
        var index = 0
        while index < needed.count {
            declared.append(declaration(of: needed[index]))
            index += 1
        }

        let header = """
            // wings.d.ts – generated by wings-typegen from \(moduleName). Do not edit; regenerate instead.
            // Commands come from @WingsAPI protocols (method name = command name), events from WingsEvent types.
            // Commands registered by name only (app.commands.register("name") { … }) aren't listed: add them
            // with `declare module` augmentation of WingsCommands, or call (wings as any).invoke.


            """
        let bridge = """
            /** Commands: name → arguments and result. */
            export interface WingsCommands {
            \(commandLines.joined(separator: "\n"))
            }

            /** Events (both directions): name → payload. */
            export interface WingsEvents {
            \(eventLines.joined(separator: "\n"))
            }

            /** An error from the host: rejected promises of `invoke`, `emit`, `stream` and `invokeBinary`. */
            export interface WingsError {
              code: string;
              message: string;
            }

            type ArgsFor<K extends keyof WingsCommands> = Record<string, never> extends WingsCommands[K]["args"]
              ? [args?: WingsCommands[K]["args"]]
              : [args: WingsCommands[K]["args"]];

            /** `window.wings`, injected by the Wings host. */
            export interface WingsBridge {
              invoke<K extends keyof WingsCommands>(name: K, ...args: ArgsFor<K>): Promise<WingsCommands[K]["result"]>;
              emit<K extends keyof WingsEvents>(event: K, payload: WingsEvents[K]): Promise<void>;
              listen<K extends keyof WingsEvents>(event: K, callback: (payload: WingsEvents[K]) => void): () => void;
              stream<T = unknown>(name: string, args?: unknown): AsyncIterableIterator<T>;
              invokeBinary(name: string, body?: Blob | ArrayBuffer | ArrayBufferView | string, args?: unknown): Promise<Blob>;
            }

            declare global {
              const wings: WingsBridge;
              interface Window {
                wings: WingsBridge;
              }
            }
            """
        let types = declared.isEmpty ? "" : declared.joined(separator: "\n\n") + "\n\n"
        return TypeScriptGenerator.Result(typeScript: header + types + bridge + "\n", warnings: warnings)
    }

    // MARK: Types

    private mutating func declaration(of name: String) -> String {
        if let info = declarations.structs[name] {
            let fields = info.properties.map { property -> String in
                guard let type = property.type else { return "  \(quote(property.name)): unknown;" }
                if property.optional {
                    return "  \(quote(property.name))?: \(ts(unwrapOptional(type))) | null;"
                }
                return "  \(quote(property.name)): \(ts(type));"
            }
            return "export interface \(name) {\n\(fields.joined(separator: "\n"))\(fields.isEmpty ? "" : "\n")}"
        }
        if let info = declarations.enums[name] {
            if info.hasAssociatedValues || info.rawType == nil {
                warnings.append("\(name) is an enum without String/Int raw values; its JSON shape isn't generated (unknown).")
                return "export type \(name) = unknown;"
            }
            let values = info.cases.map { item -> String in
                if info.rawType == "String" { return "\"\(item.rawValue ?? item.name)\"" }
                return item.rawValue ?? "number" // implicit Int raw values
            }
            return "export type \(name) = \(Array(Set(values)).count == values.count ? values.joined(separator: " | ") : "number");"
        }
        return "export type \(name) = unknown;"
    }

    private mutating func ts(name: String) -> String {
        if declarations.structs[name] != nil || declarations.enums[name] != nil {
            if !needed.contains(name) { needed.append(name) }
            return name
        }
        warnings.append("Type \(name) isn't declared in the shared sources; typed as unknown.")
        return "unknown"
    }

    private mutating func ts(_ type: TypeSyntax) -> String {
        if let optional = type.as(OptionalTypeSyntax.self) { return "\(ts(optional.wrappedType)) | null" }
        if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return "\(ts(optional.wrappedType)) | null" }
        if let array = type.as(ArrayTypeSyntax.self) { return "\(wrap(ts(array.element)))[]" }
        if let dictionary = type.as(DictionaryTypeSyntax.self) { return record(key: dictionary.key, value: dictionary.value) }
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            let name = identifier.name.text
            let arguments = identifier.genericArgumentClause?.arguments.compactMap { $0.argument.as(TypeSyntax.self) } ?? []
            switch (name, arguments.count) {
            case ("Optional", 1): return "\(ts(arguments[0])) | null"
            case ("Array", 1), ("Set", 1), ("ContiguousArray", 1): return "\(wrap(ts(arguments[0])))[]"
            case ("Dictionary", 2): return record(key: arguments[0], value: arguments[1])
            default: break
            }
            if let primitive = Self.primitives[name] { return primitive }
            return ts(name: name)
        }
        if let member = type.as(MemberTypeSyntax.self) {
            return ts(name: member.name.text)
        }
        warnings.append("Type \(type.trimmedDescription) can't be expressed; typed as unknown.")
        return "unknown"
    }

    private mutating func record(key: TypeSyntax, value: TypeSyntax) -> String {
        let keyName = key.trimmedDescription
        guard keyName == "String" || Self.integerTypes.contains(keyName) else {
            warnings.append("Dictionary keys of type \(keyName) encode as an array; typed as unknown.")
            return "unknown"
        }
        return "Record<string, \(ts(value))>"
    }

    private func wrap(_ type: String) -> String {
        type.contains(" ") ? "(\(type))" : type
    }

    private func unwrapOptional(_ type: TypeSyntax) -> TypeSyntax {
        if let optional = type.as(OptionalTypeSyntax.self) { return optional.wrappedType }
        if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return optional.wrappedType }
        if let identifier = type.as(IdentifierTypeSyntax.self), identifier.name.text == "Optional",
           let wrapped = identifier.genericArgumentClause?.arguments.first?.argument.as(TypeSyntax.self) { return wrapped }
        return type
    }

    private func isOptional(_ type: TypeSyntax) -> Bool {
        unwrapOptional(type).trimmedDescription != type.trimmedDescription
    }

    private func optionalMark(_ type: TypeSyntax) -> String { isOptional(type) ? "?" : "" }
    private func nullSuffix(_ type: TypeSyntax) -> String { isOptional(type) ? " | null" : "" }

    private func quote(_ name: String) -> String {
        let identifier = name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" } && !(name.first?.isNumber ?? true)
        return identifier ? name : "\"\(name)\""
    }

    static let integerTypes: Set<String> = ["Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64"]

    static let primitives: [String: String] = {
        var map: [String: String] = [
            "String": "string", "Character": "string", "Substring": "string",
            "Bool": "boolean",
            "Double": "number", "Float": "number", "Float32": "number", "Float64": "number", "CGFloat": "number", "Decimal": "number",
            // Foundation's default JSONEncoder strategies:
            "Date": "number", "Data": "string", "URL": "string", "UUID": "string",
            "NoOutput": "null",
        ]
        for name in integerTypes { map[name] = "number" }
        return map
    }()
}
