import Foundation
import Network

enum Connectivity {
    /// Yields whenever the device has a usable network path: once at the start if
    /// there is one, then on every change that leaves it online.
    static func whenOnline() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            // Safe to cancel from any thread.
            nonisolated(unsafe) let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { path in
                if path.status == .satisfied { continuation.yield() }
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "boardgame.connectivity"))
        }
    }
}
