import Foundation
import Observation

/// What a television said of itself, for the screens: kept by its driver rather than in `SessionState`, which
/// holds what every device has. Nil and false until the television has said.
@MainActor
@Observable
public final class TVFacts {
    /// The model, as `getInterfaceInformation` gives it.
    public internal(set) var model: String?
    /// Set when the television answers but takes no cookie of the app's: it is to be registered again.
    public internal(set) var needsPairing = false
    /// The USB disk it records to, as an attach last read it, or as a round sent since has seen it: there
    /// or away, with no sizes.
    public internal(set) var storage: TVStorage?
    /// The keys of its remote, in its own order, as the last attach read them (`ScalarClient.remoteKeys`): the
    /// keys a remote on the screens can offer, and the only ones the driver presses (`TVDriver.press`). Empty
    /// until an attach has read them, and for a television that would not list them then.
    public internal(set) var remoteKeys: [TVRemoteKey] = []

    public init() {}
}

/// What is particular to a Sony BRAVIA in a link. It is asked which television it is, by the MAC it wakes on
/// (`getSystemSupportedFunction`, which it answers in standby), and never woken: one that does not answer could
/// only be sent a magic packet, which may light it, and the app does not light it unasked. The MAC tells it
/// from any other, at an attach and at the check before an operation, and nothing that carries the cookie is
/// sent before the television has said it. An attach reads that, its model, and its
/// USB disk -- the read that needs a registration, so the one that says whether there is one -- and renews the
/// cookie when it is past half its life.
///
/// What is asked of a television after its attach is here as well (`reservations`, `refreshReservations`,
/// `cancel`, `update`, `sendWhatWaits`, `reserve`, `resend`): the steps, what each can come to, and the
/// sentence said for it, through the link this is the driver of and that link's host. It is asked of the
/// driver alone, which is handed no link: with its link gone nothing is sent. The app keeps what comes back.
/// Its recordings are in `TVRecordings.swift`, and the keys of its remote in `TVRemote.swift`.
/// A run with no screen asks the television through the same client and round, without a link
/// (`sendWithNoScreen`).
@MainActor
public final class TVDriver: LinkDriver {
    public let facts = TVFacts()
    /// The link holds the driver, so weak. Each operation reads it once, as it is asked for, and goes through
    /// on the link it found there.
    public weak var link: DeviceLink?
    private let credentials: any TVCredentialStore
    /// What the television lists the app as, among the devices registered with it.
    private let nickname: String
    /// Whether the app is in front, the only place a renewal is asked for. A television that no longer lists
    /// the app turns one down in standby and shows nothing (error 40005, seen minutes after it was switched
    /// off), but with its display on it puts a PIN on the screen. So the reader is to be there. One that lists
    /// the app renewed in standby with nothing shown, more than five hours after it was switched off as well.
    private let inFront: @MainActor () -> Bool
    /// The read of the reservations that is out, which whoever asks meanwhile waits for.
    private var reading: Task<[Reservation]?, Never>?
    /// The read of the recordings that is out, as `reading` is of the reservations.
    var titlesReading: Task<TVTitles?, Never>?
    /// When the list of recordings was first read empty over a disk that holds something, nil while it is not:
    /// what the wait for it is counted from (`settled`).
    var listEmptySince: Date?
    /// How long a list that may still be coming is waited for.
    let titlesWait: TVTitlesWait
    /// How long the television, once it has said it is active, is taken to be so still before a key of the remote
    /// (`LinkRules.powerKnownFor`), and when it last said so, under which count of televisions let go of
    /// (`DeviceLink.generation`): nil while that is not known (`TVRemote.swift`).
    let powerKnownFor: TimeInterval
    var activeAt: (at: Date, generation: Int)?

    /// `powerKnownFor` is given only by the tests, which have no seconds to wait.
    public init(credentials: any TVCredentialStore, nickname: String, inFront: @escaping @MainActor () -> Bool,
                titlesWait: TVTitlesWait = .afterAStart, powerKnownFor: TimeInterval = LinkRules.powerKnownFor) {
        self.credentials = credentials
        self.nickname = nickname
        self.inFront = inFront
        self.titlesWait = titlesWait
        self.powerKnownFor = powerKnownFor
    }

    public var probeTimeout: TimeInterval { 5 }

    public var noAnswerLine: String { ScalarError.transport("no answer").explanation }

    /// Only while the session is still connected: silence is said once, so that a read which waited its turn
    /// behind the request that met it does not write over what that one said -- a delete that may have arrived.
    public func takesSilenceOnARead(_ link: DeviceLink) -> Bool { link.session.connected }

    public func makeClient(for link: DeviceLink) -> any LinkClient {
        ScalarClient(host: link.host, transport: link.environment.transport(link.host), credentials: credentials,
                     madeBy: link.session.clients)
    }

    public func canWake(_ link: DeviceLink) -> Bool { false }

    public func sendPacket(_ link: DeviceLink) {}

    // MARK: - attaching

    /// The first ask needs no registration: the MAC that says which television this is. Then the model, which is
    /// only shown, and the keys of its remote, which need no registration either and are kept for a remote on the
    /// screens (`TVFacts.remoteKeys`): each is read as a read the app can do without is (`silenceOnly`), so that a
    /// television that will not say them is attached all the same, with a remote of no keys, and only silence
    /// ends the attach. Then the USB disk, which needs the registration: a television that refuses it answered, so
    /// it is there and is not given up on, but nothing can be asked of it until it is registered again. What
    /// waits is sent last, as a recorder's attach does.
    ///
    /// Something that answers the first ask and is not the television saved -- another television, by its MAC,
    /// or a device that is no television, by an answer no television gives a method that needs no registration
    /// -- is the television not being there, to the connect: the session is left as silence leaves it, so the
    /// connect goes on to look for it elsewhere (`findElsewhere`), and gives up, as on silence, when it is not
    /// found. A lease handed to another device is the ordinary way a television's address changes, and port 80
    /// is answered by many. Nothing that carries the cookie has been sent to it by then. Its line says what
    /// answered, until a look finds the television.
    ///
    /// A call for a PIN (401) at the first ask is looked past the same way while there is a MAC saved to look
    /// for the television by: the first ask needs no registration, and a television has been seen to call for a
    /// PIN only when it is asked to register, with its panel on. Followed elsewhere, the television is attached
    /// there. Found where the 401 came from, or not found, it is the television wanting the registration, as the
    /// attach says of a 401 with no MAC saved (`notFollowed`). A 403 at the first ask is not looked past.
    ///
    /// An attach that fails otherwise says why on the host's line, but for one: silence, where the line is what
    /// a create, a delete or a key of the remote that met silence left there. Silence is said once
    /// (`takesSilenceOnARead`). That sentence says the request may have arrived, which is all the reader has to
    /// go by until the television answers, and that the television is silent still adds nothing to it. An attach
    /// that goes through clears the line.
    public func attach(_ link: DeviceLink, client: any LinkClient, what: String? = "接続中",
                       timeout: TimeInterval? = nil, quiet: Bool = false) async -> Bool {
        await attach(link, client: client, what: what, timeout: timeout, quiet: quiet, looksPastAPIN: true)
    }

    /// The attach, with whether a call for a PIN at the first ask is looked past: not by the attach a look
    /// makes where it found the television, since no second look follows it.
    private func attach(_ link: DeviceLink, client: any LinkClient, what: String?, timeout: TimeInterval?,
                        quiet: Bool, looksPastAPIN: Bool) async -> Bool {
        guard let client = client as? ScalarClient else { return false }
        pinCalledFor = nil
        let owner = link.owner
        // A line that says which device, beside the recorder's own when both connect at once.
        var activity: Activities.Token?
        if what != nil { activity = owner?.beginActivity(Self.connectingLine) }
        defer { if let activity { owner?.endActivity(activity) } }
        do {
            let identity: String
            do {
                guard case .saved(let which) = try await whoAnswers(client, on: link, timeout: timeout) else {
                    // Its cookie would not be good here, and what waits was made for the television registered.
                    notThere(link, answered: Self.anotherAnswered)
                    return false
                }
                identity = which
            } catch let error as any DeviceError where looksPast(error, on: link, pin: looksPastAPIN) {
                notThere(link, answered: error.explanation)
                if error.failure == .needsPairing { pinCalledFor = error }
                return false
            }
            // It said it is the television saved: a look that found nothing is worth making again, and what
            // a check heard in its place is over.
            lookedInVain = []
            link.heardInstead = nil
            listEmptySince = nil
            link.session.identified(as: identity, heardBy: client)
            owner?.keepAddress(link.host)
            if !identity.isEmpty { owner?.keepMAC(identity) }
            if let model = try await RecorderError.silenceOnly({ try await client.interface().modelName }),
               !model.isEmpty {
                facts.model = model
            }
            facts.remoteKeys = try await RecorderError.silenceOnly { try await client.remoteKeys() } ?? []
            facts.storage = try await client.storage()
            facts.needsPairing = false
            // The client that has heard which television answers it and that its cookie is taken: the one that
            // may be asked what needs the registration (`canBeAsked`). Until an attach has got this far nothing
            // is asked on the strength of the last one's.
            link.attachedClient = client
            if inFront(), credentials.load()?.renewalDue(now: Date()) == true {
                // A renewal that fails costs nothing: the cookie in hand is still good.
                _ = try await RecorderError.silenceOnly { try await client.renew(nickname: nickname) }
            }
            link.session.answered()
            owner?.problem = nil
            await owner?.sendWhatWaits()
            guard !link.session.unreachable else { return false }
            link.session.attached()
            return true
        } catch is DeviceLetGo {
            // The client was retired: the television was let go of during the attach, and whatever let go of
            // it has said why. Nothing of it is the session's or the line's now.
            return false
        } catch {
            let deviceError = error as? any DeviceError
            if deviceError?.failure == .needsPairing { facts.needsPairing = true }
            link.session.attachFailed(deviceError?.failure)
            let saidAlready = deviceError?.failure == .silent
                && [Self.createMetSilence, Self.mayHaveArrived, Self.instructionMayHaveArrived].contains(owner?.problem)
            if !saidAlready, !quiet || !link.session.unreachable {
                owner?.problem = deviceError?.explanation ?? String(describing: error)
            }
            return false
        }
    }

