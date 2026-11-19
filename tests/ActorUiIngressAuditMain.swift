import Foundation
import UIKit
import Darwin

@main struct ActorUiIngressAudit {
    @MainActor static func main() {
        func check(_ ok: Bool, _ name: String) {
            guard ok else { fputs("AXP_IOS_INTENT_FAIL: \(name)\n", stderr); exit(1) }
        }
        let gate = AttoXPSceneGate()
        let inbox = AttoXPUIIntentIngress(sceneGate: gate)
        check(gate.register(app: 1, scene: 5, owner: 3, generation: 8), "register")
        let i = AttoXPUIIntent(app: 1, scene: 5, owner: 3, generation: 8,
                               expectedRevision: 0, encodedBytes: 20, operations: 1)
        let access = AttoXPFreshAccess(osPermission: true, entitlement: true, actorGrant: true)
        var calls = 0
        var permitted = false
        check(inbox.commit(i, freshAccess: {
            AttoXPFreshAccess(osPermission: permitted, entitlement: true, actorGrant: true)
        }, mutation: { calls += 1; return true }) == .permissionDenied, "revoked before commit")
        check(calls == 0, "revoked did not mutate")
        permitted = true
        let attacker = AttoXPUIIntent(app: 1, scene: 5, owner: 99, generation: 8,
                                      expectedRevision: 0, encodedBytes: 20, operations: 1)
        check(inbox.commit(attacker, freshAccess: { access }, mutation: {
            calls += 1; return true
        }) == .staleOrWrongOwner, "wrong actor")
        check(calls == 0, "wrong actor did not mutate")
        check(inbox.commit(i, freshAccess: { access }, mutation: {
            calls += 1; return true
        }) == .committed, "valid host commit")
        check(calls == 1, "one mutation")
        check(inbox.commit(i, freshAccess: { access }, mutation: {
            calls += 1; return true
        }) == .staleRevision, "replayed revision")
        check(calls == 1, "replay did not mutate")
        let next = AttoXPUIIntent(app: 1, scene: 5, owner: 3, generation: 8,
                                  expectedRevision: 1, encodedBytes: 20, operations: 1)
        check(inbox.commit(next, freshAccess: { access }, mutation: {
            calls += 1; return false
        }) == .quarantined, "partial failure quarantined")
        check(inbox.commit(next, freshAccess: { access }, mutation: {
            calls += 1; return true
        }) == .staleOrWrongOwner, "quarantined scene retired")
        check(!gate.register(app: 1, scene: 5, owner: 3, generation: 9),
              "scene id cannot be resurrected")
        print("AXP_IOS_INTENT_SIM_PASS")
    }
}
