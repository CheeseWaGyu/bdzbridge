import Foundation
import Observation

/// The television's guide, through the helper that runs on it (`TVHelperClient`): the registration with the
/// helper, when it is asked again whether its copies changed, which types are behind, the fetch, and what is said
/// of it. Which device the guide is fetched from is the app's choice, and what is kept of what a fetch said is
/// the app's too.
///
/// The helper is asked without a link of its own: it is never woken, wants no check before a write, and what is
/// asked of it is read only. The fetch's line goes up on the television's link's host, given with each fetch,
/// so that the recorder's buttons are not held by it. The overnight run fetches what is behind by the same
/// steps, with no line and no model (`refreshWithNoScreen`).
///
/// The helper's token goes only where the television saved has just said it is: every fetch first asks the
/// device at the helper's address which television it is, as the television's own cookie is sent only once it
/// has (`fetchTypes`). Plain HTTP on a network the phone may share with anybody: on another network, whatever
/// sits at the saved address would otherwise be handed the token.
@MainActor
@Observable
public final class TVHelperGuide {
    /// How long the helper's copy is trusted before the helper is asked again whether it changed.
    public nonisolated static let checkInterval: TimeInterval = 3600

    /// The line on screen while the guide is fetched, and as each type of it is: named as the television's
    /// lines are, the type in the brackets the recorder's line has it in (`RecorderDriver.guideLine(for:)`).
    public nonisolated static let line = "テレビの番組表を取得中"

    /// The helper's silence once the television beside it has answered, in the same fetch, that it is the one
    /// saved (`fetchTypes`): the helper is not running there. A television that restarted itself was seen to leave
    /// it so, and opening it once on the television starts it again. Said only then, whatever the television's
    /// link says -- not registered, or a connect under way, the television has still just answered. Where it does
    /// not answer the fetch's ask either, the reader may be away from home: the helper is asked nothing, and its
    /// silence is said as it always was (`TVHelperError.transport`).
    public nonisolated static let notRunning =
        "テレビは応答していますが、ヘルパーが応答しません。テレビで「RecBridge ヘルパー」を一度開いてください"

    /// Said when the helper registered the app and the device could not keep the token it gave
    /// (`TVHelperClient.NotKept`). The helper ends its code with a registration, so the next one wants a new
    /// number from the television.
    public nonisolated static let registrationNotKept =
        "テレビのヘルパーへの登録をこの端末に保存できませんでした。テレビで「登録の番号を出す」をもう一度選び、"
            + "新しい番号で登録してください"

    public nonisolated static func line(for broadcasting: String) -> String {
        "\(line) (\(Codes.broadcastingLabel[broadcasting] ?? broadcasting))"
    }

    public let client: TVHelperClient
    /// Whether a registration with the helper is held, for the screens: the token is in a store they cannot watch.
    public private(set) var isRegistered: Bool
    /// When the helper last said what it has, nil before it has or since `forgetTheCheck`.
    public private(set) var lastCheck: Date?
    /// Whether a fetch is out.
    public private(set) var isFetching = false
    /// The fetch that is out, which whoever asks meanwhile waits for.
    @ObservationIgnored private var fetching: Task<String?, Never>?

    public init(client: TVHelperClient) {
        self.client = client
        isRegistered = client.isRegistered
    }

    /// Registers with the helper by the code the television shows, under `label`, what the helper lists this
    /// device as; first making sure that what answers is the helper. Says what went wrong, or nil. A
    /// registration whose token the device could not keep is not held, and is said as `registrationNotKept`.
    public func register(code: String, label: String) async -> String? {
        do {
            try await client.probe(timeout: 5)
            try await client.pair(code: code, label: label)
        } catch is TVHelperClient.NotKept {
            return Self.registrationNotKept
        } catch {
            return Self.said(error)
        }
        isRegistered = true
        return nil
    }

    /// Forgets the registration. The helper keeps listing this device until it is taken off its list on the
    /// television.
    public func forgetRegistration() {
        client.forgetRegistration()
        isRegistered = false
    }

    /// Whether the helper is to be asked again: never asked, or not within `checkInterval`.
    public func isDue(at now: Date = Date()) -> Bool {
        lastCheck.map { now.timeIntervalSince($0) >= Self.checkInterval } ?? true
    }

    /// Asks the helper again at the next fetch however lately it was asked: for a guide taken over from the other
    /// device, whose marks have been forgotten.
    public func forgetTheCheck() {
        lastCheck = nil
    }