    /// Who answers at the client's address, as the first ask of an attach and the check before an operation
    /// both ask it, and as a run with no screen and the helper's guide ask it before anything that carries a
    /// registration goes there (`whoAnswers(_:knownAs:timeout:)`).
    enum Answering {
        /// The television saved, or one the session cannot tell from it: the MAC it wakes on, normalised,
        /// empty when it gives none.
        case saved(String)
        /// Another television, by its MAC.
        case another
    }

    /// Asks `getSystemSupportedFunction`, which needs no registration and which a television answers in
    /// standby, for the MAC it wakes on, and holds that against the session's by `SessionState.recognition`:
    /// one known by no MAC, or giving none, is taken for the one saved. Whatever else comes back -- silence, a
    /// refusal, a fault, an answer that does not read -- is thrown, for the caller to read: the attach and the
    /// check read it each in its own way.
    private func whoAnswers(_ client: ScalarClient, on link: DeviceLink,
                            timeout: TimeInterval?) async throws -> Answering {
        let identity = try await Self.identity(of: client, timeout: timeout)
        return link.session.recognises(identity: identity) == .another ? .another : .saved(identity)
    }

    /// The same ask, held against `mac`, the MAC saved with the television, by the same rule
    /// (`SessionState.recognition(of:knownAs:)`): for what has no session to ask -- a run with no screen -- or
    /// asks beside the link and leaves it as it stands (the helper's guide, `TVHelperGuide.fetchTypes`). No MAC
    /// saved, or none given, is not another. What else comes back is thrown, as above.
    nonisolated static func whoAnswers(_ client: ScalarClient, knownAs mac: String?,
                                       timeout: TimeInterval?) async throws -> Answering {
        let identity = try await identity(of: client, timeout: timeout)
        return SessionState.recognition(of: identity, knownAs: mac) == .another ? .another : .saved(identity)
    }

    /// The MAC the television at `client`'s address wakes on, normalised, and empty when it gives none. The
    /// method needs no registration, and the client sends it with no cookie (`ScalarClient.wakeOnLANAddress`).
    private nonisolated static func identity(of client: ScalarClient, timeout: TimeInterval?) async throws -> String {
        (try await client.wakeOnLANAddress(timeout: timeout)).flatMap(WakeOnLan.normalise) ?? ""
    }

    /// A client for the television at `host` that is none of the link's, for a read that is to leave the link
    /// as it stands -- its client, when its device last answered, what its check heard, its line -- as the
    /// helper's guide's ask of who answers at the helper's address does (`TVHelperGuide.fetch`). Made as the
    /// link's are, on the link's way to the television and with the driver's registration store, and enrolled
    /// among none of the link's clients, so that a let-go retires nothing of it: whoever asks through it asks the
    /// link afterwards whether the television was let go of meanwhile. Nil with the link gone.
    func clientBesideTheLink(at host: String) -> ScalarClient? {
        guard let link else { return nil }
        return ScalarClient(host: host, transport: link.environment.transport(host), credentials: credentials)
    }

    /// Whether the first ask of an attach failing with `error` is the television not being there, to the
    /// connect: an answer no television gives this method -- an HTTP status a television does not give, an
    /// answer it does not write, a code this client does not know: a printer, a NAS or a router's page --
    /// and, where `pin` and the session knows the television by a MAC to look for it by, a call for a PIN
    /// (401). A 403, a 503, a code a television is known to give and silence are the television's.
    private func looksPast(_ error: any DeviceError, on link: DeviceLink, pin: Bool) -> Bool {
        if case .unexpected = error.failure { return true }
        guard pin, case .http(status: 401, _)? = error as? ScalarError else { return false }
        return !(link.session.device ?? "").isEmpty
    }

    /// What answered the first ask is not taken for the television saved: left as silence leaves the session,
    /// with what answered on the line. Not connected to it, and not taken for anything of the television's.
    private func notThere(_ link: DeviceLink, answered line: String) {
        link.session.strangerAnswered()
        link.session.attachFailed(.silent)
        link.owner?.problem = line
    }

    /// The call for a PIN an attach looked past (`looksPast`), for the look that follows it to read
    /// (`findElsewhere`), which takes it; nil otherwise. Each attach begins without it.
    private var pinCalledFor: (any DeviceError)?

    public static let connectingLine = "テレビに接続中"

    /// Said when another television answers at the television's address, by its MAC: by an attach that met
    /// it, and by the link when the check before an operation met it (`check`).
    public nonisolated static let anotherAnswered = "追加したテレビとは別の機器が応答しました。"
        + "設定の「テレビ」で「テレビを外す」を選んでから、もう一度追加してください。"
    public var anotherAnsweredLine: String { Self.anotherAnswered }

    /// Never: see the type's description.
    public func wakeAndAttach(_ link: DeviceLink, client: any LinkClient) async -> Bool { false }

    /// On the strip while a television that did not answer at its address is looked for at the others.
    public static let lookingLine = "テレビを探しています"

    /// The networks on which a look did not lead to the television at another address, since the television
    /// last said it is the one saved: no look is made on them again until it does. The driver's, so that it
    /// lasts as long as the link: a launch, a registration and the end of the demo start without it.
    ///
    /// A recorder is looked for after every waking that failed, and a waking that fails is rare. A television
    /// is never woken, and is looked for after any silence; one that is silent in standby would cost a look
    /// through the whole subnet -- a request to port 80 of every address, and the strip saying so for some
    /// seconds -- at every launch, return and pull. A television that comes back at another address while the
    /// app stays open on the same network is found at the next launch.
    private var lookedInVain: Set<String> = []

    /// Looks for the television at the other addresses of its subnet, by the MAC it wakes on, which is what
    /// tells it from any other, and attaches where it answers. Reached from a connect alone, once its first ask
    /// met silence, something that is not the television or a call for a PIN (`attach`) and the local network
    /// permission was not why: the check before an operation and the runs with no screen never look elsewhere.
    ///
    /// Nothing is looked for when the session does not know which television this is, when the app gives
    /// nowhere to look (the demo, the background, a Wi-Fi the address is not on), or when a look on this network
    /// has already not led to it (`lookedInVain`). Found, the address moves -- and is written down by the host
    /// -- and a client of its own attaches there, which asks the MAC before anything carries the cookie, as
    /// every attach does. Not found, the line of what went wrong is put back. After a call for a PIN, a
    /// television found where that came from is not attached to again: it is the television asking for the
    /// registration there, as one not found is (`notFollowed`).
    public func findElsewhere(_ link: DeviceLink) async -> DeviceFailure? {
        let pin = pinCalledFor
        pinCalledFor = nil
        guard let identity = link.session.device, !identity.isEmpty else { return notFollowed(link, pin) }
        // Where it was asked, not where the phone is once the look is over.
        let network = link.environment.networkSignature()
        guard !lookedInVain.contains(network) else { return notFollowed(link, pin) }
        let hosts = link.environment.hostsNear(link.host)
        guard !hosts.isEmpty else { return notFollowed(link, pin) }
        let owner = link.owner
        // What went wrong at the address is not the last word yet: it is put back if the look finds nothing.
        let failure = owner?.problem
        owner?.problem = nil
        let activity = owner?.beginActivity(Self.lookingLine)
        let found = await link.environment.findTelevision(identity, hosts)
        if let activity { owner?.endActivity(activity) }
        guard let found, pin == nil || found != link.host else {
            owner?.problem = failure
            lookedInVain.insert(network)
            return notFollowed(link, pin)
        }
        // Followed past a call for a PIN: the network is looked on once, and an attach there that calls for one
        // too is not to set off a second look (an attach that hears the MAC empties the set again).
        if pin != nil { lookedInVain.insert(network) }
        link.host = found
        let client = makeClient(for: link)
        link.client = client
        return await attach(link, client: client, what: "接続中", timeout: probeTimeout, quiet: false,
                            looksPastAPIN: false) ? nil : link.whyNotAttached
    }

    /// What a connect comes to when the look did not lead to the television: silence, as its first ask read,
    /// or, where that was a call for a PIN (`pin`), the registration wanted, as an attach that is not to look
    /// says of it. The session is left as a refusal leaves it, so nothing is given up.
    private func notFollowed(_ link: DeviceLink, _ pin: (any DeviceError)?) -> DeviceFailure {
        guard let pin else { return .silent }
        facts.needsPairing = true
        link.session.attachFailed(pin.failure)
        link.owner?.problem = pin.explanation
        return link.whyNotAttached
    }

    // MARK: - after the attach

