import Foundation
import Combine
import WatchConnectivity
import WatchKit

/// The Watch side of the link: holds the latest `WatchSnapshot` from the iPhone and sends commands back.
@MainActor
final class WatchModel: ObservableObject {
    @Published private(set) var snapshot: WatchSnapshot
    @Published private(set) var phoneReachable = false
    @Published var notice: String?
    /// A lock/unlock or ride command was sent and the phone hasn't reported the result yet.
    @Published private(set) var pending: WatchCommand?

    private let relay = WatchRelay()
    private static let cacheKey = "watch.lastSnapshot"

    init() {
        if let data = UserDefaults.standard.data(forKey: WatchModel.cacheKey),
           let s = try? JSONDecoder().decode(WatchSnapshot.self, from: data) {
            snapshot = s
        } else {
            snapshot = WatchSnapshot()
        }
        relay.onSnapshot = { [weak self] in self?.receive($0) }
        relay.onReachability = { [weak self] in self?.phoneReachable = $0 }
        relay.activate()
    }

    /// The snapshot is older than a minute: the phone app isn't running or the phone is out of range.
    var isStale: Bool { Date().timeIntervalSince(snapshot.updatedAt) > 60 }

    func send(_ command: WatchCommand) {
        guard relay.isReachable else {
            notice = "Can't reach your iPhone"
            WKInterfaceDevice.current().play(.failure)
            return
        }
        pending = command
        notice = nil
        WKInterfaceDevice.current().play(.click)
        relay.send(command) { [weak self] ok in
            guard let self, !ok else { return }
            self.pending = nil
            self.notice = "Can't reach your iPhone"
            WKInterfaceDevice.current().play(.failure)
        }
        // Give up waiting after 8 s; the phone's message (if any) says why.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            if self.pending == command { self.pending = nil }
        }
    }

    func refresh() { if relay.isReachable { relay.send(.refresh, completion: nil) } }

    private func receive(_ s: WatchSnapshot) {
        let old = snapshot
        snapshot = s
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: WatchModel.cacheKey) }
        switch pending {
        case .lock where s.locked == true, .unlock where s.locked == false,
             .startRide where s.recording, .finishRide where !s.recording:
            pending = nil
            WKInterfaceDevice.current().play(.success)
        default: break
        }
        if old.locked != nil, s.locked != nil, old.locked != s.locked, pending == nil {
            WKInterfaceDevice.current().play(.notification)
        }
    }
}

/// WCSession delegate, off the main actor; hops to main for the model.
final class WatchRelay: NSObject, WCSessionDelegate {
    var onSnapshot: ((WatchSnapshot) -> Void)?
    var onReachability: ((Bool) -> Void)?

    var isReachable: Bool { WCSession.default.activationState == .activated && WCSession.default.isReachable }

    func activate() {
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ command: WatchCommand, completion: ((Bool) -> Void)?) {
        WCSession.default.sendMessage(command.message, replyHandler: { _ in
            DispatchQueue.main.async { completion?(true) }
        }, errorHandler: { _ in
            DispatchQueue.main.async { completion?(false) }
        })
    }

    private func deliver(_ dict: [String: Any]) {
        guard let s = WatchSnapshot.decode(dict) else { return }
        DispatchQueue.main.async { self.onSnapshot?(s) }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        let context = session.receivedApplicationContext
        DispatchQueue.main.async { self.onReachability?(reachable) }
        deliver(context)
        if reachable { send(.refresh, completion: nil) }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        DispatchQueue.main.async { self.onReachability?(reachable) }
        if reachable { send(.refresh, completion: nil) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        deliver(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        deliver(message)
    }
}
