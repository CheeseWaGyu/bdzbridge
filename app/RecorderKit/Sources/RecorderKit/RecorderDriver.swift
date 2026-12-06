import Foundation

/// What is particular to a BDZ recorder in a link: it is woken by a magic packet and waited for, found at another
/// address by the MAC at the end of its UDN, recognised by that UDN, and read on every attach for its firmware,
/// its MAC, its free space and the disk in its USB slot, which are only shown or kept and must not fail the
/// attach; a USB disk known is not let go of on one answer of none (`learnTheSlot`). The runs with no screen,
/// which have no link, are in `RecorderNoScreen.swift`.
///
/// What is asked of the recorder's reservations after its attach is here as well, as a television's is its
/// driver's: reading them (`reservations`, `refreshReservations`), sending what waits for the recorder in the
/// phone's queue (`sendWhatWaits`, `resend`) and deleting a row of it (`deleteWaiting`), deleting and changing
/// one (`cancel`, `update`), what a new one would clash with (`conflicts`), and making one, or keeping it on the
/// phone when the recorder cannot be asked (`reserve`) -- the steps, and what each hands back for the app to
/// keep. Its recordings, playback and power are in `RecorderRecordings.swift`, the keys of its remote in
/// `RecorderRemote.swift`, its own keyword conditions in `RecorderConditions.swift`, its side of a run over many
/// recordings in `RecorderRuns.swift`, and the guide fetched by hand and at a connect in `RecorderGuide.swift`,
/// beside this.
@MainActor
public final class RecorderDriver: LinkDriver {
    /// The link holds the driver, so weak; it is set once, as the link is made. Each operation asked of the
    /// driver goes through on it, written on the parts of an operation the link carries (`DeviceLink.run`,
    /// `underALine`, `say`): the reads of the reservations, the sending of what waits and a waiting row sent
    /// again, a delete, a change and a reservation, and the slot's settling and what it came to. The clash check
    /// goes through on the link's check and its silence (`ensureUp`, `lost`), as it did in the app, and so does
    /// a recording's details; the check before a reservation is read for its reason (`check`). The recordings',
    /// playback's, the power's, the remote's keys' and the keyword conditions' operations go through on the same
    /// parts, each as `DeviceLink.run` makes one (`asked`), and so does the guide's refresh, which says its own
    /// silence (`refreshGuide`).
    public weak var link: DeviceLink?
    /// Written on each reservation that was waiting when another recorder took the place of the one it was made
    /// for (`GuideStore.claim`): `heldForAnotherRecorder`, unless a test gives a sentence of its own.
    private let heldWith: String
    /// How long the screens wait for the recorder to answer after the packet, and how often they ask meanwhile.
    private let wakingLimit: TimeInterval
    private let wakingInterval: Duration
    /// How long a client waits before sending again what the recorder answered 503 (`RecorderClient`).
    private let busyRetryDelay: ClosedRange<Double>
    /// How long a play waits for a recorder it has turned on, and how often it asks meanwhile (`play`), as a key
    /// that turns it on does (`press`).
    let powerOnLimit: TimeInterval
    let powerOnInterval: Duration
    /// How long the recorder, once heard to be on, is taken to be on still before a key of the remote
    /// (`LinkRules.powerKnownFor`), and when it was last heard so, under which count of recorders let go of
    /// (`DeviceLink.generation`): nil while it is not known to be on (`RecorderRemote.swift`).
    let powerKnownFor: TimeInterval
    var heardOnAt: (at: Date, generation: Int)?
    /// The read of the reservations that is out, with the count of recorders let go of it was asked under
    /// (`DeviceLink.generation`) and the client the link held then, which whoever asks under the same count, the
    /// link holding the same client, meanwhile waits for; and how many reads have been begun, which tells the
    /// one out from one begun after it.
    private var reading: (generation: Int, client: ObjectIdentifier, number: Int, list: Task<[Reservation]?, Never>)?
    private var readsBegun = 0
    /// The reads of the recordings and of the keyword conditions that are out, in the same way (`ReadOut`).
    var titlesReading: ReadOut<Bool>?
    var conditionsReading: ReadOut<ConditionsRead>?
    var listReadsBegun = 0

    /// The reason written on the rows held for another recorder, the waking's limit and interval, the pause
    /// before a 503 is sent again, how long and how often a play waits for the recorder's power, and how long the
    /// power once heard is taken as known, are given only by the tests, which have no seconds to wait.
    public init(holdingTheQueueWith reason: String = RecorderDriver.heldForAnotherRecorder,
                wakingLimit: TimeInterval = Waking.screenLimit,
                wakingInterval: Duration = .seconds(1), busyRetryDelay: ClosedRange<Double> = 0.5...1,
                powerOnLimit: TimeInterval = RecorderClient.powerOnLimit, powerOnInterval: Duration = .seconds(1),
                powerKnownFor: TimeInterval = LinkRules.powerKnownFor) {
        heldWith = reason
        self.wakingLimit = wakingLimit
        self.wakingInterval = wakingInterval
        self.busyRetryDelay = busyRetryDelay
        self.powerOnLimit = powerOnLimit
        self.powerOnInterval = powerOnInterval
        self.powerKnownFor = powerKnownFor
    }

    /// Short: a recorder that has left the network says nothing rather than refuse, and a patient timeout is
    /// half a minute of silence before anything is done about it.
    public var probeTimeout: TimeInterval { RecorderClient.probeTimeout }

    public var noAnswerLine: String { RecorderError.transport("no answer").explanation }

    /// Said when something the reader asked for was not sent at all because the app is not connected to the
    /// recorder, unless the local network permission is why (`whyNotConnected`).
    public nonisolated static let notConnected = "レコーダーに接続していません。「再接続」を押してから、もう一度お試しください。"

    /// Why something the reader asked for was not sent at all: the app is not connected. While the local network
    /// permission is what stands in the way (`SessionState.connectBlocked`), the title the screens give that
    /// (`LocalNetwork.accessNotAllowed`); otherwise `notConnected`. What the link says on the host's line when it
    /// has nothing to ask (`LinkDriver.whyNotConnected`).
    public var whyNotConnected: String {
        link?.session.connectBlocked == true ? LocalNetwork.accessNotAllowed : Self.notConnected
    }

    /// Said when something the reader asked for was not done because another recorder answered where the
    /// one it was meant for had been. Not only what is sent: a read comes through the same check. What the link
    /// says on the line when the check before an operation hears another (`anotherAnsweredLine`).
    public nonisolated static let anotherAnswered = "別のレコーダーが応答したため、この操作は行っていません。"
        + "一覧を読み直しますので、確かめてからもう一度お試しください。"
    public var anotherAnsweredLine: String { Self.anotherAnswered }

    /// What the strip says while another recorder has answered where the last one had been and the app is
    /// connected to it. Nobody need have asked for anything -- a change of network asks the recorder whether it
    /// is still there -- so it says what to do if something was being done, not that something was not.
    public nonisolated static let tookOverLine = "別のレコーダーが応答したため、一覧を読み直しました。"
        + "操作の途中だった場合は、確かめてからやり直してください。"

    /// Said when the recorder that answered is another one and the cache could not be made over to it: the
    /// database is busy with another writer for longer than it will wait, or cannot be written to.
    public static let cacheNotMadeOver = "この端末内のデータベースに書き込めなかったため、接続を中断しました。"
        + "少し待ってから、もう一度お試しください。"

    /// Only while the recorder is not known to be away already: silence is said once, as a television's is, so
    /// that a read which waited its turn behind the request that met it does not write over what that one said
    /// -- something sent that may have arrived. Not by whether it is connected, as a television's goes: a
    /// recorder that answered without saying which it is is not connected, is read all the same, and its silence
    /// is to lose it and be said like any other.
    public func takesSilenceOnARead(_ link: DeviceLink) -> Bool { !link.session.unreachable }

    /// What a reservation, a change or a delete says when the recorder it was asked of was let go of on the way
    /// (`DeviceLink.letGo(since:)`). With no recorder in hand since -- the host let go of it over a cache it
    /// could not make over to the recorder that answered, or the check heard another that is still to be
    /// connected to -- whatever let go of it has said why on the line, and the result repeats it, as it repeats
    /// what a check that failed wrote there; that another recorder answered only where the line holds nothing.
    /// With another taken up in its place -- one that described itself on a connect, or the recorder at an
    /// address the reader chose -- the line is the newcomer's, and the result says that another recorder
    /// answered (`anotherAnswered`).
    func whyLetGo(on link: DeviceLink) -> String {
        link.client == nil ? link.owner?.problem ?? Self.anotherAnswered : Self.anotherAnswered
    }

    /// Whether the line says that something sent met silence and may have arrived (`mayHaveArrived`,
    /// `heldAfterSilence`, `instructionMayHaveArrived`): all the reader has to go by until the recorder answers,
    /// which what an attach or a waking meets on the way does not write over.
    private static func saysItMayHaveArrived(_ line: String?) -> Bool {
        line == mayHaveArrived || line == heldAfterSilence || line == instructionMayHaveArrived
    }

    public func makeClient(for link: DeviceLink) -> any LinkClient {
        RecorderClient(host: link.host, transport: link.environment.transport(link.host),
                       busyRetryDelay: busyRetryDelay, slotSettling: link.environment.slotSettling,
                       madeBy: link.session.clients, waitingForTheWireAtMost: link.environment.wireWaitLimit)
    }

    /// Once a MAC is known, which is what a magic packet needs. The address cannot be guessed and iOS will not
    /// read the ARP table.
    public func canWake(_ link: DeviceLink) -> Bool { link.session.canWake }

    /// To each MAC the recorder may be woken at: its wired one and its wireless one, since it does not say which
    /// it is on the network by.
    public func sendPacket(_ link: DeviceLink) {
        for mac in link.session.macsToWake {
            link.environment.sendPacket(mac, link.host)
        }
    }

    // MARK: - attaching

    /// Reads what the recorder says about itself. Only the description decides whether the app is connected. The
    /// firmware, the MAC, the free space and the disk in the USB slot are read too, but another model may refuse
    /// one or answer in a shape of its own, and that must not fail the attach: what cannot be read is left
    /// unknown. Silence still ends it. What waits is sent before the slot is read, and an attach that met silence
    /// in either has not reached anything to show. Once the description and what goes with it have been read, and
    /// before what waits is sent, the client is the one whose attach went through (`DeviceLink.attachedClient`),
    /// as a television's attach has it: what is asked from inside the attach is asked of that client.
    ///
    /// An attach that fails says why on the host's line, but for silence over a line that says something sent
    /// may have arrived, as a television's attach leaves it: that the recorder is silent still adds nothing to it.
    /// One that goes through clears the line.
    ///
    /// `quiet` keeps a failure off the screen, for a probe about to be answered with a magic packet.
    public func attach(_ link: DeviceLink, client: any LinkClient, what: String? = connectingLine,
                       timeout: TimeInterval? = nil, quiet: Bool = false) async -> Bool {
        guard let client = client as? RecorderClient else { return false }
        let owner = link.owner
        // A line of its own, and only that one taken away afterwards: this can run inside the waking.
        var activity: Activities.Token?
        if let what { activity = owner?.beginActivity(named(what, on: link)) }
        defer { if let activity { owner?.endActivity(activity) } }
        do {
            // A cache that is another recorder's and could not be made over to this one is no recorder to
            // connect to: the app would go on over the other's guide and texts.
            let answered = try await client.describe(timeout: timeout, keepingTheWire: true)
            guard await settle(link, whoAnswered: answered, on: client) else {
                recorderHost(owner)?.cacheCouldNotBeMadeOver()
                owner?.problem = Self.cacheNotMadeOver
                return false
            }
            // The runs with no screen read the address from what the phone keeps, and so whether it gives a guide,
            // which also says before the next connect which device the home's guide is fetched from.
            owner?.keepAddress(link.host)
            recorderHost(owner)?.keepWhetherItGivesAGuide(answered.epgCapable)
            link.session.learned(firmware: try await RecorderError.silenceOnly { try await client.firmwareVersion() }
                ?? "")
            // Kept for waking it later, and read every time: on iOS the recorder is the only place they come from.
            // Both, since a recorder does not say whether it is on the network by wire or by Wi-Fi.
            if let settings = try await RecorderError.silenceOnly({ try await client.networkSettings() }) {
                owner?.keepMAC(settings.mac)
                recorderHost(owner)?.keepWirelessMAC(settings.wireless)
            }
            let storage = try await Self.storage(of: client)
            link.session.learned(internalSize: storage == nil ? nil : try await Self.internalSize(of: client))
            link.session.learned(storage: storage)
            // From the moment it answers -- a waking above all, after which the slot answers none with the disk in
            // it -- a disk known is not to be had until the slot answers it: in the same turn as the answer, before
            // anything waiting is sent, so that nothing that names the slot goes in between.
            let diskKnown = await Self.knownUSBDisk(link) != nil
            link.attachedClient = client
            link.session.answered()
            if diskKnown { link.session.answeredWithAUSBDiskKnown() }
            owner?.problem = nil
            await owner?.sendWhatWaits()
            // The recorder can go quiet in the middle of sending the queue, which leaves the app offline like any
            // other silence; a connect that ended there has not reached anything to show.
            guard !link.session.unreachable else { return false }
            // After what waits, so that a slot slow to answer, or silent, does not hold back a reservation, in a
            // home with no USB disk as much as in one with. Its silence still ends the attach.
            await Self.learnTheSlot(try await Self.usbDisk(of: client), link, client: client)
            link.session.attached()
            return true
        } catch is DeviceLetGo {
            // The client was retired: the recorder was let go of during the attach, and whatever let go of it
            // has said why. Nothing of it is the session's or the line's now.
            return false
        } catch {
            let deviceError = error as? any DeviceError
            // Nothing answered, so the app is not connected; nor when the address is not an address. Anything
            // else answered, and what is known of the recorder stands (`SessionState.attachFailed`).
            link.session.attachFailed(deviceError?.failure)
            // Quiet keeps only silence off the screen, since only silence is answered with a magic packet.
            let saidAlready = deviceError?.failure == .silent && Self.saysItMayHaveArrived(owner?.problem)
            if !saidAlready, !quiet || !link.session.unreachable {
                owner?.problem = deviceError?.explanation ?? String(describing: error)
            }
            return false
        }
    }

    /// The line on screen while the recorder is connected to.
    public static let connectingLine = "接続中"

    /// One of the recorder's lines of what is under way as the home reads it. With a television saved beside
    /// the recorder it names the recorder, as the television's lines name the television (テレビの予約を削除中),
    /// and as the strip's reports name the device then (`PendingQueue.Outcome.said(withATelevisionSaved:)`); a
    /// home with the recorder alone reads it bare, as it always has. Only the lines of what both devices do are
    /// named: the connect's, the reservations' and the recordings' (the list read, a recording protected, its
    /// protection taken off, one deleted), which the television has lines of its own for (`TVRecordings.swift`).
    /// The keyword conditions', playback's, the power's and the waking's are the recorder's alone; the guide's
    /// is never beside a television's, a home's guide being fetched from one device; and any line not named
    /// here is handed back as it is. For the lines the driver puts up, by what its host says
    /// (`RecorderLinkHost.televisionSaved`), and for a sheet that shows one of them itself.
    public static func line(_ line: String, withATelevisionSaved televisionSaved: Bool) -> String {
        televisionSaved ? namedLines[line] ?? line : line
    }

    private static let namedLines = [
        connectingLine: "レコーダーに接続中", readingLine: "レコーダーの予約一覧を取得中",
        deletingLine: "レコーダーの予約を削除中", changingLine: "レコーダーの予約を変更中",
        reservingLine: "レコーダーに予約を送信中", sendingLine: "レコーダーに送信待ちの予約を送信中",
        titlesLine: "レコーダーの録画一覧を取得中", protectingLine: "レコーダーの録画を保護中",
        unprotectingLine: "レコーダーの録画の保護を解除中", deletingTitleLine: "レコーダーの録画を削除中",
    ]

    /// A line the driver puts up on `link`, as the home its host keeps reads it (`line(_:withATelevisionSaved:)`).
    func named(_ line: String, on link: DeviceLink) -> String {
        Self.line(line, withATelevisionSaved: recorderHost(link.owner)?.televisionSaved ?? false)
    }