    /// Whether what needs the registration can be asked: the television answered the last time, takes the
    /// app's cookie, and the client in the link is the one whose attach heard it and had the cookie taken
    /// (`DeviceLink.clientIsAttached`). The first two both, since an attach that ended in a 403 leaves the
    /// session connected: the television said which it is before it refused. The third because a connect under
    /// way has a client of its own and the session still says what the last one found: another television may
    /// be at the address by now, and the cookie is not for it. An attach that got that far and then met silence
    /// sending what waits leaves its client the link's attached one, and the television still cannot be asked:
    /// its session is lost. Never with the link gone. A check before an operation that heard something else
    /// than the television saying which it is leaves this as it was: what is asked next makes the check again,
    /// and sends only once a check has heard it (`mayBeSent`).
    public var canBeAsked: Bool { link.map { canBeAsked(on: $0) } ?? false }

    func canBeAsked(on link: DeviceLink) -> Bool {
        link.clientIsAttached && link.session.connected && !facts.needsPairing
    }

    /// Whether what needs the registration may be sent, read after the check before an operation has
    /// answered: the link may be sent to -- its client is the one whose attach went through, the session is
    /// connected, and the last check heard the television say which it is (`DeviceLink.mayBeSent`) -- and no
    /// registration is wanted. While the check has heard something else in its place
    /// (`DeviceLink.heardInstead`), which this driver's check writes there, nothing that carries the cookie is
    /// sent, and an operation makes its check whatever the time since the address last answered
    /// (`DeviceLink.checksAgain`).
    func mayBeSent(on link: DeviceLink) -> Bool {
        link.mayBeSent && !facts.needsPairing
    }

    /// The lines on screen while the reservations are read and while one is deleted: they say which device,
    /// beside the recorder's own.
    public static let readingLine = "テレビの予約一覧を取得中"
    public static let deletingLine = "テレビの予約を削除中"

    /// Said when a reservation to delete is not in the list just read. Not that it was deleted: all that is
    /// seen is that the television lists nothing under its id.
    public static let notInList = "この予約はテレビの予約一覧に見つかりませんでした。一覧を更新しました。"
    /// Said when the id is listed and is no longer the reservation held (`TVTarget.changed`).
    public static let listChanged = "テレビ側で予約が変更されていました。一覧を更新したので、もう一度お試しください。"
    /// Said when a delete or a change met silence. Whether it arrived is not known, which is why it is not
    /// sent again.
    public static let mayHaveArrived = "送信の途中でテレビの応答がなくなりました。届いている場合もあるため、"
        + "送り直していません。再接続してから一覧で確かめてください。"
    /// Said when the television answers that it has no such reservation and goes on listing it.
    public static let deleteRefused = "テレビが削除を受け付けませんでした (41200)。"
    /// For the link to say when nothing could be asked because the app is not connected, unless the local
    /// network permission is why (`whyNotConnected`).
    public static let notConnected = "テレビに接続していません。テレビの電源とネットワーク接続を確かめてください。"
    /// Why something the reader asked for was not sent at all: the app is not connected. While the local network
    /// permission is what stands in the way (`SessionState.connectBlocked`), the title the screens give that
    /// (`LocalNetwork.accessNotAllowed`), as the recorder's driver says it; otherwise `notConnected`. What the
    /// link says on the host's line when it has nothing to ask (`LinkDriver.whyNotConnected`).
    public var whyNotConnected: String {
        link?.session.connectBlocked == true ? LocalNetwork.accessNotAllowed : Self.notConnected
    }

    /// What the sheet that adds a television says of what answered at the address it was given
    /// (`ScalarClient.presence`), when it cannot go on to the registration: nil for a television that is on,
    /// which it goes on to.
    public static func says(_ presence: TVPresence) -> String? {
        switch presence {
        case .nothing: "応答がありません。アドレスと、テレビがネットワークにつながっていることを確かめてください。"
        case .notATelevision: "このアドレスの機器は、テレビとして応答しませんでした。"
        case .standby: "テレビの電源が切れています。テレビの電源を入れて、放送を映してから、もう一度お試しください。"
        case .on: nil
        }
    }

    /// Said when the television turned down the PIN the reader typed.
    public static let pinTurnedDown = "登録できませんでした。テレビの画面の番号を確かめて、もう一度入力してください。"

    /// What the television is set to record, read now: nil when it could not be read, and the host's line
    /// says why. A television that cannot be asked is sent nothing and nothing is said of it: the screens ask
    /// this as they appear, and the line an earlier operation left is not theirs to write over.
    public func reservations() async -> [Reservation]? {
        guard let link, canBeAsked(on: link) else { return nil }
        return await read(link)
    }

    /// What pulling the list down asks for, when the television can be asked: what waits is sent, and then
    /// the list is read now, as `reservations` reads it, so that what was just made is in it. When it cannot,
    /// the reader has asked for it to be tried again: a connect, which tells the host when it reaches the
    /// television (`reached`), and nil -- the host reads the list from there, inside the connect, and what a
    /// connect that got nowhere has to say is on its line.
    public func refreshReservations() async -> [Reservation]? {
        guard let link else { return nil }
        guard canBeAsked(on: link) else {
            await link.connect()
            return nil
        }
        // Through the host, as an attach asks for it: the host says what became of it.
        await link.owner?.sendWhatWaits()
        // A sending that lost the television, or its registration, has said so: a read would write over that.
        guard canBeAsked(on: link) else { return nil }
        return await read(link)
    }

    /// One read at a time. The list is asked for when a screen appears, when it is pulled down and when the
    /// television has just been connected to, and these come together: whoever asks while a read is out gets
    /// its answer, and no second request is sent. One still out when a delete has gone through was sent after
    /// that delete -- the client sends one request at a time -- so its answer shows it.
    private func read(_ link: DeviceLink, underALine: Bool = true) async -> [Reservation]? {
        if let reading { return await reading.value }
        let read = Task {
            defer { self.reading = nil }
            return await self.readNow(link, underALine: underALine)
        }
        reading = read
        return await read.value
    }

    /// The read itself, as one operation through the link (`DeviceLink.run`): under a line of its own unless
    /// it is a step of something that has one, the television made sure of first -- inside a connect that
    /// answers at once -- and a read that goes through clears the line of what went wrong, as any operation
    /// does. How it failed the link says; what that tells of the registration is kept here (`note`). A check
    /// that heard something else than the television saying which it is sends nothing: what it heard is
    /// what the read failed as, and is said as the check said it (`DeviceLink.heardInstead`).
    ///
    /// It is sent on the link's client, read once the check has answered, as it was before the read went
    /// through the link, and not on the one `run` hands over, which was in hand as the check was asked. No
    /// way was found for the two to differ at one address -- a connect asked for while a check is out waits
    /// for it and makes no client -- and the read is left as it was all the same. A reminder to watch is no
    /// reservation and is left out (`TVScheduleRow.reservation`).
    private func readNow(_ link: DeviceLink, underALine: Bool) async -> [Reservation]? {
        let line = underALine ? Self.readingLine : nil
        let read = await link.run(line: line, evenIfRecent: link.checksAgain) { _ in
            if let heard = link.heardInstead { throw heard }
            // A connect begun since this read's check put a client of its own in the link, which has not yet
            // heard which television answers there: nothing goes to it with the cookie until it has.
            guard self.canBeAsked(on: link) else { return [Reservation]?.none }
            return try await (link.client as? ScalarClient)?.schedules().compactMap { $0.reservation() }
        }
        switch read {
        case .success(let list):
            return list
        case .failure(let failure):
            note(failure)
            return nil
        }
    }

    /// What a request sent after the attach failed as, where the screens read it: told apart and said by the
    /// link (`OperationFailure.init`, `DeviceLink.say`), and noted here. It is said as a read's is, in the
    /// television's own words: silence met by what changes the television has a sentence of its own, which
    /// the operation that sent it says itself (`cancel`, `update`).
    func say(_ error: any Error, on link: DeviceLink) {
        note(link.say(OperationFailure(error, sending: nil)))
    }

    /// What the driver keeps of a failure the link has said. A refusal for want of a registration is put down
    /// at once: the app was taken off the television's list while the link stood, the next attach may be a
    /// long way off, and the screens are to ask for the registration now; the next attach that goes through
    /// takes it back.
    func note(_ failure: OperationFailure) {
        if case .refused(.needsPairing, _) = failure { facts.needsPairing = true }
    }

