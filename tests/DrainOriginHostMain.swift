import Foundation

private func check(_ ok: Bool, _ message: String) {
    precondition(ok, "AXP_CALLBACK_ORIGIN_FAIL: \(message)")
}

private final class OriginMailbox {
    private let lock = NSLock()
    private var origin: UInt?
    func put(_ value: UInt) { lock.lock(); origin = value; lock.unlock() }
    func take() -> UInt? {
        lock.lock()
        defer { lock.unlock() }
        let value = origin
        origin = nil
        return value
    }
}

@main
struct DrainOriginHostMain {
    static func main() {
        check(Thread.isMainThread, "owner must be on main thread")
        let fence = AXPDrainFence()
        let address: UInt = 0x7000
        let rounds = 4_096
        let start = DispatchSemaphore(value: 0)
        let completed = DispatchSemaphore(value: 0)
        let workerDone = DispatchSemaphore(value: 0)
        let mailbox = OriginMailbox()
        let worker = Thread {
            check(!Thread.isMainThread, "worker must be off main thread")
            check(fence.reserveOrigin() == nil, "worker cannot reserve callbacks")
            for _ in 0..<rounds {
                check(start.wait(timeout: .now() + 10) == .success, "worker wake")
                guard let staleOrigin = mailbox.take() else {
                    preconditionFailure("AXP_CALLBACK_ORIGIN_FAIL: missing stale origin")
                }
                // A delayed callback from the old C app begins AFTER the
                // allocator reused its exact address for the new app.
                check(fence.ticket(address: address, origin: staleOrigin) == nil,
                      "old callback minted fresh ticket after address reuse")
                completed.signal()
            }
            workerDone.signal()
        }
        worker.start()

        for round in 0..<rounds {
            guard let oldOrigin = fence.reserveOrigin() else {
                preconditionFailure("AXP_CALLBACK_ORIGIN_FAIL: reserve old \(round)")
            }
            check(fence.bind(address: address, origin: oldOrigin), "old binding \(round)")
            guard let oldTicket = fence.ticket(address: address, origin: oldOrigin) else {
                preconditionFailure("AXP_CALLBACK_ORIGIN_FAIL: old live ticket \(round)")
            }
            check(fence.accepts(oldTicket), "old ticket live \(round)")
            check(fence.revoke(address: address), "retire old \(round)")
            guard let newOrigin = fence.reserveOrigin() else {
                preconditionFailure("AXP_CALLBACK_ORIGIN_FAIL: reserve fresh \(round)")
            }
            check(newOrigin != oldOrigin, "nonrepeating origin \(round)")
            check(fence.bind(address: address, origin: newOrigin), "recycled binding \(round)")
            check(fence.ticket(address: address, origin: oldOrigin) == nil,
                  "old-origin callback after same-address recycle \(round)")
            check(fence.ticket(address: address + 1, origin: newOrigin) == nil,
                  "foreign native target \(round)")
            guard let fresh = fence.ticket(address: address, origin: newOrigin) else {
                preconditionFailure("AXP_CALLBACK_ORIGIN_FAIL: fresh ticket \(round)")
            }
            check(fence.accepts(fresh) && !fence.accepts(oldTicket),
                  "fresh epoch only \(round)")
            mailbox.put(oldOrigin)
            start.signal()
            check(completed.wait(timeout: .now() + 10) == .success,
                  "worker completed late callback \(round)")
            check(fence.revoke(address: address), "retire fresh \(round)")
            check(!fence.accepts(fresh), "fresh retire invalidation \(round)")
        }
        check(workerDone.wait(timeout: .now() + 10) == .success, "worker completion")
        print("AXP_CALLBACK_ORIGIN_LATE_REUSE_PASS rounds=4096")
        print("AXP_CALLBACK_ORIGIN_WRONG_THREAD_DENIED")
    }
}
