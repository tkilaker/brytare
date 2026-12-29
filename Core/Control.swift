import Foundation

/// Says no to a wanted change, or nothing if it is allowed. The app asks this right before every change, with
/// what Apple Home says at that moment, so a request that goes around the `hem` command meets the same lock.
enum Control {
    static func refusal(_ changes: [Change], part id: String?, in accessory: Accessory) -> Failure? {
        guard let part = accessory.parts.first(where: { $0.id == id }) else {
            return Failure(error: "not-found", message: "\(accessory.name) has no such part.")
        }
        guard !changes.isEmpty, changes.count <= 5 else {
            return Failure(error: "bad-value", message: "Give one to five changes.")
        }
        for change in changes {
            guard Policy.maySet(change.name, part: part.protection, accessory: accessory.protection),
                  let value = part.values.first(where: { $0.name == change.name }), value.settable else {
                return Failure(error: "refused", message: "Brytare does not allow changing \(change.name) on "
                    + "\(accessory.name) (\(accessory.protection.rawValue)). Nothing was changed.")
            }
            switch change.to {
            case .bool where Policy.yesOrNo.contains(change.name): continue
            case .number(let n) where !Policy.yesOrNo.contains(change.name):
                guard let min = value.min, let max = value.max, n >= min, n <= max else {
                    return Failure(error: "bad-value", message: "\(change.name) must be from \(value.min ?? 0) to \(value.max ?? 0).")
                }
            default: return Failure(error: "bad-value", message: "Wrong kind of value for \(change.name).")
            }
        }
        guard accessory.reachable else {
            return Failure(error: "no-contact", message: "Apple Home has no contact with \(accessory.name).")
        }
        return nil
    }

    static func refusal(_ scene: Scene) -> Failure? {
        if scene.actions == 0 { return Failure(error: "refused", message: "The scene \(scene.name) is empty.") }
        if scene.protection == .controllable { return nil }
        return Failure(error: "refused", message: "Brytare does not allow the scene \(scene.name): it contains something "
            + "\(scene.protection.rawValue). Nothing was changed.")
    }
}