    /// Takes a reservation off the television. What it came to, with its sentence, and the freshest list read on
    /// the way for the caller to keep, nil when none was read. The result is nil for a row that is not the
    /// television's.
    ///
    /// A reservation that is not a television's is refused before anything else: nothing is read, sent or
    /// said for it, and there is no result. It is another device's to delete, and looked for here it could
    /// only be taken for a row of the television's.
    ///
    /// Turned away at the door, with nothing sent and no line -- the sentence is in the result, and what an
    /// earlier operation left on the line stays (`Reserved`): the link gone, which says that the app is not
    /// connected; a television that cannot be asked, for which the registration it wants, or that the app is
    /// not connected, is said as a change says it. Otherwise the list is read first and the reservation found
    /// in it (`tvTarget`): the row sent is the one just read, and a reservation that has gone, or whose id is
    /// now another's, is not written to, which the result says. A read that fails sends nothing, nor does a
    /// check before it that did not hear the television say which it is: what the link said of it is on the
    /// line, and the result says it again. The delete is sent once. Silence there may be a delete that
    /// arrived, so nothing is sent after it, the row stays listed until a read says otherwise, and the line
    /// and the result say so. An answer that the television has no such reservation (41200) is settled by
    /// reading again, and the result says by the list read then whether the row is still listed. Any other
    /// refusal is said in the television's words, on the line and in the result, and one for the cookie puts
    /// down that the registration is wanted. After a delete that went through the list is read once more, and
    /// the row is taken out of whatever comes back: a television a moment behind itself must not bring it
    /// back, and the delete counts though that read fails.
    ///
    /// The reads on the way go under the delete's line, not one of their own. When making sure of the
    /// television ends at the local network permission, the reason is on the session (`connectBlocked`) and
    /// not on the line, and the result says that the local network is not allowed (`whyNotConnected`), as at
    /// the door while the permission is waited for. Asked for by the reader, a delete
    /// is carried through on the link it began on though the app has let go of that link meanwhile, as far as
    /// what was already on the wire: the link is read once, here, and held to the end, and a link let go of
    /// with its device (`DeviceLink.forgetTheDevice`) sends nothing more that waited in its client's queue.
    /// Two cancels of one reservation at once would each send their delete; the screens hold the second back
    /// while the first is out (the host's `isBusy`).
    public func cancel(_ reservation: Reservation) async -> (deleted: Altered?, list: [Reservation]?) {
        guard reservation.device == .tv else { return (nil, nil) }
        guard let link else { return (.notDone(Self.notConnected), nil) }
        guard canBeAsked(on: link) else {
            return (.notDone(facts.needsPairing ? ScalarError.notRegistered.explanation : whyNotConnected), nil)
        }
        let owner = link.owner
        // What the link said on the line of a read or a check that failed, as for a change.
        func whatTheLinkSaid() -> Altered { .notDone(owner?.problem ?? whyNotConnected) }
        let line = owner?.beginActivity(Self.deletingLine)
        defer { if let line { owner?.endActivity(line) } }
        guard await link.ensureUp(evenIfRecent: link.checksAgain), mayBeSent(on: link),
              let client = link.client as? ScalarClient,
              let list = await read(link, underALine: false) else { return (whatTheLinkSaid(), nil) }
        let target = list.tvTarget(of: reservation)
        guard case .found(let listed) = target, let row = listed.tvRow else {
            return (.notDone(target == .gone ? Self.notInList : Self.listChanged), list)
        }
        do {
            try await client.deleteSchedule(row)
        } catch let error as any DeviceError where error.failure == .silent {
            link.lost()
            owner?.problem = Self.mayHaveArrived
            return (.notDone(Self.mayHaveArrived), list)
        } catch let error as any DeviceError where error.failure == .unknownItem {
            // The read comes first: one that goes through clears the line, and one that fails has said why.
            guard let newer = await read(link, underALine: false) else { return (whatTheLinkSaid(), list) }
            return (.notDone(newer.contains { $0.id == row.id } ? Self.deleteRefused : Self.notInList), newer)
        } catch is DeviceLetGo {
            // Not sent: the client was retired, its link dropped while the delete waited its turn. The host that
            // would show the link's line has gone with it.
            return (.notDone(Self.notConnected), nil)
        } catch {
            say(error, on: link)
            return (.notDone((error as? any DeviceError)?.explanation ?? String(describing: error)), list)
        }
        let after = await read(link, underALine: false) ?? list
        return (.done(saying: nil), after.filter { $0.id != row.id })
    }

    // MARK: - changing one

    /// The line on screen while a change is out.
    public static let changingLine = "テレビの予約を変更中"
    /// Said of a reservation whose programme has begun, by the start it is held or listed with: it is not
    /// changed from then on.
    public nonisolated static let changeBegun = "放送が始まった予約は変更できません。"
    /// Said of a reservation made by its times: no television has been seen to take a change of one through
    /// the app's own client, so none is sent until one has.
    public nonisolated static let changeByTimesNotYet = "時刻を指定した予約の変更は、テレビにはまだ送れません。"
    /// Said when the television answered a change as taken and its list goes on showing the repeat the row
    /// had.
    public static let changeNotReflected = "変更がテレビの予約一覧に反映されていません。一覧を更新しました。"
    /// Said when the television answered a change as taken and its list no longer has the reservation as it
    /// was: it is to be looked at on the television itself, since the reservation may be gone.
    public static let goneAfterAChange = "テレビは変更を受け付けたと答えましたが、この予約が一覧に見つかりません。"
        + "テレビ本体の予約一覧で確かめてください。"
    /// Said when the television answers that it has no such reservation and goes on listing it.
    public static let changeRefused = "テレビが変更を受け付けませんでした (41200)。"
    /// What a sheet says under the button that sends a change of a television's reservation: a television
    /// records in its one mode, so there is nothing else to change.
    public static let changesTheRepeatOnly = "テレビの予約なので、毎回録画だけを変えられます。"

    /// Why a television's reservation cannot be changed now, or nil when it can. One made by its times, which
    /// has no programme id, is not changed at all for now: a television sent a change of one by a script
    /// changed it in place, but none has been seen to take one through the app's own client. That is settled
    /// without the clock, and comes first. Then the programme has begun, by its start, whatever its status
    /// says: a television has only been seen to list `notStarted`, and has never been sent a change of a
    /// reservation being recorded. For the door of `update`, which asks it of the row held and again of the
    /// row just read, and for the sheets, which offer no change the door would turn away.
    public nonisolated static func whyNot(changing reservation: Reservation, now: Date = Date()) -> String? {
        if reservation.eventID == nil { return changeByTimesNotYet }
        return reservation.start <= now ? changeBegun : nil
    }

    /// What a television's reservation can be changed to, by name, in the order a sheet lists them: what a
    /// programme starting at its start is offered (`repeats(startingAt:)`), and the row's own repeat after
    /// them when it is not among them, so that a picker can show what the row has. Picking that one is no
    /// change, and the door turns it away. Empty when `whyNot(changing:)` has a reason, and for a repeat the
    /// tables have no name for: a picker would show it as another, and send that.
    public nonisolated static func repeats(changing reservation: Reservation, now: Date = Date()) -> [String] {
        guard whyNot(changing: reservation, now: now) == nil, let own = reservation.repeatName else { return [] }
        let offered = repeats(startingAt: reservation.start)
        return offered.contains(own) ? offered : offered + [own]
    }

    /// Changes the repeat of a television's reservation, in place: one request carrying the list's own id and
    /// every value of the row as the list gave it, with only the repeat new (`ScalarClient.changeSchedule`).
    /// Never a delete and a create, so the programme is never left unreserved. What it came to, with its
    /// sentence, and the freshest list read on the way for the caller to keep (nil when none was read). The
    /// result is nil for a row that is not the television's: it is another device's to change, and nothing is
    /// read, sent or said for it.
    ///
    /// Turned away at the door, with nothing sent, no line and no connect -- the sentence is in the result,
    /// and what an earlier operation left on the line stays (`Reserved`): the link gone; a reservation made by
    /// its times, and a programme that has begun by the start the row is held with (`whyNot(changing:)`); a
    /// television that cannot be asked, for which the registration it wants, or that the app is not
    /// connected, is said as the delete says it. The reader pulls the list down to connect again, as for a
    /// delete.
    ///
    /// Otherwise the list is read first, under the change's line, the television made sure of before it, and
    /// the reservation found in it (`tvTarget`): one that has gone, or whose id is now another programme's,
    /// is not written to. The row sent is the one just read -- a title the television has given it since, a
    /// start it has moved a programme to -- and the door's two rules are asked again of it, with the clock
    /// read again: a programme the television moved earlier, or that began during the read, is sent nothing,
    /// and nor is a repeat that is not one this row is offered at the start it now has, which turns away
    /// the row's own repeat as well -- picking that one is no change. A read that fails sends nothing, and
    /// the result says what the link said of it on the line; so does a check before it that did not hear the
    /// television say which it is.
    ///
    /// The change is sent once. Silence there may be a change that arrived: nothing is sent after it, the
    /// television is given up on, and the line and the result say so, as for a delete. An answer that the
    /// television has no such reservation (41200) is settled by reading again. Any other refusal is said in
    /// the television's words, on the line and in the result, and one for the cookie puts down that the
    /// registration is wanted.
    ///
    /// After a change that was answered, the list is read once more. One that shows the row with the repeat
    /// sent is a change made, with what the change left marked as losing (`ScalarClient.remark(changing:)`).
    /// The old repeat, or the row gone or another programme's, is said as such. A read that fails still
    /// counts the change, as a delete counts, and the list handed back is the one read before with the repeat
    /// that was sent: the television answered the change as taken. A change asks nothing first of what it
    /// would stop from recording, and is never kept on the phone to go later, as the recorder's change does
    /// not and is not: what it left marked is said once it is made.
    public func update(_ reservation: Reservation,
                       repeating: String) async -> (altered: Altered?, list: [Reservation]?) {
        guard reservation.device == .tv else { return (nil, nil) }
        guard let link else { return (.notDone(Self.notConnected), nil) }
        if let why = Self.whyNot(changing: reservation) { return (.notDone(why), nil) }
        guard canBeAsked(on: link) else {
            return (.notDone(facts.needsPairing ? ScalarError.notRegistered.explanation : whyNotConnected), nil)
        }
        let owner = link.owner
        // What the link said on the line of a read or a check that failed: the check's no for the permission
        // clears the line, and why the app is not connected stands for it.
        func whatTheLinkSaid() -> Altered { .notDone(owner?.problem ?? whyNotConnected) }
        return await link.underALine(Self.changingLine) { _ -> (altered: Altered?, list: [Reservation]?) in
            guard await link.ensureUp(evenIfRecent: link.checksAgain), self.mayBeSent(on: link),
                  let client = link.client as? ScalarClient,
                  let list = await self.read(link, underALine: false) else { return (whatTheLinkSaid(), nil) }
            let target = list.tvTarget(of: reservation)
            guard case .found(let listed) = target, let row = listed.tvRow else {
                return (.notDone(target == .gone ? Self.notInList : Self.listChanged), list)
            }
            if let why = Self.whyNot(changing: listed) { return (.notDone(why), list) }
            guard Self.repeats(startingAt: listed.start).contains(repeating),
                  let code = Codes.repeatCodes[repeating],
                  let repeatType = TVReservationBody.repeatType(for: code, start: listed.start) else {
                return (.notDone(ScalarClient.repeatNotTaken), list)
            }
            do {
                try await client.changeSchedule(row, repeatType: repeatType)
            } catch let error as any DeviceError where error.failure == .silent {
                _ = link.say(.silentAfterSending(sentence: Self.mayHaveArrived))
                return (.notDone(Self.mayHaveArrived), list)
            } catch let error as any DeviceError where error.failure == .unknownItem {
                guard let newer = await self.read(link, underALine: false) else { return (whatTheLinkSaid(), list) }
                return (.notDone(newer.contains { $0.id == row.id } ? Self.changeRefused : Self.notInList), newer)
            } catch is DeviceLetGo {
                // Not sent: the client was retired, as for a delete.
                return (.notDone(Self.notConnected), nil)
            } catch {
                self.say(error, on: link)
                return (.notDone((error as? any DeviceError)?.explanation ?? String(describing: error)), list)
            }
            var sent = row
            sent.repeatType = repeatType
            guard let after = await self.read(link, underALine: false) else {
                return (.done(saying: nil), list.map { $0.id == row.id ? sent.reservation() ?? $0 : $0 })
            }
            guard case .found(let found) = after.tvTarget(of: listed), let changed = found.tvRow else {
                return (.notDone(Self.goneAfterAChange), after)
            }
            guard found.repeatCode == code else { return (.notDone(Self.changeNotReflected), after) }
            let remark = ScalarClient.remark(changing: changed.title ?? "", row: changed,
                                             before: list.compactMap(\.tvRow), after: after.compactMap(\.tvRow))
            return (.done(saying: remark), after)
        }
    }

