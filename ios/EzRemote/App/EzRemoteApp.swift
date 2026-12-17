import SwiftUI
import UIKit

@main
struct EzRemoteApp: App {
    @StateObject private var store = DeviceStore()
    @StateObject private var router = Router()

    init() {
        let title = UIFont(name: "BeVietnamPro-SemiBold", size: 17) ?? .boldSystemFont(ofSize: 17)
        let large = UIFont(name: "BeVietnamPro-SemiBold", size: 32) ?? .boldSystemFont(ofSize: 32)
        UINavigationBar.appearance().titleTextAttributes = [.font: title]
        UINavigationBar.appearance().largeTitleTextAttributes = [.font: large]
    }

    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $router.path) {
                HomeView()
                    .navigationDestination(for: Route.self) { route in
                        switch route {
                        case .addChooser: AddChooserView()
                        case .atvAdd: AtvAddView()
                        case .webosAdd: WebOsAddView()
                        case .remote(let device):
                            switch device.kind {
                            case .atv: AtvRemoteView(device: device)
                            case .webos: WebOsRemoteView(device: device)
                            }
                        }
                    }
            }
            .environmentObject(store)
            .environmentObject(router)
            .tint(Color(hex: 0x2F5BEA))
        }
    }
}

enum Route: Hashable {
    case addChooser, atvAdd, webosAdd
    case remote(NetDevice)
}

@MainActor
final class Router: ObservableObject {
    @Published var path: [Route] = []

    func push(_ route: Route) { path.append(route) }

    /// Replaces the stack, e.g. after pairing: home, then the new remote.
    func reset(to routes: [Route]) { path = routes }
}
