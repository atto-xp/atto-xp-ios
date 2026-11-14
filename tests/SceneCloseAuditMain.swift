import Foundation
import UIKit
import Darwin

@main
struct SceneCloseAudit {
    @MainActor static func main() {
        let gate = AttoXPSceneGate()
        func check(_ ok: Bool, _ label: String) {
            guard ok else {
                fputs("AXP_IOS_CLOSE_AUDIT_FAIL: \(label)\n", stderr)
                exit(1)
            }
        }
        check(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 0,
            actorGrant: true) == .staleOrWrongOwner, "unknown")
        check(gate.register(app: 1, scene: 70, owner: 4,
            generation: 3), "registration")
        check(gate.closeAtRevision(app: 1, scene: 70, owner: 9,
            generation: 3, expectedRevision: 0,
            actorGrant: true) == .staleOrWrongOwner, "wrong actor")
        check(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
            generation: 8, expectedRevision: 0,
            actorGrant: true) == .staleOrWrongOwner, "stale generation")
        check(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 0,
            actorGrant: false) == .permissionDenied, "no grant")
        check(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 1,
            actorGrant: true) == .staleRevision, "stale revision")
        check(gate.admitEvent(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 0,
            actorGrant: true) == .admissibleForNativeValidation, "event valid")
        check(gate.admitEvent(app: 1, scene: 70, owner: 9,
            generation: 3, expectedRevision: 0,
            actorGrant: true) == .staleOrWrongOwner, "event wrong owner")
        check(gate.admitEvent(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 1,
            actorGrant: true) == .staleRevision, "event stale revision")
        check(gate.admitEvent(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 0,
            actorGrant: false) == .permissionDenied, "event grant denied")
        check(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 0,
            actorGrant: true) == .committed, "valid close")
        check(gate.admitEvent(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 0,
            actorGrant: true) == .staleOrWrongOwner, "late event after close")
        check(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
            generation: 3, expectedRevision: 0,
            actorGrant: true) == .staleOrWrongOwner, "replayed close")
        check(!gate.register(app: 1, scene: 70, owner: 4,
            generation: 4), "retired identity")
        print("AXP_IOS_CLOSE_REVISION_SIM_PASS")
    }
}