    /// A recorder has said who it is, which decides what the app keeps of the one before it: the same recorder
    /// keeps everything wherever it answers, and another one gets nothing that was the last one's. Asked at every
    /// attach, before anything is read from the recorder or sent to it. False when the cache is another's and
    /// could not be made over: the caller does not go on.
    private func settle(_ link: DeviceLink, whoAnswered recorder: RecorderDescription,
                        on client: RecorderClient) async -> Bool {
        // It has said which it is: whatever a check heard in its place before says nothing of it now.
        link.heardInstead = nil
        let owner = link.owner
        let wasConnected = link.session.connected
        let inMemory = link.session.described(recorder, heardBy: client)
        // Heard: the last recorder's clients are retired, and the wire the description kept goes.
        client.letTheWireGo()
        if inMemory == .another {
            recorderHost(owner)?.anotherDeviceDescribedItself(wasConnected: wasConnected)
            // The disk the slot was to be read again for was the last one's.
            link.endTheReadLeftForLater()
        }
        // The demo's cache is a file of its own, made for the invented recorder and deleted with it.
        guard let owner, !owner.isDemo, let store = owner.cache else { return true }
        // What the session knows goes with it: a cache with no owner written is the last recorder's when the lists
        // were.
        let lastWasAnother = inMemory == .another
        let onDisk: Recognition
        do {
            onDisk = try await store.claim(for: recorder, holdingTheQueueWith: heldWith,
                                           knownToBeAnother: lastWasAnother)
        } catch {
            // The cache could not be written to. For the recorder it is of, or the first heard from, that costs
            // nothing. Another one's it stays, and one that cannot even be read is nobody's to go on over.
            guard let asked = try? await store.recognises(recorder),
                  asked == .same || (asked == .first && !lastWasAnother) else { return false }
            onDisk = asked
        }
        guard inMemory == .another || onDisk == .another else { return true }
        // Recognised as another, by the session or by the cache's owner: the wireless MAC was read from the last
        // recorder, whatever is kept of the wired one -- none, or one the reader typed -- and this one may not say
        // its own (`attach` reads it after this); left, it would wake the last recorder. The wired one goes only when
        // it is not this recorder's, which its UDN says. A recorder first heard over a cache of no owner, or with no
        // cache open, cannot be told from the last, and what is kept of the last stays until it reports its own.
        recorderHost(owner)?.forgetWirelessMAC()
        if let mac = link.session.mac, !recorder.hasMAC(mac) { recorderHost(owner)?.forgetMac() }
        guard onDisk == .another else { return true }
        // A USB disk known goes where the cache goes, from memory as well: one the session still holds was learned
        // from a recorder that did not say who it is, which the cache was taken to be of.
        link.endTheReadLeftForLater()
        link.session.learned(usbDisk: nil)
        await recorderHost(owner)?.cacheMadeOver()
        return true
    }

    /// What only a recorder's link asks of its host, through the one host the link has. A recorder's link is
    /// always given a recorder's host; one of another kind would attach with no claim on the cache and say
    /// nothing of it, which a debug build stops at.
    private func recorderHost(_ owner: (any LinkHost)?) -> (any RecorderLinkHost)? {
        let host = owner as? any RecorderLinkHost
        assert(owner == nil || host != nil, "a recorder's link is answered by a host that is not a recorder's")
        return host
    }

    /// The free space as the screens show it, or nil when the recorder will not say. A disk of no size counts as
    /// not saying: the screens would show it as a full disk. The one place that decides it, for the screens and
    /// for the overnight run alike, whose low-space notice is therefore never asked about such a disk. Throws
    /// only silence, or, from a client a link has retired, that nothing was sent (`DeviceLetGo`).
    public static func storage(of client: RecorderClient) async throws -> (free: Int, total: Int)? {
        guard let capacity = try await RecorderError.silenceOnly({ try await client.recordDestinationInfo() }),
              capacity.totalBytes > 0 else { return nil }
        return (capacity.freeBytes, capacity.totalBytes)
    }

    /// The internal disk's size as `X_GetMediaInfo` puts it, in bytes: its MB are a million bytes, as its free space
    /// in bytes and in MB agree, and they come to the size the recorder is sold as -- 4,000,000 MB on a 4 TB one.
    /// The bytes `recordDestinationInfo` gives for the size do not: 4000 times 1024³ there, which would make more
    /// used than the disk holds (measured). Nil where the answer gives none, and the bytes are used then. Only a
    /// retired client's refusal is thrown: the free space has been read, and is worth showing.
    ///
    /// Read once an attach, beside the free space (`SessionState.learned(internalSize:)`): a disk's size does not
    /// change, and nothing but the screens shows it, so the reads of the free space after a run and in the night
    /// ask one thing, as they always have.
    static func internalSize(of client: RecorderClient) async throws -> Int? {
        do {
            return try await client.disk(RecorderDisk.internalID)?.totalBytes
        } catch let error as DeviceLetGo {
            throw error
        } catch {
            return nil
        }
    }

    /// The disk in the recorder's USB slot, when the recorder has registered one; nil when the slot is refused, its
    /// answer cannot be read or describes no disk, or the disk it describes was never registered. The one place
    /// that decides whether a USB disk is known, for the screens and for the overnight run alike, so that no
    /// answer from a recorder that never had one draws anything. Throws only silence, or, from a client a link
    /// has retired, that nothing was sent (`DeviceLetGo`).
    ///
    /// What the slot answers with the disk unplugged has not been seen. A registered disk described as not
    /// mounted is kept, and offered nowhere (`RecorderDisk.takesRecordings`).
    public nonisolated static func usbDisk(of client: RecorderClient) async throws -> RecorderDisk? {
        try await RecorderError.silenceOnly { try await registeredDisk(of: client) } ?? nil
    }

    /// The slot's answer by the same rule, every failure thrown: for the read again, to which a recorder busy with
    /// another client's request has said no more of the slot than silence has.
    private nonisolated static func registeredDisk(of client: RecorderClient) async throws -> RecorderDisk? {
        guard let disk = try await client.disk(RecorderDisk.usbID), !disk.registered.isEmpty else { return nil }
        return disk
    }

    /// How long after an attach found the slot answering no disk, while one was known, the slot is read again.
    /// Right after a waking, a BDZ-FBT4100 that had described itself about eight seconds after the packet answered
    /// the slot as if no disk were registered; timed once with the slot read every five seconds, it answered the disk
    /// by the read five seconds after it first answered at all. Thirty seconds leaves room for a slower disk while
    /// a disk that is really gone is let go of soon. Handed to the link with its surroundings
    /// (`LinkEnvironment.slotReadAgainAfter`), where a test gives less.
    public nonisolated static let slotReadAgainAfter: Duration = .seconds(30)

    /// What an attach makes of the slot's answer. A disk answered, the one known or another, is taken at once.
    /// No disk answered while one is known -- by this run, or kept with the cache by an earlier one -- does not
    /// let it go, since the waking attach is the common one: the disk known stays, shown as it was read and waited
    /// for before anything names it (`SessionState.usbDiskUnanswered`), and the slot is read once more a while
    /// later (`readTheSlotAgain`), which lets it go if it answers no disk too. With no disk known, no disk is what
    /// there is, and nothing is left for later. Whatever was left for later by an earlier attach is over: this
    /// answer is newer.
    static func learnTheSlot(_ answered: RecorderDisk?, _ link: DeviceLink, client: RecorderClient) async {
        link.endTheReadLeftForLater()
        let known = answered == nil ? await knownUSBDisk(link) : nil
        if let known {
            link.session.learned(usbDisk: known)
            link.readLater(after: link.environment.slotReadAgainAfter) { link in
                await readTheSlotAgain(link, client: client)
            }
        } else {
            await keep(answered, link)
        }
    }

    /// The USB disk known before the slot's answer: the session's, or at the first attach after a launch, which
    /// has none yet, the one kept with the cache.
    private static func knownUSBDisk(_ link: DeviceLink) async -> RecorderDisk? {
        if let known = link.session.usbDisk { return known }
        return try? await link.owner?.cache?.knownUSBDisk()
    }

    /// The slot read once more, a while after an attach found no disk where one was known: one request, on that
    /// attach's client, and only while the link still asks through it and the recorder has not been given up
    /// on since. Only an answer settles it: a disk answered is taken, and no disk answered again, or a refusal,
    /// lets the one known go. Silence, and a recorder still busy with another client's request after the client's
    /// tries, change nothing, the disk known and the link alike: the next attach reads the slot anyway, and the
    /// disk is waited for before anything names it meanwhile (`settleTheSlot`). An answer that comes back after the
    /// read was ended is left, since whatever ended it knows better; so is one that comes back once the link asks
    /// through another client, a connect under way whose attach reads the slot itself.
    private static func readTheSlotAgain(_ link: DeviceLink, client: RecorderClient) async {
        guard link.client === client, !link.offline else { return }
        let answered: RecorderDisk?
        do {
            answered = try await registeredDisk(of: client)
        } catch let error as any DeviceError where error.failure == .silent || error.failure == .busy {
            return
        } catch {
            // A refusal, or an answer that cannot be read, is no disk, as at an attach (`usbDisk`).
            answered = nil
        }
        guard !Task.isCancelled, link.client === client else { return }
        await keep(answered, link)
    }

    /// Puts `disk`, as the slot answered it, down as the USB disk known, in the session and with the cache, which
    /// keeps it for the next launch; nothing is waited for once the slot has answered. The cache is written only
    /// when the session held something else, so an attach answered as before writes nothing; one that cannot be
    /// written costs only that launch's first waking.
    private static func keep(_ disk: RecorderDisk?, _ link: DeviceLink) async {
        if disk != link.session.usbDisk { try? await link.owner?.cache?.keep(knownUSBDisk: disk) }
        link.session.slotAnswered(disk)
    }

    // MARK: - before something that names the slot is sent

    /// The slot read until it answers a disk: at once, and while it answers none, again every `settling.interval`
    /// until `settling.limit` has gone by -- six reads in about ten seconds, with the app's settling. A disk and
    /// none are what `usbDisk` reads them as, a refusal and a recorder still busy after the client's tries among
    /// none; silence ends it there. Nothing is kept of what it read: that is for whoever asked. The queue's round
    /// waits for the slot so (`RecorderClient.send`); the screens' wait reads it the same way, on the client the
    /// link has attached the recorder on (`settleTheSlot`).
    public nonisolated static func settle(_ client: RecorderClient, by settling: SlotSettling) async -> SlotSettled {
        for read in 1...settling.reads {
            if Task.isCancelled { return .cancelled }
            do {
                if let disk = try await usbDisk(of: client) { return .answered(disk) }
            } catch is DeviceLetGo {
                // The client was retired, the recorder let go of: nothing was read, and nothing is said of it.
                return .cancelled
            } catch {
                return .silent
            }
            guard read < settling.reads else { break }
            do {
                try await Task.sleep(for: settling.interval)
            } catch {
                return .cancelled
            }
        }
        return .noDisk
    }

    /// What a screen says while it waits for the slot to answer before something that names it is sent.
    public static let settlingLine = "録画先のディスクを確かめています"

    /// Before a screen sends something that names `destination` -- a reservation, a change, a keyword condition, a
    /// clash check -- once the recorder has been made sure of. Nothing is sent to the slot on the strength of a disk
    /// it has not answered since the recorder last answered: from the moment an attach finds the recorder answering
    /// with a disk known -- what waits being sent, the slot still to be read -- until the slot answers it
    /// (`SessionState.usbDiskUnanswered`), the slot is settled first, read as `settle` reads it, under a line of
    /// its own on the host's screen (`settlingLine`, `SessionState.settlingTheSlot`). That covers the whole time
    /// after a wake: the attach's own read, the read again half a minute later, and a read again that met silence
    /// or a busy recorder and left the disk kept with nothing more to read.
    ///
    /// A disk answered is taken as the read again takes one, in the session and with the cache, and the read is
    /// ended. None throughout leaves the disk known and the read as they were, still waited for, and what to say
    /// of it is the caller's, which knows what else its screen offers. Silence loses the recorder and says so, as
    /// a read that meets it does; nothing has been sent. What it came to is handed back. Nil, with nothing asked,
    /// for any other destination, and for a disk the slot has answered since the recorder last answered: in a
    /// home with no USB disk nothing is added.
    ///
    /// The slot is read only on the client the recorder was attached on (`DeviceLink.clientIsAttached`), so that
    /// two clients do not ask the recorder at once and nothing goes to one that has yet to hear which recorder
    /// answers it. A connect made meanwhile -- a return to the app, 再接続 -- puts such a client in the link: while
    /// a connect is under way whose own client has yet to attach the recorder, the wait reads nothing
    /// (`waitForAConnectOrACheck`), and gives up on one still under way past `SlotSettling.connect`. Nor does it
    /// read while the check before another operation is out (`DeviceLink.wakeCheck`), whose probe can meet silence
    /// and go on to wake the recorder on the attached client: it waits for that check the same way. What a read
    /// met once the link asks through another client is not the recorder's answer -- a disk, none, silence -- and
    /// is neither kept nor said; it counts among the reads all the same, and when the last of them was met so, the
    /// wait, the slot still unanswered once the connect has attached the recorder, ends as given up. Once the
    /// connect or the check has attached the recorder, the wait goes on on its client, one request at a time with
    /// that attach's own, unless the slot has answered by then: the attach's own read, or a read again. A connect
    /// or a check that has not attached the recorder -- silent, woken to no answer, something else at its address,
    /// the permission -- or a connect that lost it after, has said why: the wait ends there as silence, with
    /// nothing read, kept or said, and its caller says nothing over that line. A let-go ends it as given up, with
    /// nothing kept or said, for a caller that asks whether the recorder was let go of before it says anything.
    /// A check that heard something in place of the recorder saying which it is -- busy with somebody else, a
    /// fault, something else at its address (`DeviceLink.heardInstead`) -- ends it with nothing more read and
    /// nothing withheld, nil, and before its first read when what an earlier check heard still stands: an answer
    /// that does not say which device gave it says nothing of the device asked next, and each caller then answers
    /// as it does after such a check (`DeviceLink.mayBeSent`).
    public func settleTheSlot(for destination: String) async -> SlotSettled? {
        guard destination == RecorderDisk.usbID, let link, link.session.usbDiskUnanswered, !link.offline,
              link.client is RecorderClient else { return nil }
        let owner = link.owner
        let began = link.generation
        link.session.beganSettlingTheSlot()
        let line = owner?.beginActivity(Self.settlingLine)
        defer {
            link.session.endedSettlingTheSlot()
            if let line { owner?.endActivity(line) }
        }
        let settling = link.environment.slotSettling
        var reads = 0
        // Whether the last read was answered for the recorder: none met on a client the link has left is nobody's.
        var answeredForIt = true
        while true {
            if Task.isCancelled { return .cancelled }
            guard await Self.waitForAConnectOrACheck(of: link, by: settling), !link.letGo(since: began) else {
                return .cancelled
            }
            // What a check heard in place of the recorder says nothing of its slot: nothing more is read.
            guard link.heardInstead == nil else { return nil }
            guard !link.offline, link.clientIsAttached, let client = link.client as? RecorderClient else {
                return .silent
            }
            guard link.session.usbDiskUnanswered else { return link.session.usbDisk.map { .answered($0) } ?? .noDisk }
            guard reads < settling.reads else { return answeredForIt ? .noDisk : .cancelled }
            reads += 1
            var disk: RecorderDisk?
            var silent = false
            do {
                disk = try await Self.usbDisk(of: client)
            } catch {
                silent = true
            }
            answeredForIt = link.client === client
            guard answeredForIt else { continue }
            if silent {
                _ = link.say(.silentOnARead(sentence: noAnswerLine), since: began)
                return .silent
            }
            if let disk {
                link.endTheReadLeftForLater()
                await Self.keep(disk, link)
                return .answered(disk)
            }
            guard reads < settling.reads else { continue }
            do {
                try await Task.sleep(for: settling.interval)
            } catch {
                return .cancelled
            }
        }
    }

    /// Waits while a connect is under way whose own client has yet to attach the recorder -- its probe out, a
    /// waking, a look at another address -- or while the check before an operation is out -- its probe, a waking
    /// (`DeviceLink.wakeCheck`) -- looking again every `settling.interval` (`LinkEnvironment.pauseBetweenLooks`),
    /// for `settling.connect` at most. Whether neither is under way by then: false past that, and when whoever
    /// waited gave up first.
    private static func waitForAConnectOrACheck(of link: DeviceLink, by settling: SlotSettling) async -> Bool {
        var looks = settling.interval > .zero ? Int(settling.connect / settling.interval) : 0
        while (link.session.connecting && !link.clientIsAttached) || link.wakeCheck != nil {
            guard looks > 0 else { return false }
            looks -= 1
            do {
                try await link.environment.pauseBetweenLooks(settling.interval)
            } catch {
                return false
            }
        }
        return true
    }

