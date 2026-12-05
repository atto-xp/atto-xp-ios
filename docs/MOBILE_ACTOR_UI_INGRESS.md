# iOS actor-to-UI integration seam (host-only)

`native/AttoXPUIIntentIngress.swift` introduces a **value-only** Sendable intent and a synchronous `@MainActor` admission wrapper over the existing `AttoXPSceneGate`. The trusted host builds principal and permission snapshots at execution time. No guest closure, UIKit view or pointer crosses the actor boundary.

The tests cover permission revocation before commit, wrong owner, revision replay, partial native failure/quarantine and terminal scene retirement. The ingress is NOT yet wired into `native/AttoXPUIKit.swift`, and the underlying existing guest runtime still updates synchronously on the UI thread. No general Atto actor backend lowering is claimed. The existing C-based native UIKit route remains unchanged.

Next integration requires a bounded serialized intent queue, background scheduler and a wired trusted C ABI; secure lifetime cancellation during UIKit scene teardown and physical device testing. See atto-lang/atto-platform.mobile#3.
