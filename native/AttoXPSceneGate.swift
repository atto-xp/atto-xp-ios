// Native admission scaffold: no UIKit view creation, no guest ABI linkage.
#if canImport(UIKit)
import Foundation
import UIKit

public enum AttoXPSceneDecision: Equatable {
    case admissibleForNativeValidation
    case wrongUIThread
    case staleOrWrongOwner
    case permissionDenied
    case quotaExceeded
    case staleRevision
    case unsupportedRenderer
}

@MainActor
public final class AttoXPSceneGate {
    private struct Record {
        let app: UInt64
        let actor: UInt64
        let generation: UInt64
        let revision: UInt64
        var alive: Bool
    }
    private var scenes: [UInt64: Record] = [:]
    private var retiredSceneIDs: Set<UInt64> = []

    // Trusted host registration ONLY. Never expose this to a guest directly.
    public func register(app: UInt64, scene: UInt64, owner: UInt64,
                         generation: UInt64) -> Bool {
        guard Thread.isMainThread, app > 0, scene > 0, owner > 0,
              generation > 0, scenes[scene] == nil,
              !retiredSceneIDs.contains(scene) else { return false }
        scenes[scene] = Record(app: app, actor: owner, generation: generation,
                               revision: 0, alive: true)
        return true
    }

    public func close(scene: UInt64) {
        guard Thread.isMainThread else { return }
        if var record = scenes[scene] {
            record.alive = false
            scenes[scene] = record
        }
        retiredSceneIDs.insert(scene)
        // Real adapter must cancel event tokens before releasing native views.
    }

    // Returns PRE-FLIGHT decision only, NEVER proof of native UI mutation.
    public func preflight(app: UInt64, scene: UInt64, owner: UInt64,
                          generation: UInt64, expectedRevision: UInt64,
                          encodedBytes: Int, operations: Int,
                          osPermission: Bool, entitlement: Bool,
                          actorGrant: Bool) -> AttoXPSceneDecision {
        guard Thread.isMainThread else { return .wrongUIThread }
        guard let record = scenes[scene], record.alive,
              record.app == app, record.actor == owner,
              record.generation == generation else {
            return .staleOrWrongOwner
        }
        guard osPermission && entitlement && actorGrant else {
            return .permissionDenied
        }
        guard encodedBytes > 0 && encodedBytes <= 65536 &&
              operations > 0 && operations <= 256 else {
            return .quotaExceeded
        }
        guard record.revision == expectedRevision else {
            return .staleRevision
        }
        return .admissibleForNativeValidation
    }

    // Renderer deliberately not provided. No partial UIKit commit is possible.
    public func render(_ data: Data) -> AttoXPSceneDecision {
        return .unsupportedRenderer
    }
}
#endif