    /// Why something that names a disk of the recorder's is not sent once the slot has been waited for
    /// (`withholds`).
    public enum Withheld: Sendable, Equatable {
        /// The slot answered no disk each time, or a disk that takes no recordings: the disk cannot be had now.
        /// The caller says so, by what its sheet has left to offer.
        case noDisk
        /// The recorder fell silent, which the link has said and lost it for, or a connect or a check made while
        /// the slot was waited for did not attach the recorder, or a connect lost it after, and has said why.
        /// Nothing was sent, and nothing more is said.
        case silence
        /// Whoever waited gave up first, or the wait did: on a connect or a check still under way past its time,
        /// or with its last read met on a client the link had left, the slot still unanswered. Nothing is said.
        /// A reservation keeps what it asked, unless its asker gave up (`reserve`); a change and a condition,
        /// which cannot be kept, are not done.
        case givenUp
    }

    /// Before something that names `disk` is sent, once the recorder has been made sure of: while the slot has not
    /// answered the USB disk known since the recorder last answered -- from the attach on, a waking one above all --
    /// the slot is waited for (`settleTheSlot`). Nil when it may go: nothing had to be waited for -- another disk, a
    /// disk answered, a home with no USB disk, where nothing is asked -- or the slot answered a disk that is
    /// offered, which is taken. Nil too when a check heard something in place of the recorder while the slot was
    /// waited for: nothing more was read, and the caller, asking whether it may send (`DeviceLink.mayBeSent`),
    /// sends nothing. Otherwise why not, with a disk not had put down in the session for the sheets
    /// (`SessionState.diskNotHad`): a disk answered that takes no recordings is not had either. Nothing is put
    /// down when the recorder was let go of while the slot was waited for: the session is the newcomer's.
    public func withholds(_ disk: String) async -> Withheld? {
        guard let link else { return nil }
        let began = link.generation
        switch await settleTheSlot(for: disk) {
        case nil:
            return nil
        case .answered?:
            guard RecorderDisk.offers(disk, with: link.session.usbDisk) else { break }
            return nil
        case .noDisk?:
            break
        case .silent?:
            return .silence
        case .cancelled?:
            return .givenUp
        }
        if !link.letGo(since: began) { link.session.slotHadNoDisk(for: disk) }
        return .noDisk
    }

    /// A request that can name a disk of the recorder's begins -- a reservation, a change, a condition, a clash
    /// check -- whichever disk it names: the disk the last one found not to be had is forgotten
    /// (`SessionState.diskNotHad`).
    public func clearTheDiskNotHad() {
        link?.session.requestNamingADiskBegan()
    }

    // MARK: - waking

    /// The magic packet, then waiting for the recorder to answer; a BDZ-FBT4100 is back in about ten seconds.
    /// The wait goes on in a task of its own whatever becomes of the caller: a pull on the list abandoned half
    /// way must not leave the app given up on a recorder that is coming up. The line of what went wrong is
    /// cleared as it begins and says so when the recorder does not answer, but for a line that says something
    /// sent may have arrived, which stays as it is.
    ///
    /// It ends at the next probe once its client is retired -- the recorder let go of: another chosen, another
    /// that described itself on a connect -- and says nothing, since what let go of the recorder says why and the
    /// line is the newcomer's; no packet goes for the recorder let go of from then on. Its task is never
    /// cancelled, so a waking that comes to nothing so is one whose client was retired. Nor does it say anything
    /// when its time is up before that probe, the recorder let go of during its last wait.
    public func wakeAndAttach(_ link: DeviceLink, client: any LinkClient) async -> Bool {
        // Either MAC is enough to wake by, as it is for the packet the attempt sends: one on Wi-Fi may be known by
        // its wireless MAC alone.
        guard link.session.unreachable, canWake(link) else { return false }
        let began = link.generation
        sendPacket(link)   // again: the attempt sends one too, and a second costs nothing
        let owner = link.owner
        // Nothing is wrong yet, so nothing on screen should say there is; but that something sent may have arrived
        // is still all the reader has to go by.
        if !Self.saysItMayHaveArrived(owner?.problem) { owner?.problem = nil }
        link.session.beginWaking()
        let activity = owner?.beginActivity(Self.wakingLine(0))
        defer {
            link.session.endWaking()
            if let activity { owner?.endActivity(activity) }
        }
        let limit = wakingLimit, interval = wakingInterval
        let outcome = await Task {
            await Waking.waitForAnswer(from: client, limit: limit, interval: interval,
                                       resend: { @MainActor in
                                           if !link.letGo(since: began) { self.sendPacket(link) }
                                       },
                                       waited: { @MainActor seconds in
                                           guard let activity else { return }
                                           owner?.updateActivity(activity, to: Self.wakingLine(seconds))
                                       })
        }.value
        if outcome == .answered {
            return await attach(link, client: client, what: Self.connectingLine, timeout: probeTimeout, quiet: false)
        }
        // The client retired, or the time up with no probe since the let-go: the recorder was let go of, and
        // whatever let go of it has said why.
        if outcome == .cancelled || link.letGo(since: began) { return false }
        if !Self.saysItMayHaveArrived(owner?.problem) {
            owner?.problem = "レコーダーが応答しません。電源とネットワーク接続を確かめてください。"
        }
        return false
    }

    private static func wakingLine(_ seconds: Int) -> String {
        "レコーダーを起動しています（\(seconds) 秒）"
    }

    // MARK: - a recorder that is not where it was

    /// Looks for the recorder at another address, once, after waking it where it was came to nothing: its
    /// address is a DHCP lease, which the router hands out again after a power cut. It is told from any other by
    /// the MAC kept for waking it, the tail of its UDN. When found, the address and where the MAC was read move
    /// with it, and it is attached there with a client of its own.
    public func findElsewhere(_ link: DeviceLink) async -> DeviceFailure? {
        guard let moved = await findMoved(link) else { return .silent }
        link.host = moved.host
        // It is the recorder the MAC was read from, which its UDN has just said.
        recorderHost(link.owner)?.macWasReadAt(moved.host)
        let found = makeClient(for: link)
        link.client = found
        return await attach(link, client: found, what: Self.connectingLine, timeout: probeTimeout, quiet: false)
            ? nil : link.whyNotAttached
    }

    private func findMoved(_ link: DeviceLink) async -> RecorderDescription? {
        guard let mac = link.session.mac, macWasReadHere(link) else { return nil }
        let hosts = link.environment.hostsNear(link.host)
        guard !hosts.isEmpty else { return nil }
        let owner = link.owner
        // The waking's failure is not the last word yet: it is put back if the search finds nothing either.
        let failure = owner?.problem
        owner?.problem = nil
        link.session.beginWaking()
        let activity = owner?.beginActivity("レコーダーを探しています")
        defer {
            link.session.endWaking()
            if let activity { owner?.endActivity(activity) }
        }
        let moved = await link.environment.findRecorder(mac, hosts)
        if moved == nil { owner?.problem = failure }
        return moved
    }

    /// Whether the MAC is the one the recorder at this address reported, or nobody knows where it was read.
    /// After the reader types another recorder's address the MAC is still the old one's until the new one
    /// answers, and the search would quietly go back to the recorder just left.
    private func macWasReadHere(_ link: DeviceLink) -> Bool {
        guard let readAt = recorderHost(link.owner)?.macReadAt else { return true }
        return readAt == link.host
    }

    // MARK: - the reservations

    /// Whether what the reader asks of the recorder may be written to it, as a television's driver asks the
    /// same (`TVDriver.canBeAsked`): the client in hand is the one whose attach went through
    /// (`DeviceLink.clientIsAttached`), and the session is connected. A connect under way has a client of its
    /// own that has not yet heard which recorder answers it; a reconnect answered busy leaves the session
    /// connected from the attach before, beside a client that never heard it; and a check whose waking the
    /// recorder turned away leaves the attached client in hand with the session not connected. In each the
    /// recorder has not said which it is, and nothing is written to it. Reads go as they always have, except the
    /// USB slot's and the clash check's, which go only on the client the recorder was attached on (`settleTheSlot`,
    /// `conflicts`). Never with the link gone. A check before an operation that heard something else than the
    /// recorder saying which it is leaves this as it was, as a television's: what is asked next makes the check
    /// again, and writes only once a check has heard it (`DeviceLink.mayBeSent`).
    public var canBeAsked: Bool { link.map { canBeAsked(on: $0) } ?? false }

    func canBeAsked(on link: DeviceLink) -> Bool {
        link.clientIsAttached && link.session.connected
    }

    /// The line on screen while the reservations are read.
    public static let readingLine = "予約一覧を取得中"

    /// What the recorder is set to record, read now: nil when it could not be read, and the host's line says
    /// why. With no recorder's client, or the recorder silent at the last ask, nothing is sent and nothing is
    /// said: every screen asks this as it appears, and a recorder known to be away costs no timeout.
    ///
    /// One operation through the link (`DeviceLink.run`): under a line of its own, the recorder made sure of
    /// first -- inside a connect, which has just heard it, at once -- and a read that goes through clears the
    /// line of what went wrong. It is sent on the client `run` hands over, the one in hand as the check was
    /// asked. A read that is a step of something else -- before a delete or a change, after a reservation or a
    /// sending -- has no line of its own and goes under that operation's, as a television's does: the reader
    /// sees one line for what they asked for, up from its check to its last read, with no moment between its
    /// steps in which nothing is.
    ///
    /// After a check that heard something in place of the recorder saying which it is, nothing is sent, as for
    /// a television's read: what it heard is what the read fails as, and the link says it
    /// (`DeviceLink.heardInstead`). The read after such a check checks again, however lately the recorder
    /// answered (`DeviceLink.checksAgain`).
    ///
    /// A list that comes back once the recorder has been let go of -- another has described itself, or another
    /// address was chosen -- is not handed back, and the line is left as it is; its silence is neither said nor
    /// taken for the recorder in play (`DeviceLink.run`). A read that is a step of something else goes by the
    /// count that operation noted as it began.
    ///
    /// One read at a time, as a television's: the list is asked for when a screen appears, when it is pulled
    /// down, when the recorder has just been connected to and by the steps of an operation, and these come
    /// together. Whoever asks while a read is out, under the same count of recorders let go of and with the
    /// link holding the client it went out on, gets its answer, and no second request is sent. A read begun
    /// before a let-go is never joined by one asked after it, which reads for the recorder in play; nor is one
    /// out on a client a connect has since put another in place of -- the recorder found at another address,
    /// or connected to again -- by one that reads on the connect's. One still out when a write has gone
    /// through was sent after that write -- the client sends one request at a time -- so its answer shows it.
    /// The line is the one the read that went out was asked under.
    public func reservations() async -> [Reservation]? {
        await reservations(since: link?.generation)
    }

    private func reservations(since began: Int?, underALine: Bool = true) async -> [Reservation]? {
        guard let link, let client = link.client as? RecorderClient, !link.session.unreachable else { return nil }
        let generation = began ?? link.generation, asking = ObjectIdentifier(client)
        if let reading, reading.generation == generation, reading.client == asking {
            return await reading.list.value
        }
        readsBegun += 1
        let number = readsBegun
        let read = Task { () -> [Reservation]? in
            defer { if self.reading?.number == number { self.reading = nil } }
            return await self.readNow(link, since: generation, underALine: underALine)
        }
        reading = (generation, asking, number, read)
        return await read.value
    }

    /// The read itself, as one operation through the link.
    private func readNow(_ link: DeviceLink, since began: Int, underALine: Bool) async -> [Reservation]? {
        let line = underALine ? named(Self.readingLine, on: link) : nil
        let read = await link.run(line: line, evenIfRecent: link.checksAgain, since: began) { client in
            if let heard = link.heardInstead { throw heard }
            return try await (client as? RecorderClient)?.reservations()
        }
        if case .success(let list) = read { return list }
        return nil
    }

    /// What pulling the list down asks for, as a television's: when something can be written to the recorder
    /// (`canBeAsked`), what waits is sent, and then the list is read now, as `reservations` reads it, so that
    /// what was just made is in it. The list read, nil when none was. The sending is asked through the host,
    /// as an attach asks it (`LinkHost.sendWhatWaits`): the host says what became of it, and keeps the list
    /// the sending read, when it read one. One that lost the recorder has nothing read after it: `reservations`
    /// asks nothing of a recorder known to be away.
    ///
    /// When nothing can be written to it, the reader has asked for it to be tried again: a connect, which
    /// sends what waits and reads the list once the recorder has answered (`attach`, `LinkHost.reached`), and
    /// nil -- what a connect that got nowhere has to say is on its line. That is so of a recorder the app is not
    /// connected to, and of one whose last connect it answered busy with somebody else, as it was asked which
    /// it is: neither is offline, the queue does not go to them (`sendWhatWaits`), and for the second no
    /// 再接続 is offered, the app being connected from the attach before.
    public func refreshReservations() async -> [Reservation]? {
        guard let link else { return nil }
        guard canBeAsked(on: link) else {
            await link.connect()
            return nil
        }
        await link.owner?.sendWhatWaits()
        return await reservations()
    }

    // MARK: - what waits in the queue

    /// The line on screen while what waits for the recorder is sent.
    public static let sendingLine = "送信待ちの予約を送信中"

    /// Written on each reservation that was waiting when another recorder took the place of the one it was
    /// made for, which holds it as a refusal does (`PendingQueue.flush`). How to send it again is said by the
    /// row's swipe, the programme's sheet and the reservations screen's footer. Stored on the phone's rows and
    /// counted by these letters (`heldBack`): never to be reworded.
    public nonisolated static let heldForAnotherRecorder = "別のレコーダーに切り替わったため、送らずに残しています。"
        + "「もう一度送る」を選ぶと、いまのレコーダーに送ります。"

    /// What the strip says first after a sending, for as long as any row waits held for another recorder:
    /// how many, counted from the rows by the sentence written on them (`heldForAnotherRecorder`), since the
    /// attach that held them need not have got as far as a sending. Nil when none is.
    public nonisolated static func heldBack(in pending: [PendingReservation]) -> String? {
        let held = pending.filter { $0.problem == heldForAnotherRecorder }.count
        return held == 0 ? nil
            : "別のレコーダーに切り替わったため、送信待ちの予約 \(held) 件は送らずに残しています。予約タブから送り直せます"
    }

    /// Written on a waiting row whose create met silence (`PendingQueue.flush`, `QueueTarget.heldAfterSilence`),
    /// which holds it as a refusal does, and said on the line as that silence. It may have been made: whether
    /// it was is for the reader to see in the recorder's list, and the row goes again only when they send it
    /// again -- and then only once a list known to be whole has not shown it (`RecorderClient.send`). It does
    /// not go by itself on a look, as a television's row does: one list of at most 200 rows can miss it. Stored
    /// on the phone's rows: a rewording keeps every wording a build has written recognised, in
    /// `heldAfterSilence(matches:)`.
    public nonisolated static let heldAfterSilence = "予約の登録中にレコーダーの応答がなくなりました。届いている場合もあるため、"
        + "自動では送り直しません。予約一覧で確かめ、届いていなければ「もう一度送る」を選んでください。"

    /// Whether `reason`, as a waiting row carries it, is the one written after silence at its create, in any
    /// wording a build has written it in: the one above, so far.
    public nonisolated static func heldAfterSilence(matches reason: String) -> Bool {
        reason == heldAfterSilence
    }

