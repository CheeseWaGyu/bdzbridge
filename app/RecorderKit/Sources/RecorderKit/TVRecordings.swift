import Foundation

/// What has become of a television's recording the app holds, in the list just read from it
/// (`Array.tvTarget(of:)`).
public enum TitleFoundAgain: Equatable, Sendable {
    /// It is there: the row just read, which is what a write goes by.
    case found(RecordedTitle)
    /// The television does not list it. Not that it has gone: a list can lack what the disk holds, as one does for a
    /// minute or two after a restart.
    case notListed
    /// The uri is listed, and names another recording.
    case changed
}

public extension Array where Element == RecordedTitle {
    /// What has become of `wanted`, in this list just read from a television. Its uri alone does not say: that one
    /// goes on naming the recording it named through a restart, a disk swapped, or a delete and a new recording has
    /// not been measured, and a write by a uri that names another would protect or delete that one. So the row
    /// under it has to have the start and the title held as well, as a television's reservation is held to its
    /// programme (`tvTarget(of:)` of a reservation). Anything else may change: a row's flags, its size, its length.
    func tvTarget(of wanted: RecordedTitle) -> TitleFoundAgain {
        guard let row = first(where: { $0.id == wanted.id }) else { return .notListed }
        return row.start == wanted.start && row.title == wanted.title ? .found(row) : .changed
    }
}

extension RecordedTitle {
    /// A size in bytes as megabytes the way 1.5 writes `sizeMB`, a megabyte being 1,048,576 bytes and the figure
    /// rounded (654,213,120 bytes were 624): nil for none, and for -1.
    static func megabytes(_ bytes: Int?) -> Int? {
        guard let bytes, bytes >= 0 else { return nil }
        return Int((Double(bytes) / 1_048_576).rounded())
    }

    /// A row of a television's list (`ScalarClient.recordings`), by what was measured of version 1.5: the uri, its
    /// name for the recording, as the id; the start with its offset written `+0900`; the length in `duration` and
    /// the size in `sizeMB`, since `fileSizeByte` is -1 on a large one; and `isProtected`, `isAlreadyPlayed` and
    /// `recordingInfo.isRecording` as the strings `true` and `false`. There is no `eventId`, no service id and no
    /// mode, and a resume point has not been seen.
    ///
    /// A row being recorded says nought for its length and its size, which do not grow until it ends: its size is
    /// none, and its length is not to be said (`lengthKnown`). The text may be absent, or there and empty, which is
    /// none either way. The genre is the first of `broadcastGenreInfo`, taken to be the recorder's code for one,
    /// level 1 times sixteen and level 2: which codes a television writes there has not been looked at beside its
    /// own screen, and what is no such code is no genre.
    ///
    /// Nil without a uri, or a start that reads as a time, so that such a row is left out, as a recorder's is,
    /// rather than the whole list refused for it.
    ///
    /// A row of 1.2 or 1.0, which an older television lists, has the length at the top, the two flags as booleans,
    /// and its size in bytes alone, which is -1 for a recording past what a 32-bit number holds: no size then.
    /// It says nothing of a recording under way, nor its text or its genre.
    init?(televisionRow row: [String: ScalarValue]) {
        guard let uri = row["uri"]?.text, !uri.isEmpty,
              let start = row["startDateTime"]?.text.flatMap(RecorderTime.parse) else { return nil }
        // 1.5 writes the flags as text, 1.2 and 1.0 as booleans.
        func flag(_ value: ScalarValue?) -> Bool {
            if case .bool(let flag)? = value { return flag }
            return value?.text == "true"
        }
        func said(_ value: ScalarValue?) -> String? { value?.text.flatMap { $0.isEmpty ? nil : $0 } }
        let recording = flag(row["recordingInfo"]?["isRecording"])
        var genre: Int?
        if case .list(let genres)? = row["broadcastGenreInfo"], let code = genres.first?["genreId"]?.whole,
           (0...255).contains(code) {
            genre = code
        }
        self.init(id: uri, title: row["title"]?.text ?? "", start: start,
                  durationSec: row["duration"]?["durationSec"]?.whole ?? row["durationSec"]?.whole ?? 0,
                  broadcastingType: 0, serviceID: 0,
                  qualityCode: 0, protected: flag(row["isProtected"]), isNew: !flag(row["isAlreadyPlayed"]),
                  recording: recording, destination: TVDriver.recordsTo,
                  sizeMB: recording ? nil : row["sizeMB"]?.whole ?? Self.megabytes(row["fileSizeByte"]?.whole),
                  genreCode: genre, device: .tv,
                  channelName: said(row["channelName"]), summary: said(row["description"]?["summary"]),
                  details: said(row["description"]?["detail"]))
    }
}

