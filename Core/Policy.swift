import Foundation

/// The built-in lock. It decides what may ever be controlled, from what a thing *is*, not from a list
/// that can be edited. Nothing outside this file can loosen it: there is no command, setting or file
/// for it, so changing it means changing this code and building the app again.
///
/// Everything that isn't known here is refused.
enum Protection: String, Codable {
    case controllable        // lamps, sockets, blinds, speakers ...
    case readOnly = "read-only"  // sensors: nothing to control
    case locked              // locks, alarms, doors, water, heating, cameras
    case unknown             // not in the table, so refused like `locked`

    /// The strictest of several. `readOnly` never tightens or loosens the others.
    static func strictest(_ all: [Protection]) -> Protection {
        if all.contains(.locked) { return .locked }
        if all.contains(.unknown) { return .unknown }
        if all.contains(.controllable) { return .controllable }
        return all.isEmpty ? .unknown : .readOnly
    }
}

struct Kind {
    let name: String
    let protection: Protection
}

enum Policy {
    /// Apple's identifiers all end the same way, so the table only holds the first part.
    static let appleSuffix = "-0000-1000-8000-0026BB765291"

    static func shortID(_ uuid: String) -> String? {
        let u = uuid.uppercased()
        guard u.count == 36, u.hasSuffix(appleSuffix) else { return nil }
        let short = u.prefix(8).drop { $0 == "0" }
        return short.isEmpty ? nil : String(short)
    }

    // MARK: Services (what a thing is)

    static let services: [String: Kind] = [
        "43": Kind(name: "light", protection: .controllable),
        "47": Kind(name: "outlet", protection: .controllable),
        "49": Kind(name: "switch", protection: .controllable),
        "40": Kind(name: "fan", protection: .controllable),
        "B7": Kind(name: "fan", protection: .controllable),
        "BB": Kind(name: "air-purifier", protection: .controllable),
        "BD": Kind(name: "humidifier", protection: .controllable),
        "8C": Kind(name: "blind", protection: .controllable),
        "B9": Kind(name: "slats", protection: .controllable),
        "D8": Kind(name: "tv", protection: .controllable),
        "113": Kind(name: "speaker", protection: .controllable),
        "228": Kind(name: "speaker", protection: .controllable),

        "45": Kind(name: "lock", protection: .locked),
        "44": Kind(name: "lock-management", protection: .locked),
        "DA": Kind(name: "access-control", protection: .locked),
        "260": Kind(name: "access-code", protection: .locked),
        "266": Kind(name: "nfc-access", protection: .locked),
        "7E": Kind(name: "alarm", protection: .locked),
        "41": Kind(name: "garage-door", protection: .locked),
        "81": Kind(name: "door", protection: .locked),
        "8B": Kind(name: "window", protection: .locked),
        "D0": Kind(name: "valve", protection: .locked),
        "CF": Kind(name: "irrigation", protection: .locked),
        "D7": Kind(name: "faucet", protection: .locked),
        "4A": Kind(name: "thermostat", protection: .locked),
        "BC": Kind(name: "heater-cooler", protection: .locked),
        "110": Kind(name: "camera", protection: .locked),
        "111": Kind(name: "camera", protection: .locked),
        "21A": Kind(name: "camera-mode", protection: .locked),
        "204": Kind(name: "camera-recording", protection: .locked),
        "20A": Kind(name: "router", protection: .locked),
        "20F": Kind(name: "router", protection: .locked),

        "8A": Kind(name: "temperature", protection: .readOnly),
        "82": Kind(name: "humidity", protection: .readOnly),
        "84": Kind(name: "light-level", protection: .readOnly),
        "85": Kind(name: "motion", protection: .readOnly),
        "86": Kind(name: "occupancy", protection: .readOnly),
        "80": Kind(name: "contact", protection: .readOnly),
        "87": Kind(name: "smoke", protection: .readOnly),
        "83": Kind(name: "leak", protection: .readOnly),
        "7F": Kind(name: "carbon-monoxide", protection: .readOnly),
        "97": Kind(name: "carbon-dioxide", protection: .readOnly),
        "8D": Kind(name: "air-quality", protection: .readOnly),
        "96": Kind(name: "battery", protection: .readOnly),
        "BA": Kind(name: "filter", protection: .readOnly),
        "89": Kind(name: "button", protection: .readOnly),
        "121": Kind(name: "doorbell", protection: .readOnly),
        "112": Kind(name: "microphone", protection: .readOnly),
        "D9": Kind(name: "tv-input", protection: .readOnly),
    ]

    /// Housekeeping that every accessory carries. Left out of lists and never controllable.
    static let hiddenServices: Set<String> = [
        "3E", "55", "A2", "CC", "56", "62", "99", "122", "125", "127", "129", "133", "203", "221",
        "22A", "236", "237", "239", "253", "267", "26A", "270", "701",
    ]

