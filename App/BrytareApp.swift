import UIKit
import HomeKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    let reader = HomeReader()
    private var server: SocketServer?
    private var activity: NSObjectProtocol?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Without this the system pauses an app with no visible window. The Mac may still sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Answers the hem command")
        return true
    }

    /// Called when the window exists.
    func startServices() {
        reader.start()
        guard server == nil else { return }
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Brytare")
        let reader = self.reader
        let s = SocketServer(path: folder.appendingPathComponent("hem.sock").path) { request, answer in
            Task { @MainActor in answer(await Self.answer(request, reader)) }
        }
        do {
            try s.start()
            server = s
        } catch SocketServer.StartError.alreadyRunning {
            exit(0)
        } catch {
            NSLog("Brytare: could not open the socket: %@", String(describing: error))
        }
    }

    /// Every command there is.
    @MainActor
    private static func answer(_ request: Request, _ reader: HomeReader) async -> Data {
        switch request.command {
        case "status":
            return Wire.encode(reader.status)
        case "snapshot":
            switch await reader.snapshot(fresh: request.fresh ?? true) {
            case .success(let snapshot): return Wire.encode(snapshot)
            case .failure(let error): return Wire.encode(error.failure)
            }
        case "listen":
            switch await reader.listen(seconds: request.seconds ?? 60) {
            case .success(let heard): return Wire.encode(heard)
            case .failure(let error): return Wire.encode(error.failure)
            }
        case "set": return await reader.set(request)
        case "run": return await reader.run(request)
        default:
            return Wire.encode(Failure(error: "unknown-command", message: "There is only status, snapshot, listen, set and run."))
        }
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let label = UILabel()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene,
              let app = UIApplication.shared.delegate as? AppDelegate else { return }
        let size = CGSize(width: 380, height: 150)
        windowScene.sizeRestrictions?.minimumSize = size
        windowScene.sizeRestrictions?.maximumSize = size
        windowScene.title = "Brytare"

        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .preferredFont(forTextStyle: .body)
        label.translatesAutoresizingMaskIntoConstraints = false
        let controller = UIViewController()
        controller.view.backgroundColor = .systemBackground
        controller.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerYAnchor.constraint(equalTo: controller.view.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -24),
        ])
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        self.window = window

        app.reader.onChange = { [weak self, weak app] in
            guard let self, let app else { return }
            self.show(app.reader.status)
        }
        show(app.reader.status)
        app.startServices()
    }

    private func show(_ status: Status) {
        switch status.access {
        case "allowed" where status.loaded:
            label.text = "Brytare is connected to Apple Home.\nHomes: \(status.homes), accessories: \(status.accessories).\n"
                + "Locks, alarms, doors, heating and water are off limits."
        case "allowed", "not-asked":
            label.text = "Waiting for Apple Home …"
        default:
            label.text = "Brytare may not use Apple Home.\nAllow it in System Settings, Privacy & Security, HomeKit."
        }
    }
}