    /// Fetches the television's guide into `store`: the types that are behind (`behind`) -- those the helper has
    /// newer copies of than the cache was filled from, those the cache holds no programmes of, and those it
    /// holds as the recorder's; or every type the helper has programmes of (`every`), as 番組表を更新 asks.
    /// CS4K is left out either way (`GuideRefresh.broadcastingTypes`). Says what went wrong, or nil. One fetch
    /// at a time: asked while one is out, it waits for that one and says what it said.
    ///
    /// A type the television has no guide of, which the cache holds as the recorder's, is emptied once the
    /// helper has said what it has (`notHad`, `GuideStore.empty`), whichever types are fetched after it and
    /// with none to fetch as well. It is emptied with the guide's turn in hand (`GuideRefresh.run`), by what
    /// the cache holds then: a refresh of the recorder's that was out as the television came to give the guide
    /// has the turn first, and what it put in meanwhile is the recorder's by the time this looks.
    ///
    /// Under a line on the host of `link`, the television's, which says each type as it is fetched. The check
    /// is noted once the helper has said what it has (`lastCheck`), and not when it could not be asked. A type
    /// that fails is passed over and said, as the recorder's are (`RecorderDriver.guideFailed`), and its mark is
    /// left, so that it is fetched again; silence ends the fetch and is said after them, as the helper not running
    /// (`notRunning`), the television having just answered. `stored` is called with each type once it is in the
    /// cache.
    ///
    /// Nothing that carries the helper's token is sent before the device at the helper's address has said, in
    /// this fetch, that it is the television the link knows (`fetchTypes`), by the MAC the link knows it by as
    /// the fetch begins. It is asked beside the link, on a client of the driver's that is none of the link's
    /// (`TVDriver.clientBesideTheLink`): whatever the ask comes to, the link is left as it stands -- its session,
    /// its client and when that last heard the television, what its check heard, its line -- and a connect or a
    /// check under way is neither taken for the ask nor waited for. The ask needs no registration, so a
    /// television the app is not registered with gives its guide all the same. Under the fetch's line:
    ///  - silence, or an answer that does not read: the helper is asked nothing, and the fetch says the helper's
    ///    silence as it says it with nothing answering (`TVHelperError.transport`);
    ///  - another television, by its MAC: the helper is asked nothing, and the fetch says it as the link says it
    ///    (`TVDriver.anotherAnswered`);
    ///  - the television let go of while it was asked -- taken away, another registered, the demo entered or
    ///    left: the helper is asked nothing and nothing is said, whatever let go of it having said why.
    /// None of them notes the check, so the next start or return asks again. With no link, or one that is not a
    /// television's, nothing is asked at all, and the fetch says that the app is not connected
    /// (`TVDriver.notConnected`).
    @discardableResult
    public func fetch(every: Bool = false, into store: GuideStore, on link: DeviceLink?,
                      stored: @escaping @MainActor @Sendable (String) async -> Void) async -> String? {
        if let fetching { return await fetching.value }
        let fetch = Task { @MainActor () -> String? in
            guard let link, let television = (link.driver as? TVDriver)?.clientBesideTheLink(at: self.client.host)
            else { return TVDriver.notConnected }
            // The host read once, as the line's own is; and which television the link knows, and since when
            // (`DeviceLink.generation`), as the fetch begins.
            let host = link.owner
            let known = link.session.device
            let began = link.generation
            return await link.underALine(Self.line) { line in
                await self.fetchTypes(every: every, into: store, television: television, knownAs: known,
                                      inPlay: { !link.letGo(since: began) }, host: host, line: line,
                                      stored: stored)
            }
        }
        fetching = fetch
        isFetching = true
        let said = await fetch.value
        fetching = nil
        isFetching = false
        return said
    }

