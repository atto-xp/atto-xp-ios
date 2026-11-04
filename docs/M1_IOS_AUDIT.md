# M1 iOS native admission scaffold

This revision introduces `@MainActor`-isolated scene registrations, terminal
scene-ID retirement and fresh preflight checks for owner, generation, UI thread,
scene revision, quota, OS permission, entitlement and runtime actor grant.

`render` intentionally returns `unsupportedRenderer`. No UIKit view is
created or mutated and no AttoLang ABI is linked. A successful `preflight`
does not provide authorization after an async suspension: revalidate immediately
before a real UI-thread commit. Callback cancellation and Swift retain/release
must be verified under native tests.

iOS release must use signed bundled executable features, not downloaded
feature-changing code. Xcode/SDK compilation, simulator, signing, physical
device and compiler-produced `.atto` evidence are all pending.

## Failed-return quarantine

A synchronous UIKit mutation returning `false` is now treated as an unknown
partial native commit and permanently retires the scene, exactly as for a
throwing callback. A native view operation can have side effects before
returning false, so reporting a safely rejected operation without fencing
was unsound. This behavior is type-checked against the iOS Simulator SDK,
not yet proven by a simulator runtime test.