    // MARK: - what waits in the queue

    /// The line on screen while what waits for the television is sent.
    public static let sendingLine = "テレビに送信待ちの予約を送信中"
    /// Said when the request that makes a waiting reservation met silence: it may have been made all the same,
    /// so it is not sent again, and the next sending reads the television's list before it sends anything.
    public nonisolated static let createMetSilence = "送信の途中でテレビの応答がなくなりました。届いている場合もあるため、"
        + "送り直していません。次にテレビにつながったときに一覧で確かめ、届いていなければ送ります。"
    /// Why nothing is sent while the disk a television records to is away: the client's own sentence, for
    /// the screens to say while a reservation waits for the disk to come back (`facts.storage`).
    public static let diskNotFound = ScalarClient.diskNotFound

    /// Sends what waits in the phone's queue for the television. What the sending came to, or nil when none
    /// ran.
    ///
    /// A television that cannot be asked is sent nothing, and nothing is read or said: what waits goes with
    /// the next attach. The queue is looked at before the television is. With nothing in it to send -- no row
    /// of the television's, or only rows with a reason on them, which wait for the reader -- nothing is asked
    /// and no line goes up: a row held back would otherwise put the line up at every connect for as long as
    /// it waited. Rows whose programmes are over are still dropped, which asks the television nothing.
    ///
    /// Otherwise the rows go under a line of their own, the television made sure of first -- inside a connect
    /// that answers at once. No consent is handed in: a row held for what it would stop from recording waits
    /// for the reader, though the television would give the very same reason now.
    ///
    /// Written on the link's parts and not through `DeviceLink.run`, which clears the line of what went
    /// wrong whenever its work returns. A flush always returns, with a round that stopped as well, and a
    /// sending leaves that line as it was unless what stopped the round is the link's to say (`say(stopped:on:)`).
    public func sendWhatWaits() async -> PendingQueue.Outcome? {
        guard let link, canBeAsked(on: link), let store = link.owner?.cache else { return nil }
        let now = Date()
        let rows = ((try? await store.pendingReservations()) ?? []).filter { $0.target == ScalarClient.slot }
        guard PendingQueue.hasSomethingToSend(rows, for: ScalarClient.slot, now: now) else {
            guard rows.contains(where: { $0.request.end < now }) else { return nil }
            return await flush(store, on: link)
        }
        return await link.underALine(Self.sendingLine) { _ -> PendingQueue.Outcome? in
            guard case .up = await link.check(evenIfRecent: link.checksAgain) else { return nil }
            return await self.flush(store, on: link)
        }
    }

    /// The flush, on the link's client as it stands now, with what stopped its round said and what it saw
    /// of the disk written down. Whether the television can be asked is asked again here, in the turn the
    /// client is read: the queue was read since the door, and a connect begun meanwhile has put a client of
    /// its own in the link, which has yet to hear which television answers it; and the check may have heard
    /// something else than the television (`mayBeSent`). The flush reads the queue afresh once it has its
    /// turn, so one that set out only to drop what is over can come to send a row the reader has just freed:
    /// its stop is said too.
    ///
    /// `only` and `consenting` are the queue's own (`PendingQueue.flush`), for a row the reader asked to have
    /// sent: with neither, as a sending of what waits passes them, every row goes and none with a consent.
    private func flush(_ store: GuideStore, on link: DeviceLink, only: String? = nil,
                       consenting: [String: String] = [:]) async -> PendingQueue.Outcome? {
        guard mayBeSent(on: link), let client = link.client as? ScalarClient else { return nil }
        let outcome = await PendingQueue.flush(client: client, store: store, consenting: consenting, only: only)
        say(stopped: outcome.stopped, on: link)
        noteTheDisk(seenBy: outcome)
        return outcome
    }

    /// What a round that stopped is said as, through the link, as any failure after the attach is. Silence at
    /// the request that makes a reservation has a sentence of its own and is always said, the television
    /// lost: the reservation may have been made. Silence at one of the round's reads is said as any read's.
    /// A cookie the television does not take is said in its own words and put down at once (`note`), the
    /// television kept. A disk that is away and answers that say nothing are no fault of the link's:
    /// neither the link nor its line of what went wrong is touched, and the rows go by themselves at a
    /// later sending. That the disk is away is said from what is known of the television instead
    /// (`noteTheDisk`), for as long as a reservation waits for it, and not as something that went wrong.
    private func say(stopped stop: SendingStop?, on link: DeviceLink) {
        switch stop {
        case .silent(afterSending: true)?:
            _ = link.say(.silentAfterSending(sentence: Self.createMetSilence))
        case .silent(afterSending: false)?:
            _ = link.say(.silentOnARead(sentence: noAnswerLine))
        case .needsPairing?:
            note(link.say(.refused(.needsPairing, sentence: ScalarError.notRegistered.explanation)))
        case .cannotRecord?, .saysNothing?, .notKnownThere?, .letGo?, nil:
            break
        }
    }

    /// Writes what a round saw of the disk into what is known of the television, both ways: the screens say
    /// the disk from there (`facts.storage`), and the attach that reads it may be a long way off in either
    /// direction -- the disk pulled out, or put back, under a television that stays connected.
    ///
    /// A round that stopped for want of the disk leaves it away. One that got past its opening while it
    /// was known as away leaves it there, with its sizes unknown until an attach reads them: a round
    /// reads the disk before anything else, and a row is made, found there, turned down or passed over
    /// only past that read. Any other round says nothing of the disk: one that asked the television
    /// nothing, having only rows to hold or to drop, and one that stopped at its opening for something
    /// else. A disk known as there is left as the attach read it, sizes and all.
    private func noteTheDisk(seenBy round: PendingQueue.Outcome) {
        if case .cannotRecord? = round.stopped {
            facts.storage = TVStorage(mounted: false, freeMB: nil, totalMB: nil)
        } else if facts.storage?.mounted == false,
                  !(round.sent + round.alreadyThere + round.refused + round.deferred).isEmpty {
            facts.storage = TVStorage(mounted: true, freeMB: nil, totalMB: nil)
        }
    }

