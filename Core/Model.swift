import Foundation

/// What the app answers with. The command `hem` reads exactly this, as JSON.
struct Snapshot: Codable {
    var readAt: Date
    var homes: [Home]
}

struct Home: Codable {
    var id: String
    var name: String
    var primary: Bool
    var rooms: [String]
    var accessories: [Accessory]
    var groups: [Group]
    var scenes: [Scene]
    var automations: [Automation]
}

/// Lamps that the Home app shows as one, for example two bulbs in the same fixture.
struct Group: Codable {
    var id: String
    var name: String
    var parts: [String]
}

struct Accessory: Codable {
    var id: String
    var name: String
    var room: String
    var category: String
    var maker: String?
    var model: String?
    var reachable: Bool
    var protection: Protection
    var parts: [Part]
}

struct Part: Codable {
    var id: String
    var name: String
    var kind: String
    var protection: Protection
    var values: [Value]
}

struct Value: Codable {
    var name: String
    var value: JSONValue
    var unit: String?
    var min: Double?
    var max: Double?
    var settable: Bool
    /// true: just read from the accessory. false: the last value Apple Home remembers, which can be old.
    var fresh: Bool
}

struct Scene: Codable {
    var id: String
    var name: String
    var actions: Int
    var protection: Protection
}

struct Automation: Codable {
    var id: String
    var name: String
    var enabled: Bool
    var kind: String
    var scenes: [String]
    /// What starts it, for example which button and which kind of press.
    var when: [String] = []
    /// true: it also has conditions, such as a time of day, which are not described here.
    var conditions = false
    /// What it does by itself, outside the named scenes.
    var own: [String] = []
}

/// What happened while the app listened.
struct Heard: Codable {
    var buttons: Int        // how many buttons it could listen to
    var others: Int         // and how many other values
    var failed: [String]    // buttons it could not listen to
    var events: [Event]
}

struct Event: Codable {
    var at: Date
    var what: String
}

struct Status: Codable {
    var version: String
    var access: String      // allowed, denied, restricted, not-asked
    var loaded: Bool
    var homes: Int
    var accessories: Int
}

enum JSONValue: Codable, Equatable {
    case bool(Bool), number(Double), text(String), none

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .none }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else { self = .text(try c.decode(String.self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let b): try c.encode(b)
        case .number(let n) where n == n.rounded() && abs(n) < 1e15: try c.encode(Int64(n))
        case .number(let n) where n.isFinite: try c.encode(n)
        case .number, .none: try c.encodeNil()
        case .text(let s): try c.encode(s)
        }
    }
}

struct Request: Codable {
    var command: String     // status, snapshot, listen, set, run
    var fresh: Bool?
    var part: String?       // set: the id of the lamp or socket
    var changes: [Change]?  // set: done in this order
    var scene: String?      // run: the id of the scene
    var seconds: Double?    // listen: how long to wait for a button
}

struct Change: Codable {
    var name: String
    var to: JSONValue
}

struct Failure: Codable {
    var error: String
    var message: String
}

enum Wire {
    static func encode<T: Encodable>(_ value: T) -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        // Every type here is made of plain values, so this can't fail in practice.
        return (try? e.encode(value)) ?? Data(#"{"error":"internal","message":"could not encode the answer"}"#.utf8)
    }
}
