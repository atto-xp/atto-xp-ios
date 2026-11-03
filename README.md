# AttoXP iOS

Swift/UIKit native adapter for compiled AttoLang guest code.

**Status:** M0 seed; not a working platform or verified compiler-backed guest.

## Scope

UIKit main-thread dispatch, opaque native handle mapping, scene lifecycle, OS entitlements and permissions, signed-bundle release restrictions.

## First AttoLang source

`src/ios_admission.atto` — Pure policy reference for UI-thread and capability prerequisites.

## First acceptance milestone

Implement a real Swift/UIkit adapter, run iOS Simulator and physical-device negatives, check signing and independent provenance.

## Project conventions

- Language: **AttoLang**, source extension `.atto`. Legacy `.ores` and older repository naming remain compatibility concerns outside this seed.
- Current status: **M0 SOURCE-ONLY / NOT IMPLEMENTED**. Source predicates are reference oracles, not native enforcement, a compiler pass or working UI framework.
- Every native mutation must execute on the platform UI thread, after fresh lifecycle/ownership and relevant permission checks. Messages carry serializable values only, never native views or functions.
- Evidence classes are separate: source/host reference, ABI link, compiler-produced guest, simulator/emulator, and physical device. Zero-step CI is `NOT_EXECUTED`.

## Tracking and dependencies

See [M0 security and evidence gates](https://github.com/ores-truffle-oreslang/oreslang-platform-conformance/issues/329) and its [draft conformance contract](https://github.com/ores-truffle-oreslang/oreslang-platform-conformance/pull/330). Native and compiler work depends on existing AttoLang LLVM, Java/GraalVM, Wasm, .NET and Forge repositories; this repository does not fork a compiler. Cross-organization copying of private code is not authorized merely by linking these resources.