    /// The television's half of deleting a row that waits for it, as the reader asks: the row is taken off the
    /// phone, unsent, in the queue's turn (`PendingQueue.betweenFlushes`). A run with no screen -- the Shortcuts
    /// action, the overnight run -- sends through the same queue with a client of its own, so the delete comes
    /// before a sending, which then does not see the row, or after one. The wait is the length of a round, a
    /// recorder's included.
    ///
    /// A sending whose turn came first may have made the row, and then it is not deleted: said to be, it would
    /// be a reservation on the television that the reader believes gone. Whether it was is handed back. It was
    /// made when the television's list, read in the turn and before anything is deleted, holds its programme
    /// (`ByProgram.lists`) -- though the row still waited, as one does whose create the television took and
    /// whose answer was lost: that row leaves the queue as a row made does. And it was made when the sending
    /// took it out of the queue though its programme is not over, whatever the list read gave, since a list
    /// that cannot be read now says nothing: while a television is in play, nothing else takes such a row out
    /// but a round that made it or found it there, and a delete of the app's own. A queue that cannot be read
    /// is no sign that a sending took the row: the delete is tried.
    ///
    /// What the app holds is asked in the turn, as it stands then: the phone's queue (`queue`), the list of
    /// the television in play, read now and kept by whoever holds it -- nil with none in play, or none read
    /// (`listing`) -- whether a television is in play (`inPlay`), and, once the row has been taken out, that
    /// the queue on screen is to be read again (`queueWritten`).
    ///
    /// Handed these rather than reading a link of its own, as the recorder's delete does
    /// (`RecorderDriver.deleteWaiting`), because a television's link is replaced -- taken away, registered
    /// again, the demo begun or ended -- and can be gone while the delete waits for the turn: what counts is
    /// the television in play as the turn comes. A step that read its own link would say of a television
    /// taken away meanwhile that the row was sent to it (`madeBeforeItsDelete`), where nothing is said. The
    /// recorder's link is never replaced, only let go of, so its step reads its own.
    ///
    /// What it cannot tell: a row whose create the television took and whose answer was lost is deleted
    /// unsent, with nothing said, when the list cannot be read -- as it often cannot, a television that was
    /// silent to the action being silent to the app as well -- and the television keeps the reservation.
    ///
    /// Nil for a row that is not the television's, with nothing read, asked or taken out: it is another
    /// device's to delete.
    public static func deleteWaiting(_ waiting: PendingReservation,
                                     queue: @escaping @Sendable @MainActor () -> GuideStore?,
                                     listing: @escaping @Sendable @MainActor () async -> [Reservation]?,
                                     inPlay: @escaping @Sendable @MainActor () -> Bool,
                                     queueWritten: @escaping @Sendable @MainActor () async -> Void) async -> Bool? {
        guard waiting.target == ScalarClient.slot else { return nil }
        return await PendingQueue.betweenFlushes { @MainActor in
            let stillWaits = (try? await queue()?.pendingReservations())
                .map { rows in rows.contains { $0.id == waiting.id } } ?? true
            let listed = await listing() ?? []
            let made = ByProgram.lists(waiting, in: listed)
                || (!stillWaits && waiting.request.end >= Date() && inPlay())
            if stillWaits, let store = queue() {
                try? await store.removePending(waiting.id)
                await queueWritten()
            }
            return made
        } ?? false
    }

    // MARK: - reserving a programme

    /// The line on screen while a reservation the reader has just asked for is made.
    public static let reservingLine = "テレビに予約を送信中"
    /// Said of a reservation kept on the phone because the television could not be asked: not connected,
    /// given up on, or silent to what a round reads before it sends anything.
    public static let waitsNotConnected = "テレビに接続していないため、予約をこの端末に保存しました。"
        + "次にテレビにつながったときに送ります。予約タブで削除できます。"
    /// Said of one kept because the television wants the app registered with it again.
    public static let waitsForTheRegistration = "テレビの登録が必要なため、予約をこの端末に保存しました。"
        + "テレビへの登録が済むと送ります。予約タブで削除できます。"
    /// Said of one kept because the disk the television records to is away: it goes by itself once the
    /// disk is back.
    public static let waitsForTheDisk = "録画用の USB HDD が見つからないため、予約をこの端末に保存しました。"
        + "USB HDD が見つかったあと、次にテレビにつながったときに送ります。予約タブで削除できます。"
    /// Said of one kept because the television's answers said nothing that reads. Its second sentence ends the
    /// sentence for silence at a create, the same thing following: the next sending reads the television's list
    /// before it sends anything.
    public static let waitsUnanswered = "テレビの応答を読み取れなかったため、予約をこの端末に保存しました。"
        + "次にテレビにつながったときに一覧で確かめ、届いていなければ送ります。予約タブで削除できます。"
    /// The four above as a row sent again is kept with them (`resend`): the row was on the phone before it was
    /// sent, so it is said to be left there, not saved there now.
    public static let stillWaitsNotConnected = "テレビに接続していないため、予約はこの端末に残しています。"
        + "次にテレビにつながったときに送ります。予約タブで削除できます。"
    public static let stillWaitsForTheRegistration = "テレビの登録が必要なため、予約はこの端末に残しています。"
        + "テレビへの登録が済むと送ります。予約タブで削除できます。"
    public static let stillWaitsForTheDisk = "録画用の USB HDD が見つからないため、予約はこの端末に残しています。"
        + "USB HDD が見つかったあと、次にテレビにつながったときに送ります。予約タブで削除できます。"
    public static let stillWaitsUnanswered = "テレビの応答を読み取れなかったため、予約はこの端末に残しています。"
        + "次にテレビにつながったときに一覧で確かめ、届いていなければ送ります。予約タブで削除できます。"
    /// Said of a reservation the television's list held already. Nothing was made, and what is held is the
    /// television's own: it is taken for there already unless it is known to be less than was asked.
    public static let foundThere = "テレビにはこの番組の予約がすでにありました。"
    /// Said of a programme whose end has passed: it is neither made nor kept.
    public nonisolated static let programmeIsOver = "この番組は放送が終わっているため、予約していません。"
    /// Said when the reservation is no longer in the phone's queue and the television's list does not show
    /// it either: nothing says whether it was made.
    public static let couldNotBeConfirmed = "予約できたか確かめられませんでした。予約タブで確かめてください。"
    /// What a screen says a reservation on the television will do, before the reader confirms it.
    public static let confirming = "テレビに予約を送ります。テレビが応答しないときはこの端末に保存し、"
        + "次にテレビにつながったときに送ります。"

    /// The mode a television records in, by its name in `Codes.quality`.
    public static let recordsIn = "DR"

    /// The repeats a reservation starting at `start` can be given on a television, by their names in
    /// `Codes.repeatCodes` and in the order a sheet lists them: the recorder's six, the weekly one the
    /// weekday of `start` in Japan, less those a television is not sent for it (`TVReservationBody.repeatType`),
    /// which is what `reserve` turns away. So a choice a screen offers from here is never one the door
    /// refuses. What a change can be sent is this at the reservation's start (`repeats(changing:)`).
    public nonisolated static func repeats(startingAt start: Date) -> [String] {
        ["none", "title", "daily", Codes.weekdayRepeat(for: start), "mon-fri", "mon-sat"].filter { name in
            Codes.repeatCodes[name].flatMap { TVReservationBody.repeatType(for: $0, start: start) } != nil
        }
    }

    /// The repeats a reservation of `program` on a television can be given: those of its start.
    public nonisolated static func repeats(for program: GuideProgramRow) -> [String] {
        repeats(startingAt: program.start)
    }

    /// Why `program` cannot be reserved on a television, or nil when it can: its end has passed, and that is
    /// all. One that has begun and is not over is no reason: its reservation is sent as any other is, as a
    /// recorder is sent one. For `reserve`, which turns a programme away at its door by this very rule, and
    /// for a screen, which offers no television for a programme the door would turn away.
    public nonisolated static func whyNot(_ program: GuideProgramRow, now: Date = Date()) -> String? {
        program.end < now ? programmeIsOver : nil
    }

    /// What a screen asks before a reservation held for what it would stop is made all the same: the reason
    /// on the row without its last sentence, which tells of a button the screen that asks does not have.
    /// Nil for a row held for anything else. The consent is still to the reason as it stands on the row,
    /// whole: this is only how it is put to the reader.
    public nonisolated static func asks(of held: PendingReservation) -> String? {
        guard let reason = held.problem, ScalarClient.holdsForWhatItWouldStop(reason) else { return nil }
        let tail = ScalarClient.sendAgainToMakeIt
        return reason.hasSuffix(tail) ? String(reason.dropLast(tail.count)) : reason
    }

    /// Reserves `program` on the television, in DR: what a television records in, and what the waiting row
    /// then shows. What it came to, and the television's list where one was read afterwards, for the caller
    /// to keep (nil when none was read) -- as `cancel` hands its list back.
    ///
    /// The driver makes nothing by itself. The reservation is written to the phone's queue and the queue is
    /// asked to send that one row, so that the question before a create, the list after it, silence and
    /// every reason are the round's own rules here, as they are when what waits is sent. No consent is
    /// handed in: a reservation that would stop another from recording is held with the reason that names
    /// it, and making it all the same is the reader's to ask for, by sending the row again.
    ///
    /// Turned away at the door, with nothing kept, nothing sent and no line -- the sentence is in the result,
    /// and what an earlier operation left on the line stays (`Reserved`): the link gone; a repeat a
    /// television is not sent for this programme (`TVReservationBody.repeatType`), and with it a repeat or a
    /// kind of broadcast the tables do not know, which no programme of the guide has; a programme whose end
    /// has passed (`whyNot`); and a queue that cannot be opened or written to.
    ///
    /// The row is written before anything is asked: whatever becomes of the asking, the reservation is
    /// kept. It replaces one already waiting for the same programme on the television, its reason with it.
    /// A television that cannot be asked is then sent nothing and is not connected to: the row goes with the
    /// next sending of what waits. So do the other rows waiting for the television, which are not sent
    /// here: the result is about one reservation, and another row's trouble does not keep this one from
    /// being asked about.
    public func reserve(_ program: GuideProgramRow,
                        repeating: String) async -> (reserved: Reserved, list: [Reservation]?) {
        guard let link else { return (.notDone(Self.notConnected), nil) }
        guard let request = ReservationRequest(program: program, quality: Self.recordsIn, repeating: repeating),
              TVReservationBody.repeatType(for: request.repeatCode, start: request.start) != nil else {
            return (.notDone(ScalarClient.repeatNotTaken), nil)
        }
        // After the repeat, which is settled without the clock. A round would drop the row of a programme
        // that is over; with no round it would be kept, and promised to a television that is never sent it.
        if let why = Self.whyNot(program) { return (.notDone(why), nil) }
        guard let store = link.owner?.cache else { return (.notDone(PendingQueue.noCache), nil) }
        // Queued at a whole second, as the cache keeps the moment: the row handed back is the row that waits.
        let queuedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let row = PendingReservation(request: request, serviceName: program.serviceName, queuedAt: queuedAt,
                                     target: ScalarClient.slot)
        do {
            try await store.queue(row)
        } catch {
            return (.notDone(PendingQueue.couldNotBeKept(error)), nil)
        }
        let sent = await sendOne(row, under: Self.reservingLine, on: link, from: store)
        return (await came(row, sent, from: store), sent.list)
    }