    /// Sends what waits in the phone's queue for the recorder, by the rules in `PendingQueue` -- the same ones
    /// the overnight run uses. What the round came to, nil when none ran, and the list read after it, nil when
    /// none was. Asked by the host whenever the recorder has just answered, which means from inside an attach,
    /// and when the list is pulled down (`refreshReservations`): nothing here waits for the app's start.
    ///
    /// Only to a recorder that has described itself, on the client whose attach heard it (`canBeAsked`), and
    /// made sure of first: the check before an operation goes under the sending's line, as a television's
    /// does, made whatever the time since the recorder last answered when the check before heard something in
    /// its place (`DeviceLink.checksAgain`). A recorder that has dozed off the LAN is woken by it, rather than
    /// sent creates it does not hear, whose silence would lose it. Inside an attach -- a connect's, or a
    /// waking's -- the check answers at once. Nothing is sent once the check has said no, nor after a check
    /// that heard something in place of the recorder saying which it is (`DeviceLink.mayBeSent`): whatever
    /// answers a connect some other way -- a 503, or as something that is no recorder -- must not be handed
    /// what was waiting for the last recorder, nor must whatever a check hears busy or faulted. Nothing is
    /// said here of a sending not made: the pull-down's read after it says what the check heard.
    ///
    /// The queue is looked at before the recorder is, as a television's: only with something in it to send --
    /// a row of the recorder's with no reason on it whose programme is not over
    /// (`PendingQueue.hasSomethingToSend`) -- is the recorder made sure of and a line put up. Rows with a reason
    /// on them wait for the reader, those held for another recorder among them, and would otherwise put the line
    /// up at every connect for as long as they waited. Rows whose programmes are over are still dropped, with no line and
    /// no check, which asks the recorder nothing. What waits for the television is its own driver's to send
    /// (`TVDriver.sendWhatWaits`): with nothing but such rows the recorder's line would go up for a flush that
    /// sends nothing, and that flush would wait its turn behind a television's sending that is out. With
    /// nothing to send or to drop, nothing is asked and nothing said, and no round runs: the host says what is
    /// held for another recorder all the same. The host is told the queue may have changed as it is looked at
    /// and after the round (`LinkHost.queueWritten`), so that the screens read it again.
    ///
    /// The round reads the list once as it opens, for the rows the recorder holds already, which leave the queue
    /// unsent (`RecorderClient.openRound`); that list is the round's, and is not handed back. The list is read
    /// after a round that made something only where nothing else reads it: after the attach of a waking that a
    /// check began, outside any connect (`SessionState.waking`), so that the row that left the queue is on
    /// screen as a reservation and its programme is not offered the recorder again. A connect's attach has its
    /// list read as the connect gets there (`LinkHost.reached`), and a pull-down reads it after the sending.
    ///
    /// The count of recorders let go of is noted as this is asked, with the client and the question whether it
    /// can be asked; once the queue has been read, and again once the check has answered, both are asked again,
    /// and nothing is sent when the recorder was let go of meanwhile (`DeviceLink.letGo(since:)`) or may no
    /// longer be sent to. The rows go on the client the link holds once the check has answered, and a list read
    /// after them goes under the sending's line. What had not been sent when the recorder fell silent stays
    /// queued for the next answer, and the recorder is lost as for any silence and said so, as a television's
    /// round is (`say(stopped:on:)`). Not when it was let go of while the round was out: the silence is not the
    /// one in play's, nothing is said and nobody is lost, and the list read after it is not kept for it either.
    /// A round that waits for the queue's turn sends on its client when its turn comes (`PendingQueue.flush`),
    /// unless the recorder has been let go of meanwhile: the client, retired, sends nothing, and the round stops
    /// with every row as it waited (`SendingStop.letGo`). What became of the round is the host's to say.
    public func sendWhatWaits() async -> (round: PendingQueue.Outcome?, list: [Reservation]?) {
        await sendWhatWaits(sendingAgain: nil)
    }

    /// The sending. `row`: the id of the one row `resend` sends again, or `reserve` sends as it was asked, and nil
    /// for what waits. For that row the round is the row's alone (`PendingQueue.flush`'s `only`), under the line
    /// of whoever asked, which has made the check already, and `consent` the reason of a row held after silence
    /// that the reader sent again, handed to the round as their consent (`PendingQueue.flush`'s `consenting`).
    /// `slotWaitedFor`: the one asking has waited for the USB slot itself, as a reservation does (`withholds`),
    /// so the round reads no slot of its own (`SlotWaitedFor`). It runs whatever the queue holds of the
    /// row as it is looked at: a row another sending has taken meanwhile is answered from the list. The list is
    /// read after it, for `resend` to hand back, as a television's row sent again has it (`TVDriver.sendOne`):
    /// when the round did not leave the row waiting or drop it as over and nothing stopped it -- after a row
    /// made, and after a round that had the row in none of its lists, where the list is all that says what
    /// became of it -- while the recorder can be asked.
    private func sendWhatWaits(sendingAgain row: String?, consentingTo consent: String? = nil, now: Date = Date(),
                               slotWaitedFor: Bool = false) async -> (round: PendingQueue.Outcome?,
                                                                     list: [Reservation]?) {
        guard let link, link.client is RecorderClient, let store = link.owner?.cache, canBeAsked(on: link) else {
            return (nil, nil)
        }
        let forARowSentAgain = row != nil
        let began = link.generation
        await link.owner?.queueWritten()
        let rows = ((try? await store.pendingReservations()) ?? [])
            .filter { $0.target == RecorderClient.slot && (row == nil || $0.id == row) }
        let toGo = PendingQueue.hasSomethingToSend(rows, for: RecorderClient.slot, now: now)
        // Asked again once the queue has been read: the recorder may have been let go of meanwhile, or a check
        // have heard something in its place.
        guard forARowSentAgain || toGo || rows.contains(where: { $0.request.end < now }),
              !link.session.unreachable, !link.letGo(since: began), canBeAsked(on: link) else {
            return (nil, nil)
        }
        // Rows only to drop, whose programmes are over, ask the recorder nothing: no line and no check for them.
        return await link.underALine(forARowSentAgain || !toGo ? nil : named(Self.sendingLine, on: link))
            { _ -> (round: PendingQueue.Outcome?, list: [Reservation]?) in
            if !forARowSentAgain, toGo {
                guard case .up = await link.check(evenIfRecent: link.checksAgain) else { return (nil, nil) }
            }
            // The client is the one the link holds now, once the check has answered.
            guard !link.session.unreachable, !link.letGo(since: began), link.mayBeSent,
                  let client = link.client as? RecorderClient else {
                return (nil, nil)
            }
            let consenting = row.flatMap { id in consent.map { [id: $0] } } ?? [:]
            let round = slotWaitedFor
                ? await PendingQueue.flush(client: SlotWaitedFor(client), store: store, consenting: consenting,
                                           only: row, now: now)
                : await PendingQueue.flush(client: client, store: store, consenting: consenting, only: row, now: now)
            if !link.letGo(since: began) { self.say(stopped: round.stopped, on: link) }
            await link.owner?.queueWritten()
            if let row {
                let waitsOrIsOver = round.refused + round.held + round.deferred + round.expired
                guard round.stopped == nil, !waitsOrIsOver.contains(where: { $0.id == row }),
                      self.canBeAsked(on: link) else { return (round, nil) }
                return (round, await self.reservations(since: began, underALine: false))
            }
            let readsAfter = link.session.waking && !link.session.connecting
            let list = round.sent.isEmpty || !readsAfter
                ? nil : await self.reservations(since: began, underALine: false)
            return (round, list)
        }
    }

    /// What a round that stopped is said as, through the link, as a television's round is
    /// (`TVDriver.say(stopped:on:)`). Silence at the create is said in the sentence the round wrote on that
    /// row (`heldAfterSilence`), and loses the recorder: the reservation may have been made, and it is held for
    /// the reader to look. Silence before anything was sent -- the USB slot, waited for in the round -- is said as
    /// a read's is, the recorder lost, while it is not known to be away already (`takesSilenceOnARead`). A
    /// recorder's round stops for nothing else.
    private func say(stopped stop: SendingStop?, on link: DeviceLink) {
        switch stop {
        case .silent(afterSending: true)?:
            _ = link.say(.silentAfterSending(sentence: Self.heldAfterSilence))
        case .silent(afterSending: false)?:
            _ = link.say(.silentOnARead(sentence: noAnswerLine))
        case .needsPairing?, .cannotRecord?, .saysNothing?, .notKnownThere?, .letGo?, nil:
            break
        }
    }

    /// Said of a reservation the recorder passed over -- busy with another request, in standby, or answering
    /// with nothing that says anything of the row -- and of one a connect's sending left so: it goes by itself
    /// the next time the recorder answers. A row sent again is said to be left on the phone, where it was
    /// before it was sent (`stillPassedOver`).
    public static let waitsPassedOver = "レコーダーがほかの操作中かスタンバイ中で受け付けなかったため、予約をこの端末に保存しました。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
    public static let stillPassedOver = "レコーダーがほかの操作中かスタンバイ中で受け付けなかったため、予約はこの端末に残しています。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
    /// Said of a row sent again that the recorder's list held already, as the round found it before sending
    /// (`RecorderClient.openRound`).
    public static let foundThere = "レコーダーにはこの番組の予約がすでにありました。"
    /// Said of a row held after silence at its create that the reader sent again, when the list the round opened
    /// on could not say it was not there for being too long -- 200 reservations returned, the most one read lists,
    /// or more said to be there -- so that nothing was sent (`RecorderClient.send`). It keeps its reason. The way
    /// out it names goes by no look: a reservation made from the guide is sent as any reservation is.
    public static let notKnownThere = "レコーダーの予約が多いため、この予約が届いているか一覧で確かめられませんでした。送っていません。"
        + "レコーダー本体の予約一覧で確かめ、届いていなければ、この送信待ちの予約を削除してから番組表で予約し直してください。"
    /// The same, when that list could not be read -- the recorder busy with somebody else, a fault, an answer that
    /// does not read: the next try may read it.
    public static let notKnownThereUnread = "レコーダーの予約一覧を読めなかったため、この予約が届いているか確かめられませんでした。"
        + "送っていません。少し待ってから、もう一度送ってください。"
    /// Said of a row sent again whose programme's end has passed: it is neither made nor kept. The television's
    /// letters, read from its driver, so that the two devices say it alike.
    public static var programmeIsOver: String { TVDriver.programmeIsOver }
    /// Said when the row sent again is no longer in the phone's queue and the recorder's list does not show
    /// it either: nothing says whether it was made. The television's letters, as above.
    public static var couldNotBeConfirmed: String { TVDriver.couldNotBeConfirmed }

    /// Sends a row waiting for the recorder again, as the reader asked on that row: a refused row is not sent
    /// again by itself (`PendingQueue.flush`), but the reason can go away -- a channel subscribed to since, an
    /// antenna put right -- and only the reader knows when it has. What its round came to, for the host to say
    /// as it says any sending -- nil when none ran; the list read after it, as `sendWhatWaits` hands it back;
    /// and what the row came to, for the screen the reader asked on to say -- nil where there is nothing for it
    /// to say -- as a television's row sent again hands them back (`TVDriver.resend`).
    ///
    /// A row that is not the recorder's is refused before anything else: nothing is read, sent, written or said
    /// for it. It is another device's to send again. With the link or the cache gone any row is refused the
    /// same way. The row is read again from the queue, since the one handed in is the row as a screen drew it,
    /// and one that has gone is left at that.
    ///
    /// The row's reason is taken off, so that it goes with the rest from now on, and the host is told, so that
    /// the screens show it without one -- only while it is the reason the row was read with, so that one another
    /// recorder's arrival writes meanwhile stands: before a connect, which sends it, and otherwise once the
    /// recorder has been made sure of. Not before: the check can wake the recorder, and the waking's attach sends
    /// what waits, as any attach does. The row keeps its reason through that sending, and goes in a round of its
    /// own after it, which says what it came to. Nor at all when the recorder was let go of while it was made
    /// sure of (`DeviceLink.letGo(since:)`) -- another recorder heard on the waking, whose arrival writes on
    /// every waiting row that it is held for the one before (`heldForAnotherRecorder`): the row as read before
    /// the check was the recorder let go of's, the reason the arrival wrote stands, nothing is sent, and the
    /// result says why, as a reservation's does (`whyLetGo`).
    ///
    /// A recorder known to be away, or none in hand, is connected to, as a television that cannot be asked is:
    /// the reader asked. That connect's attach sends what waits, the row with it, and this ends with the
    /// connect. Otherwise the sending's line goes up before the check, as a television's row sent again has it,
    /// and stays up through the sending and the read after it. When the check says no, the row goes the next
    /// time the recorder answers. There, and nothing can be written to it (`canBeAsked`) -- not connected, or
    /// connected from an attach before a reconnect it answered without saying which it is -- a connect asks it
    /// again once the line is down, and its attach sends what waits if it describes itself. A check that heard
    /// something in place of the recorder saying which it is sends nothing either, and what it heard is said
    /// here, at the door (`DeviceLink.mayBeSent`): the row goes once a check or an attach hears the recorder.
    /// Otherwise the row is sent now, and no other, as a television's row sent again is: the round is for that
    /// row alone (`PendingQueue.flush`'s `only`), and what else waits goes with the next sending of what waits.
    ///
    /// A row held after silence at its create (`heldAfterSilence(matches:)`) keeps its reason, and sending it
    /// again is the reader's consent to send it once more though it may be on the recorder already: the reason
    /// the queue has for it is handed to the round as that consent, as a television's row held for what it would
    /// stop is (`TVDriver.resend`). The round's list says whether it may go (`RecorderClient.send`): held there,
    /// it leaves the queue as there; known not to be, it is sent; not known -- a list of 200, or none read --
    /// nothing is sent, it keeps its reason, and the answer says which of the two it was. Connected to here, it
    /// is not sent by that connect's attach, which sends no row with a reason, but from here once the connect
    /// has made the recorder one that can be asked, as a television's held row is; a connect that does not get
    /// that far leaves it unsent, said as not connected. Its reason comes off only once its round has passed it
    /// over, a list that did not hold it having been read and its create answered with something that says it
    /// was not taken: it then goes by itself, as any row passed over does. Only while the reason is still the
    /// one handed in, and never when the recorder was let go of while the round was out.
    ///
    /// Any row sent again, held after silence or not, whose recorder was let go of while its round was out
    /// (`DeviceLink.letGo(since:)`) has had written on it by the arrival of another that it is held for the one
    /// before, which stands, whatever its create was answered with. What the round came to is not the one in
    /// play's to say: unless the round made the row, the result says why, as above (`whyLetGo`) -- but for two
    /// answers that are truer. A row the round did not see, which another sending took first and may have made
    /// on the recorder let go of, could not be confirmed, as ever: the list that would say is not read across the
    /// let-go. A create that met silence may have arrived on the recorder let go of. That is said as a delete's
    /// or a change's silence across such an arrival is, on the line and in the result (`mayHaveArrived`), and
    /// loses nobody (`DeviceLink.say(_:since:ofARead:)`).
    ///
    /// What the row came to is about the row as it waits now, its reason gone where it was taken off here. A
    /// round is read by `came`. Where no round answers for it: nil for one turned away at the door or no longer
    /// in the queue; not done, saying why, for one whose check let go of the recorder; what the queue shows of
    /// it once a connect made here is over (`leftToTheConnect`); and otherwise kept, to go the next time the
    /// recorder answers (`notSent`). A row kept is answered as one that was already waiting (`sentAgain`), but
    /// for one that `neverWaited`: the row of a reservation the reader asked for a moment ago, sent on the screen
    /// that asked, which is answered as that reservation is.
    public func resend(_ waiting: PendingReservation, neverWaited: Bool = false) async
        -> (round: PendingQueue.Outcome?, list: [Reservation]?, came: Reserved?) {
        func again(_ came: Reserved?) -> Reserved? { neverWaited ? came : Self.sentAgain(came) }
        guard waiting.target == RecorderClient.slot, let link, let store = link.owner?.cache else {
            return (nil, nil, nil)
        }
        guard var row = (try? await store.pendingReservations())?.first(where: { $0.id == waiting.id }) else {
            return (nil, nil, nil)
        }
        let consent = row.problem.flatMap { Self.heldAfterSilence(matches: $0) ? $0 : nil }
        func takeTheReasonOff() async {
            if consent == nil, let reason = row.problem,
               (try? await store.clearPendingProblem(row.id, ifItIs: reason)) != nil {
                row.problem = nil
            }
            await link.owner?.queueWritten()
        }
        let began = link.generation
        var letGo: String?
        func sendNow() async -> OneSent? {
            await link.underALine(self.named(Self.sendingLine, on: link)) { _ -> OneSent? in
                let up = await link.ensureUp(evenIfRecent: link.checksAgain)
                // The row as read before the check is the recorder let go of's: the reason the arrival wrote stands.
                guard !link.letGo(since: began) else {
                    letGo = self.whyLetGo(on: link)
                    return (nil, nil)
                }
                await takeTheReasonOff()
                guard up else { return (nil, nil) }
                // The connect goes once the line is down: it has a line of its own.
                guard self.canBeAsked(on: link) else { return nil }
                guard link.mayBeSent else {
                    self.sayWhyNotSent(on: link)
                    return (nil, nil)
                }
                return await self.sendWhatWaits(sendingAgain: row.id, consentingTo: consent)
            }
        }
        // A connect, and then the row held after silence sent from here, where the connect leaves the recorder
        // one that can be asked; every other row is left to that connect's attach.
        func connectFirst() async -> Bool {
            await link.connect()
            return consent != nil && canBeAsked(on: link)
        }
        if link.offline {
            await takeTheReasonOff()
            guard await connectFirst() else {
                return (nil, nil, again(await leftToTheConnect(row, consentingTo: consent, on: link, from: store)))
            }
        }
        var sent = await sendNow()
        if sent == nil, letGo == nil, await connectFirst() { sent = await sendNow() }
        if let letGo { return (nil, nil, .notDone(letGo)) }
        guard let sent else {
            return (nil, nil, again(await leftToTheConnect(row, consentingTo: consent, on: link, from: store)))
        }
        // Let go of while the round was out: the reason the arrival wrote on the row stands, and what came of the
        // round is not the one in play's to say.
        guard !link.letGo(since: began) else {
            return (sent.round, sent.list, acrossALetGo(await came(row, sent, from: store), sent, on: link,
                                                        since: began))
        }
        if let consent, let round = sent.round, round.deferred.contains(where: { $0.id == row.id }),
           (try? await store.clearPendingProblem(row.id, ifItIs: consent)) != nil {
            row.problem = nil
            await link.owner?.queueWritten()
        }
        return (sent.round, sent.list, again(await came(row, sent, from: store)))
    }