/// What a read of a television's recordings comes to beside what its disk says it has used. A television's list
/// can lack what its own screen shows: empty for a minute or two after a restart, the disk full all the same, and
/// short of rows for as long as they are not played there. No other route to the list has been found, so the two
/// figures are all that says so.
public enum TVTitlesAccount: Sendable, Equatable {
    /// Nothing to say: the rows come to what the disk has used, within the margin, or nothing can be compared.
    case addsUp
    /// No rows, and something on the disk: it may be just after a start, and the list is read again for a while
    /// (`TVDriver.waitForTitles`).
    case mayStillBeComing
    /// There is more on the disk than the list holds, and no use waiting: said under the list.
    case someAreMissing
}

/// A television's recordings as a read found them, and what they come to beside its disk.
public struct TVTitles: Sendable, Equatable {
    public var rows: [RecordedTitle]
    public var account: TVTitlesAccount

    public init(rows: [RecordedTitle], account: TVTitlesAccount) {
        self.rows = rows
        self.account = account
    }
}

/// How often a list that may still be coming is read again, and for how long at most (`TVDriver.waitForTitles`),
/// counted from when it was first read so.
public struct TVTitlesWait: Sendable, Equatable {
    public var interval: Duration
    public var limit: TimeInterval

    public init(every interval: Duration, for limit: TimeInterval) {
        self.interval = interval
        self.limit = limit
    }

    /// Every ten seconds for three minutes: a real one's list came back whole within two minutes of a restart.
    public static let afterAStart = TVTitlesWait(every: .seconds(10), for: 180)
}

/// What is asked of a television's recordings: the list with what its disk says, and what it comes to. The steps,
/// and what each says on the host's screen; what the app keeps is handed to it as the read goes through (`keep`),
/// and goes with the host, which is let go of with the link. There is no playing, a television having shown no way
/// of being paused or stopped from here.
extension TVDriver {
    /// What a television's recordings are filtered by, beside the recorder's disks: it has the one disk.
    public nonisolated static let recordsTo = "TV"
    /// The line on screen while the recordings are read: it says which device, beside the recorder's own.
    public static let titlesLine = "テレビの録画一覧を取得中"
    /// Said on the host's line for as long as a list that may still be coming is waited for.
    public nonisolated static let titlesComingLine = "テレビの録画を読み込んでいます"
    /// Said under the list when there is more on the disk than the list holds (`TVTitlesAccount.someAreMissing`).
    public nonisolated static let titlesMissing = "テレビには、ここに出ていない録画があります。テレビで一度再生すると出ることがあります"

    /// How far the disk's use may run ahead of the list's rows, in the television's MB, with nothing said: a disk
    /// with nothing on it used about 72, and a real one read 11,715 used against 11,643 listed.
    nonisolated static let titlesMarginMB = 1000

    /// What `rows` come to on `storage`: the rule, for the read and for its tests. The disk's use is its total less
    /// what is free, and the rows' its `sizeMB`. A row being recorded fills the disk while it says nought, so
    /// nothing is compared beside one, and neither is anything on a disk that has not said its sizes.
    public nonisolated static func account(of rows: [RecordedTitle], on storage: TVStorage) -> TVTitlesAccount {
        guard !rows.contains(where: \.recording), let total = storage.totalMB, let free = storage.freeMB else {
            return .addsUp
        }
        let listed = rows.reduce(0) { $0 + ($1.sizeMB ?? 0) }
        guard total - free - listed > titlesMarginMB else { return .addsUp }
        return rows.isEmpty ? .mayStillBeComing : .someAreMissing
    }

