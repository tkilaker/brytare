import Foundation
import HomeKit

/// The only code that changes anything: it sets values on a lamp or socket, and runs a scene that already exists.
/// Nothing here adds, edits or removes accessories, scenes or automations. `tests/run.sh` fails if that appears.
extension HomeReader {
    func set(_ request: Request) async -> Data {
        guard let homes = await homesToChange() else { return Wire.encode(noHome.failure) }
        guard let service = homes.flatMap(\.accessories).flatMap(\.services)
                .first(where: { $0.uniqueIdentifier.uuidString == request.part }),
              let accessory = service.accessory else {
            return Wire.encode(Failure(error: "not-found", message: "Apple Home has nothing with that id."))
        }
        let changes = request.changes ?? []
        if let no = Control.refusal(changes, part: request.part, in: describe(accessory)) { return Wire.encode(no) }

        for change in changes {
            guard let c = service.characteristics.first(where: { Policy.valueName($0.characteristicType) == change.name }),
                  let value = number(change.to, for: c) else {
                return Wire.encode(Failure(error: "bad-value", message: "\(change.name) can't be set."))
            }
            let problem = await limited(seconds: 10) { done in c.writeValue(value) { done($0) } }
            if let problem { return Wire.encode(failure(problem, "\(accessory.name), \(change.name)")) }
        }
        await refresh(service)
        guard let part = describe(accessory).parts.first(where: { $0.id == request.part }) else {
            return Wire.encode(Failure(error: "not-found", message: "\(accessory.name) disappeared from Apple Home."))
        }
        return Wire.encode(part)
    }

    func run(_ request: Request) async -> Data {
        guard let homes = await homesToChange() else { return Wire.encode(noHome.failure) }
        for home in homes {
            guard let scene = home.actionSets.first(where: { $0.uniqueIdentifier.uuidString == request.scene }) else { continue }
            let described = describe(scene)
            if let no = Control.refusal(described) { return Wire.encode(no) }
            let problem = await limited(seconds: 30) { done in home.executeActionSet(scene) { done($0) } }
            if let problem { return Wire.encode(failure(problem, "The scene \(scene.name)")) }
            return Wire.encode(described)
        }
        return Wire.encode(Failure(error: "not-found", message: "Apple Home has no scene with that id."))
    }

    private func number(_ value: JSONValue, for c: HMCharacteristic) -> NSNumber? {
        switch value {
        case .bool(let b): return NSNumber(value: b)
        case .number(let n):
            return c.metadata?.format == HMCharacteristicMetadataFormatFloat ? NSNumber(value: n) : NSNumber(value: Int(n.rounded()))
        default: return nil
        }
    }

    private enum Problem { case home(Error), silent }

    private func failure(_ problem: Problem, _ what: String) -> Failure {
        switch problem {
        case .home(let error):
            return Failure(error: "failed", message: "\(what): Apple Home said no (\((error as NSError).code), \(error.localizedDescription)).")
        case .silent:
            return Failure(error: "failed", message: "\(what): no answer in time. It may have changed anyway, so check.")
        }
    }

    /// HomeKit sometimes never calls back, so every change has its own limit.
    private func limited(seconds: Double, _ start: (@escaping (Error?) -> Void) -> Void) async -> Problem? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Problem?, Never>) in
            let once = Once(continuation)
            start { error in DispatchQueue.main.async { once.finish(error.map { .home($0) }) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { once.finish(.silent) }
        }
    }
}
