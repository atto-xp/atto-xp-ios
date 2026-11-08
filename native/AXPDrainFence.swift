import Foundation

// A queued native UI drain holds an address, not ownership of the C allocation.
// Bind the address to a monotonically increasing host lifetime. Invalidate it
// before closing/destroying the C app, and recheck immediately on the main queue.
// This class has no UIKit dependency so the lifetime contract can be exercised
// on non-Apple CI hosts as well as in the real iOS Simulator adapter.
struct AXPDrainTicket: Equatable {
    let address: UInt
    let lifetime: UInt64
}

final class AXPDrainFence {
    static let shared = AXPDrainFence()

    private let lock = NSLock()
    private var activeAddress: UInt = 0
    private var lifetime: UInt64

    init(initialLifetime: UInt64 = 0) {
        lifetime = initialLifetime
    }

    // Binding native ownership is a UI-thread-only operation. Background C
    // callbacks may acquire tickets, but cannot publish or retire app memory.
    @discardableResult
    func bind(address: UInt) -> Bool {
        guard Thread.isMainThread else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard address != 0, activeAddress == 0, lifetime < UInt64.max else {
            return false
        }
        lifetime += 1
        activeAddress = address
        return true
    }

    // Must happen on the UI thread BEFORE axp_app_close/axp_app_destroy.
    @discardableResult
    func revoke(address: UInt) -> Bool {
        guard Thread.isMainThread else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard address != 0, activeAddress == address else { return false }
        activeAddress = 0
        return true
    }

    // This may be called from a worker thread via the C post_drain callback.
    func ticket(address: UInt) -> AXPDrainTicket? {
        lock.lock()
        defer { lock.unlock() }
        guard address != 0, activeAddress == address else { return nil }
        return AXPDrainTicket(address: address, lifetime: lifetime)
    }

    // Fail closed when misused outside UIKit's main thread; only the queued
    // UI callback may revalidate a ticket immediately before native access.
    func accepts(_ ticket: AXPDrainTicket) -> Bool {
        guard Thread.isMainThread else { return false }
        lock.lock()
        defer { lock.unlock() }
        return ticket.address != 0 && activeAddress == ticket.address &&
               ticket.lifetime == lifetime
    }
}