    // MARK: Characteristics (what can be read, and later set, on a thing)

    /// Values worth showing. Anything else is counted but not shown.
    static let values: [String: String] = [
        "25": "on", "8": "brightness", "13": "hue", "2F": "saturation", "CE": "color-temperature",
        "B0": "active", "29": "speed", "28": "direction", "B6": "swing", "26": "in-use", "D2": "in-use",
        "6D": "position", "7C": "target-position", "72": "movement",
        "1D": "lock-state", "1E": "target-lock-state", "E": "door-state", "32": "target-door-state",
        "24": "obstruction", "66": "alarm-state", "67": "target-alarm-state",
        "11": "temperature", "35": "target-temperature", "F": "heating-state", "33": "target-heating-state",
        "B1": "heater-state", "B2": "target-heater-state", "D": "cooling-threshold", "12": "heating-threshold",
        "10": "humidity", "34": "target-humidity", "6B": "light-level", "22": "motion", "71": "occupancy",
        "6A": "contact", "76": "smoke", "70": "leak", "69": "carbon-monoxide", "92": "carbon-dioxide",
        "93": "carbon-dioxide-level", "95": "air-quality", "C6": "pm2.5", "C7": "pm10", "C8": "voc",
        "68": "battery", "79": "low-battery", "8F": "charging", "77": "fault", "7A": "tampered",
        "AB": "filter-life", "AC": "filter-change", "119": "volume", "11A": "mute", "E7": "input",
        "A9": "purifier-state", "A8": "target-purifier-state", "B3": "humidifier-state",
        "B4": "target-humidifier-state", "D4": "remaining-time", "21B": "camera-on", "CB": "button",
    ]

    /// The only values that may be set, by the command or by a scene.
    static let settable: Set<String> = [
        "on", "brightness", "hue", "saturation", "color-temperature", "active", "speed", "direction",
        "swing", "target-position", "target-purifier-state", "target-humidifier-state", "target-humidity",
        "volume", "mute", "input",
    ]

    /// Settable values that are yes or no. The others are numbers.
    static let yesOrNo: Set<String> = ["on", "mute"]

    /// Values that give away something sensitive even if the service around them looks harmless.
    static let lockedCharacteristics: Set<String> = [
        "19", "1E", "32", "67", "33", "35", "B2", "D", "12", "D3", "262", "264", "E5", "21B",
    ]

    // MARK: Decisions

    static func service(type: String, associatedType: String? = nil, characteristics: [String] = []) -> Kind {
        guard let short = shortID(type) else { return Kind(name: "other", protection: .unknown) }
        if hiddenServices.contains(short) { return Kind(name: "housekeeping", protection: .readOnly) }
        guard let kind = services[short] else { return Kind(name: "other-\(short)", protection: .unknown) }
        guard kind.protection == .controllable else { return kind }

        // A socket or switch can be marked in Apple Home as something else, for example a heater.
        if let associatedType {
            let associated = shortID(associatedType).flatMap { services[$0] }
            if associated?.protection != .controllable {
                return Kind(name: kind.name, protection: associated?.protection == .locked ? .locked : .unknown)
            }
        }
        if characteristics.contains(where: { shortID($0).map(lockedCharacteristics.contains) ?? false }) {
            return Kind(name: kind.name, protection: .locked)
        }
        return kind
    }

    static func isHidden(type: String) -> Bool { shortID(type).map(hiddenServices.contains) ?? false }

    /// One sensitive part locks the whole accessory: an alarm panel that also shows a plain switch stays locked.
    /// An unknown part doesn't, because many ordinary lamps carry one of the maker's own. It just can't be
    /// controlled itself.
    static func accessory(_ parts: [Protection]) -> Protection {
        for p in [Protection.locked, .controllable, .unknown] where parts.contains(p) { return p }
        return parts.isEmpty ? .unknown : .readOnly
    }

    /// One action in a scene: the part it changes and the accessory around it must be free, and the value known.
    static func action(_ value: String?, part: Protection, accessory: Protection) -> Protection {
        let strictest = Protection.strictest([part, accessory])
        guard strictest == .controllable, let value, settable.contains(value) else {
            return strictest == .controllable ? .unknown : strictest
        }
        return .controllable
    }

    /// A scene is only as free as its strictest action. `nil` means an action that can't be read.
    /// An empty scene has nothing to run and counts as unknown.
    static func scene(_ actions: [Protection?]) -> Protection {
        // A scene that "sets" a sensor makes no sense, so treat it as unknown rather than harmless.
        .strictest(actions.map { $0 == .readOnly ? .unknown : ($0 ?? .unknown) })
    }

    static func valueName(_ type: String) -> String? { shortID(type).flatMap { values[$0] } }

    static func maySet(_ value: String, part: Protection, accessory: Protection) -> Bool {
        part == .controllable && accessory == .controllable && settable.contains(value)
    }
}
