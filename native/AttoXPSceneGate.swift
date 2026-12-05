// Native admission scaffold: no UIKit view creation, no guest ABI linkage.
#if canImport(UIKit)
import Foundation
import UIKit

public enum AttoXPSceneDecision: Equatable {
    case admissibleForNativeValidation
    case committed
    case reentrant
    case rejectedOperation
    case quarantined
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
        var revision: UInt64
        var alive: Bool
    }
    private var scenes: [UInt64: Record] = [:]
    private var retiredSceneIDs: Set<UInt64> = []
    private var committing = false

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

    /// Native runtime only: a scene may be retired solely by its
    /// currently authorized actor/generation, never by an unrelated caller.
    @discardableResult
    public func close(app: UInt64, scene: UInt64, owner: UInt64,
                      generation: UInt64, actorGrant: Bool) -> AttoXPSceneDecision {
        guard Thread.isMainThread else { return .wrongUIThread }
        guard var record = scenes[scene], record.alive,
              record.app == app, record.actor == owner,
              record.generation == generation else {
            return .staleOrWrongOwner
        }
        guard actorGrant else { return .permissionDenied }
        record.alive = false
        scenes[scene] = record
        retiredSceneIDs.insert(scene)
        // Real adapter must cancel event tokens before releasing native views.
        return .committed
    }

    /// Checked terminal retirement for commands tied to a scene revision.
    /// Identity and grant must originate from the trusted native runtime.
    @discardableResult
    public func closeAtRevision(app: UInt64, scene: UInt64, owner: UInt64,
                                generation: UInt64, expectedRevision: UInt64,
                                actorGrant: Bool) -> AttoXPSceneDecision {
        guard Thread.isMainThread else { return .wrongUIThread }
        guard let record = scenes[scene], record.alive,
              record.app == app, record.actor == owner,
              record.generation == generation else {
            return .staleOrWrongOwner
        }
        guard actorGrant else { return .permissionDenied }
        guard record.revision == expectedRevision else { return .staleRevision }
        return close(app: app, scene: scene, owner: owner,
                     generation: generation, actorGrant: true)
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

    /// Trusted synchronous host mutation; never transfer this closure through
    /// an AttoLang actor channel. Revalidation and mutation happen on one main
    /// actor turn with no suspension or reentrant commit.
    public func commitTrusted(
        app: UInt64, scene: UInt64, owner: UInt64, generation: UInt64,
        expectedRevision: UInt64, encodedBytes: Int, operations: Int,
        osPermission: Bool, entitlement: Bool, actorGrant: Bool,
        mutation: @MainActor () throws -> Bool
    ) -> AttoXPSceneDecision {
        let admission = preflight(app: app, scene: scene, owner: owner,
            generation: generation, expectedRevision: expectedRevision,
            encodedBytes: encodedBytes, operations: operations,
            osPermission: osPermission, entitlement: entitlement,
            actorGrant: actorGrant)
        guard admission == .admissibleForNativeValidation else { return admission }
        guard !committing else { return .reentrant }
        guard var record = scenes[scene], record.revision < UInt64.max else {
            return .staleRevision
        }
        committing = true
        defer { committing = false }
        do {
            guard try mutation() else {
                // False is not proof that UIKit performed zero side effects.
                // A callback may have partially mutated the view before
                // reporting failure, so fence this scene permanently.
                if var retired = scenes[scene] {
                    retired.alive = false
                    scenes[scene] = retired
                }
                retiredSceneIDs.insert(scene)
                return .quarantined
            }
            // UIKit callbacks may synchronously close the scene. Never let
            // our earlier value-type Record snapshot resurrect it.
            guard var latest = scenes[scene], latest.alive,
                  latest.app == app, latest.actor == owner,
                  latest.generation == generation,
                  latest.revision == expectedRevision else {
                if var retired = scenes[scene] {
                    retired.alive = false
                    scenes[scene] = retired
                }
                retiredSceneIDs.insert(scene)
                return .quarantined
            }
            latest.revision += 1
            scenes[scene] = latest
            return .committed
        } catch {
            // A failed UIKit mutation cannot always be rolled back.
            record.alive = false
            scenes[scene] = record
            retiredSceneIDs.insert(scene)
            return .quarantined
        }
    }

    /// Host-only admission for a queued UI event, without performing mutation.
    /// The trusted adapter supplies the actor grant; the guest cannot forge it.
    public func admitEvent(app: UInt64, scene: UInt64, owner: UInt64,
                           generation: UInt64, expectedRevision: UInt64,
                           actorGrant: Bool) -> AttoXPSceneDecision {
        guard Thread.isMainThread else { return .wrongUIThread }
        guard let record = scenes[scene], record.alive,
              record.app == app, record.actor == owner,
              record.generation == generation else { return .staleOrWrongOwner }
        guard actorGrant else { return .permissionDenied }
        guard !committing else { return .reentrant }
        guard record.revision == expectedRevision else { return .staleRevision }
        return .admissibleForNativeValidation
    }

    // Renderer deliberately not provided. No partial UIKit commit is possible.
    public func render(_ data: Data) -> AttoXPSceneDecision {
        return .unsupportedRenderer
    }
}
#endif
