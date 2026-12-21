import Foundation

/// What a television says it is, without a registration.
public struct TVInterface: Sendable, Equatable {
    /// `tv` for a television.
    public var productCategory: String
    public var productName: String
    public var modelName: String
    public var interfaceVersion: String

    /// Whether it says it is a television: what a search and an address typed for one both go by, so that one
    /// rule says what a television is. Something that answers the request under another category is not one.
    public var isTelevision: Bool { productCategory == "tv" }
}

/// What answers at an address given for a television, asked before anything is registered there.
public enum TVPresence: Equatable, Sendable {
    /// Nothing answered, or the address is not one a request can be sent to.
    case nothing
    /// Something answered that is not a television.
    case notATelevision
    /// A television, in standby: it shows its PIN only when it is on.
    case standby(model: String)
    case on(model: String)
}

/// What asking to be registered came to.
public enum TVEnrolment: Sendable, Equatable {
    /// The television wants its PIN, which it shows on its screen when it is showing a broadcast.
    case pinNeeded
    /// Registered, with the MAC it wakes on when it gave one, normalised.
    case registered(mac: String?)
    case failed(String)
}

/// The USB disk a television records to: mounted or not, and its space when it is.
public struct TVStorage: Sendable, Equatable {
    public var mounted: Bool
    public var freeMB: Int?
    public var totalMB: Int?

    /// Bytes to the television's MB: its free space over 1024 is what its own screen shows in GB, as a recording's
    /// `sizeMB` is its `fileSizeByte` over 1,048,576 (both measured).
    public static let bytesPerMB = 1_048_576

    /// The sizes in bytes, the unit the recorder's disks are shown in (`Format.storage`).
    public var freeBytes: Int? { freeMB.map { $0 * Self.bytesPerMB } }
    public var totalBytes: Int? { totalMB.map { $0 * Self.bytesPerMB } }
}

/// One key of a television's remote, as the television lists it (`ScalarClient.remoteKeys`): its name in the
/// television's own spelling, as `VolumeUp` or `Num1`, and its IRCC code, the base64 text that pressing it sends
/// (`ScalarClient.sendKey`). Two names can share a code: a television listed `Enter` with the code of `Num12`, and
/// `Sleep` with that of `PowerOff`.
public struct TVRemoteKey: Sendable, Hashable {
    public var name: String
    public var code: String

    public init(name: String, code: String) {
        self.name = name
        self.code = code
    }

    /// A row of the list, `{"name", "value"}`; nil for one without both as text that is not empty. A key with no
    /// code cannot be pressed, and one with no name cannot be offered.
    init?(_ row: [String: Any]) {
        guard let name = row["name"] as? String, !name.isEmpty,
              let code = row["value"] as? String, !code.isEmpty else { return nil }
        self.init(name: name, code: code)
    }
}

/// A value of a television's JSON as it came, for an answer whose fields no reader has been written for yet:
/// the rows of its recordings (`ScalarClient.contentPage`). A JSON number is told from a JSON boolean, and a whole
/// number from one with a fraction, by what it was written as: which a field is, is part of what is measured.
enum ScalarValue: Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case list([ScalarValue])
    case object([String: ScalarValue])
    case null

    /// What `JSONSerialization` read, or nil for anything it does not give.
    init?(json: Any) {
        switch json {
        case let text as String:
            self = .string(text)
        case let number as NSNumber:
            if Self.isBoolean(number) {
                self = .bool(number.boolValue)
            } else if Self.hasFraction(number) {
                self = .double(number.doubleValue)
            } else {
                self = .int(number.intValue)
            }
        case let items as [Any]:
            var values: [ScalarValue] = []
            for item in items {
                guard let value = ScalarValue(json: item) else { return nil }
                values.append(value)
            }
            self = .list(values)
        case let fields as [String: Any]:
            var values: [String: ScalarValue] = [:]
            for (key, item) in fields {
                guard let value = ScalarValue(json: item) else { return nil }
                values[key] = value
            }
            self = .object(values)
        case is NSNull:
            self = .null
        default:
            return nil
        }
    }

    // Android's Foundation has no CoreFoundation to ask. Its `JSONSerialization` gives true and false as numbers
    // of type "c", which it gives no number written in digits, and a number written with a fraction as "d".
    #if canImport(Darwin)
    private static func isBoolean(_ number: NSNumber) -> Bool { CFGetTypeID(number) == CFBooleanGetTypeID() }
    private static func hasFraction(_ number: NSNumber) -> Bool { CFNumberIsFloatType(number) }
    #else
    private static func isBoolean(_ number: NSNumber) -> Bool { String(cString: number.objCType) == "c" }
    private static func hasFraction(_ number: NSNumber) -> Bool {
        ["d", "f"].contains(String(cString: number.objCType))
    }
    #endif

    /// The value as `JSONSerialization` writes it.
    var json: Any {
        switch self {
        case .string(let text): text
        case .int(let number): number
        case .double(let number): number
        case .bool(let flag): flag
        case .list(let values): values.map(\.json)
        case .object(let fields): fields.mapValues(\.json)
        case .null: NSNull()
        }
    }

    /// The value, where it was written as text.
    var text: String? {
        if case .string(let text) = self { text } else { nil }
    }

    /// The value, where it was written as a whole number.
    var whole: Int? {
        if case .int(let number) = self { number } else { nil }
    }

    /// The field of an object, nil for one it has not and for a value that is no object.
    subscript(field: String) -> ScalarValue? {
        if case .object(let fields) = self { fields[field] } else { nil }
    }

    /// The JSON type it was written as: `string`, `int`, `double`, `bool`, `list`, `object` or `null`.
    var kind: String {
        switch self {
        case .string: "string"
        case .int: "int"
        case .double: "double"
        case .bool: "bool"
        case .list: "list"
        case .object: "object"
        case .null: "null"
        }
    }
}

extension ScalarValue: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .int(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
}
