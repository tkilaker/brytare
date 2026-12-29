// Tests for the parts that don't need HomeKit. Run with tests/run.sh.
// `core-tests` runs the checks, `core-tests serve <socket>` answers like the app, with a made-up home.
import Foundation

func uuid(_ short: String) -> String { String(repeating: "0", count: 8 - short.count) + short + Policy.appleSuffix }

func part(_ short: String, _ name: String, _ values: [(String, JSONValue, String?)], accessory: Protection) -> Part {
    let k = Policy.service(type: uuid(short))
    return Part(id: UUID().uuidString, name: name, kind: k.name, protection: k.protection, values: values.map {
        Value(name: $0.0, value: $0.1, unit: $0.2, min: $0.0 == "color-temperature" ? 153 : 0,
              max: ["hue": 360, "color-temperature": 454][$0.0] ?? 100, settable: Policy.maySet($0.0, part: k.protection, accessory: accessory),
              fresh: $0.0 != "battery")
    })
}

func thing(_ name: String, _ room: String, reachable: Bool = true,
           _ parts: [(String, [(String, JSONValue, String?)])]) -> Accessory {
    let whole = Policy.accessory(parts.map { Policy.service(type: uuid($0.0)).protection })
    return Accessory(id: UUID().uuidString, name: name, room: room, category: "Test", maker: "Test", model: nil,
                     reachable: reachable, protection: whole,
                     parts: parts.map { part($0.0, name, $0.1, accessory: whole) })
}

func madeUpHome() -> Snapshot {
    let bulbs = [1, 2].map { _ in
        thing("Globe E27", "Bedroom", [("43", [("on", .bool(false), nil), ("brightness", .number(65), "percentage"),
                                             ("color-temperature", .number(400), nil)])])
    }
    return Snapshot(readAt: Date(), homes: [Home(id: UUID().uuidString, name: "Test Home", primary: true, rooms: ["Hallway", "Café", "Bedroom"],
        accessories: bulbs + [
            thing("Socket", "Hallway", [("47", [("on", .bool(false), nil)])]),
            thing("Broken", "Hallway", reachable: false, [("43", [("on", .bool(false), nil)])]),
            thing("Color Lamp", "Hallway", [("43", [("on", .bool(true), nil), ("hue", .number(0), "arcdegrees"),
                                                ("saturation", .number(0), "percentage")])]),
            thing("Ceiling Lamp", "Café", [("43", [("on", .bool(true), nil), ("brightness", .number(40), "percentage")])]),
            thing("Ceiling Lamp", "Hallway", [("43", [("on", .bool(false), nil)])]),
            thing("Front Door", "Hallway", [("45", [("lock-state", .number(1), nil), ("target-lock-state", .number(1), nil)]),
                                        ("96", [("battery", .number(80), "percentage")])]),
            thing("Radiator", "Café", [("4A", [("temperature", .number(20.5), "celsius"), ("target-temperature", .number(21), "celsius")])]),
            thing("Alarm", "Hallway", [("7E", [("alarm-state", .number(3), nil)]), ("49", [("on", .bool(false), nil)])]),
            thing("Window\u{1B}[2J", "Café", reachable: false, [("80", [("contact", .none, nil)])]),
        ],
        groups: [Group(id: "G", name: "Twin Lamp", parts: bulbs.map { $0.parts[0].id })],
        scenes: [Scene(id: "1", name: "Good Night", actions: 3, protection: Policy.scene([.controllable, .locked, .controllable])),
                 Scene(id: "2", name: "Movie", actions: 1, protection: Policy.scene([.controllable])),
                 Scene(id: "3", name: "Empty", actions: 0, protection: Policy.scene([]))],
        automations: [Automation(id: "1", name: "Evening", enabled: true, kind: "timer", scenes: ["Movie"])])])
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "serve" {
    var snapshot = madeUpHome()
    let turn = DispatchQueue(label: "one request at a time")
    /// Changes the made-up home the way the app changes the real one: only after asking Control.
    func set(_ request: Request) -> Data {
        guard let a = snapshot.homes[0].accessories.firstIndex(where: { $0.parts.contains { $0.id == request.part } }) else {
            return Wire.encode(Failure(error: "not-found", message: "no such id"))
        }
        let accessory = snapshot.homes[0].accessories[a], changes = request.changes ?? []
        if let no = Control.refusal(changes, part: request.part, in: accessory) { return Wire.encode(no) }
        let p = accessory.parts.firstIndex { $0.id == request.part }!
        for change in changes {
            let v = accessory.parts[p].values.firstIndex { $0.name == change.name }!
            snapshot.homes[0].accessories[a].parts[p].values[v].value = change.to
        }
        return Wire.encode(snapshot.homes[0].accessories[a].parts[p])
    }
    let server = SocketServer(path: CommandLine.arguments[2]) { request, answer in turn.sync {
        switch request.command {
        case "set": answer(set(request))
        case "run":
            guard let scene = snapshot.homes[0].scenes.first(where: { $0.id == request.scene }) else {
                return answer(Wire.encode(Failure(error: "not-found", message: "no such id")))
            }
            answer(Control.refusal(scene).map { Wire.encode($0) } ?? Wire.encode(scene))
        case "status": answer(Wire.encode(Status(version: "test", access: "allowed", loaded: true, homes: 1, accessories: 6)))
        case "snapshot": answer(Wire.encode(snapshot))
        case "big": answer(Wire.encode(Failure(error: "big", message: String(repeating: "å", count: 2_000_000))))
        default: answer(Wire.encode(Failure(error: "unknown-command", message: "no")))
        }
    } }
    do { try server.start() } catch { print("start failed: \(error)"); exit(1) }
    print("ready"); fflush(stdout)
    while true { sleep(60) }
}

var failed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) { if !ok { failed += 1; print("FAILED line \(line): \(what)") } }
func protection(_ short: String) -> Protection { Policy.service(type: uuid(short)).protection }

