import Foundation
import Observation

/// Keeps what takes long to work out from the library until something it was worked out from changes.
///
/// `make` is watched while it runs, the way SwiftUI watches the body of a view. Whatever it reads of a save counts, so there's
/// no list of what matters that could miss something. What can't be watched goes in the key: which saves there are, the
/// settings, and the time.
@MainActor
@Observable
final class Kept<Key: Equatable, Value> {
    /// A view that asks for the value reads this, so it's drawn again when what's kept is out of date.
    private var changes = 0
    @ObservationIgnored private var kept: (key: Key, changes: Int, value: Value)?

    func value(for key: Key, _ make: () -> Value) -> Value {
        let changes = changes
        if let kept, kept.changes == changes, kept.key == key { return kept.value }
        LibraryWork.count(\.timesWorkedOut)
        let value = withObservationTracking(make) { [weak self] in
            if Thread.isMainThread {
                // At once, so an animated change stays animated.
                MainActor.assumeIsolated { self?.expire(changes) }
            } else {
                Task { @MainActor in self?.expire(changes) }
            }
        }
        kept = (key, changes, value)
        return value
    }

    private func expire(_ old: Int) {
        if changes == old { changes += 1 }
    }
}
