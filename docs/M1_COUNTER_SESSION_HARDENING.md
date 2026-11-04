# iOS counter transaction hardening

`AttoXPCounterSession` now validates the expected revision/actor/scene
preflight and checks a bounded delta/next count BEFORE invoking the mutation
closure. Out-of-range intent returns `rejectedOperation`; it does not
quarantine a valid scene simply because the counter bound was exceeded.

The trusted synchronous commit repeats preflight on the main actor before
the UIKit counter mutates; actual false/throw in the mutation still
quarantines because partial native view side effects cannot be rolled back.

CI compiles and links the **session + gate + real UIKit controller** together
for arm64 iOS Simulator, not only the gate and isolated UIViewController.
This is not yet simulator execution, native AttoLang guest linkage, or a
full signed iOS app package.