    /// Reads the recordings, as a screen does when it appears, and hands `keep` what it found. Whether they were
    /// read: when they were not, the host's line says why, and what the app holds stays. A television that cannot
    /// be asked is sent nothing and nothing is said of it, as for its reservations.
    public func titles(keep: @MainActor (TVTitles) -> Void) async -> Bool {
        guard let link, canBeAsked(on: link), let read = await readTitles(on: link, underALine: true) else {
            return false
        }
        keep(read)
        return true
    }

    /// What pulling the list down asks for: the list read now, or, when the television cannot be asked, a connect,
    /// the reader having asked for another go. What that connect reaches, the screen reads.
    public func refreshTitles(keep: @MainActor (TVTitles) -> Void) async {
        guard let link else { return }
        guard canBeAsked(on: link) else {
            await link.connect()
            return
        }
        _ = await titles(keep: keep)
    }

    /// Reads a list that may still be coming again, each `titlesWait.interval`, handing `keep` each read, so that
    /// rows that come are shown as they come, until one says something else (`settled`) -- it adds up, or the wait
    /// is over -- or the read cannot be made: the television let go of, not to be asked, or failing, which it says.
    /// Cancelled with the task it runs in, the screen's, in the turn that is, and nothing more is sent. Under no line
    /// of the driver's: what is under way is nothing that holds the television's buttons
    /// (`TVHost.waitingForTitles`).
    public func waitForTitles(keep: @MainActor (TVTitles) -> Void) async {
        while (try? await Task.sleep(for: titlesWait.interval)) != nil {
            guard let link, canBeAsked(on: link), let read = await readTitles(on: link, underALine: false) else {
                return
            }
            keep(read)
            guard read.account == .mayStillBeComing else { return }
        }
    }

    /// One read at a time: the tab, a pull-down and the wait come together, and whoever asks while a read is out
    /// gets its answer, with no second request sent.
    private func readTitles(on link: DeviceLink, underALine: Bool) async -> TVTitles? {
        if let titlesReading { return await titlesReading.value }
        let read = Task {
            defer { self.titlesReading = nil }
            return await self.readTitlesNow(on: link, underALine: underALine)
        }
        titlesReading = read
        return await read.value
    }

    /// The read itself, as one operation through the link (`DeviceLink.run`): the television made sure of first,
    /// the disk read and then its list, and a read that goes through clears the line of what went wrong. How it
    /// failed the link says; what that tells of the registration is kept (`note`). A check that heard something else
    /// than the television saying which it is sends nothing, as for the reservations. What comes back from a
    /// television let go of meanwhile is not handed back, nor said.
    ///
    /// A disk that is not there has no list to read: empty, with nothing to say of it. So too where it went
    /// between the two requests, 41020.
    private func readTitlesNow(on link: DeviceLink, underALine: Bool) async -> TVTitles? {
        let began = link.generation
        let read = await link.run(line: underALine ? Self.titlesLine : nil, evenIfRecent: link.checksAgain,
                                  since: began) { _ -> TVTitles? in
            if let heard = link.heardInstead { throw heard }
            guard self.canBeAsked(on: link), let client = link.client as? ScalarClient else { return nil }
            let storage = try await client.storage()
            guard !link.letGo(since: began) else { return nil }
            self.facts.storage = storage
            // A television that does not say its disk is read as one whose disk is there, and its list taken
            // for all it holds.
            guard storage?.mounted ?? true else { return TVTitles(rows: [], account: self.settled(.addsUp)) }
            do {
                let rows = try await client.recordings()
                return TVTitles(rows: rows,
                                account: self.settled(storage.map { Self.account(of: rows, on: $0) } ?? .addsUp))
            } catch ScalarError.rpc(_, _, 41020, _) {
                self.facts.storage = TVStorage(mounted: false, freeMB: nil, totalMB: nil)
                return TVTitles(rows: [], account: self.settled(.addsUp))
            }
        }
        switch read {
        case .success(let titles):
            return titles
        case .failure(let failure):
            note(failure)
            return nil
        }
    }