    /// What a round for one row, and the list read after it, hand back: nil for a round that never ran, and
    /// for a list that was not read.
    private typealias OneSent = (round: PendingQueue.Outcome?, list: [Reservation]?)

    /// One waiting row sent because the reader asked for that reservation, which is all that reserving a
    /// programme and sending a row again have in common: the line, the check, the flush of that row alone
    /// with its consent, and the list afterwards.
    ///
    /// A television that cannot be asked is sent nothing and no line goes up: what is done about that is the
    /// caller's, before this. Otherwise the line goes up before the check, as any operation's does, and stays
    /// until the list has been read. No round runs when the check says no -- the line of what went wrong is
    /// then the check's -- or when the door fails in the turn the client is read (`flush`).
    ///
    /// `reason` is the sentence the reader consented to, for a row held for what it would stop from
    /// recording, and nil for no consent. It goes to the queue with the row's id, and is held there against
    /// the reason the row carries in the turn it is sent.
    ///
    /// The list is read when the round did not leave the row waiting or drop it as over, and while the
    /// television can still be asked: after a row that was made or found there, so that the caller has the
    /// list with the reservation in it; and after a round that had the row in none of its lists with nothing
    /// stopped, where the list is all that says what became of it (`reserved`). After anything else nothing
    /// is read. Silence at a create is followed by no request at all, and a read that goes through clears
    /// the line of what went wrong, which a reservation that was not made is not to do.
    private func sendOne(_ row: PendingReservation, consentingTo reason: String? = nil, under line: String,
                         on link: DeviceLink, from store: GuideStore) async -> OneSent {
        guard canBeAsked(on: link) else { return (nil, nil) }
        return await link.underALine(line) { _ -> OneSent in
            let consenting = reason.map { [row.id: $0] } ?? [:]
            guard case .up = await link.check(evenIfRecent: link.checksAgain),
                  let round = await self.flush(store, on: link, only: row.id, consenting: consenting) else {
                return (nil, nil)
            }
            let waitsOrIsOver = round.refused + round.held + round.deferred + round.expired
            guard round.stopped == nil, !waitsOrIsOver.contains(where: { $0.id == row.id }),
                  self.canBeAsked(on: link) else { return (round, nil) }
            return (round, await self.read(link, underALine: false))
        }
    }

    /// What a round for one row came to, as the result of reserving it: the one place that reads a round so,
    /// a round that never ran included. The first of these that fits:
    ///
    /// - No round ran: kept, to go when the television can next be asked, which for one that wants the app
    ///   registered is once it is.
    /// - The round made the row: made, with what the television's list showed the create did beyond its
    ///   own row. One row was sent, so every remark of the round is this one's.
    /// - The round found it in the television's list: made, and said to have been there already.
    /// - Refused now, or held with a reason from before: kept with that reason on it. The reason for what
    ///   it would stop from recording is told apart, so that whoever asked need not read a sentence to know
    ///   it is a question for the reader and no refusal.
    /// - Dropped because its programme was over: neither made nor kept.
    /// - Passed over, or the round stopped at it: kept with no reason, and what stopped the round says in
    ///   which sentence.
    ///
    /// A row in none of the round's lists, with nothing stopped, was not in the queue when the round came to
    /// it: another sending took it first, the reader deleted it, or the queue could not be read. Its absence
    /// is not read as made. The answer is taken from the television's list as read after the round (`list`)
    /// and from nothing else: a recording of the programme there that is all the row asks for is made; one
    /// that falls short of its repeat is said in the reason for that (`ScalarClient.shortfall`); and with
    /// none listed, or no list read, nothing is known to have been made. Where the queue could not be read
    /// the row waits still: `came` looks for it there, and answers for it, before this is asked.
    func reserved(_ row: PendingReservation, by round: PendingQueue.Outcome?, listing list: [Reservation]?,
                  now: Date = Date()) -> Reserved {
        guard let round else {
            return .waiting(row, saying: facts.needsPairing ? Self.waitsForTheRegistration : Self.waitsNotConnected)
        }
        func has(_ rows: [PendingReservation]) -> Bool { rows.contains { $0.id == row.id } }
        if has(round.sent) {
            return .made(saying: round.remarks.isEmpty ? nil : round.remarks.joined(separator: "。"))
        }
        if has(round.alreadyThere) { return .made(saying: Self.foundThere) }
        if let kept = (round.refused + round.held).first(where: { $0.id == row.id }), let reason = kept.problem {
            return ScalarClient.holdsForWhatItWouldStop(reason) ? .wouldStop(kept) : .waiting(kept, saying: reason)
        }
        if has(round.expired) { return .notDone(Self.programmeIsOver) }
        if has(round.deferred) { return .waiting(row, saying: Self.waitsUnanswered) }
        switch round.stopped {
        case .silent(afterSending: true)?: return .waiting(row, saying: Self.createMetSilence)
        case .silent(afterSending: false)?, .letGo?: return .waiting(row, saying: Self.waitsNotConnected)
        case .needsPairing?: return .waiting(row, saying: Self.waitsForTheRegistration)
        case .cannotRecord?: return .waiting(row, saying: Self.waitsForTheDisk)
        case .saysNothing?, .notKnownThere?: return .waiting(row, saying: Self.waitsUnanswered)
        case nil: break
        }
        if let held = list?.compactMap(\.tvRow).holding(row.request) {
            return ScalarClient.shortfall(of: held, for: row.request).map { .notDone($0) } ?? .made(saying: nil)
        }
        return .notDone(row.request.end < now ? Self.programmeIsOver : Self.couldNotBeConfirmed)
    }

    /// What one row sent because the reader asked for that reservation came to, which is how reserving a
    /// programme and sending a row again both end. `row` is the row as it waits now: for one sent again,
    /// with its reason gone where that was taken off.
    ///
    /// With no round the row was not sent (`notSent`). A round is read as `reserved` reads it, but for an
    /// empty one. A round for one row that has it in none of its lists, with nothing stopped, is an empty
    /// one, and that is all a round shows whose own read of the queue failed. So the queue is read once
    /// more before the list is taken for the answer: a row that waits still is said to wait, and not to be
    /// neither made nor kept because the television's list does not have what was never sent. With no
    /// reason on it, it goes by itself, and the next sending reads the television's list first. One that
    /// still carries a reason -- the one the reader consented to, in a round that then asked nothing about
    /// the row -- is held as it was, and is answered as a row that was not sent.
    private func came(_ row: PendingReservation, _ sent: OneSent, from store: GuideStore) async -> Reserved {
        guard let round = sent.round else { return notSent(row) }
        if round == PendingQueue.Outcome(slot: ScalarClient.slot),
           let waits = (try? await store.pendingReservations())?.first(where: { $0.id == row.id }) {
            return waits.problem == nil ? .waiting(waits, saying: Self.waitsUnanswered) : notSent(waits)
        }
        return reserved(row, by: round, listing: sent.list)
    }

    /// What a waiting row is answered as when nothing could be asked about it: the television is not one
    /// that can be asked, or the check before the round did not hear it say which it is. One with no reason
    /// goes when the television can next be asked, and is said so (`reserved`). One with a reason on it waits
    /// for the reader whatever the television does next: it is handed back with its reason, and what is said
    /// is why it was not sent, in the sentences a delete says at its own door (`cancel`): the registration, or
    /// why the app is not connected (`whyNotConnected`, the permission while it is waited for). It is never
    /// said to go by itself.
    private func notSent(_ row: PendingReservation) -> Reserved {
        guard row.problem != nil else { return reserved(row, by: nil, listing: nil) }
        return .waiting(row, saying: facts.needsPairing ? ScalarError.notRegistered.explanation : whyNotConnected)
    }

    // MARK: - sending a waiting row again

