// Host-side, value-only actor-to-UIKit ingress. Not wired to the shipping
// AttoXP UIKit adapter yet; that adapter already uses the native C scene ABI.
// NEVER pass UIKit objects or executable closures through Atto actor mailboxes.
#if canImport(UIKit)
import Foundation
import UIKit

public struct AttoXPUIIntent: Sendable, Equatable {
    public let app: UInt64
    public let scene: UInt64
    public let owner: UInt64
    public let generation: UInt64
    public let expectedRevision: UInt64
    public let encodedBytes: Int
    public let operations: Int

    public init(app: UInt64, scene: UInt64, owner: UInt64,
                generation: UInt64, expectedRevision: UInt64,
                encodedBytes: Int, operations: Int) {
        self.app = app
        self.scene = scene
        self.owner = owner
        self.generation = generation
        self.expectedRevision = expectedRevision
        self.encodedBytes = encodedBytes
        self.operations = operations
    }
}

public struct AttoXPFreshAccess {
    public let osPermission: Bool
    public let entitlement: Bool
    public let actorGrant: Bool

    public init(osPermission: Bool, entitlement: Bool, actorGrant: Bool) {
        self.osPermission = osPermission
        self.entitlement = entitlement
        self.actorGrant = actorGrant
    }
}

@MainActor
public final class AttoXPUIIntentIngress {
    private let sceneGate: AttoXPSceneGate
    public init(sceneGate: AttoXPSceneGate) { self.sceneGate = sceneGate }

    /// Run this only after the trusted host has decoded an intent and posted
    /// it to MainActor. Fresh access must be sampled here (never at enqueue).
    /// The mutation closure is host-local and must never come from a guest.
    /// This is synchronous: no suspension between admission and UIKit effects.
    public func commit(
        _ intent: AttoXPUIIntent,
        freshAccess: @MainActor () -> AttoXPFreshAccess,
        mutation: @MainActor () throws -> Bool
    ) -> AttoXPSceneDecision {
        let access = freshAccess()
        return sceneGate.commitTrusted(
            app: intent.app, scene: intent.scene, owner: intent.owner,
            generation: intent.generation, expectedRevision: intent.expectedRevision,
            encodedBytes: intent.encodedBytes, operations: intent.operations,
            osPermission: access.osPermission, entitlement: access.entitlement,
            actorGrant: access.actorGrant, mutation: mutation)
    }
}
#endif