    /// What a row sent again is answered as where it is kept with a sentence a reservation just asked for is
    /// kept with: in that sentence's own for a row sent again (`stillKeptUnsent`, `stillPassedOver`), as a
    /// television's (`TVDriver.sentAgain`). Any other answer is as it came.
    private static func sentAgain(_ came: Reserved?) -> Reserved? {
        guard case .waiting(let row, let said)? = came, let still = keptStill[said] else { return came }
        return .waiting(row, saying: still)
    }

    private static let keptStill = [keptUnsent: stillKeptUnsent, waitsPassedOver: stillPassedOver]

    /// What a round for one row, and the list read after it, hand back: nil for a round that never ran, and
    /// for a list that was not read.
    private typealias OneSent = (round: PendingQueue.Outcome?, list: [Reservation]?)

    /// What one row's round came to, as `came` read it, when the recorder was let go of while the row waited for
    /// the round or the round was out (`DeviceLink.letGo(since:)`, by the count `began` noted as the operation
    /// began): made, when the round made it, as ever; that it could not be confirmed, when the round did not see
    /// the row, as ever -- another sending took it first, and may have made it on the recorder let go of, which
    /// the list, not read across the let-go, cannot say; when its create met silence, that it may have arrived,
    /// on the line and in the result, as a delete's or a change's silence across such an arrival -- the newcomer
    /// lost by nobody (`DeviceLink.say(_:since:ofARead:)`); and otherwise not done, saying why (`whyLetGo`):
    /// nothing was sent, or what was sent was turned down or passed over.
    private func acrossALetGo(_ came: Reserved, _ sent: OneSent, on link: DeviceLink, since began: Int) -> Reserved {
        if case .made = came { return came }
        if came == .notDone(Self.couldNotBeConfirmed) { return came }
        guard sent.round?.stopped == .silent(afterSending: true) else { return .notDone(whyLetGo(on: link)) }
        _ = link.say(.silentAfterSending(sentence: Self.mayHaveArrived), since: began)
        return .notDone(Self.mayHaveArrived)
    }

    /// What one row sent again came to, as a television's (`TVDriver.came`). `row` is the row as it waits now,
    /// its reason gone where that was taken off. With no round the row was not sent (`notSent`). A round for
    /// one row that has it in none of its lists, with nothing stopped, is an empty one, and that is all a round
    /// shows whose own read of the queue failed: so the queue is read once more, and a row that waits still is
    /// said to wait (`notSent`), rather than be answered by a list that does not have what was never sent.
    /// Otherwise the round is read by `reserved`.
    private func came(_ row: PendingReservation, _ sent: OneSent, from store: GuideStore,
                      now: Date = Date()) async -> Reserved {
        guard let round = sent.round else { return notSent(row) }
        if round == PendingQueue.Outcome(slot: RecorderClient.slot),
           let waits = (try? await store.pendingReservations())?.first(where: { $0.id == row.id }) {
            return notSent(waits)
        }
        return reserved(row, by: round, listing: sent.list, now: now)
    }

    /// What a round for one row came to, the first of these that fits, as a television's
    /// (`TVDriver.reserved`):
    ///
    /// - Made: made, with nothing to add -- a recorder says nothing of what it makes.
    /// - Found in the recorder's list: made, and said to have been there already.
    /// - Refused now, or held with a reason written since it was freed: kept with that reason on it.
    /// - Dropped because its programme was over: neither made nor kept.
    /// - Passed over: kept with no reason, to go by itself (`waitsPassedOver`).
    /// - The round stopped at silence after its create: held with the reason the round wrote on it
    ///   (`heldAfterSilence`). At silence before it, at the list or the USB slot: kept as it was (`notSent`).
    /// - The round stopped with nothing sent for a row held after silence, its list not able to say the row was
    ///   not there: held with its reason, and said so, by why the list could not say it -- too long
    ///   (`notKnownThere`) or not read (`notKnownThereUnread`).
    ///
    /// A row in none of the round's lists, with nothing stopped, was not in the queue when the round came to
    /// it: another sending took it first, the reader deleted it, or the queue could not be read. Its absence
    /// is not read as made. The answer is taken from the recorder's list as read after the round (`list`) and
    /// from nothing else: a reservation there that answers for the row (`ByProgram.lists`) is made; with none,
    /// or no list read, nothing is known to have been made.
    private func reserved(_ row: PendingReservation, by round: PendingQueue.Outcome, listing list: [Reservation]?,
                          now: Date = Date()) -> Reserved {
        func has(_ rows: [PendingReservation]) -> Bool { rows.contains { $0.id == row.id } }
        if has(round.sent) { return .made(saying: nil) }
        if has(round.alreadyThere) { return .made(saying: Self.foundThere) }
        if let kept = (round.refused + round.held).first(where: { $0.id == row.id }), let reason = kept.problem {
            return .waiting(kept, saying: reason)
        }
        if has(round.expired) { return .notDone(Self.programmeIsOver) }
        if has(round.deferred) { return .waiting(row, saying: Self.waitsPassedOver) }
        switch round.stopped {
        case .silent(afterSending: true)?:
            var held = row
            held.problem = Self.heldAfterSilence
            return .waiting(held, saying: Self.heldAfterSilence)
        case .notKnownThere(let listRead)?:
            return .waiting(row, saying: listRead ? Self.notKnownThere : Self.notKnownThereUnread)
        case .silent(afterSending: false)?, .needsPairing?, .cannotRecord?, .saysNothing?, .letGo?:
            return notSent(row)
        case nil:
            break
        }
        if let list, ByProgram.lists(row, in: list) { return .made(saying: nil) }
        return .notDone(row.request.end < now ? Self.programmeIsOver : Self.couldNotBeConfirmed)
    }

    /// What a row sent again is answered as when nothing could be asked about it: the check said no, or heard
    /// something else than the recorder saying which it is, or the recorder could not be sent to in the turn
    /// the round's client was read, or fell silent before the round had sent anything. One with no reason goes
    /// the next time the recorder answers, and is said so, as a reservation kept on the phone is (`keptUnsent`).
    /// One that still carries a reason -- one that could not be taken off, or one held after silence, which
    /// keeps it -- waits for the reader, and why it was not sent is that the app is not connected.
    private func notSent(_ row: PendingReservation) -> Reserved {
        .waiting(row, saying: row.problem == nil ? Self.keptUnsent : whyNotConnected)
    }

    /// What a row came to that `resend` left to the connect it made, which sent it with the rest, its reason
    /// being off: what that sending came to is the host's to say, as any connect's is. What is left to answer
    /// the reader with is read from the queue, once, by the row's name, as a television's
    /// (`TVDriver.leftToTheConnect`):
    ///
    /// - Gone: nil. That sending made it or dropped it as over, and the host says which. Nil too where the
    ///   queue cannot be read, and nothing is known of the row.
    /// - There with the reason it was sent again with (`consent`), a row held after silence: that sending, which
    ///   sends no row with a reason, did not send it, nor did this, and why is that the app is not connected
    ///   (`notSent`), as for such a row whose round could not run. Its reason tells the reader to send it again.
    /// - There with another reason: that sending wrote it -- a refusal, or silence at its create -- and it is
    ///   said as it stands.
    /// - There with none, and the recorder still cannot be asked: it goes when the recorder answers
    ///   (`keptUnsent`).
    /// - There with none, and the recorder can be asked: the connect got through, and its sending passed the
    ///   row over (`waitsPassedOver`).
    private func leftToTheConnect(_ row: PendingReservation, consentingTo consent: String?, on link: DeviceLink,
                                  from store: GuideStore) async -> Reserved? {
        guard let waits = (try? await store.pendingReservations())?.first(where: { $0.id == row.id }) else {
            return nil
        }
        if let reason = waits.problem { return reason == consent ? notSent(waits) : .waiting(waits, saying: reason) }
        return .waiting(waits, saying: canBeAsked(on: link) ? Self.waitsPassedOver : Self.keptUnsent)
    }

    // MARK: - deleting a waiting row

    /// What is said of a waiting row the reader asked to delete when a sending whose turn came first made it
    /// (`deleteWaiting`): not the queue's sentence for a row it sent, which the strip says, but that it was not
    /// deleted and how to undo the reservation, as a television's says it (`TVDriver.madeBeforeItsDelete`). It
    /// names the recorder whatever `device` is -- the word the app gives once a television is saved beside the
    /// recorder, or nil before: the reader is told where to delete the reservation.
    public nonisolated static func madeBeforeItsDelete(_ row: PendingReservation, naming device: String?) -> String {
        let device = device ?? RecorderClient.slot.label
        return "「\(row.request.title)」は、削除する前に\(device)に予約されていました。"
            + "取り消すときは、\(device)の予約を削除してください。"
    }

    /// The recorder's half of deleting a row that waits for it, as the reader asks: the row is taken off the
    /// phone, unsent, in the queue's turn (`PendingQueue.betweenFlushes`), as a television's is
    /// (`TVDriver.deleteWaiting`). A run with no screen -- the Shortcuts action, the overnight run -- sends
    /// through the same queue with a client of its own, and a television's sending takes the same turn, so the
    /// delete comes before a sending, which then does not see the row, or after one. The wait is the length of
    /// a round, a television's included.
    ///
    /// A sending whose turn came first may have made the row, and then it is not deleted: said to be, it would
    /// be a reservation on the recorder that the reader believes gone. Whether it was is handed back, with the
    /// list read in the turn, nil when none was, for the host to keep. It was made when that list, read before
    /// anything is deleted, holds a reservation that answers for the row (`ByProgram.lists`) -- though the row
    /// still waited, as one does whose create the recorder took and whose answer was lost: that row leaves the
    /// queue as a row made does. Not a row held for the recorder before another took its place
    /// (`heldForAnotherRecorder`), as the queue has it, or as handed in when it has gone: the list is the
    /// newcomer's, which was never sent that row. And it was made when the sending took it out of the queue
    /// though its programme is not over, whatever the list gave: nothing else takes a recorder's row out but a
    /// round that made it or found it there; a delete of the app's own, which the app asks for one at a time for
    /// a row; and a reservation taking its own row out again -- its recorder let go of, or the row turned down
    /// for the USB disk (`reserve`) -- which the app asks for under the recorder's line, while the screens hold
    /// the delete of a recorder's waiting row. A queue that cannot be read is no sign that a sending took the
    /// row: the delete is tried. Once the row has been taken out, the host is told, so that the screens read the
    /// queue again (`LinkHost.queueWritten`).
    ///
    /// The list is read on the client in hand, and only while it can be asked with no check before it
    /// (`listInTheTurn`): the link's read (`reservations`) makes the check, which can wake the recorder, and the
    /// waking's attach sends what waits -- which waits for this turn, so the delete would never come back, and
    /// no sending could run again. When it cannot, nothing is read, and the row is made only by a sending that
    /// took it. A read that fails is said as a read's failure is (`DeviceLink.say`), once the turn is over. A
    /// list read for a recorder let go of meanwhile says nothing of the row, and is not handed back.
    ///
    /// What it cannot tell: a row whose create the recorder took and whose answer was lost is deleted unsent,
    /// with nothing said, when the list is not read -- the recorder not answering lately, as it seldom has after
    /// such a silence -- and the recorder keeps the reservation.
    ///
    /// Nil for a row that is not the recorder's, with nothing read or taken out: it is another device's to
    /// delete. Nil too with the link or the cache gone.
    public func deleteWaiting(_ waiting: PendingReservation) async -> (made: Bool, list: [Reservation]?)? {
        guard waiting.target == RecorderClient.slot, let link, let store = link.owner?.cache else { return nil }
        let began = link.generation
        let deleted = await PendingQueue.betweenFlushes { @MainActor () -> (made: Bool, listed: ListRead?) in
            let queued = try? await store.pendingReservations()
            let stillWaits = queued.map { rows in rows.contains { $0.id == waiting.id } } ?? true
            let held = (queued?.first { $0.id == waiting.id } ?? waiting).problem == Self.heldForAnotherRecorder
            let listed = await self.listInTheTurn(link, since: began)
            let made = (try? listed?.get()).map { !held && ByProgram.lists(waiting, in: $0) } == true
                || (!stillWaits && waiting.request.end >= Date())
            if stillWaits {
                try? await store.removePending(waiting.id)
                await link.owner?.queueWritten()
            }
            return (made, listed)
        }
        if case .failure(let failure)? = deleted?.listed { _ = link.say(failure, since: began, ofARead: true) }
        return (deleted?.made ?? false, try? deleted?.listed?.get())
    }

    /// A read of the recorder's list made from inside the queue's turn: what it read, or how it failed.
    private typealias ListRead = Result<[Reservation], OperationFailure>

    /// The recorder's list, read on the client in hand from inside the queue's turn, as a round's opening read
    /// is, with no line and no check; nil when it is not read. Only while the client is the one whose attach
    /// went through and the recorder is connected (`DeviceLink.mayBeSent`), and a check before the read would
    /// have nothing to ask (`checkWouldAskNothing`): the recorder not known to be away, nothing heard in its
    /// place, no check out -- the read would wait behind its probe, and its waking -- and an answer within the
    /// time after which the recorder is made sure of. Nil too for a recorder let go of while the read was out.
    private func listInTheTurn(_ link: DeviceLink, since began: Int) async -> ListRead? {
        guard link.mayBeSent, let client = link.client as? RecorderClient,
              await checkWouldAskNothing(of: client, on: link) else { return nil }
        let read: ListRead
        do {
            read = .success(try await client.reservations())
        } catch {
            read = .failure(OperationFailure(error, sending: nil))
        }
        return link.letGo(since: began) ? nil : read
    }

    // MARK: - deleting one

    /// The line on screen while a reservation is deleted.
    public static let deletingLine = "予約を削除中"

    /// Said when a reservation to delete or to change is not in the list just read, and the list on screen is the
    /// one just read. Not that it was deleted, as a television's says (`TVDriver.notInList`): all that is seen is
    /// that the list lists it nowhere, and the list is one request of at most 200 rows.
    public static let notInList = "この予約はレコーダーの予約一覧に見つかりませんでした。一覧を更新しました。"

    /// Said when the recorder answers a delete or a change that it holds no such reservation (804 or 820) though
    /// the list just read had one: that list was itself out of date, and it has been read again. And when the
    /// list just read has the reservation's id on another programme (`ReservationFoundAgain.changed`): nothing was
    /// sent, and the list on screen is that one.
    public static let renumbered = "レコーダー側で予約が変更されていました。一覧を更新したので、もう一度お試しください。"

    /// Said when a write met silence. Whether it arrived is not known, which is exactly why it is not sent
    /// again, and what the list says once the recorder answers is the only way to find out.
    public nonisolated static let mayHaveArrived = "送信の途中でレコーダーの応答がなくなりました。届いている場合もあるため、"
        + "送り直していません。再接続してから一覧で確かめてください。"