    /// `account`, the time the list has been waited for taken into it. A list that adds up puts the wait behind it.
    /// One short of rows with no wait begun is said to be at once. Once a list has been read empty, it may still be
    /// coming, rows having begun to come or not, until `titlesWait.limit` has gone by since it was first read so,
    /// and is short of what the disk holds from then on. So the wait does not begin again each time the screen is
    /// opened, and goes on with what is left of it for one left and come back to. An attach starts it again
    /// (`attach`): the television may be back from a restart.
    private func settled(_ account: TVTitlesAccount, now: Date = Date()) -> TVTitlesAccount {
        guard account != .addsUp else {
            listEmptySince = nil
            return account
        }
        guard account == .mayStillBeComing || listEmptySince != nil else { return account }
        let since = listEmptySince ?? now
        listEmptySince = since
        return now.timeIntervalSince(since) < titlesWait.limit ? .mayStillBeComing : .someAreMissing
    }

    // MARK: - one recording

    /// The lines on screen while a recording is protected, or its protection taken off, and while one is deleted:
    /// they say which device, beside the recorder's own.
    public static let protectingTitleLine = "テレビの録画を保護中"
    public static let unprotectingTitleLine = "テレビの録画の保護を解除中"
    public static let deletingTitleLine = "テレビの録画を削除中"

    /// Said when a recording to write to is not in the list just read. Not that it was deleted: all that is seen is
    /// that the television lists nothing under its uri, and a list can lack what the disk holds.
    public static let titleNotInList = "この録画はテレビの録画一覧に見つかりませんでした。一覧を更新しました"
    /// Said when its uri is listed and is no longer the recording held (`TitleFoundAgain.changed`).
    public static let titleChanged = "テレビ側で録画が変わっていました。一覧を更新したので、もう一度お試しください"

    /// Said of a recording still being recorded: nothing has been measured of a write to one, and its row says
    /// nothing of it until the list is read after it ends.
    public nonisolated static let stillRecording = RecorderDriver.recordingOnTheUSBDisk

    /// Why a recording cannot be changed now, or nil when it can: it is being recorded. For the doors below and for
    /// the screens, which offer no write the door would turn away.
    public nonisolated static func whyNot(altering title: RecordedTitle) -> String? {
        title.recording ? stillRecording : nil
    }

    /// Why a recording cannot be deleted now, or nil when it can: what stands in the way of changing it, and then
    /// its protection, which the television refuses to delete past, in the sentence the screens know a protected
    /// row by. For the doors and the screens, of the row as it is held, and of the row as it is listed now, once
    /// the door has been passed (`written`).
    public nonisolated static func whyNot(deleting title: RecordedTitle) -> String? {
        whyNot(altering: title) ?? (title.protected ? RecorderDriver.protectedCannotBeDeleted : nil)
    }

    /// Why a run does not send a recording to be protected, or to have its protection taken off: it is being
    /// recorded, or it is already the way it should be, in the sentences a recorder's is said in.
    public nonisolated static func whyNot(protecting title: RecordedTitle, _ on: Bool) -> String? {
        whyNot(altering: title) ?? RecorderDriver.whyNot(protecting: title, on)
    }

    /// Why nothing that needs the registration can be asked now, for a door to say: the registration it wants, or
    /// that the app is not connected.
    var whyCannotBeAsked: String {
        facts.needsPairing ? ScalarError.notRegistered.explanation : whyNotConnected
    }