    private func fetchTypes(every: Bool, into store: GuideStore, television: ScalarClient, knownAs mac: String?,
                            inPlay: @escaping @MainActor @Sendable () -> Bool, host: (any LinkHost)?,
                            line: Activities.Token?,
                            stored: @escaping @MainActor @Sendable (String) async -> Void) async -> String? {
        let outcome: GuideRefresh.Outcome
        do {
            outcome = try await Self.fetchTypes(every: every, from: client, into: store, television: television,
                                                knownAs: mac, inPlay: inPlay, checked: {
                self.lastCheck = Date()
            }, onType: { broadcasting in
                if let line { host?.updateActivity(line, to: Self.line(for: broadcasting)) }
                return true
            }, onStored: stored)
        } catch NotAsked.unheard {
            return TVHelperError.transport("").explanation
        } catch NotAsked.another {
            return TVDriver.anotherAnswered
        } catch NotAsked.letGo {
            return nil
        } catch TVHelperError.transport {
            // Past the gate: the television has just answered, and the helper beside it did not.
            return Self.notRunning
        } catch {
            return Self.said(error)
        }
        var lines = RecorderDriver.guideFailed(outcome.failed)
        if outcome.stopped == .silent { lines.append(Self.notRunning) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Why a fetch asked the helper nothing (`fetchTypes`): the device at the television's address did not say
    /// that it is the television saved -- it was silent, or answered something that does not read (`unheard`),
    /// or it is another television, by its MAC (`another`) -- or the television was let go of while it was asked
    /// (`letGo`).
    enum NotAsked: Error, Equatable {
        case unheard
        case another
        case letGo
    }

    /// The fetch's steps, which have no line and keep nothing of their own, for the screens' fetch (`fetch`) and
    /// the overnight run's (`refreshWithNoScreen`): the television is asked which it is, the helper is asked what
    /// it has, the types to fetch are judged -- those it has programmes of that are behind (`behind`), or all of
    /// them (`every`) -- and `checked` is told; then the types are fetched in the guide's one turn
    /// (`GuideRefresh.run`), in which a type the television does not have is emptied first (`notHad`), and each
    /// type answered for has the helper's mark of its copy noted, so that the next fetch passes over a copy it
    /// has. What the turn came to is handed back. What the helper said in place of what it has is thrown, with
    /// nothing asked after it. `onType` and `onStored` are handed to the turn as they are.
    ///
    /// Every request that carries the helper's token is one of these steps, and none is sent before the device at
    /// the helper's address has said, here, that it is the television saved: `television`, a client for that
    /// address, asks it the MAC it wakes on (`getSystemSupportedFunction`, which needs no registration, carries no
    /// cookie and is answered in standby), held against `mac`, the MAC saved with it, by the rule the television's
    /// cookie is held back by (`TVDriver.whoAnswers(_:knownAs:timeout:)`): no MAC saved, or none given, is the
    /// television saved. Silence or an answer that does not read is thrown as `NotAsked.unheard`, another
    /// television as `NotAsked.another`, and `inPlay` answering false once it has said, the caller having let go
    /// of the television meanwhile, as `NotAsked.letGo`; the helper is asked nothing, `checked` is not told, and
    /// nothing is emptied or noted. `television` is a client for the helper's own address, where the token would
    /// go: a television its link has followed to another address, while its helper is still asked at the old
    /// one, is made sure of at the old one.
    ///
    /// They run in the caller's task, and stop once that is cancelled, which is the overnight run's when its time
    /// is up: the screens' fetch is a task of its own that nothing cancels. Cancelled before the television or the
    /// helper is asked, nothing is asked; once the turn has come, nothing is emptied and no file is asked for;
    /// between files, nothing after the file under way (`GuideRefresh.run`, which stores a type whose guide was
    /// that file). No mark is noted once it is cancelled, and what came before is handed back with `cancelled`
    /// set, or `stopped` where the turn turned it away.
    nonisolated static func fetchTypes(every: Bool, from client: TVHelperClient, into store: GuideStore,
                                       television: ScalarClient, knownAs mac: String?,
                                       inPlay: (@MainActor @Sendable () -> Bool)? = nil,
                                       checked: (@MainActor @Sendable () -> Void)? = nil,
                                       onType: (@MainActor @Sendable (String) -> Bool)? = nil,
                                       onStored: (@MainActor @Sendable (String) async -> Void)? = nil)
        async throws -> GuideRefresh.Outcome {
        var cancelled: GuideRefresh.Outcome {
            var outcome = GuideRefresh.Outcome()
            outcome.cancelled = true
            return outcome
        }
        guard !Task.isCancelled else { return cancelled }
        let answering: TVDriver.Answering
        do {
            // Five seconds, as the link's first ask and a run with no screen wait for it.
            answering = try await TVDriver.whoAnswers(television, knownAs: mac, timeout: 5)
        } catch {
            throw NotAsked.unheard
        }
        guard case .saved = answering else { throw NotAsked.another }
        guard await inPlay?() ?? true else { throw NotAsked.letGo }
        // The time can run out while the television is asked.
        guard !Task.isCancelled else { return cancelled }
        let info = try await client.info()
        var types = GuideRefresh.broadcastingTypes.filter { (info.types[$0]?.programs ?? 0) > 0 }
        if !every {
            let held = (try? await store.counts()) ?? [:]
            var filledFrom: [String: Date] = [:]
            for broadcasting in types {
                filledFrom[broadcasting] = try? await store.helperChanged(broadcasting: broadcasting)
            }
            types = behind(types, by: info, held: held, filledFrom: filledFrom)
        }
        await checked?()
        // The turn is taken with nothing to fetch as well: what the television does not have is emptied in it.
        let outcome = await GuideRefresh.run(asked: .only(types), onTurn: {
            // The wait for the turn can be as long as a refresh in front of it.
            guard !Task.isCancelled else { return .turnedAway(nil) }
            let held = (try? await store.counts()) ?? [:]
            for broadcasting in notHad(by: info, held: held) {
                try? await store.empty(broadcasting: broadcasting, notHadBy: TVHelperClient.slot)
            }
            return .fetch(client: client, store: store, from: nil)
        }, onType: onType, onStored: onStored)
        guard !Task.isCancelled else { return outcome }
        for broadcasting in outcome.answered {
            try? await store.noteHelperChanged(broadcasting: broadcasting,
                                               at: info.types[broadcasting]?.changedAt ?? Date())
        }
        return outcome
    }

    /// The overnight run's fetch of the television's guide, with no screen and no link: what is behind, by the
    /// television's own rule, as the app's fetch as it starts asks for it (`fetch` with `every` false), by the
    /// same steps (`fetchTypes`) -- the helper asked what it has, the types behind fetched in the guide's one
    /// turn, a type the television does not have emptied there, and the marks noted -- so that a night after
    /// which the helper's copies have not changed asks for no file. Nothing wakes the television for it: the
    /// helper was measured answering through the night with the television in standby. Whether a programme was
    /// stored.
    ///
    /// The television at the helper's address is asked first which it is, through `television`, a client for
    /// it, and held against `mac`, the MAC saved with it, as the run's sending holds it
    /// (`TVDriver.sendWithNoScreen`): silent, answering something that does not read, or another television, the
    /// helper is asked nothing, nothing is told, noted, emptied or stored, and false is handed back. The ask
    /// carries no cookie, whatever registration `television`'s store holds.
    ///
    /// `fetched` is told the time once a type has been answered for, as the recorder's night tells
    /// (`NightFound.fetched`): not where nothing was behind, not where the helper was silent or answered with
    /// something other than what it has, and not once the caller's task is cancelled, which is what the system
    /// does when the run's time is up. The fetch stops there between files, and nothing is noted or told
    /// from then on; it hands back that nothing was stored, as the recorder's night does once a telling is kept
    /// back (`RecorderDriver.refreshWithNoScreen`). Silence over a type's file ends the fetch with what came
    /// before it, as on the screens, and a type answered before it is told. Nothing is said of the helper:
    /// what the screens' next fetch finds is theirs to say.
    public nonisolated static func refreshWithNoScreen(_ client: TVHelperClient, store: GuideStore,
                                                       television: ScalarClient, knownAs mac: String?,
                                                       fetched: @Sendable (Date) -> Void) async -> Bool {
        guard let outcome = try? await fetchTypes(every: false, from: client, into: store, television: television,
                                                  knownAs: mac),
              !Task.isCancelled
        else { return false }
        if !outcome.answered.isEmpty { fetched(Date()) }
        return outcome.stored > 0
    }

    /// The types of `types` that are behind what the helper has, and are fetched with nobody having pressed:
    /// one the helper saw change since the copy the cache was filled from (`filledFrom`, by type), or that the
    /// cache was never filled from the helper with; one the cache holds no programmes of; and one whose rows
    /// the cache holds as the other device's (`GuideCounts.givenBy`), whatever the marks say -- the television
    /// has not given it. So where the television gives the home's guide, a cache that holds the recorder's
    /// comes round to the television's by the next fetch, however the guide's device was changed. This is the
    /// television's rule; the recorder's is `GuideRefresh.staleTypes`.
    nonisolated static func behind(_ types: [String], by info: TVHelperInfo, held: [String: GuideCounts],
                                   filledFrom: [String: Date]) -> [String] {
        types.filter { broadcasting in
            let changed = info.types[broadcasting]?.changedAt ?? Date()
            let cached = held[broadcasting]
            return filledFrom[broadcasting].map { changed > $0 } ?? true || (cached?.programs ?? 0) == 0
                || cached?.givenBy != TVHelperClient.slot
        }
    }

    /// The types the cache holds as the recorder's that the television has no guide of, by what the helper says
    /// it has: no channel of the type, or channels and no programmes, which is a type no fetch asks it for.
    /// They are emptied (`GuideStore.empty`): the television gives this home's guide, and what the recorder gave
    /// of a type the television does not have would stay the recorder's for good under it. None while the
    /// helper has no copy at all, when it says nothing of what the television has; and never a type that is the
    /// television's own, which keeps what it has until the helper's next copy.
    nonisolated static func notHad(by info: TVHelperInfo, held: [String: GuideCounts]) -> [String] {
        guard !info.types.isEmpty else { return [] }
        return GuideRefresh.broadcastingTypes.filter { broadcasting in
            guard (info.types[broadcasting]?.programs ?? 0) == 0, let cached = held[broadcasting] else { return false }
            return cached.givenBy != TVHelperClient.slot && (cached.channels > 0 || cached.programs > 0)
        }
    }

    private static func said(_ error: any Error) -> String {
        (error as? any DeviceError)?.explanation ?? String(describing: error)
    }
}