    /// Deletes one of the recorder's reservations, as the recorder holds it now rather than by the id the app
    /// happens to hold. What it came to, with its sentence, and the freshest list read on the way for the caller
    /// to keep, nil when none was read. The result is nil for a row that is not the recorder's.
    ///
    /// The recorder rewrites the ids of the reservations its own automatic recording made, the whole block of
    /// them at once, when it works through the guide again (`Reservation.createdByRecorder`): an id read a few
    /// hours ago can be dead while the row still looks right, and deleting it answers 804. So the list is read
    /// again first (`reservations`) and this reservation found in it (`target(of:)`): by its id while that still
    /// stands on the same programme, and otherwise by its channel, the moment it starts, its programme and who
    /// made it -- but for one an app made, which the recorder has not been seen to renumber.
    ///
    /// A reservation that is not the recorder's is refused before anything else: nothing is read, sent or said
    /// for it, and there is no result. It is another device's to delete. Turned away at the door, with nothing
    /// read or sent and no line -- the sentence is in the result, and what an earlier operation left on the
    /// line stays (`Reserved`): the link gone; no recorder's client in hand; the recorder known to be away --
    /// the list has to be read first, and nothing can be read; nothing that can be written to it (`canBeAsked`),
    /// a connect being under way, or the recorder not having said which it is. Each says that the app is not
    /// connected (`whyNotConnected`).
    ///
    /// The delete goes only from a list read now, as a television's does: a read that did not go through ends it
    /// there, nothing sent, under whatever the read's failure left on the line -- silence, a refusal, busy with
    /// somebody else, a check inside the read that said no or heard something in place of the recorder saying
    /// which it is -- which the result says again. A reservation not in the list just read is not sent for, and
    /// the result says it was found nowhere in that list (`notInList`); one whose id now stands on another
    /// programme is not written to, and the result says the recorder has updated it and asks for another try
    /// from the list just read (`renumbered`). The read has cleared the line in both.
    ///
    /// The delete's line goes up before the read and stays up until the last read after it, as a television's
    /// does: the reads on the way have none of their own. The delete is sent once, on the client the link holds
    /// after the read: a connect made while the read was out has a client of its own, and one kept from before
    /// would send beside it, or to an address the recorder has left. That client is asked again whether it may
    /// be written to (`DeviceLink.mayBeSent`): one whose connect is still under way, which the read went through
    /// on, sends nothing, and the result says that the app is not connected -- or what a check heard in place of
    /// the recorder saying which it is, which goes on the line as well, being the recorder's answer. Silence
    /// there may be a delete that arrived: nothing is sent after it, the recorder is lost, and the line and the
    /// result say it may have arrived. 804 or 820 -- the list just read was itself out of date -- has the list
    /// read again first, and then the result says so (`renumbered`), as a television's does; when that read does
    /// not go through, what it failed with is left on the line and said in the result, the list not having been
    /// updated. Any other failure is said on the line by the link (`DeviceLink.say`) and in the result: a
    /// refusal in the recorder's words, the recorder kept and nothing read after it, and an error that is no
    /// device's as Swift describes it.
    ///
    /// After a delete that went through the list is read once more, and the row is taken out of whatever comes
    /// back -- that read, or the one before it when that read did not go through: a recorder a moment behind
    /// itself must not bring it back, and the delete counts though that read fails.
    ///
    /// The delete is for the recorder in play as it was asked for. Let go of before it is sent -- another has
    /// described itself while the read was out, or another address was chosen -- and nothing is sent or
    /// written, and the delete is not done, saying that another recorder answered, or what let go of it said
    /// when no recorder is in hand since (`whyLetGo`): a row of the same number on the newcomer is not this one.
    /// Let go of while the delete is out, its silence is said as ever, since it may have arrived, but loses
    /// nobody: the recorder now in play has not been asked anything (`DeviceLink.say(_:since:ofARead:)`); taken, it
    /// leaves the line alone, which is the newcomer's. The reads go by the same count.
    public func cancel(_ reservation: Reservation) async -> (deleted: Altered?, list: [Reservation]?) {
        guard reservation.device == .recorder else { return (nil, nil) }
        guard let link else { return (.notDone(Self.notConnected), nil) }
        let owner = link.owner
        guard link.client is RecorderClient, !link.offline, canBeAsked(on: link) else {
            return (.notDone(whyNotConnected), nil)
        }
        // What a read that failed left on the line, said again: a check's no for the permission leaves none, and
        // that the app is not connected stands for it.
        func whatTheLinkSaid() -> Altered { .notDone(owner?.problem ?? whyNotConnected) }
        let began = link.generation
        let line = named(Self.deletingLine, on: link)
        return await link.underALine(line) { _ -> (deleted: Altered?, list: [Reservation]?) in
            let read = await self.reservations(since: began, underALine: false)
            guard !link.letGo(since: began) else { return (.notDone(self.whyLetGo(on: link)), nil) }
            guard let read else { return (whatTheLinkSaid(), nil) }
            let target: Reservation
            switch read.target(of: reservation) {
            case .found(let row):
                target = row
            case .gone:
                return (.notDone(Self.notInList), read)
            case .changed:
                return (.notDone(Self.renumbered), read)
            }
            guard let client = link.client as? RecorderClient else { return (.notDone(self.whyNotConnected), read) }
            guard link.mayBeSent else { return (.notDone(self.whyNotSent(on: link)), read) }
            do {
                try await client.deleteReservation(id: target.id)
            } catch {
                // Not sent: the client was retired, the recorder let go of while the delete waited its turn.
                if error is DeviceLetGo { return (.notDone(self.whyLetGo(on: link)), nil) }
                if (error as? any DeviceError)?.failure == .unknownItem {
                    let newer = await self.reservations(since: began, underALine: false)
                    return (newer == nil ? whatTheLinkSaid() : .notDone(Self.renumbered), newer ?? read)
                }
                let said = link.say(OperationFailure(error, sending: Self.mayHaveArrived), since: began)
                return (said.sentence.map { .notDone($0) } ?? whatTheLinkSaid(), read)
            }
            if !link.letGo(since: began) { owner?.problem = nil }
            let after = await self.reservations(since: began, underALine: false)
            return (.done(saying: nil), (after ?? read).filter { $0.id != target.id })
        }
    }

    // MARK: - changing one

    /// The line on screen while a change is out.
    public static let changingLine = "予約を変更中"

    /// Said when a mode or a repeat the tables do not know is asked of the recorder: nothing could be built to
    /// send. No screen offers one; a reservation or a change that met one would otherwise have nothing to say.
    public static let notInTheTables = "この録画モードと毎回録画の組み合わせは、レコーダーに送れません。"

    /// Said when the wait for the slot before something that names the USB disk was given up on, by whoever
    /// waited or by the wait itself, on a connect or a check still under way past its time, or with its last read
    /// met on a client the link had left, the slot still unanswered (`Withheld.givenUp`): nothing was sent. A
    /// change's and a condition's answer, and a reservation's only when its asker gave up first: a reservation
    /// whose wait gave up by itself is kept on the phone (`reserve`).
    public static let slotWaitGivenUp = "録画先のディスクの確認を中断したため、送っていません。"

    /// Said when the recorder answered a change as taken and the list read after it lists the reservation in
    /// the mode or on the disk it had, as a television's says of its repeat (`TVDriver.changeNotReflected`).
    public static let changeNotReflected = "変更がレコーダーの予約一覧に反映されていません。一覧を更新しました。"
    /// Said when the recorder answered a change as taken and the list read after it no longer has the reservation
    /// as it was: it is to be looked at on the recorder itself, since it may be gone, as a television's says
    /// (`TVDriver.goneAfterAChange`).
    public static let goneAfterAChange = "レコーダーは変更を受け付けたと答えましたが、この予約が一覧に見つかりません。"
        + "レコーダー本体の予約一覧で確かめてください。"

    /// Said of a reservation the recorder says it is recording: it is not changed while it records.
    public nonisolated static let changeRecording = "録画中の予約は変更できません。"
    /// Said of a reservation whose end has passed: there is nothing left of it to change.
    public nonisolated static let changeEnded = "放送が終わった予約は変更できません。"

    /// Why one of the recorder's reservations cannot be changed now, or nil when it can. One the recorder says
    /// it is recording, by its own flag, which it lists from the moment a recording starts, and that is settled
    /// without the clock, so it comes first. Then one whose end has passed. Not the television's rule, which
    /// goes by the programme's start (`TVDriver.whyNot(changing:now:)`): the recorder says when it records, and a
    /// television's status has never been read during a recording. For the door of `update`, which asks it of
    /// the row held and again of the row just read, and for the sheets, which offer no change the door would
    /// turn away.
    public nonisolated static func whyNot(changing reservation: Reservation, now: Date = Date()) -> String? {
        if reservation.recording { return changeRecording }
        return reservation.end <= now ? changeEnded : nil
    }

    /// Changes the quality, the repeat or the disk of one of the recorder's reservations, found again in a list
    /// read afresh, as for a delete (`cancel`). The request keeps everything else, including the programme id, so
    /// a reservation that follows its programme goes on following it. What it came to, with its sentence, and the
    /// freshest list read on the way for the caller to keep, nil when none was read. The result is nil for a row
    /// that is not the recorder's: it is another device's to change, and nothing is read, sent or said for it,
    /// nor the disk not had forgotten.
    ///
    /// `disk` is where the reader moved the reservation, nil where they did not: the disk the recorder holds it on
    /// as the change goes out is then kept, whatever the sheet was opened on. A disk moved to and no longer offered
    /// is refused before the list is read, as a new reservation's is, and said by what the sheet has left to offer
    /// (`refuse`). A change that goes to the USB disk -- moved there, or of a reservation on it -- while the slot
    /// has not answered the disk since the recorder last answered waits for the slot once the list has been read,
    /// and is refused the same way when the slot does not answer it (`withholds`). `now` is when the change is
    /// asked, for the door's rule: the screens ask it now, and a rehearsal of the device check on a guide of the
    /// past passes the time it rehearses at.
    ///
    /// What a door turns away, with nothing sent, is said in the result and not on the line, which keeps what an
    /// earlier operation or the read on the way left there (`Reserved`): the link gone; a reservation being
    /// recorded, or over (`whyNot(changing:)`); no recorder's client in hand; the recorder known to be away --
    /// the list has to be read first, and nothing can be read -- or nothing that can be written to it
    /// (`canBeAsked`), a connect being under way, or the recorder not having said which it is, each that the app
    /// is not connected (`whyNotConnected`); a disk refused; a mode or a repeat the tables do not know
    /// (`notInTheTables`); a wait for the slot given up on (`slotWaitGivenUp`). The read makes sure of the
    /// recorder too, and wakes it if it has gone to sleep. The change goes only from a list read now, as the
    /// delete does: a read that did not go through ends it there, nothing sent, under whatever its failure left on
    /// the line, which the result says again; so does silence while the slot is waited for. A reservation not in
    /// the list just read is not sent for, and the result says so (`notInList`); one whose id now stands on
    /// another programme is not written to, as for a delete (`renumbered`): the read has cleared the line in
    /// both. Nor is one the row just read shows recording or over: the door's rule is asked again of that row,
    /// as long after `now` as the read took, and said in the result alone. The request is built from the row just found, on
    /// the client the link holds after the read, asked again whether it may be written to, as the delete's is
    /// (`DeviceLink.mayBeSent`): what a check heard in place of the recorder saying which it is goes on the line
    /// as well, being the recorder's answer.
    ///
    /// The change's line goes up before the read and stays up until the last read after it, the slot's line above
    /// it while the slot is waited for; the reads on the way have none of their own, as a television's change has
    /// it. The change is sent once. Silence there may be a change that arrived: nothing is sent after it, the
    /// recorder is lost, and the line and the result say it may have arrived (`DeviceLink.say`). 804 or 820 has
    /// the list read again first, and then the result says so; a read that does not go through leaves what it
    /// failed with, as for a delete. Any other answer of the recorder's is said by the disk the change named
    /// (`RecorderDisk.turnedDown`), and an error that is no device's as Swift describes it, on the line and in
    /// the result. After a change that went through the line is cleared and the list read again; when that read
    /// does not go through, the list handed back is the one read before, with the row given the mode, the repeat
    /// and the disk sent, as a television's change hands back what it sent: the change was answered as made.
    ///
    /// The list read after it says whether it shows the change, as a television's does (`TVDriver.update`): the
    /// reservation is found in it again as before the write (`current`), and one gone, or whose id now stands on
    /// another programme, is not done, the list handed back and the reader sent to look at the recorder itself
    /// (`goneAfterAChange`). One listed in a mode or on a disk other than those sent is not done either, the list
    /// handed back as read (`changeNotReflected`). The repeat is not compared: the mode and the disk have been
    /// seen in the very next read after a change, and a change of the repeat never has been, so that a list a
    /// moment behind with it would be said not to show a change that was made. A television, which changes
    /// nothing but its repeat, compares that.
    ///
    /// The change is for the recorder in play as it was asked for. Let go of before it is sent -- while the read
    /// was out, or the slot waited for -- and nothing is sent or written, and the change is not done, saying that
    /// another recorder answered, or what let go of it said when no recorder is in hand since (`whyLetGo`): a
    /// row of the same number on the newcomer is not this one.
    /// After the slot, the client is asked again whether it may be written to (`DeviceLink.mayBeSent`), since a
    /// check by another operation may have heard something in place of the recorder meanwhile, and nothing is
    /// sent then either, said as at the door; and the change goes on the client the link holds then, which a
    /// connect to the same recorder made while the slot was waited for -- one found at another address among
    /// them -- has made anew. Let go of while the change is out, its silence is said, but loses nobody
    /// (`DeviceLink.say(_:since:ofARead:)`); taken, it leaves the line alone, which is the newcomer's. The reads go by
    /// the same count.
    public func update(_ reservation: Reservation, quality: String, repeating: String,
                       disk: String?, now: Date = Date()) async -> (altered: Altered?, list: [Reservation]?) {
        guard reservation.device == .recorder else { return (nil, nil) }
        clearTheDiskNotHad()
        guard let link else { return (.notDone(Self.notConnected), nil) }
        if let why = Self.whyNot(changing: reservation, now: now) { return (.notDone(why), nil) }
        let asked = Date()
        guard link.client is RecorderClient else { return (.notDone(whyNotConnected), nil) }
        if let disk, !RecorderDisk.offers(disk, with: link.session.usbDisk) {
            return (.notDone(refuse(reservation, goingTo: disk, on: link)), nil)
        }
        // Sending would only wait out a timeout, from a list that could not be read again first.
        guard !link.offline, canBeAsked(on: link) else { return (.notDone(whyNotConnected), nil) }
        let owner = link.owner
        // What a read, or the slot's silence, left on the line, said again, as for a delete.
        func whatTheLinkSaid() -> Altered { .notDone(owner?.problem ?? whyNotConnected) }
        let began = link.generation
        let line = named(Self.changingLine, on: link)
        return await link.underALine(line) { _ -> (altered: Altered?, list: [Reservation]?) in
            let read = await self.reservations(since: began, underALine: false)
            guard !link.letGo(since: began) else { return (.notDone(self.whyLetGo(on: link)), nil) }
            guard let read else { return (whatTheLinkSaid(), nil) }
            let target: Reservation
            switch read.target(of: reservation) {
            case .found(let row):
                target = row
            case .gone:
                return (.notDone(Self.notInList), read)
            case .changed:
                return (.notDone(Self.renumbered), read)
            }
            // The door's rule again, of the row as the recorder lists it now and with the time the read took: a
            // recording begun while the sheet was open, or a programme the recorder has moved to end earlier.
            let later = now.addingTimeInterval(Date().timeIntervalSince(asked))
            if let why = Self.whyNot(changing: target, now: later) { return (.notDone(why), read) }
            guard link.client is RecorderClient else { return (.notDone(self.whyNotConnected), read) }
            guard link.mayBeSent else { return (.notDone(self.whyNotSent(on: link)), read) }
            guard let request = ReservationRequest(changing: target, quality: quality, repeating: repeating,
                                                   destination: disk)
            else { return (.notDone(Self.notInTheTables), read) }
            let withheld = await self.withholds(request.destination)
            guard !link.letGo(since: began) else { return (.notDone(self.whyLetGo(on: link)), nil) }
            switch withheld {
            case nil:
                break
            case .noDisk?:
                return (.notDone(self.refuse(reservation, goingTo: request.destination, on: link)), read)
            case .silence?:
                return (whatTheLinkSaid(), read)
            case .givenUp?:
                return (.notDone(Self.slotWaitGivenUp), read)
            }
            guard link.mayBeSent else { return (.notDone(self.whyNotSent(on: link)), read) }
            // The client the link holds now: a connect to the same recorder made while the slot was waited for
            // has one of its own, and the one before may be at an address the recorder has left.
            guard let client = link.client as? RecorderClient else { return (.notDone(self.whyNotConnected), read) }
            do {
                try await client.updateReservation(id: target.id, request)
            } catch let error as any DeviceError where error.failure == .silent {
                _ = link.say(.silentAfterSending(sentence: Self.mayHaveArrived), since: began)
                return (.notDone(Self.mayHaveArrived), read)
            } catch let error as any DeviceError where error.failure == .unknownItem {
                let newer = await self.reservations(since: began, underALine: false)
                return (newer == nil ? whatTheLinkSaid() : .notDone(Self.renumbered), newer ?? read)
            } catch let error as any DeviceError {
                // A move turned down is said by the disk moved to; a change that leaves the disk, as it always was.
                let said = RecorderDisk.turnedDown(error, sentTo: disk ?? RecorderDisk.internalID,
                                                   usb: link.session.usbDisk)
                owner?.problem = said
                return (.notDone(said), read)
            } catch is DeviceLetGo {
                // Not sent: the client was retired, the recorder let go of while the change waited its turn.
                return (.notDone(self.whyLetGo(on: link)), nil)
            } catch {
                owner?.problem = String(describing: error)
                return (.notDone(String(describing: error)), read)
            }
            if !link.letGo(since: began) { owner?.problem = nil }
            if let after = await self.reservations(since: began, underALine: false) {
                guard let listed = after.current(target) else { return (.notDone(Self.goneAfterAChange), after) }
                guard listed.qualityCode == request.qualityCode, listed.destination == request.destination else {
                    return (.notDone(Self.changeNotReflected), after)
                }
                return (.done(saying: nil), after)
            }
            var sent = target
            sent.qualityCode = request.qualityCode
            sent.repeatCode = request.repeatCode
            sent.destination = request.destination
            return (.done(saying: nil), read.map { $0.id == target.id ? sent : $0 })
        }
    }