for locked in ["45", "44", "DA", "260", "266", "7E", "41", "81", "8B", "D0", "CF", "D7", "4A", "BC", "110", "21A"] {
    check(protection(locked) == .locked, "\(locked) must be locked")
    for other in ["43", "47", "49", "8A", "96"] {
        check(Policy.accessory([protection(other), protection(locked)]) == .locked, "\(locked) with \(other) must lock the whole thing")
    }
}
for free in ["43", "47", "49", "8C"] { check(protection(free) == .controllable, "\(free) should be controllable") }
check(protection("8A") == .readOnly, "a sensor is read-only")
check(protection("999") == .unknown, "an Apple type not in the table is unknown")
check(Policy.service(type: "E863F007-079E-48FF-8F27-9C2605A29F52").protection == .unknown, "a maker's own type is unknown")
check(Policy.service(type: "").protection == .unknown, "no type is unknown")
check(Policy.shortID("00000000" + Policy.appleSuffix) == nil, "zero is no type")
check(Policy.service(type: uuid("45").lowercased()).protection == .locked, "small letters give the same answer")
check(Policy.service(type: uuid("47"), associatedType: uuid("43")).protection == .controllable, "socket shown as a lamp")
check(Policy.service(type: uuid("47"), associatedType: uuid("BC")).protection == .locked, "socket shown as a heater")
check(Policy.service(type: uuid("47"), associatedType: "nonsense").protection == .unknown, "socket shown as something unknown")
check(Policy.service(type: uuid("49"), characteristics: [uuid("25"), uuid("1E")]).protection == .locked, "switch that carries a lock")
check(Policy.service(type: uuid("40"), characteristics: [uuid("25"), uuid("35")]).protection == .locked, "fan that carries heating")
check(Policy.accessory([.controllable, .unknown]) == .controllable, "a maker's own part doesn't stop a lamp")
check(Policy.accessory([.unknown, .readOnly]) == .unknown, "unknown and a sensor is unknown")
check(Policy.accessory([]) == .unknown, "nothing known is unknown")
check(Policy.scene([.controllable, .controllable]) == .controllable, "a scene with lamps only")
check(Policy.scene([.controllable, .locked]) == .locked, "a scene with a lock")
check(Policy.scene([.controllable, nil]) == .unknown, "a scene with an action that can't be read")
check(Policy.scene([.controllable, .readOnly]) == .unknown, "a scene that sets a sensor")
check(Policy.scene([]) == .unknown, "an empty scene")
check(Policy.action("on", part: .unknown, accessory: .controllable) == .unknown, "a scene that sets a maker's own part")
check(Policy.action("on", part: .controllable, accessory: .controllable) == .controllable, "a scene that turns on a lamp")
check(Policy.action("on", part: .controllable, accessory: .locked) == .locked, "a scene that sets the switch on an alarm")
check(Policy.action("target-lock-state", part: .locked, accessory: .locked) == .locked, "a scene that opens a lock")
check(Policy.action(nil, part: .controllable, accessory: .controllable) == .unknown, "a scene that sets an unknown value on a lamp")
check(Policy.action("target-temperature", part: .controllable, accessory: .controllable) == .unknown, "a scene that sets heat")

