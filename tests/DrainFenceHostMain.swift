import Foundation

private func check(_ ok: Bool, _ label: String) {
    guard ok else { fatalError("AXP_DRAIN_FENCE_FAIL: \(label)") }
}

@main
struct DrainFenceHostMain {
    static func main() {
        let fence = AXPDrainFence()
        check(Thread.isMainThread, "test owner is main thread")
        check(fence.ticket(address: 0x1234) == nil, "unbound pointer")
        check(!fence.bind(address: 0), "zero pointer")
        check(fence.bind(address: 0x1234), "first bind")
        check(!fence.bind(address: 0x5678), "second active app")
        check(fence.ticket(address: 0x5678) == nil, "foreign callback")
        guard let old = fence.ticket(address: 0x1234) else {
            fatalError("missing first ticket")
        }
        check(fence.accepts(old), "live ticket")
        // Worker callbacks may inspect active lifetime tickets, but never
        // bind, retire, or authorize a native dereference off the UI thread.
        let workerDone = DispatchSemaphore(value: 0)
        Thread {
            check(!Thread.isMainThread, "worker must not run on main")
            check(!fence.bind(address: 0x5678), "background bind denied")
            check(!fence.revoke(address: 0x1234), "background revoke denied")
            check(!fence.accepts(old), "background dereference denied")
            check(fence.ticket(address: 0x1234) == old, "worker can snapshot ticket")
            workerDone.signal()
        }.start()
        check(workerDone.wait(timeout: .now() + 5) == .success, "worker finished")
        check(fence.accepts(old), "background operations did not retire owner")
        check(!fence.revoke(address: 0x5678), "foreign revoke")
        check(fence.accepts(old), "foreign revoke did not damage owner")
        check(fence.revoke(address: 0x1234), "terminal revoke")
        check(!fence.revoke(address: 0x1234), "idempotent revoke")
        check(!fence.accepts(old), "queued drain after destroy")
        check(fence.ticket(address: 0x1234) == nil, "post-destroy callback")
        check(fence.bind(address: 0x1234), "same-address allocator reuse")
        check(!fence.accepts(old), "ABA ticket must not revive")
        guard let next = fence.ticket(address: 0x1234) else {
            fatalError("missing second ticket")
        }
        check(fence.accepts(next), "new lifetime ticket")
        check(next.lifetime != old.lifetime, "unique lifetime")
        check(fence.revoke(address: 0x1234), "second revoke")
        // A callback queued before one of many destruction/re-allocations may
        // never be allowed to dereference a recycled address.
        var prior = next
        for _ in 0..<20_000 {
            check(fence.bind(address: 0x1234), "rebind")
            guard let current = fence.ticket(address: 0x1234) else {
                fatalError("missing new generation")
            }
            check(!fence.accepts(prior), "recycled stale ticket")
            check(fence.accepts(current), "fresh ticket")
            check(fence.revoke(address: 0x1234), "retire")
            check(!fence.accepts(current), "retired ticket")
            prior = current
        }
        let nearMax = AXPDrainFence(initialLifetime: UInt64.max - 1)
        check(nearMax.bind(address: 77), "last epoch bind")
        guard let final = nearMax.ticket(address: 77) else {
            fatalError("missing last ticket")
        }
        check(nearMax.accepts(final), "last lifetime valid")
        check(nearMax.revoke(address: 77), "retire last lifetime")
        check(!nearMax.bind(address: 77), "no lifetime wrap")
        check(!nearMax.accepts(final), "no stale final lifetime")
        print("AXP_DRAIN_FENCE_HOST_PASS rounds=20000")
        print("AXP_DRAIN_FENCE_WRONG_THREAD_DENIAL_PASS")
    }
}
