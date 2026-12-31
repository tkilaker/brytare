import Foundation
import HomeKit

/// Reads Apple Home. Everything that changes something is in HomeWriter.swift.
@MainActor
final class HomeReader: NSObject, HMHomeManagerDelegate, HMAccessoryDelegate {
    private var manager: HMHomeManager?
    private var loaded = false
    /// Characteristics that answered in the latest fresh read.
    private var answered: Set<UUID> = []
    private var heard: [Event] = []
    private var pressed = false
    var onChange: (() -> Void)?

    /// Call only when a window scene exists. Since macOS 26.4 the system ends the app if Home access is
    /// requested before there is a window to show the question in.
    func start() {
        guard manager == nil else { return }
        let m = HMHomeManager()
        m.delegate = self
        manager = m
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in
            self.loaded = true
            self.onChange?()
        }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in self.onChange?() }
    }

    // MARK: Status

    var status: Status {
        let homes = manager?.homes ?? []
        return Status(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
                      access: access, loaded: loaded, homes: homes.count,
                      accessories: homes.reduce(0) { $0 + $1.accessories.count })
    }

    private var access: String {
        guard let status = manager?.authorizationStatus, status.contains(.determined) else { return "not-asked" }
        if status.contains(.restricted) { return "restricted" }
        return status.contains(.authorized) ? "allowed" : "denied"
    }

    // MARK: Reading

    /// Homes arrive a little after start, and accessories can arrive after the homes.
    private func waitUntilLoaded(seconds: Double) async {
        let deadline = Date().addingTimeInterval(seconds)
        let settle = Date().addingTimeInterval(min(seconds, 5))
        while Date() < deadline {
            if access == "denied" || access == "restricted" { return }
            let homes = manager?.homes ?? []
            if loaded, homes.contains(where: { !$0.accessories.isEmpty }) || Date() > settle { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }

    /// The homes, or nothing if they can't be reached yet. `noHome` says why.
    func homesToChange() async -> [HMHome]? {
        await waitUntilLoaded(seconds: 15)
        return access == "allowed" && loaded ? manager?.homes : nil
    }

    var noHome: HomeError { access == "allowed" ? .notLoaded : .noAccess(access) }

    func snapshot(fresh: Bool) async -> Result<Snapshot, HomeError> {
        await waitUntilLoaded(seconds: 15)
        guard access == "allowed" else { return .failure(.noAccess(access)) }
        guard loaded, let manager else { return .failure(.notLoaded) }
        answered = []
        if fresh { await readAll(manager.homes.flatMap(\.accessories).filter(\.isReachable)) }
        return .success(Snapshot(readAt: Date(), homes: manager.homes.map(describe)))
    }

    /// Eight accessories at a time, one value at a time within each.
    private func readAll(_ accessories: [HMAccessory]) async {
        var queue = accessories[...]
        await withTaskGroup(of: Void.self) { group in
            for accessory in queue.prefix(8) { group.addTask { await self.read(accessory) } }
            queue = queue.dropFirst(8)
            while await group.next() != nil {
                if let next = queue.popFirst() { group.addTask { await self.read(next) } }
            }
        }
    }

    private func read(_ accessory: HMAccessory) async {
        for service in accessory.services where !Policy.isHidden(type: service.serviceType) {
            for c in service.characteristics
            where Policy.valueName(c.characteristicType) != nil && c.properties.contains(HMCharacteristicPropertyReadable) {
                switch await read(c) {
                case .answered: answered.insert(c.uniqueIdentifier)
                case .refused: continue
                case .silent: return   // don't wait again for every value of a dead accessory
                }
            }
        }
    }

    /// Asks again after a change, so that the answer shows what the lamp says and not what was sent.
    func refresh(_ service: HMService) async {
        for c in service.characteristics
        where Policy.valueName(c.characteristicType) != nil && c.properties.contains(HMCharacteristicPropertyReadable) {
            if await read(c) == .answered { answered.insert(c.uniqueIdentifier) } else { answered.remove(c.uniqueIdentifier) }
        }
    }

    private enum Reading { case answered, refused, silent }

    /// HomeKit sometimes never calls back, so every read has its own limit.
    private func read(_ c: HMCharacteristic) async -> Reading {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            c.readValue { error in
                let result: Reading = error == nil ? .answered : .refused
                DispatchQueue.main.async { once.finish(result) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { once.finish(.silent) }
        }
    }

    /// Only used on the main queue, which is why it is safe to hand to HomeKit's callback.
    final class Once<Answer>: @unchecked Sendable {
        private var continuation: CheckedContinuation<Answer, Never>?
        init(_ c: CheckedContinuation<Answer, Never>) { continuation = c }
        func finish(_ r: Answer) {
            continuation?.resume(returning: r)
            continuation = nil
        }
    }

    // MARK: Listening

    /// Waits for the next press of a remote, and notes what else in the home changes meanwhile.
    /// It asks Apple Home to tell this app about changes, and changes nothing itself.
    func listen(seconds: Double) async -> Result<Heard, HomeError> {
        await waitUntilLoaded(seconds: 15)
        guard access == "allowed" else { return .failure(.noAccess(access)) }
        guard loaded, let manager else { return .failure(.notLoaded) }
        heard = []
        pressed = false
        var subscribed: [HMCharacteristic] = [], buttons = 0, failed: [String] = []
        for accessory in manager.homes.flatMap(\.accessories) where accessory.isReachable {
            accessory.delegate = self
            for c in accessory.services.flatMap(\.characteristics)
            where c.properties.contains(HMCharacteristicPropertySupportsEventNotification) {
                let button = c.characteristicType == HMCharacteristicTypeInputEvent
                guard button || Policy.valueName(c.characteristicType) != nil else { continue }
                if await notify(c, true) == .answered {
                    subscribed.append(c)
                    if button { buttons += 1 }
                } else if button { failed.append(describe(c, nil)) }
            }
        }
        let deadline = Date().addingTimeInterval(min(seconds, 3600))
        while Date() < deadline, !pressed { try? await Task.sleep(nanoseconds: 200_000_000) }
        for c in subscribed { _ = await notify(c, false) }
        return .success(Heard(buttons: buttons, others: subscribed.count - buttons, failed: failed, events: heard))
    }

    private func notify(_ c: HMCharacteristic, _ on: Bool) async -> Reading {
        await withCheckedContinuation { continuation in
            let once = Once(continuation)
            c.enableNotification(on) { error in
                let result: Reading = error == nil ? .answered : .refused
                DispatchQueue.main.async { once.finish(result) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { once.finish(.silent) }
        }
    }

    nonisolated func accessory(_ accessory: HMAccessory, service: HMService, didUpdateValueFor c: HMCharacteristic) {
        Task { @MainActor in
            self.heard.append(Event(at: Date(), what: self.describe(c, c.value)))
            if c.characteristicType == HMCharacteristicTypeInputEvent { self.pressed = true }
        }
    }

    // MARK: From HomeKit's objects to our own

    private func describe(_ home: HMHome) -> Home {
        Home(id: home.uniqueIdentifier.uuidString, name: home.name, primary: home.isPrimary,
             rooms: home.rooms.map(\.name).sorted(),
             accessories: home.accessories.map(describe).sorted { ($0.room, $0.name) < ($1.room, $1.name) },
             groups: home.serviceGroups.map { Group(id: $0.uniqueIdentifier.uuidString, name: $0.name,
                                                    parts: $0.services.map(\.uniqueIdentifier.uuidString)) },
             scenes: home.actionSets.map(describe).sorted { $0.name < $1.name },
             automations: home.triggers.map(describe).sorted { $0.name < $1.name })
    }

    private func kind(_ s: HMService) -> Kind {
        Policy.service(type: s.serviceType, associatedType: s.associatedServiceType,
                       characteristics: s.characteristics.map(\.characteristicType))
    }

    private func protection(_ a: HMAccessory) -> Protection {
        Policy.accessory(a.services.filter { !Policy.isHidden(type: $0.serviceType) }.map { kind($0).protection })
    }

    func describe(_ a: HMAccessory) -> Accessory {
        let whole = protection(a)
        let parts = a.services.filter { !Policy.isHidden(type: $0.serviceType) }.map { s in
            let k = kind(s)
            return Part(id: s.uniqueIdentifier.uuidString, name: s.name, kind: k.name, protection: k.protection,
                        values: s.characteristics.compactMap { describe($0, part: k.protection, accessory: whole) }.sorted { $0.name < $1.name })
        }
        return Accessory(id: a.uniqueIdentifier.uuidString, name: a.name, room: a.room?.name ?? "",
                         category: a.category.localizedDescription, maker: a.manufacturer, model: a.model,
                         reachable: a.isReachable, protection: whole, parts: parts)
    }

    private func describe(_ c: HMCharacteristic, part: Protection, accessory: Protection) -> Value? {
        guard let name = Policy.valueName(c.characteristicType),
              c.properties.contains(HMCharacteristicPropertyReadable) else { return nil }
        let value: JSONValue
        switch c.value {
        case let n as NSNumber:
            value = c.metadata?.format == HMCharacteristicMetadataFormatBool ? .bool(n.boolValue) : .number(n.doubleValue)
        case let s as String: value = .text(s)
        default: value = .none
        }
        return Value(name: name, value: value, unit: c.metadata?.units,
                     min: c.metadata?.minimumValue?.doubleValue, max: c.metadata?.maximumValue?.doubleValue,
                     settable: c.properties.contains(HMCharacteristicPropertyWritable)
                        && Policy.maySet(name, part: part, accessory: accessory),
                     fresh: answered.contains(c.uniqueIdentifier))
    }

    func describe(_ scene: HMActionSet) -> Scene {
        let actions = scene.actions.map { action -> Protection? in
            guard let write = action as? HMCharacteristicWriteAction<NSCopying>,
                  let service = write.characteristic.service, let accessory = service.accessory else { return nil }
            return Policy.action(Policy.valueName(write.characteristic.characteristicType), part: kind(service).protection, accessory: protection(accessory))
        }
        return Scene(id: scene.uniqueIdentifier.uuidString, name: scene.name, actions: actions.count,
                     protection: Policy.scene(actions))
    }

    private func describe(_ t: HMTrigger) -> Automation {
        let kind = t is HMTimerTrigger ? "timer" : t is HMEventTrigger ? "event" : "other"
        let event = t as? HMEventTrigger
        return Automation(id: t.uniqueIdentifier.uuidString, name: t.name, enabled: t.isEnabled, kind: kind,
                          scenes: t.actionSets.map(\.name).sorted(),
                          when: event?.events.map(describe) ?? [],
                          conditions: event?.predicate != nil,
                          own: t.actionSets.filter { $0.actionSetType == HMActionSetTypeTriggerOwned }
                              .flatMap { $0.actions.map(describe) }.sorted())
    }

    private func describe(_ e: HMEvent) -> String {
        guard let e = e as? HMCharacteristicEvent<NSCopying> else { return String(describing: type(of: e)) }
        return describe(e.characteristic, e.triggerValue)
    }

    private func describe(_ a: HMAction) -> String {
        guard let write = a as? HMCharacteristicWriteAction<NSCopying> else { return String(describing: type(of: a)) }
        return describe(write.characteristic, write.targetValue)
    }

    private func describe(_ c: HMCharacteristic, _ value: Any?) -> String {
        if c.characteristicType == HMCharacteristicTypeInputEvent {
            let presses = ["single press", "double press", "long press"]
            let press = (value as? NSNumber).flatMap { presses.indices.contains($0.intValue) ? presses[$0.intValue] : nil }
            let index = c.service?.characteristics.first { $0.characteristicType == HMCharacteristicTypeLabelIndex }?.value as? NSNumber
            return "\(c.service?.accessory?.name ?? "removed accessory"), button \(index?.stringValue ?? "?"), \(press ?? "any press")"
        }
        let name = c.service?.name ?? c.service?.accessory?.name ?? "removed accessory"
        return "\(name): \(Policy.valueName(c.characteristicType) ?? c.localizedDescription) \(value.map { "\($0)" } ?? "any")"
    }
}

enum HomeError: Error {
    case noAccess(String), notLoaded

    var failure: Failure {
        switch self {
        case .noAccess(let state):
            return Failure(error: "no-access", message: "Brytare may not read Apple Home (\(state)). "
                + "System Settings > Privacy & Security > HomeKit > turn on Brytare.")
        case .notLoaded:
            return Failure(error: "not-loaded", message: "Apple Home has not sent any homes yet. Try again in a minute.")
        }
    }
}