// Control: every service in the table, asked for every value it could carry, also when Apple Home calls it settable.
for (short, kind) in Policy.services {
    for name in Set(Policy.values.values).union(["made-up"]) {
        var a = thing("X", "Y", [(short, [(name, .number(0), nil)])])
        a.parts[0].values[0].settable = true
        let to: JSONValue = Policy.yesOrNo.contains(name) ? .bool(true) : .number(1)
        a.parts[0].values[0].min = 0
        let allowed = Control.refusal([Change(name: name, to: to)], part: a.parts[0].id, in: a) == nil
        check(allowed == (kind.protection == .controllable && Policy.settable.contains(name)), "\(kind.name), \(name): \(allowed)")
    }
}
let alarm = thing("Alarm", "Hallway", [("7E", [("alarm-state", .number(3), nil)]), ("49", [("on", .bool(false), nil)])])
check(Control.refusal([Change(name: "on", to: .bool(true))], part: alarm.parts[1].id, in: alarm)?.error == "refused", "the switch on an alarm")
let bulb = thing("L", "R", [("43", [("on", .bool(false), nil), ("brightness", .number(1), nil)])]), bulbID = bulb.parts[0].id
func refused(_ name: String, _ to: JSONValue) -> String? { Control.refusal([Change(name: name, to: to)], part: bulbID, in: bulb)?.error }
check(refused("brightness", .number(100)) == nil && refused("brightness", .number(101)) == "bad-value", "the level has a limit")
check(refused("brightness", .number(-1)) == "bad-value" && refused("brightness", .number(.nan)) == "bad-value", "no odd levels")
check(refused("on", .number(1)) == "bad-value" && refused("on", .text("yes")) == "bad-value", "on is yes or no")
check(Control.refusal([], part: bulbID, in: bulb) != nil, "nothing to do")
check(Control.refusal([Change(name: "on", to: .bool(true)), Change(name: "target-lock-state", to: .number(0))], part: bulbID, in: bulb)?
    .error == "refused", "one bad change stops all of them")
for (p, ok) in [(Protection.controllable, true), (.locked, false), (.unknown, false), (.readOnly, false)] {
    check((Control.refusal(Scene(id: "", name: "", actions: 1, protection: p)) == nil) == ok, "scene \(p.rawValue)")
}
check(Control.refusal(Scene(id: "", name: "", actions: 0, protection: .controllable)) != nil, "an empty scene is not run")
check(Policy.maySet("on", part: .controllable, accessory: .controllable), "a lamp can be switched")
check(!Policy.maySet("on", part: .controllable, accessory: .locked), "not the switch on an alarm")
check(!Policy.maySet("on", part: .unknown, accessory: .controllable), "not an unknown part")
for name in Policy.settable { check(!["target-lock-state", "target-door-state", "target-alarm-state", "target-temperature",
    "target-heating-state", "target-heater-state"].contains(name), "\(name) must never be settable") }
check(Set(Policy.settable).isSubset(of: Set(Policy.values.values)), "every settable value has a name in the table")
check(Policy.hiddenServices.isDisjoint(with: Policy.services.keys), "a type is either hidden or in the table")
let round = try! JSONDecoder().decode([JSONValue].self, from: Wire.encode([JSONValue.bool(true), .number(1), .number(20.5), .text("å"), .none]))
check(round == [.bool(true), .number(1), .number(20.5), .text("å"), .none], "values survive JSON")
check(String(decoding: Wire.encode([JSONValue.number(.nan)]), as: UTF8.self) == "[null]", "a value that isn't a number")
print(failed == 0 ? "core: all checks passed" : "core: \(failed) failed")
exit(failed == 0 ? 0 : 1)
