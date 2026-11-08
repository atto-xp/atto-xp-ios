# iOS native drain callback lifetime fence

## Audited failure mode

Before this change, `AttoXPUIKit.swift` copied the borrowed `axp_app *`
callback argument into an address and scheduled `axp_app_drain` on the main
queue. `applicationWillTerminate` then called `axp_app_close` and
`axp_app_destroy` without revoking pending blocks. An enqueued callback
could subsequently dereference freed storage, including storage recycled at
the same address for a different app. The C runtime's closed-scene checks
cannot protect a pointer that has already been freed.

## Native adapter contract

- `AXPDrainFence` binds one nonzero native address to a monotonically
  increasing lifetime; it never wraps at `UInt64.max`.
- `bind`, `revoke`, and `accepts` reject off-main-thread calls. The C
  callback may snapshot a ticket from a worker, but may not authorize native
  dereference or mutate ownership from a worker.
- Failed UIKit node insertion must not populate `views[id]` before its parent
  attachment succeeds; invalid parents leave no stale adapter node.
- The C `post_drain` callback obtains a ticket under `NSLock` before
  dispatching work to the main queue. Unknown/foreign addresses are denied.
- The main queue revalidates *both* address and lifetime before dereferencing.
  A previously issued ticket cannot be reused after a close or same-address
  reallocation (ABA).
- App startup binds after successful `axp_app_create` and **before**
  `axp_app_start`. Failed starts revoke before closing and destroying.
- Terminal application teardown stops the timer, removes the globally
  published app pointer and revokes the fence **before** native destruction.
  UIKit callbacks on detached buttons also refuse to send events.
- Swift-side node array callbacks additionally deny out-of-range IDs before
  indexing, independent of the upstream wire validator.

## Evidence and limits

Execute on a host with Swift:

```sh
swiftc -parse-as-library -swift-version 5 -O \
  native/AXPDrainFence.swift tests/DrainFenceHostMain.swift \
  -o /tmp/AXPDrainFenceHost
/tmp/AXPDrainFenceHost
```

Expected markers: `AXP_DRAIN_FENCE_HOST_PASS rounds=20000` and
`AXP_DRAIN_FENCE_WRONG_THREAD_DENIAL_PASS`. Tests cover
foreign callbacks, invalid bind/revoke, queued post-destroy drains,
same-address reuse over 20,000 retirements, generation exhaustion, and
worker-thread owner/dereference denial. UIKit invalid-parent rejection is
source-reviewed but still requires a real iOS Simulator run.

The iOS simulator build must compile `AXPDrainFence.swift` into the
actual UIKit adapter; the exact-head macOS CI workflow runs the independent
host negative test. A local Swift host pass is **not** proof of simulator
execution, native thread interleavings, physical-device behavior, signed
distribution or official compiler-produced `.atto` guest execution.
Hosted GitHub Actions jobs with `steps=[]` are `NOT_EXECUTED`.
The release gate remains closed until stepful exact-head simulator runs
and independent review; separate native C runtime and Android adapter
lifetime checks are still required.