    /// A write: the television refuses to delete it until this is taken off. What it came to, with its sentence,
    /// and whether the list is to be read again; `keep` is how the app's list shows it, called once the television
    /// has taken it. Turned away at the door with nothing sent and the line left, the result saying why: the link
    /// gone, a row being recorded, a television that cannot be asked. Otherwise as `written`. A recording the
    /// television stops listing between that and the protect is said to be so in the result alone, and the list is
    /// to be read again.
    public func protect(_ title: RecordedTitle, _ on: Bool, keep: @MainActor () -> Void) async -> Written {
        guard let link else { return (.notDone(Self.notConnected), false) }
        if let why = Self.whyNot(altering: title) { return (.notDone(why), false) }
        guard canBeAsked(on: link) else { return (.notDone(whyCannotBeAsked), false) }
        return await written(title, by: Self.whyNot(altering:), on: link,
                             under: on ? Self.protectingTitleLine : Self.unprotectingTitleLine) { client in
            do {
                try await client.setDeleteProtection(uri: title.id, on)
                keep()
                return (.done(saying: nil), false)
            } catch let error as any DeviceError where error.failure == .unknownItem {
                return (.notDone(ItemCame.alreadyGone), true)
            }
        }
    }

    /// A write, and not one that can be undone: the recording is gone from the television's disk. What it came to,
    /// with its sentence, and whether the list is to be read again; `keep` takes the row out of the app's list,
    /// called once the television has taken it, and the disk is read again, for the free space, which cannot fail
    /// the delete. Turned away at the door as `protect` is, a protected row among it (`whyNot(deleting:)`).
    ///
    /// Otherwise as `written`, whose read says what a delete goes by. In the moment after that read, a recording
    /// protected there is 41000: said in the result alone, in the sentence of a protected row, with the row left and
    /// the list to be read again, which shows it. One the television has stopped knowing is 41001, gone as a
    /// recorder's 820 is, a uri listed a moment ago being no list that lacks a row: the row is taken out and the
    /// result says that it was.
    public func delete(_ title: RecordedTitle, keep: @MainActor () -> Void) async -> Written {
        guard let link else { return (.notDone(Self.notConnected), false) }
        if let why = Self.whyNot(deleting: title) { return (.notDone(why), false) }
        guard canBeAsked(on: link) else { return (.notDone(whyCannotBeAsked), false) }
        return await written(title, by: Self.whyNot(deleting:), on: link, under: Self.deletingTitleLine) { client in
            do {
                try await client.deleteContent(uri: title.id)
                keep()
                await self.learnTheDisk(on: client)
                return (.done(saying: nil), false)
            } catch ScalarError.rpc(_, _, 41000, _) {
                return (.notDone(RecorderDriver.protectedCannotBeDeleted), true)
            } catch let error as any DeviceError where error.failure == .unknownItem {
                keep()
                return (.done(saying: ItemCame.alreadyGone), false)
            }
        }
    }

    /// What a write came to, with its sentence, and whether the list is to be read again.
    public typealias Written = (altered: Altered, readAgain: Bool)

