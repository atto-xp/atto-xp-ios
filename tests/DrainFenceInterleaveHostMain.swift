import Foundation

// Host-only deterministic cross-thread schedule: a worker snapshots a native
// post_drain ticket, then the UI thread retires and recycles that same address.
// This does not substitute for C/Swift/UIKit simulator execution.
private final class TicketMailbox {
    private let lock = NSLock()
    private var stored: AXPDrainTicket?

    func put(_ value: AXPDrainTicket) {
        lock.lock()
        stored = value
        lock.unlock()
    }

    func take() -> AXPDrainTicket? {
        lock.lock()
        defer { lock.unlock() }
        let value = stored
        stored = nil
        return value
    }
}

private func requireCondition(_ ok: Bool, _ why: String) {
    precondition(ok, "AXP_DRAIN_INTERLEAVE_FAIL: \(why)")
}

@main
struct DrainFenceInterleaveHostMain {
    static func main() {
        requireCondition(Thread.isMainThread, "owner must be main thread")
        let fence = AXPDrainFence()
        let pointer: UInt = 0x6000
        let rounds = 4_096
        let start = DispatchSemaphore(value: 0)
        let captured = DispatchSemaphore(value: 0)
        let workerFinished = DispatchSemaphore(value: 0)
        let mailbox = TicketMailbox()
        let worker = Thread {
            requireCondition(!Thread.isMainThread, "worker is not UI thread")
            for _ in 0..<rounds {
                requireCondition(start.wait(timeout: .now() + 10) == .success, "worker start deadline")
                guard let snapshot = fence.ticket(address: pointer) else {
                    preconditionFailure("AXP_DRAIN_INTERLEAVE_FAIL: missing live ticket")
                }
                requireCondition(!fence.accepts(snapshot), "no worker-thread native dereference")
                mailbox.put(snapshot)
                captured.signal()
            }
            workerFinished.signal()
        }
        worker.start()

        for round in 0..<rounds {
            requireCondition(fence.bind(address: pointer), "bind round \(round)")
            start.signal()
            requireCondition(captured.wait(timeout: .now() + 10) == .success, "snapshot deadline \(round)")
            guard let prior = mailbox.take() else {
                preconditionFailure("AXP_DRAIN_INTERLEAVE_FAIL: missing snapshot")
            }
            requireCondition(fence.accepts(prior), "live snapshot \(round)")
            requireCondition(!fence.accepts(AXPDrainTicket(address: pointer + 1, lifetime: prior.lifetime)), "foreign pointer \(round)")
            requireCondition(!fence.accepts(AXPDrainTicket(address: pointer, lifetime: prior.lifetime - 1)), "wrong epoch \(round)")
            requireCondition(fence.revoke(address: pointer), "retire round \(round)")
            requireCondition(!fence.accepts(prior), "retired snapshot \(round)")
            requireCondition(fence.bind(address: pointer), "recycle same address \(round)")
            requireCondition(!fence.accepts(prior), "ABA snapshot \(round)")
            guard let fresh = fence.ticket(address: pointer) else {
                preconditionFailure("AXP_DRAIN_INTERLEAVE_FAIL: missing recycled ticket")
            }
            requireCondition(fence.accepts(fresh), "fresh snapshot \(round)")
            requireCondition(fresh.lifetime > prior.lifetime, "strictly increasing epoch \(round)")
            requireCondition(fence.revoke(address: pointer), "recycle retire \(round)")
        }
        requireCondition(workerFinished.wait(timeout: .now() + 10) == .success, "worker completion")
        print("AXP_DRAIN_FENCE_INTERLEAVE_HOST_PASS rounds=4096")
        print("AXP_DRAIN_FENCE_INTERLEAVE_WRONG_THREAD_DENIED")
    }
}
