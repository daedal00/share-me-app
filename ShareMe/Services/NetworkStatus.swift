import Foundation
import Network

/// Whether the phone has a connection, so nothing is tried without one and waiting posts are read when it returns.
@MainActor
final class NetworkStatus {
    private(set) var isOnline: Bool
    var onReturn: () -> Void = {}
    /// Either way.
    var onChange: () -> Void = {}
    private let monitor = NWPathMonitor()

    /// Assumes a connection until the system says otherwise, a moment after launch.
    init() {
        isOnline = true
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor [weak self] in self?.update(online) }
        }
        monitor.start(queue: DispatchQueue(label: "NetworkStatus"))
    }

    /// For tests: changes only through `update`.
    init(isOnline: Bool) {
        self.isOnline = isOnline
    }

    func update(_ online: Bool) {
        let returned = online && !isOnline, changed = online != isOnline
        isOnline = online
        if changed { onChange() }
        if returned { onReturn() }
    }
}