    /// One write, written on the link's parts as a change of a reservation is (`update`): under `line`, the
    /// television made sure of first, and sent on the link's client once the check has answered. A check that said
    /// no, or heard something else than the television saying which it is, has nothing sent, and the result says
    /// what it left on the line.
    ///
    /// The list is read before anything is sent, a uri read earlier saying nothing of what it names by now
    /// (`tvTarget(of:)`), and the read clears the line of what went wrong. A row not listed, or another recording
    /// under the uri, is sent nothing, and the row as it is now is asked `rule` again: each is said in the result
    /// alone, and the list is to be read again. A row not listed is never said to be deleted. Silence on that read is
    /// a read's, nothing having been sent.
    ///
    /// Silence on the write may be one that arrived: nothing is sent after it, the television is given up on, and
    /// the line and the result say so. Any other refusal is said in the television's words, on the line and in the
    /// result, and one for the cookie puts down that the registration is wanted; a disk that is away, 41020, has the
    /// list read again, which empties it. Carried through though the app lets go of the television meanwhile, as a
    /// delete of a reservation is.
    private func written(_ title: RecordedTitle, by rule: (RecordedTitle) -> String?, on link: DeviceLink,
                         under line: String, _ send: @MainActor (ScalarClient) async throws -> Written) async -> Written {
        let owner = link.owner
        return await link.underALine(line) { _ -> Written in
            guard await link.ensureUp(evenIfRecent: link.checksAgain), self.mayBeSent(on: link),
                  let client = link.client as? ScalarClient else {
                return (.notDone(owner?.problem ?? self.whyNotConnected), false)
            }
            var sending = false
            // On the client the write was asked on, which sends nothing once the television has been let go of
            // (`RecorderDriver.afterTheListRead`).
            await self.afterTheListRead()
            do {
                let found = try await client.recordings().tvTarget(of: title)
                owner?.problem = nil
                switch found {
                case .notListed: return (.notDone(Self.titleNotInList), true)
                case .changed: return (.notDone(Self.titleChanged), true)
                case .found(let row):
                    if let why = rule(row) { return (.notDone(why), true) }
                }
                sending = true
                let came = try await send(client)
                owner?.problem = nil
                return came
            } catch let error as any DeviceError where error.failure == .silent {
                guard sending else {
                    self.say(error, on: link)
                    return (.notDone(owner?.problem ?? self.whyNotConnected), false)
                }
                _ = link.say(.silentAfterSending(sentence: Self.mayHaveArrived))
                return (.notDone(Self.mayHaveArrived), false)
            } catch is DeviceLetGo {
                // Not sent: the client was retired, as for a delete of a reservation.
                return (.notDone(Self.notConnected), false)
            } catch {
                self.say(error, on: link)
                let said = (error as? any DeviceError)?.explanation ?? String(describing: error)
                if case ScalarError.rpc(_, _, 41020, _) = error { return (.notDone(said), true) }
                return (.notDone(said), false)
            }
        }
    }

    /// The disk read again, for the free space: only shown, so a television that does not say leaves it as it was
    /// and nothing that came before it is said to have failed.
    private func learnTheDisk(on client: ScalarClient) async {
        if case let storage?? = try? await client.storage() { facts.storage = storage }
    }

    // MARK: - a run over many

    /// Begins a run, by the doors of a single write: the link gone, or a television that cannot be asked, or one a
    /// connect is under way for, whose client has yet to hear which television answers it. Nothing is asked, and
    /// nothing is said on the line.
    public func beginRun(_ kind: RunKind) -> Result<Run, RunStop> {
        guard let link else { return .failure(.said(Self.notConnected)) }
        guard canBeAsked(on: link), !link.session.connecting else { return .failure(.said(whyCannotBeAsked)) }
        return .success(Run(kind: kind, began: link.generation))
    }

    /// Whether a run may go on to a recording: nil when it may, or why it stops there with nothing sent. The
    /// television let go of since the run began, a door of a single write, or the check before it, which is made
    /// for each recording as anything else the reader asks for: a no, and a check that heard something else than
    /// the television saying which it is, stop the run with what it left on the line.
    public func mayGoOn(_ run: Run) async -> RunStop? {
        guard let link, !link.letGo(since: run.began) else { return .said(Self.notConnected) }
        guard canBeAsked(on: link) else { return .said(whyCannotBeAsked) }
        let check = await link.check(evenIfRecent: link.checksAgain)
        guard !link.letGo(since: run.began) else { return .said(Self.notConnected) }
        guard case .up = check, mayBeSent(on: link) else { return .said(link.owner?.problem ?? whyNotConnected) }
        return nil
    }

    /// Deletes one recording of a run, and says what that came to. One that cannot be deleted now is passed over
    /// with its sentence and nothing asked; for what is asked, `written(_:by:in:_:)`.
    public func delete(_ title: RecordedTitle, in run: Run) async -> ItemCame {
        if let why = Self.whyNot(deleting: title) { return .passedOver(why) }
        return await written(title, by: Self.whyNot(deleting:), in: run) { try await $0.deleteContent(uri: title.id) }
    }