    /// Sends a row waiting for the television again, as the reader asked on that row. What its round came
    /// to, for the host to say as it says any sending -- nil when none ran; the television's list where one
    /// was read afterwards, for the caller to keep, as `reserve` hands it back; and what the row came to,
    /// for the screen the reader asked on to say -- nil where there is nothing for it to say.
    ///
    /// A row that is not the television's is refused before anything else, as `cancel` refuses another
    /// device's reservation: nothing is read, sent, written or said for it. With the link or the cache gone
    /// any row is refused the same way. Nothing is said at this door, and nothing is handed back to say
    /// (`Reserved`).
    ///
    /// The row is read again from the queue, since the one handed in is the row as a screen drew it. One
    /// that has gone is left at that. What becomes of the reason goes by the reason the queue has now:
    ///
    /// - The reason for what the reservation would stop from recording stays on the row, and sending the
    ///   row again is the reader's consent to it: to that sentence. What is handed to the queue is the
    ///   sentence on the row the reader pressed, which is held there against the reason the row carries in
    ///   the turn it is sent, and by the television against what it names then (`ScalarClient.send`). Where
    ///   the queue's reason is already another than the one pressed, nothing is sent and nothing changed:
    ///   the reader has not seen what they would be consenting to, and the host reads the queue again.
    /// - Any other reason is taken off, so that the row goes with the rest from now on. No consent is
    ///   handed in for such a row, whatever a sending writes on it next.
    ///
    /// A television that cannot be asked is connected to: the reader asked. That connect's attach sends
    /// what waits, a row just freed with it, and this ends with the connect, as sending a recorder's row
    /// again does. An attach sends nothing that is held for what it would stop. Such a row is sent from
    /// here once the connect has made the television one that can be asked, and otherwise stays held.
    ///
    /// A consent is for one round. A row that went in with one and that the round left unsettled -- passed
    /// over, or the round stopped before the television had answered about it -- has its reason taken off.
    /// Kept, the reason would hold the row back from every later sending, while what is said of such a row
    /// is that it goes by itself: after silence at its create, that the next sending looks for it in the
    /// television's list. It is then asked about afresh, with no consent. A row the round held with a
    /// reason written anew keeps that reason, and so does one whose consent no longer stood in its turn.
    ///
    /// What the row came to is about the row as it waits now, its reason gone where it was taken off
    /// here, before the round or after it. A round is read as a reservation's is (`came`). Where no round
    /// answers for the row:
    ///
    /// - Turned away at the door, or no longer in the queue: nil.
    /// - The queue's reason is no longer the one pressed: that it would stop others from recording, with
    ///   the row as the queue has it, for a screen to ask about the names as they are now.
    /// - Left to the connect made here: what the queue shows of the row once that connect is over
    ///   (`leftToTheConnect`), nil where its sending took the row out.
    /// - Held for what it would stop and not sent after all, the television still not one that can be
    ///   asked: the row with its reason, and why it was not sent (`notSent`).
    ///
    /// A row kept is answered as one that was already waiting (`sentAgain`), but for one that `neverWaited`:
    /// the row of a reservation the reader asked for a moment ago, sent on the screen that asked, which is
    /// answered as that reservation is.
    public func resend(_ waiting: PendingReservation, neverWaited: Bool = false) async
        -> (round: PendingQueue.Outcome?, list: [Reservation]?, came: Reserved?) {
        func again(_ came: Reserved?) -> Reserved? { neverWaited ? came : Self.sentAgain(came) }
        guard waiting.target == ScalarClient.slot, let link, let store = link.owner?.cache else {
            return (nil, nil, nil)
        }
        guard var row = (try? await store.pendingReservations())?.first(where: { $0.id == waiting.id }) else {
            return (nil, nil, nil)
        }
        var consent: String?
        if let reason = row.problem, ScalarClient.holdsForWhatItWouldStop(reason) {
            guard reason == waiting.problem else { return (nil, nil, .wouldStop(row)) }
            // The sentence the reader pressed on, not the one just read: what a consent is to.
            consent = waiting.problem
        } else if row.problem != nil, (try? await store.setPendingProblem(row.id, nil)) != nil {
            row.problem = nil
        }
        if !canBeAsked(on: link) {
            await link.connect()
            guard consent != nil else {
                return (nil, nil, again(await leftToTheConnect(row, on: link, from: store)))
            }
        }
        let sent = await sendOne(row, consentingTo: consent, under: Self.sendingLine, on: link, from: store)
        if consent != nil, let round = sent.round,
           round.stopped != nil || round.deferred.contains(where: { $0.id == row.id }),
           (try? await store.setPendingProblem(row.id, nil)) != nil {
            row.problem = nil
        }
        return (sent.round, sent.list, again(await came(row, sent, from: store)))
    }

    /// What a row sent again is answered as where it is kept with a sentence a reservation just asked for is
    /// kept with: in that sentence's own for a row sent again (`stillWaitsNotConnected` and the three after
    /// it). Any other answer is as it came.
    private static func sentAgain(_ came: Reserved?) -> Reserved? {
        guard case .waiting(let row, let said)? = came, let still = keptStill[said] else { return came }
        return .waiting(row, saying: still)
    }

    private static let keptStill = [waitsNotConnected: stillWaitsNotConnected,
                                    waitsForTheRegistration: stillWaitsForTheRegistration,
                                    waitsForTheDisk: stillWaitsForTheDisk, waitsUnanswered: stillWaitsUnanswered]

    /// What a row came to that `resend` left to the connect it made. The row had no consent to go with, so
    /// that connect's own sending took it with the rest, and what that sending came to is the host's to
    /// say, as any connect's is. What is left to answer the reader with is read from the queue, once, by
    /// the row's name:
    ///
    /// - Gone: nil. That sending made it, found it there or dropped it as over, and the host says which.
    ///   Nil too where the queue cannot be read, and nothing is known of the row.
    /// - There with a reason: that sending wrote it. The reason for what the reservation would stop from
    ///   recording is a question for the reader, about names no screen has shown them yet; any other is
    ///   said as it stands.
    /// - There with none, and the television still cannot be asked: it goes when the television can be,
    ///   as a reservation kept for such a television is said to (`reserved`). Not where the connect got
    ///   as far as its sending and that sending's create met silence: the row may be on the television,
    ///   and saying that it was not sent, and can be deleted, would be saying more than is known. It is
    ///   answered in the create's sentence, which is on the line as well. That is told by the two
    ///   together: the client in the link is one whose attach reached the registration, and the line
    ///   reads that sentence. The line alone may be what an earlier create left, under a connect that
    ///   met silence at its first request and sent nothing.
    /// - There with none, and the television can be asked: the connect got through, and its sending left
    ///   the row all the same. For want of the disk, where the attach or that sending has just read it as
    ///   away; otherwise for answers that said nothing that reads. Not for want of a connection, which
    ///   there is.
    private func leftToTheConnect(_ row: PendingReservation, on link: DeviceLink,
                                  from store: GuideStore) async -> Reserved? {
        guard let waits = (try? await store.pendingReservations())?.first(where: { $0.id == row.id }) else {
            return nil
        }
        if let reason = waits.problem {
            return ScalarClient.holdsForWhatItWouldStop(reason) ? .wouldStop(waits) : .waiting(waits, saying: reason)
        }
        guard canBeAsked(on: link) else {
            let reachedTheRegistration = link.clientIsAttached
            guard reachedTheRegistration, link.owner?.problem == Self.createMetSilence else {
                return reserved(waits, by: nil, listing: nil)
            }
            return .waiting(waits, saying: Self.createMetSilence)
        }
        let diskIsAway = facts.storage?.mounted == false
        return .waiting(waits, saying: diskIsAway ? Self.waitsForTheDisk : Self.waitsUnanswered)
    }

    // MARK: - the check before an operation

    /// Asks which television answers, as an attach asks it first (`whoAnswers`). The address may have changed
    /// hands while the app stayed connected -- the lease handed to another device, the phone on another Wi-Fi
    /// with the same subnet -- and what the reader asked for goes with the cookie, which goes only once the
    /// television has said which it is. The one request is all the check costs: it needs no registration and
    /// is answered in standby, so an answer says the television is there to ask, which is all the check read
    /// of `getPowerStatus`, asked here before. A television the session knows by no MAC -- none saved, or
    /// one that gives none -- is taken for the one saved, as an attach takes it.
    ///
    /// Another television, by its MAC, is a stranger: the session is left not connected, so that nothing that
    /// needs the registration is asked from then on (`canBeAsked`), and the link tells the host
    /// (`anotherAnsweredTheCheck`). It answered, so it is not silence and nothing is given up: the next connect
    /// asks again, and looks past it (`findElsewhere`).
    ///
    /// Anything else but silence -- a refusal, a fault, an answer that does not read -- says nothing of which
    /// device gave it, and nothing that carries the cookie is sent on its strength: what it heard is kept on the
    /// link (`DeviceLink.heardInstead`). It is said as the attach says it, and a refusal of the cookie (401, 403)
    /// is read as the registration wanted, as an attach with no MAC saved reads it; the check never looks past
    /// it. It is not taken for another device, and nothing is given up: the next operation checks again, and
    /// sends once a check hears the television say which it is. The link takes it for an answer, as it takes a
    /// recorder's, and lets the operation go on to this driver, which sends nothing. Silence is the link's to
    /// read, as ever, and so is a check whose client was retired while it waited its turn: it asked nothing,
    /// wrote nothing, and answers as silence, which the link, the television let go of since, takes for the
    /// let-go's (`NotUp.letGo`).
    public func check(_ link: DeviceLink, client: any LinkClient) async -> (failure: DeviceFailure?, stranger: Bool) {
        guard let client = client as? ScalarClient else { return (.unexpected("not a television's client"), false) }
        do {
            guard case .saved = try await whoAnswers(client, on: link, timeout: probeTimeout) else {
                link.session.strangerAnswered()
                return (nil, true)
            }
            link.heardInstead = nil
            return (nil, false)
        } catch is DeviceLetGo {
            // Nothing was asked: the client was retired, its link let go of the television while the check waited
            // its turn. Heard as nothing, which the link, its count moved, reads as the let-go's (`NotUp.letGo`).
            return (.silent, false)
        } catch {
            let heard = (error as? any DeviceError) ?? ScalarError.unreadable(method: "getSystemSupportedFunction")
            guard heard.failure != .silent else { return (.silent, false) }
            link.heardInstead = heard
            if heard.failure == .needsPairing { facts.needsPairing = true }
            link.owner?.problem = heard.explanation
            return (heard.failure, false)
        }
    }
}
