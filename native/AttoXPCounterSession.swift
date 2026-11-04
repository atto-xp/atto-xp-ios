import UIKit

/// Native UIKit counter bridge. Only trusted host code may provide actor
/// identity, entitlements and capability snapshots; this is not an FFI entry.
@MainActor
public final class AttoXPCounterSession {
    private let gate: AttoXPSceneGate
    public let controller: AttoXPCounterViewController
    private let app: UInt64
    private let scene: UInt64
    private let actor: UInt64
    private let generation: UInt64

    public init(gate: AttoXPSceneGate, controller: AttoXPCounterViewController,
                app: UInt64, scene: UInt64, actor: UInt64, generation: UInt64) {
        self.gate = gate
        self.controller = controller
        self.app = app
        self.scene = scene
        self.actor = actor
        self.generation = generation
    }

    @discardableResult
    public func submitDelta(_ delta: Int, expectedRevision: UInt64,
                            osPermission: Bool, entitlement: Bool,
                            actorGrant: Bool) -> AttoXPSceneDecision {
        // Invalid scalar intent is a normal rejected operation, not evidence
        // that UIKit partially mutated. Preflight identity before reading UI.
        let admission = gate.preflight(app: app, scene: scene, owner: actor,
                                      generation: generation,
                                      expectedRevision: expectedRevision,
                                      encodedBytes: 5, operations: 1,
                                      osPermission: osPermission,
                                      entitlement: entitlement,
                                      actorGrant: actorGrant)
        guard admission == .admissibleForNativeValidation else {
            return admission
        }
        guard delta >= -1000000, delta <= 1000000,
              controller.count + delta >= -1000000,
              controller.count + delta <= 1000000 else {
            return .rejectedOperation
        }
        return gate.commitTrusted(app: app, scene: scene, owner: actor,
                                  generation: generation,
                                  expectedRevision: expectedRevision,
                                  encodedBytes: 5, operations: 1,
                                  osPermission: osPermission,
                                  entitlement: entitlement,
                                  actorGrant: actorGrant) {
            controller.applyDelta(delta)
        }
    }
}
