// Executable finite-product refinement of the real @MainActor Swift gate.
// Runs inside iOS Simulator; not a UI renderer, AttoLang guest, or device proof.
import Foundation
import UIKit
import Darwin

@main
struct SceneFormalRefinement {
    @MainActor static func main() {
        var checked = 0
        func require(_ success: Bool, _ explanation: String) {
            guard success else {
                fputs("IOS_REFINEMENT_MISMATCH: \(explanation)\n", stderr)
                exit(1)
            }
        }
        let flags = [false, true]
        let bytes = [0, 1, 65536, 65537]
        let operations = [0, 1, 256, 257]
        for retired in flags {
            let gate = AttoXPSceneGate()
            require(gate.register(app: 1, scene: 70, owner: 4, generation: 3),
                "host register")
            if retired {
                require(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
                    generation: 3, expectedRevision: 0, actorGrant: true)
                    == .committed, "trusted retirement")
            }
            for mask in 0..<32 {
                let app: UInt64 = (mask & 1) == 0 ? 1 : 2
                let scene: UInt64 = (mask & 2) == 0 ? 70 : 71
                let owner: UInt64 = (mask & 4) == 0 ? 4 : 9
                let generation: UInt64 = (mask & 8) == 0 ? 3 : 8
                let revision: UInt64 = (mask & 16) == 0 ? 0 : 1
                for size in bytes {
                    for count in operations {
                        for permissions in 0..<8 {
                            let os = (permissions & 1) != 0
                            let entitlement = (permissions & 2) != 0
                            let actorGrant = (permissions & 4) != 0
                            // Independent decision oracle with ordered authority checks.
                            let identity = !retired && app == 1 && scene == 70 &&
                                owner == 4 && generation == 3
                            let expected: AttoXPSceneDecision
                            if !identity {
                                expected = .staleOrWrongOwner
                            } else if !(os && entitlement && actorGrant) {
                                expected = .permissionDenied
                            } else if !(size > 0 && size <= 65536 &&
                                        count > 0 && count <= 256) {
                                expected = .quotaExceeded
                            } else if revision != 0 {
                                expected = .staleRevision
                            } else {
                                expected = .admissibleForNativeValidation
                            }
                            let observed = gate.preflight(app: app, scene: scene, owner: owner,
                                generation: generation, expectedRevision: revision,
                                encodedBytes: size, operations: count, osPermission: os,
                                entitlement: entitlement, actorGrant: actorGrant)
                            checked += 1
                            require(observed == expected,
                                "preflight case \(checked): \(observed) vs \(expected)")
                        }
                    }
                }
            }
        }

        // Each attempted close has a FRESH scene, so no previous transition
        // can accidentally make a wrong-owner or stale-generation test pass.
        for mask in 0..<16 {
            let owner: UInt64 = (mask & 1) == 0 ? 4 : 5
            let generation: UInt64 = (mask & 2) == 0 ? 3 : 4
            let revision: UInt64 = (mask & 4) == 0 ? 0 : 1
            let grant = (mask & 8) != 0
            let gate = AttoXPSceneGate()
            require(gate.register(app: 1, scene: 70, owner: 4, generation: 3),
                "close register")
            let result = gate.closeAtRevision(app: 1, scene: 70, owner: owner,
                generation: generation, expectedRevision: revision,
                actorGrant: grant)
            let expected: AttoXPSceneDecision
            if owner != 4 || generation != 3 { expected = .staleOrWrongOwner }
            else if !grant { expected = .permissionDenied }
            else if revision != 0 { expected = .staleRevision }
            else { expected = .committed }
            require(result == expected, "close refinement")
            checked += 1
            if expected == .committed {
                require(gate.closeAtRevision(app: 1, scene: 70, owner: 4,
                    generation: 3, expectedRevision: 0, actorGrant: true)
                    == .staleOrWrongOwner, "terminal close replay")
                require(!gate.register(app: 1, scene: 70, owner: 4, generation: 4),
                    "retired scene resurrection")
            }
        }

        // Synthetic synchronous mutation callback: this is an executable
        // reentrancy/quarantine gate, not evidence that UIKit mutated a view.
        do {
            let gate = AttoXPSceneGate()
            require(gate.register(app: 1, scene: 80, owner: 4, generation: 3),
                "reentrant register")
            let result = gate.commitTrusted(app: 1, scene: 80, owner: 4,
                generation: 3, expectedRevision: 0, encodedBytes: 1,
                operations: 1, osPermission: true, entitlement: true,
                actorGrant: true, mutation: {
                    let inner = gate.commitTrusted(app: 1, scene: 80, owner: 4,
                        generation: 3, expectedRevision: 0, encodedBytes: 1,
                        operations: 1, osPermission: true, entitlement: true,
                        actorGrant: true, mutation: { true })
                    return inner == .reentrant
                })
            require(result == .committed, "outer commit must remain isolated")
            require(gate.closeAtRevision(app: 1, scene: 80, owner: 4,
                generation: 3, expectedRevision: 1, actorGrant: true)
                == .committed, "exactly one revision committed")
        }
        do {
            let gate = AttoXPSceneGate()
            require(gate.register(app: 1, scene: 90, owner: 4, generation: 3),
                "quarantine register")
            let result = gate.commitTrusted(app: 1, scene: 90, owner: 4,
                generation: 3, expectedRevision: 0, encodedBytes: 1,
                operations: 1, osPermission: true, entitlement: true,
                actorGrant: true, mutation: { false })
            require(result == .quarantined, "failed mutation must quarantine")
            require(!gate.register(app: 1, scene: 90, owner: 4, generation: 4),
                "quarantine permanent")
        }
        do {
            let gate = AttoXPSceneGate()
            require(gate.register(app: 1, scene: 91, owner: 4, generation: 3),
                "nested close register")
            let result = gate.commitTrusted(app: 1, scene: 91, owner: 4,
                generation: 3, expectedRevision: 0, encodedBytes: 1,
                operations: 1, osPermission: true, entitlement: true,
                actorGrant: true, mutation: {
                    gate.close(app: 1, scene: 91, owner: 4,
                        generation: 3, actorGrant: true) == .committed
                })
            require(result == .quarantined, "closed scene cannot resurrect")
        }
        print("IOS_SWIFT_SCENE_FINITE_REFINEMENT_PASS cases=\(checked) " +
            "backend=SIMULATOR_SWIFT_HOST atto_guest=NOT_EXECUTED")
    }
}