    /// Why a change of `reservation` that goes to `disk` is not sent, the disk not to be had: by what its sheet
    /// has left to offer, which is the rule the sheet offers from (`RecorderDisk.choices(keeping:on:with:)`).
    /// Another disk than its own and that one, and the reader is asked to choose it; none, the picker gone or
    /// offering only those two, and the reader is told where it stays rather than asked for a choice the sheet
    /// does not show. For the result: nothing is written on the line.
    private func refuse(_ reservation: Reservation, goingTo disk: String, on link: DeviceLink) -> String {
        let usb = link.session.usbDisk
        let another = RecorderDisk.choices(keeping: reservation.destination, on: reservation.device, with: usb)
            .contains { $0.destination != reservation.destination && $0.destination != disk }
        return another ? RecorderDisk.chooseAnother(than: disk, usb: usb)
            : RecorderDisk.stays(on: reservation.destination, notMovedTo: disk, usb: usb)
    }

    // MARK: - what a reservation would clash with

    /// What a programme's sheet says when the recorder has named no reservation a new one would clash with.
    public static let noClashes = "時間が重なる予約はありません"

    /// The recorder's reservations that a reservation of `program` would clash with, as the recorder lists them;
    /// nil when it was not asked, or its answer could not be had. It is asked with the very payload a creation
    /// would send, so it also proves the payload is one the recorder accepts, without recording anything. `disk`
    /// is the one the sheet shows, so that the clashes are the ones on the disk the reservation would go to.
    ///
    /// The disk the last request found not to be had is forgotten as it begins, as for every request that can
    /// name a disk (`clearTheDiskNotHad`). With the link gone, no recorder's client in hand, the recorder silent
    /// at the last ask, or a mode or a repeat the tables do not know, nothing is asked and nothing said. The
    /// recorder is made sure of first, and woken if it is asleep (`DeviceLink.ensureUp`); when it cannot be, the
    /// check has said why. A USB disk the slot has not answered since the recorder last answered is waited for
    /// (`withholds`), and one not had is said as a reservation to it is, with no clashes asked; the slot
    /// silent or given up on says nothing more. Nor is the USB disk named while the slot has still not answered
    /// it -- a check heard something in place of the recorder while it was waited for, or an earlier operation's
    /// check did and nothing has heard the recorder since, which the make-sure here does not ask again: the slot
    /// is not read, and nothing is asked or said, as for a slot given up on. That is looked at as the wait for
    /// the slot ends, not again after the wait below for a connect or a check.
    ///
    /// No line of its own: it is asked as a programme's sheet opens, before anybody has asked for anything, and
    /// the line of what went wrong is left as it was by an answer. It is asked on the client the link holds once
    /// the recorder has been made sure of and the slot waited for, as a condition's add and a reservation's
    /// delete send on the client they find after their waits: a connect to the same recorder made meanwhile has
    /// one of its own. And only once the recorder has been attached on that client (`DeviceLink.clientIsAttached`),
    /// as the slot is read: the check lets a connect under way through at once, whose own client has yet to hear
    /// which recorder answers it -- its probe out, a waking, a look at another address -- so, whatever the disk,
    /// that connect is waited for, and the check before another operation that is out, as the slot's wait waits
    /// for them (`SlotSettling.connect`), and the clashes asked once the connect has attached the recorder.
    /// Nothing is asked or said when the recorder was let go of meanwhile, whatever the disk -- the programme was
    /// to be checked against the recorder in play at the door -- nor when the connect or the check did not attach
    /// the recorder, or lost it after, which has said why, nor past that time; nor asked when no client is in hand
    /// by then. A failure is said on the line, silence losing the recorder, unless the link asks through another
    /// client by the time it comes back.
    public func conflicts(for program: GuideProgramRow, quality: String, repeating: String,
                          disk: String) async -> [Reservation]? {
        clearTheDiskNotHad()
        guard let link, link.client is RecorderClient, !link.session.unreachable,
              let request = ReservationRequest(program: program, quality: quality, repeating: repeating,
                                               destination: disk)
        else { return nil }
        let owner = link.owner
        let began = link.generation
        // Opening a programme is the moment to find out whether the recorder is still up, and to wake it if
        // not, so that the reservation which usually follows goes straight through.
        guard await link.ensureUp() else { return nil }
        let withheld = await withholds(disk)
        guard !link.letGo(since: began) else { return nil }
        if let withheld {
            if withheld == .noDisk {
                owner?.problem = RecorderDisk.chooseAnother(than: disk, usb: link.session.usbDisk)
            }
            return nil
        }
        // No clash check names the USB disk the slot has not answered as its wait for the slot ends.
        guard disk != RecorderDisk.usbID || !link.session.usbDiskUnanswered else { return nil }
        // On the client the recorder was attached on, as the slot is read: a connect the check let through, still
        // to hear which recorder answers it, would meet a recorder it may be waking, and lose it mid-connect.
        guard await Self.waitForAConnectOrACheck(of: link, by: link.environment.slotSettling),
              !link.letGo(since: began), !link.offline, link.clientIsAttached,
              let client = link.client as? RecorderClient else { return nil }
        do {
            return try await client.conflicts(elements: XsrsElements.create(request))
        } catch {
            // As for a recording's details, which the app reads with the client it had in hand: what a client
            // the link no longer asks through ran into is not about the recorder in play, and is neither taken
            // for its silence nor put on its screens. By the client rather than by whether the recorder was let
            // go of meanwhile: a connect to the same recorder made while this was out has a client of its own,
            // and lets go of nothing.
            guard client === link.client else { return nil }
            let deviceError = error as? any DeviceError
            if deviceError?.failure == .silent { link.lost() }
            owner?.problem = deviceError?.explanation ?? String(describing: error)
            return nil
        }
    }

    // MARK: - reserving a programme

    /// The line on screen while a reservation the reader has just asked for is made.
    public static let reservingLine = "予約を送信中"

    /// Said of a reservation kept on the phone because the recorder could not be asked: it goes the next time
    /// the recorder answers. A row sent again is said to be left on the phone, where it was before it was sent
    /// (`stillKeptUnsent`).
    public static let keptUnsent = "レコーダーに送れなかったため、予約をこの端末に保存しました。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"
    public static let stillKeptUnsent = "レコーダーに送れなかったため、予約はこの端末に残しています。"
        + "次にレコーダーにつながったときに送ります。予約タブで削除できます。"

    /// What a screen says a reservation on the recorder will do, before the reader confirms it: sent, or, with
    /// the recorder known to be away (`away`), kept on the phone and sent at the next connect.
    public static func confirming(away: Bool) -> String {
        away ? "レコーダーに接続できないため、予約をこの端末に保存します。次につながったときに送ります。"
            : "レコーダーに予約を送ります。"
    }

    /// The title of that question while the recorder is known to be away, when the reservation is to wait on the
    /// phone.
    public static let keepingTitle = "この番組を送信待ちにしますか？"

    /// Reserves `program` on the recorder, in `quality`, with `repeating`, on `disk`. What it came to, with its
    /// sentence, and the list read after its round for the caller to keep, nil when none was read -- as `update`
    /// hands its list back.
    ///
    /// `disk` is the one the reader picked, sent as picked or not at all. The disk the last request found not to
    /// be had is forgotten first, as for every request that can name a disk (`clearTheDiskNotHad`). One no
    /// longer offered by the time it is sent -- let go of since the sheet offered it -- is refused before
    /// anything is kept or sent, since sending the internal disk in its place would make a reservation the
    /// reader did not agree to, and the result asks for another (`RecorderDisk.chooseAnother`). A mode or a
    /// repeat the tables do not know keeps and sends nothing (`notInTheTables`). With the link gone, the app is
    /// not connected. What a door turns away is said in the result and not on the line, which keeps what an
    /// earlier operation left there (`Reserved`).
    ///
    /// Known to be away -- no recorder's client in hand, or the recorder silent at the last ask -- it is kept on
    /// the phone at once (`keep`), with no check and no line, rather than spend a timeout finding out again. So
    /// it is when nothing can be written to the recorder (`canBeAsked`): a connect under way, whose own sending
    /// takes the row once the recorder has said which it is, or a recorder that has not said which it is.
    /// Otherwise, under a line of its own: the recorder is made sure of, and woken if it is asleep
    /// (`DeviceLink.check`). When it cannot be, nothing has been sent, and it is kept -- unless the check heard
    /// another recorder (`NotUp.anotherAnswered`), or the recorder was let go of since the reservation began: by
    /// the check's own waking (`NotUp.letGo`), or by anything else while the check was out, another address
    /// chosen among them, whatever the check then answers (`DeviceLink.letGo(since:)`). Then it is not done:
    /// kept, it would wait as one made for the recorder before, and go to whichever answers the next connect.
    /// When it answers, but heard something in place of the recorder saying which it is (`DeviceLink.mayBeSent`)
    /// -- busy with somebody else, a fault -- nothing is sent either: what it heard is said on the line, being
    /// the recorder's answer, and the reservation is kept, to go once the recorder has said which it is; by the
    /// same rule, not when the recorder was let go of meanwhile, when it is not done. The check is made however
    /// lately the recorder answered when the one before heard such a thing (`DeviceLink.checksAgain`). The slot
    /// is waited for when the reservation names a USB disk the slot has not answered since the recorder last
    /// answered (`withholds`): a disk not had is refused as one no longer offered is; silence is kept, as when
    /// the recorder could not be made sure of; so is a wait that gave up by itself -- on a connect or a check
    /// still under way past its time, or on a last read a connect overtook -- as a reservation pressed during a
    /// connect is kept at the door, to go with the next round, which waits for the slot itself. One whose asker
    /// gave up first, its task cancelled, ends it (`slotWaitGivenUp`): nothing is kept for an ask nobody waits
    /// for.
    ///
    /// Whatever the slot came to, the recorder let go of since the reservation began (`DeviceLink.letGo(since:)`)
    /// -- not for a connect to the same recorder, whose client is new and which lets go of nothing -- the
    /// reservation is not done, nothing is sent, kept or written. Then the client is asked again whether it may
    /// be written to (`DeviceLink.mayBeSent`), since a check by another operation may have heard something in
    /// place of the recorder while the slot was waited for: nothing is sent, and the reservation is kept as at
    /// the door after the check.
    ///
    /// Every way the recorder can have been let go of on the way -- the check's no for another recorder or for
    /// the recorder let go of, a let-go after a check that said no or that heard something else, one while the
    /// slot was waited for, one while the row was written -- wherever after the check it is kept, its own row or
    /// one kept unsent -- and one while it waited for its round or the round was out -- says the same in the
    /// result, by one rule (`whyLetGo`): that another recorder answered, or, with no recorder in hand since, what
    /// let go of it said on the line, such as the host's word that the cache could not be made over. Kept, the
    /// reservation would wait as one made for the recorder before, and sent, it would go to the newcomer. But for
    /// two rounds, answered as below: one that did not see the row, which another sending took first and may have
    /// made on the recorder let go of, and one whose create met silence, which may have arrived there.
    ///
    /// Then the reservation is kept on the phone before anything is sent (`keep`), and the save alone says whether
    /// it was: one that could not be saved is not done, and nothing is sent. The queue is then asked to send that
    /// one row, as a television's reservation is (`TVDriver.reserve`) and as a row sent again is: a round of its
    /// own (`PendingQueue.flush`'s `only`), which reads the recorder's list as it opens, sends the create once on
    /// the client the link holds in the round's turn, and leaves everything else that waits as it is. So the
    /// question before a create, the look for the row in the list, silence and every reason are the round's own
    /// rules here, as they are when what waits is sent. That turn is the queue's, which every sending in the
    /// process takes: a sending of the television's, or of a run with no screen, that is out has the reservation
    /// wait under its line for as long as that round takes. Nothing in the turn goes through the link's check,
    /// which was made before the row was kept. Let go of while the row was written, the row is taken out again
    /// and the reservation is not done, as above; and so it is when the recorder was let go of after that --
    /// while the row waited for the queue's turn, which another sending can hold for as long as its round takes,
    /// or while its own round was out -- unless that round made it. The row is then taken out in the queue's
    /// turn, where no sending has it in hand, whatever the round left on it: the reason another recorder's
    /// arrival wrote, or none. A round whose create met silence across that let-go may have made it on the
    /// recorder let go of: the row is taken out all the same -- nothing is kept for another recorder answering --
    /// and the line and the result say that it may have arrived (`mayHaveArrived`), as a delete's or a change's
    /// silence across such an arrival does, losing nobody (`DeviceLink.say(_:since:ofARead:)`).
    ///
    /// What it came to is read from the round as a row sent again is (`came`), the list read after the round
    /// with it:
    ///
    /// - Made, or found in the list as the round opened: made, the second saying it was there already
    ///   (`foundThere`). The list read after it is handed back.
    /// - Turned down with a reason of the recorder's own -- 831, a channel it cannot receive, a refusal of the
    ///   internal disk: kept, with that reason written on the row, to wait for the reader as any refused row
    ///   does. The line is left as it was, as a television's round leaves it. One turned down for what the USB
    ///   disk picked could be behind is not kept: the row is taken out again, and the sheet that offered the disk
    ///   asks for another, on the line and in the result, in the disk's words (`RecorderDisk.turnedDown`).
    /// - Passed over -- busy with somebody else, in standby, an answer that says nothing of the row: kept with no
    ///   reason, to go by itself the next time the recorder answers (`waitsPassedOver`).
    /// - Silence at the create: what went out may have been made all the same, so the row is held for the reader
    ///   with the reason the round wrote on it (`heldAfterSilence`), the recorder lost and the line saying so, and
    ///   it goes again only when the reader sends it again -- and then only on a list that is known not to hold
    ///   it. When the recorder was let go of while the round was out, it is not held but taken out, and the line
    ///   and the result say it may have arrived, nobody lost, as above.
    /// - Silence before the create, at the list the round opens with or at the slot: nothing was sent, and it is
    ///   kept, to go by itself (`keptUnsent`), the recorder lost as for a read's silence.
    /// - A programme whose end has passed by the round's turn: dropped, neither made nor kept.
    ///
    /// A row the round did not see -- another sending took it first -- is answered from the list read after the
    /// round, as for a row sent again: made where a reservation there answers for it, and otherwise that it could
    /// not be confirmed. So it is when the recorder was let go of while the row waited, where no list is read
    /// after the round: the sending that took it may have made it on the recorder let go of. The row is taken out
    /// all the same, as above.
    ///
    /// `now` is when the reservation is asked, for what the round takes as over: the screens ask it now, and a
    /// rehearsal of the device check on a guide of the past passes the time it rehearses at, as for `update`.
    public func reserve(_ program: GuideProgramRow, quality: String, repeating: String,
                        disk: String, now: Date = Date()) async -> (reserved: Reserved, list: [Reservation]?) {
        clearTheDiskNotHad()
        guard let link else { return (.notDone(Self.notConnected), nil) }
        let owner = link.owner
        guard RecorderDisk.offers(disk, with: link.session.usbDisk) else {
            return (.notDone(RecorderDisk.chooseAnother(than: disk, usb: link.session.usbDisk)), nil)
        }
        guard let request = ReservationRequest(program: program, quality: quality, repeating: repeating,
                                               destination: disk)
        else { return (.notDone(Self.notInTheTables), nil) }
        guard link.client is RecorderClient, !link.offline, canBeAsked(on: link) else {
            return (await keep(request, serviceName: program.serviceName, on: link), nil)
        }
        let began = link.generation
        // Kept for the recorder it was asked of, and that one alone: one let go of while the row was written
        // would have it wait for the next, so it is taken out again.
        @MainActor func keptForIt() async -> Reserved {
            let kept = await keep(request, serviceName: program.serviceName, on: link)
            guard case .waiting(let row, _) = kept, link.letGo(since: began) else { return kept }
            try? await owner?.cache?.removePending(row.id)
            await owner?.queueWritten()
            return .notDone(whyLetGo(on: link))
        }
        let line = named(Self.reservingLine, on: link)
        return await link.underALine(line) { _ -> (reserved: Reserved, list: [Reservation]?) in
            switch await link.check(evenIfRecent: link.checksAgain) {
            case .up:
                break
            case .notUp(.anotherAnswered), .notUp(.letGo):
                return (.notDone(self.whyLetGo(on: link)), nil)
            case .notUp:
                // Nothing was sent; kept only for the recorder it was asked of.
                guard !link.letGo(since: began) else { return (.notDone(self.whyLetGo(on: link)), nil) }
                return (await keptForIt(), nil)
            }
            // What a check heard in place of the recorder saying which it is: said here, as nothing goes.
            @MainActor func keptAfterTheCheck() async -> (reserved: Reserved, list: [Reservation]?) {
                if let heard = link.heardInstead { owner?.problem = heard.explanation }
                return (await keptForIt(), nil)
            }
            guard link.mayBeSent else {
                guard !link.letGo(since: began) else { return (.notDone(self.whyLetGo(on: link)), nil) }
                return await keptAfterTheCheck()
            }
            let withheld = await self.withholds(disk)
            guard !link.letGo(since: began) else { return (.notDone(self.whyLetGo(on: link)), nil) }
            switch withheld {
            case nil:
                break
            case .noDisk?:
                return (.notDone(RecorderDisk.chooseAnother(than: disk, usb: link.session.usbDisk)), nil)
            case .silence?:
                // Nothing was sent, as when the recorder could not be made sure of.
                return (await keptForIt(), nil)
            case .givenUp?:
                // Whoever asked gave up first: nothing is kept for an ask nobody waits for. A wait that gave up by
                // itself sent nothing either, and keeps it, as the door keeps one pressed during a connect.
                if Task.isCancelled { return (.notDone(Self.slotWaitGivenUp), nil) }
                return (await keptForIt(), nil)
            }
            guard link.mayBeSent else { return await keptAfterTheCheck() }
            let kept = await keptForIt()
            guard case .waiting(let row, _) = kept, let store = owner?.cache else { return (kept, nil) }
            let sent = await self.sendWhatWaits(sendingAgain: row.id, now: now, slotWaitedFor: true)
            let came = await self.came(row, sent, from: store, now: now)
            // Let go of while the row waited for the queue's turn, or while its round was out: kept, it would wait
            // for whichever recorder answers next. Taken out in the queue's turn, where no sending has it in hand,
            // unless the round made it, and answered for the recorder let go of.
            if link.letGo(since: began) {
                let answer = self.acrossALetGo(came, sent, on: link, since: began)
                if case .made = answer { return (answer, sent.list) }
                _ = await PendingQueue.betweenFlushes { try? await store.removePending(row.id) }
                await owner?.queueWritten()
                return (answer, nil)
            }
            guard case .waiting(let refused, let reason) = came, refused.problem == reason,
                  let said = RecorderDisk.turnedDown(asWaiting: reason, sentTo: disk, usb: link.session.usbDisk)
            else { return (came, sent.list) }
            // Turned down for what the disk picked could be behind: the sheet that offered it asks for another.
            try? await store.removePending(row.id)
            await owner?.queueWritten()
            owner?.problem = said
            return (.notDone(said), sent.list)
        }
    }