    /// Protects one recording of a run, or takes its protection off, and says what that came to, as `delete(_:in:)`.
    public func protect(_ title: RecordedTitle, _ on: Bool, in run: Run) async -> ItemCame {
        if let why = Self.whyNot(protecting: title, on) { return .passedOver(why) }
        return await written(title, by: { Self.whyNot(protecting: $0, on) }, in: run) {
            try await $0.setDeleteProtection(uri: title.id, on)
        }
    }

    /// One recording of a run, on the client the link has in hand, the recording's check made (`mayGoOn`).
    ///
    /// The list is read first, as for a single write (`written`): for a run left half way that can be hours after
    /// the row was read, across a restart or a disk swapped, with nothing having read the list since. A row not
    /// listed, or another recording under its uri, stops the run with that sentence and nothing sent: what is true
    /// of one row of an old list is likely to be true of the next, and a list being put back together is no reason
    /// to go on. One that `rule` turns away as it is now is passed over. A read that fails stops the run, there
    /// being nothing to go by: silence as a read's, anything else with what it said.
    ///
    /// Past that, a recording protected in the moment between is passed over in that sentence, one no longer known
    /// is gone, and any other refusal passes it over in the television's words, said of that row alone. A disk that
    /// is away stops the run, every recording after it being on that disk. Silence stops the run at it: it may have
    /// arrived, the line says so and the television is given up on, and every recording after it would wait out the
    /// same timeout. A television let go of stops the run with nothing said.
    private func written(_ title: RecordedTitle, by rule: (RecordedTitle) -> String?, in run: Run,
                         _ send: @MainActor (ScalarClient) async throws -> Void) async -> ItemCame {
        guard let link, !link.letGo(since: run.began), let client = link.client as? ScalarClient else {
            return .stopped(.said(Self.notConnected))
        }
        var sending = false
        do {
            switch try await client.recordings().tvTarget(of: title) {
            case .notListed: return .stopped(.said(Self.titleNotInList))
            case .changed: return .stopped(.said(Self.titleChanged))
            case .found(let row):
                if let why = rule(row) { return .passedOver(why) }
            }
            sending = true
            try await send(client)
            return .done
        } catch ScalarError.rpc(_, _, 41000, _) {
            return .passedOver(RecorderDriver.protectedCannotBeDeleted)
        } catch let error as any DeviceError where error.failure == .unknownItem {
            return .gone
        } catch let error as any DeviceError where error.failure == .silent {
            guard sending else {
                _ = link.say(OperationFailure(error, sending: nil), since: run.began, ofARead: true)
                return .stopped(.silent(afterSending: false))
            }
            _ = link.say(.silentAfterSending(sentence: Self.mayHaveArrived), since: run.began)
            return .stopped(.silent(afterSending: true))
        } catch is DeviceLetGo {
            return .stopped(.said(Self.notConnected))
        } catch let error as ScalarError {
            note(OperationFailure(error, sending: nil))
            if !sending { return .stopped(.said(error.explanation)) }
            if case .rpc(_, _, 41020, _) = error { return .stopped(.said(error.explanation)) }
            return .passedOver(error.explanation)
        } catch {
            note(OperationFailure(error, sending: nil))
            return .passedOver((error as? any DeviceError)?.explanation ?? String(describing: error))
        }
    }

    /// Ends a run: after one that deleted something and that nothing stopped, the disk is read again, for the free
    /// space, on the television it began with.
    public func end(_ run: Run, deleted: Int, stopped: RunStop?) async {
        guard deleted > 0, stopped == nil, let link, !link.letGo(since: run.began),
              let client = link.client as? ScalarClient else { return }
        await learnTheDisk(on: client)
    }
}

extension TVDriver: RunDriver {
    /// Returns once the read of the list that is out, if one is, has ended, as the recorder's does
    /// (`RecorderDriver.afterTheListRead`): a write waits for it before it is sent, and a run before it looks a
    /// recording up.
    public func afterTheListRead() async {
        if let titlesReading { _ = await titlesReading.value }
    }
}