    /// Keeps a reservation on the phone, to go the next time the recorder answers, and says so in the result
    /// rather than failing: the row as it waits, with `keptUnsent`. One the recorder never heard, and every one
    /// before its round sends it (`reserve`). Not done when it could not be
    /// kept, the result saying why and the line left as it was: one that could not be saved has been made
    /// nowhere.
    ///
    /// The row is written at a whole second, as the cache keeps the moment, so that the row handed back is the
    /// row that waits. The write alone says whether it was kept, as for a television's: the queue is not read
    /// back, and a row written is one that goes. Kept, the line of what went wrong is left as it was, as a
    /// television's reservation kept leaves it: nothing was sent, and what the recorder or an earlier operation
    /// said there still stands. The host is told that the queue has changed (`LinkHost.queueWritten`). The
    /// system's question about notifications is asked by whoever asked for the reservation, once its line is
    /// down, and not here, where the line can still be up.
    private func keep(_ request: ReservationRequest, serviceName: String, on link: DeviceLink) async -> Reserved {
        let owner = link.owner
        guard let store = owner?.cache else { return .notDone(PendingQueue.noCache) }
        let queuedAt = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let row = PendingReservation(request: request, serviceName: serviceName, queuedAt: queuedAt,
                                     target: RecorderClient.slot)
        do {
            try await store.queue(row)
        } catch {
            return .notDone(PendingQueue.couldNotBeKept(error))
        }
        await owner?.queueWritten()
        return .waiting(row, saying: Self.keptUnsent)
    }

    // MARK: - what the sheets offer and say

    /// The modes the recorder records in, by their names in `Codes.quality`, in the order a sheet lists them.
    public nonisolated static let recordsIn = ["DR", "XR", "XSR", "SR", "LSR", "LR", "ER", "EER"]

    /// The repeats a reservation starting at `start` can be given on the recorder, by their names in
    /// `Codes.repeatCodes` and in the order a sheet lists them: the six, the weekly one the weekday of `start` in
    /// Japan. A weekly repeat has to fall on the programme's own weekday, so that is the only weekly one offered.
    public nonisolated static func repeats(startingAt start: Date) -> [String] {
        ["none", "title", "daily", Codes.weekdayRepeat(for: start), "mon-fri", "mon-sat"]
    }

    /// What a sheet says under the button that sends a change of the recorder's reservation: one that follows its
    /// programme goes on following it; one made by its times can have its mode and its repeat changed, and its
    /// disk while the sheet offers one to move it to.
    public static func changeFooter(followsItsProgramme: Bool, offersADisk: Bool) -> String {
        followsItsProgramme ? "番組追従はそのままです。"
            : offersADisk ? "時刻を指定した予約なので、録画モード・毎回録画・録画先だけを変えられます。"
            : "時刻を指定した予約なので、録画モードと毎回録画だけを変えられます。"
    }

    /// What the sheet of a reservation the recorder made by itself says of it (`Reservation.createdByRecorder`).
    public static let madeByItself = "おまかせ・まる録によって自動登録された予約です。削除してもレコーダーが再登録することがあります。"
        + "自動登録を止めるには、レコーダー本体でおまかせ・まる録の設定を変更してください。"

    /// What the question before such a reservation is deleted adds, asked on a sheet -- the reservation's or the
    /// programme's; `mayComeBackFromTheList` is the same asked from the list (`Reservation.whatDeletingDoes`). Two
    /// wordings of one thing, kept as they are; a later review of the wording makes them one.
    public static let mayComeBack = "おまかせ・まる録による予約のため、レコーダーが再登録することがあります。"
    public static let mayComeBackFromTheList = "これはおまかせ・まる録によって自動登録された予約です。"
        + "削除してもレコーダーが再登録することがあります。"

    // MARK: - the check before an operation

    /// Asks which recorder answers, as an attach asks it first. Another one, by its UDN, is a stranger, and the
    /// link tells the host (`anotherAnsweredTheCheck`). Silence is the link's to read, as ever, and so is a
    /// check whose client was retired while it waited its turn: it asked nothing, and answers as silence, which
    /// the link, the recorder let go of since, takes for the let-go's (`NotUp.letGo`).
    ///
    /// Anything else -- busy with somebody else after the client's tries, a fault, an answer that does not
    /// read -- says nothing of which recorder gave it, and is kept on the link (`DeviceLink.heardInstead`), as
    /// a television's check keeps it: nothing is written to the recorder on its strength
    /// (`DeviceLink.mayBeSent`), the reads fail with it, and the next operation checks again however lately
    /// the recorder answered (`DeviceLink.checksAgain`). Any description heard clears it, as an attach's does
    /// (`settle`). The link takes such an answer for one, and lets the operation go on to this driver.
    ///
    /// Unlike a television's, the check writes nothing on the line: what it heard is said by the operation it
    /// stops -- a read through the link, which says how it failed (`DeviceLink.say`), a write at its door. The
    /// recorder has a request the television has not, the question of what a reservation would clash with,
    /// which goes on after such a check, reads nothing of what it heard and leaves the line as it was -- but
    /// asks nothing for a USB disk the slot has still not answered (`conflicts`).
    public func check(_ link: DeviceLink, client: any LinkClient) async -> (failure: DeviceFailure?, stranger: Bool) {
        guard let client = client as? RecorderClient else { return (.unexpected("not a recorder's client"), false) }
        do {
            let answering = try await client.describe(timeout: probeTimeout)
            link.heardInstead = nil
            return (nil, link.session.recognises(answering) == .another)
        } catch let heard as any DeviceError where heard.failure != .silent {
            link.heardInstead = heard
            return (heard.failure, false)
        } catch is DeviceLetGo {
            // Nothing was asked: the client was retired, the recorder let go of while the check waited its turn.
            // Heard as nothing, which the link, its count moved, reads as the let-go's (`NotUp.letGo`).
            return (.silent, false)
        } catch {
            return ((error as? any DeviceError)?.failure ?? .unexpected(String(describing: error)), false)
        }
    }

    /// Whether a check of the recorder made now, before something asked on `client`, would have nothing to ask
    /// (`DeviceLink.check`): what a request that makes no check of its own goes by -- the list read from inside
    /// the queue's turn (`listInTheTurn`), whose check could wake the recorder and wait for that very turn, and
    /// the free space read as a step of another operation (`learnTheFreeSpace`). So it is while the recorder is
    /// not known to be away; no check is out, behind whose ask, and whose waking, the request would wait its
    /// turn; the last check heard nothing in place of the recorder saying which it is, after which whatever is
    /// asked next asks who answers again (`DeviceLink.checksAgain`); and the recorder answered this client
    /// within the time after which it is made sure of (`LinkRules.needsCheck`).
    ///
    /// When the client last answered is asked of it first, which takes a turn, and the link is looked at once
    /// that is in hand: a check begun meanwhile is seen, and the caller sends in the turn it is answered in.
    func checkWouldAskNothing(of client: RecorderClient, on link: DeviceLink) async -> Bool {
        let lastAnswer = await client.lastAnswer
        return !link.session.unreachable && link.wakeCheck == nil && !link.checksAgain
            && !LinkRules.needsCheck(lastAnswer: lastAnswer, now: Date())
    }

    /// Said at the door of something sent after the check before it, when it may not be sent
    /// (`DeviceLink.mayBeSent`): what that check heard in place of the recorder saying which it is, in the
    /// recorder's words, or else that the app is not connected.
    private func sayWhyNotSent(on link: DeviceLink) {
        if let heard = link.heardInstead {
            link.owner?.problem = heard.explanation
        } else {
            link.owner?.problem = whyNotConnected
        }
    }

    /// The same for an operation whose result says it, handed back for the result. What the check heard is the
    /// recorder's own answer and goes on the line as well, as a television's check puts it there; that the app
    /// is not connected is said in the result alone.
    func whyNotSent(on link: DeviceLink) -> String {
        guard let heard = link.heardInstead else { return whyNotConnected }
        link.owner?.problem = heard.explanation
        return heard.explanation
    }
}

extension OperationFailure {
    /// What the link said of it on the line, for a result to say again; nil for what the link says nothing of
    /// there, a check's no and a device let go of.
    var sentence: String? {
        switch self {
        case .refused(_, let sentence), .silentAfterSending(let sentence), .silentOnARead(let sentence): sentence
        case .notSent, .letGoMeanwhile: nil
        }
    }
}

/// How long the USB slot is waited for before something that names it is sent, while it answers none
/// (`RecorderDriver.settle`): read again every `interval`, until `limit` has gone by. Handed to a link with its
/// surroundings (`LinkEnvironment.slotSettling`) and to a client for the queue's round, where a test gives less.
/// A screen's wait also waits for a connect under way to attach the recorder, and for a check out to end, before it
/// reads, looking again every `interval`, for `connect` at most (`RecorderDriver.settleTheSlot`); a clash check
/// waits for them the same way before it asks, whatever the disk (`RecorderDriver.conflicts`).
public struct SlotSettling: Sendable, Equatable {
    public var interval: Duration
    public var limit: Duration
    public var connect: Duration

    public init(every interval: Duration, for limit: Duration, connectFor connect: Duration = Self.aConnect) {
        self.interval = interval
        self.limit = limit
        self.connect = connect
    }

    /// Every two seconds for ten: twice the five seconds after which a BDZ-FBT4100, timed once right after a
    /// waking, answered the disk it had first answered as none (`RecorderDriver.slotReadAgainAfter`).
    public static let afterAWaking = SlotSettling(every: .seconds(2), for: .seconds(10))

    /// About as long as a connect, or a check, takes to reach a recorder that has to be woken, each ask counted
    /// with as long again for its wait for the wire, behind what the client before still has out at the address
    /// (`RecorderClient`): the connect's probe; the screens' waking; the waking's last probe, which can begin just
    /// before the waking's time is up, the clock being read only before each probe (`Waking.waitForAnswer`); and
    /// the attach's first ask after it, its describe. Ten, thirty, four and ten seconds: 54. Not counted: the
    /// attach's asks after its describe and before it attaches the recorder -- the firmware, the network
    /// settings, the storage -- which a recorder that has just described itself answers at once. Past it the wait
    /// gives up, and a reservation is kept on the phone (`RecorderDriver.reserve`).
    public static let aConnect: Duration = .seconds(
        2 * RecorderClient.probeTimeout         // the connect's probe, and its wait for the wire
        + Waking.screenLimit                    // the screens' waking
        + 2 * RecorderClient.wakeProbeTimeout   // the waking's last probe, and its wait for the wire
        + 2 * RecorderClient.probeTimeout)      // the attach's describe, and its wait for the wire

    /// How many times the slot is read at most: once, and once more after each interval the limit holds.
    var reads: Int { interval > .zero ? 1 + max(0, Int(limit / interval)) : 1 }
}

/// What the USB slot came to, read until it answered a disk or its time was up (`RecorderDriver.settle`).
public enum SlotSettled: Sendable, Equatable {
    /// A registered disk, as the slot answered it.
    case answered(RecorderDisk)
    /// No disk, each time it was read.
    case noDisk
    /// Nothing answered: the recorder has gone. Or, for a screen's wait, a connect or a check made meanwhile did
    /// not attach the recorder, and has said why (`RecorderDriver.settleTheSlot`).
    case silent
    /// Whoever waited for it gave up first. Or, for a screen's wait, the wait did: on a connect or a check still
    /// under way past its time, on the recorder let go of, or with its last read met by a client the link had
    /// left, the slot still unanswered.
    case cancelled
}

/// The recorder's client as the round of a reservation the reader has just asked for goes through it
/// (`RecorderDriver.reserve`): the reservation has waited for the USB slot itself (`RecorderDriver.withholds`), so
/// the round is opened as with no disk known (`RecorderClient.openRound(for:)`), reads no slot, and the recorder's
/// answer decides, as it did of a reservation sent before it went through the queue. A read of the slot is added
/// to no reservation the slot has answered for. Everything else is the client's.
private actor SlotWaitedFor: QueueTarget {
    private let client: RecorderClient

    init(_ client: RecorderClient) {
        self.client = client
    }

    static var slot: DeviceSlot { RecorderClient.slot }
    static var heldAfterSilence: String? { RecorderClient.heldAfterSilence }

    func probe(timeout: TimeInterval) async throws {
        try await client.probe(timeout: timeout)
    }

    func openRound(for waiting: [PendingReservation]) async -> RoundOpened<RecorderRound> {
        await client.openRound(for: waiting)
    }

    func send(_ waiting: PendingReservation, consented: Bool,
              in round: RecorderRound) async -> (sent: RowSent, round: RecorderRound) {
        await client.send(waiting, consented: consented, in: round)
    }
}
