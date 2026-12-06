import Foundation
@testable import RecorderKit

/// One programme a check of the sitting may reserve: what a reservation of it is made of, and nothing that
/// says what it is called or who broadcasts it.
struct TVPick: Codable, Sendable, Equatable {
    var broadcastingType: Int
    var serviceID: Int
    var eventID: Int
    var start: Date
    var durationSec: Int

    var end: Date { start.addingTimeInterval(TimeInterval(durationSec)) }
    var channel: TVPicks.Channel { TVPicks.Channel(broadcastingType: broadcastingType, serviceID: serviceID) }
}

/// The programmes the checks of a sitting choose from, written to a file from the recorder's guide before the
/// sitting: a television has no guide to choose from, and a check sends the recorder nothing. They are more
/// than any sitting uses, because whoever picks them cannot see the television's list: a check takes the
/// first of them whose slot the television has nothing in.
struct TVPicks: Codable, Sendable, Equatable {
    struct Channel: Codable, Sendable, Hashable {
        var broadcastingType: Int
        var serviceID: Int
    }

    var programmes: [TVPick] = []
    /// The stations named when the picks were written, for the check of a station that is not received and
    /// of a kind of broadcast no reservation has been sent for: which those are only the household knows.
    var named: [Channel] = []

    /// The longest programme that is picked. What a television makes of a longer reservation has not been
    /// seen, and is not what a sitting is for.
    static let longest = 4 * 3600
}

extension TVPicks.Channel {
    /// `<kind>:<service id>`, the kind as `Codes.broadcasting` names it: `cs:1601`. Nil for anything else.
    init?(_ text: String) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let type = Codes.broadcasting[String(parts[0])], let serviceID = Int(parts[1]) else {
            return nil
        }
        self.init(broadcastingType: type, serviceID: serviceID)
    }
}

extension TVPicks {
    /// Picked from a recorder's guide, given by kind of broadcast: every terrestrial programme that starts
    /// after `now`, and those of the stations named, whatever their kind. A subchannel's reference to its
    /// parent's programme is no programme to reserve, and is left out.
    init(guide: [String: [GuideService]], named: [Channel] = [], after now: Date) {
        var programmes: [TVPick] = []
        for (kind, services) in guide {
            guard let type = Codes.broadcasting[kind] else { continue }
            for service in services {
                let channel = Channel(broadcastingType: type, serviceID: service.serviceID)
                guard kind == "td" || named.contains(channel) else { continue }
                programmes += service.programs
                    .filter { !$0.isReference && $0.start > now && (1...Self.longest).contains($0.durationSec) }
                    .map { TVPick(broadcastingType: type, serviceID: service.serviceID, eventID: $0.eventID,
                                  start: $0.start, durationSec: $0.durationSec) }
            }
        }
        self.init(programmes: programmes.sorted { ($0.start, $0.serviceID) < ($1.start, $1.serviceID) },
                  named: named)
    }

    /// Picked from a recorder itself: its description, to see that it is one, and then its guide for the
    /// terrestrial stations and for each kind of broadcast a station named is of. What goes wrong is thrown
    /// by its kind alone (`TVSitting.said(ofTheRecorder:)`) and never as it came: a recorder's error carries
    /// the address it was sent to, and a test that throws one has it printed.
    static func picked(from recorder: RecorderClient, named: [Channel] = [], after now: Date) async throws -> TVPicks {
        var guide: [String: [GuideService]] = [:]
        do {
            _ = try await recorder.describe()
            for kind in Set(["td"] + named.compactMap { Codes.broadcasting(code: $0.broadcastingType) }).sorted() {
                guide[kind] = try await recorder.guide(kind) ?? []
            }
        } catch {
            throw TVSitting.Stopped(what: "the recorder's guide was not read: \(TVSitting.said(ofTheRecorder: error))")
        }
        return TVPicks(guide: guide, named: named, after: now)
    }

    static func read(_ file: URL) throws -> TVPicks { try TVFile.read(TVPicks.self, from: file) }
    func write(to file: URL) throws { try TVFile.write(self, to: file) }

    /// The picks a check of the sitting chooses from, read from the file `variable` names. A file that
    /// cannot be read is thrown by that name and never as it came: the error for a file that is not there
    /// carries its whole path, the home directory in it, and a test that throws one has it printed.
    static func read(_ file: URL, namedBy variable: String) throws -> TVPicks {
        do {
            return try read(file)
        } catch {
            throw TVSitting.Stopped(what: "\(variable) cannot be read: it is to name the file testWritingThePicks"
                                    + " wrote")
        }
    }
}

/// What a sitting has made on the television, kept in a file outside the repository so that it outlives a
/// check that is killed half way. What is about to be made is written here before its create is sent --
/// the channel, the programme, the start, the length and the repeat, and no title -- and struck out once the
/// television has answered its delete and its list has shown that nothing of it is there. An entry is never
/// taken out: what the list is held against at the end is everything the sitting ever sent.
struct TVLedger: Codable, Equatable {
    struct Entry: Codable, Equatable {
        var broadcastingType: Int
        var serviceID: Int
        var eventID: Int
        var start: Date
        var durationSec: Int
        var repeatType: String
        var struck = false

        /// Whether `row` is a recording this entry may have left behind: on its channel, for its programme,
        /// and at its start -- or with its repeat, a television being free to list a repeat at another of
        /// its starts. Not the programme alone: the household may hold a reservation of its own for it.
        func mayHaveLeft(_ row: TVScheduleRow) -> Bool {
            guard row.type == "recording", row.eventId == String(eventID),
                  let channel = TVScheduleRow.channel(of: row.uri), channel.broadcastingType == broadcastingType,
                  channel.serviceID == serviceID else { return false }
            return RecorderTime.parse(row.startDateTime) == start || (repeatType != "1" && row.repeatType == repeatType)
        }
    }

    /// How a list counts: its rows, the recordings among them, and the rows that lose to another.
    struct Counts: Codable, Equatable {
        var rows: Int
        var recordings: Int
        var overlapped: Int

        var said: String { "rows \(rows), recordings \(recordings), losing to another \(overlapped)" }
    }

    var entries: [Entry] = []
    /// The television's list as it counted before the first create of the sitting, the household's viewing
    /// reservation for the sitting in it: what the list is to count as again when everything is taken off.
    var before: Counts?
    /// When the first entry was written down, which is what says whose ledger this is. A sitting is over
    /// the day it began: a file begun more than a day ago is an earlier sitting's, named again by mistake,
    /// and its count is of another day's list.
    var begun: Date?

    var open: Int { entries.filter { !$0.struck }.count }
}

extension TVLedger.Counts {
    init(_ listed: [TVScheduleRow]) {
        self.init(rows: listed.count, recordings: listed.filter { $0.type == "recording" }.count,
                  overlapped: listed.filter { $0.overlapStatus.map { $0 != "notOverlapped" } == true }.count)
    }
}

extension TVLedger {
    /// A file that is not there yet is a ledger with nothing in it. One that cannot be read throws: taken
    /// for empty, it would say that nothing was ever made.
    static func read(_ file: URL) throws -> TVLedger {
        guard FileManager.default.fileExists(atPath: file.path) else { return TVLedger() }
        return try TVFile.read(TVLedger.self, from: file)
    }

    func write(to file: URL) throws { try TVFile.write(self, to: file) }
}

/// The two files of a sitting, as JSON a person can read and strike an entry out of by hand.
enum TVFile {
    static func read<T: Decodable>(_ type: T.Type, from file: URL) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: Data(contentsOf: file))
    }

    static func write<T: Encodable>(_ value: T, to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: file, options: [.atomic])
    }
}

/// The line a sitting's client sends on: another transport, which is handed each request as it came and
/// hands back what it got, and keeps what went over it -- for each request the name of its method and the
/// kind of its answer, in the order sent. It is what lets a check say what the app's own round sent, which
/// the queue does not: of a round the queue says what became of each row, and a row found on the television
/// reads the same there whether a create went for it or none.
///
/// A method's name and the kind of an answer, and nothing else: never a body, an address, a header or a
/// cookie, of a request or of an answer. What is kept here is said by a check, and what a check says is
/// never a title, a station's name, an id of the television's, an address or a cookie -- and a request and
/// its answer carry all of those. So a name is kept only when it is letters of the alphabet, as every method
/// the client asks for is, and an answer is said as one of four kinds, two of them with a number: `answered`,
/// `error <code>`, `HTTP <status>`, `no answer`. Nothing a television or a household wrote comes through.
actor TVLine: HTTPTransport {
    /// One request that went over the line.
    struct Sent: Sendable, Equatable {
        var method: String
        var answer: String

        var said: String { "\(method) \(answer)" }
    }

    /// What is kept of a request that was not answered: whatever the transport underneath threw, since
    /// nothing came back to tell a kind by. The client takes no more for silence than that.
    static let noAnswer = "no answer"

    private let transport: any HTTPTransport
    private(set) var sent: [Sent] = []

    init(_ transport: any HTTPTransport) {
        self.transport = transport
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        let method = Self.method(of: request)
        do {
            let response = try await transport.send(request)
            sent.append(Sent(method: method, answer: Self.kind(of: response)))
            return response
        } catch {
            sent.append(Sent(method: method, answer: Self.noAnswer))
            throw error
        }
    }

    /// The method a request asks for, when its body names one in letters of the alphabet alone. Any other
    /// text there is not a method of the client's, and is not kept.
    static func method(of request: HTTPRequest) -> String {
        let object = request.body.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        let letters = CharacterSet(charactersIn: "A"..."Z").union(CharacterSet(charactersIn: "a"..."z"))
        guard let method = object?["method"] as? String, !method.isEmpty,
              method.unicodeScalars.allSatisfy(letters.contains) else { return "a request that names no method" }
        return method
    }

    /// An answer by its kind, as the client tells one: a status other than 200 by its number, the method's
    /// own error by its code, and anything else as answered. Whether the client could read what an answer
    /// held is not told here: that is in what a check says of the request.
    static func kind(of response: HTTPResponse) -> String {
        guard response.statusCode == 200 else { return "HTTP \(response.statusCode)" }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any]
        if let code = (object?["error"] as? [Any])?.first as? Int { return "error \(code)" }
        return "answered"
    }
}

/// The checks with which the requests that make a reservation on a television meet a real one, the owner
/// watching: each a function here, run against the real television by `LiveTVTests` and, before that, against
/// the invented one by `TVSittingTests`, in the same order and by the same code.
///
/// A mistake in a check leaves a reservation on somebody's television, or deletes one of theirs. So:
///
/// - **Nothing is made unless the sitting may write**, and the television says it is `active`: the sitting
///   is held with it on. Two checks are for a television that is off, and make nothing unless it says
///   `standby`. Nor is anything made while the ledger holds an entry not struck out: something of an earlier
///   check may still be on the television, and a check that finds one fails and says so.
/// - **What a check deletes is only what it made.** The list is read before each create, and the check's own
///   are the recordings in the list read after it whose ids are new -- a television's ids only grow -- and
///   that are on the channel the create was sent for. Exactly those rows are deleted, each as it was last
///   read, and the list is read again to see them gone. Nothing is ever deleted by its programme, its time
///   or its title. A recording that is new and on another channel is somebody else's, set while the create
///   was out: it is left alone, and the check ends with its entry left open. So is any that is new after a
///   create the television answered as a reservation already there, which makes nothing. And a row the
///   check made is its own only for as long as the list has its channel and its programme under its id:
///   an id that has gone to another reservation is sent no delete, and the check ends with its entry left
///   open.
/// - **The ledger** is written before a create is sent. An entry is struck out when every delete sent for it
///   was answered without an error and the list shows its rows gone and no recording it did not have before
///   the check, or when its create was answered with an error and the list shows nothing new. A check that
///   fails on the way takes off what it made before it ends, and says what it could not.
/// - **A ledger is one sitting's.** It says when its first entry was written, and beside one begun more than
///   a day ago nothing is made. An entry is struck out only while it is in the file as the check wrote it.
/// - **After silence on a create nothing is sent again.** The list is read, once; a row of the check's own
///   found there is deleted, and the list read once more to see it gone; and the check ends. With nothing
///   found the entry stays open: a television may carry a create out after the list was read, and somebody
///   has to look.
/// - **A slot is empty before anything is put in it** (`isFree`): twenty hours or more ahead, and nothing of
///   the television's list within three hours either side.
/// - **Before every create the television is asked what the reservation would stop from recording**, by the
///   sitting's own client, and the create is not sent when the answer cannot be read or names a row that is
///   not the check's own. Two rows may be named: one the check itself has made and not yet taken off, and,
///   in the one check that is about it, the viewing reservation the owner set for the sitting.
/// - **A create the app's own round sends is held to the same, and to more.** The check for a television in
///   standby sends its create through the queue's flush and not from here. The ledger is written before
///   each flush, and the list is read before it and after it. The check's own rows are the new recordings
///   on the channel that are of the programme it queued, and none at all after a flush that sent no create
///   or took none: whatever else is new is somebody else's and is left alone, the entry left open. Whether
///   a flush sent a create is read from the line, and not from what the queue says of the round. The
///   question before the create is the round's: it sends none when the television names any row at all, or
///   when its answer cannot be read. After silence nothing is sent again, by the round or from here. What
///   each flush sent is said, a request at a time, and a second flush of the same reservation that sent a
///   create fails the check. As it ends the check asks once more what the television says it is, unless a
///   request of its own or of the round's met no answer.
/// - **The check of a change in standby asks what the television says it is after every request it sends**
///   (`watched`), and goes no further than taking off what it made once the answer is anything but
///   `standby`. Nothing is asked after a request that met no answer, nor after anything once one has.
/// - **Which viewing reservation is the sitting's is said by the owner**, by its start, and never guessed:
///   not the newest in the list, and not one found by its title.
/// - **Each request is sent once.** Nothing here asks again.
/// - **What is said** is counts, statuses, error codes, field names, weekdays, times of day, the repeat read
///   back and the names of the methods sent: never a title, a station's name, an id of the television's,
///   an address or a cookie. That holds for what a check throws as well, so an error is said by its kind
///   (`said`) and never as it came.
actor TVSitting {
    /// The title every reservation of a sitting is made under: the picks carry none, and no programme's is
    /// sent. It is not what a row left behind is known by: that is the ledger, and a television sent this
    /// title with a programme's id listed the reservation under a title of its own for the programme. Before
    /// that had been tried, a television was seen only to make a title's half-width spaces full-width. Which
    /// of the two it is, `held` says of each row, as a yes or a no.
    static let title = "BD Bridge 確認"
    /// How far ahead a programme has to be before a reservation of it is made.
    static let ahead: TimeInterval = 20 * 3600
    /// How far either side of a reservation the television's list has to be empty.
    static let margin: TimeInterval = 3 * 3600
    /// The longest a reservation with a repeat is left on the television to be looked at. While a check
    /// waits its reservation is there, and a check that is cut off leaves it there: the wait is kept to what
    /// somebody sits through.
    static let longestLook: TimeInterval = 120
    /// How long after its first entry was written a ledger is still the sitting's.
    static let longestSitting: TimeInterval = 24 * 3600
    /// The kinds of broadcast a television lists stations of, in the order they are asked for.
    static let kinds = ["td", "bs", "cs", "bs4k", "cs4k"]
    private static let terrestrial = Codes.broadcasting["td"] ?? 2

    /// Why a check did not run. Nothing was made.
    struct Refused: Error, Equatable {
        var why: String
    }

    /// What ended a check on the way, or what it found that it is not to find: said after everything that
    /// could be taken off was. And why nothing may be made until somebody has looked at the television: an
    /// entry of the ledger that was left open.
    struct Stopped: Error, Equatable {
        var what: String
    }

    private let client: ScalarClient
    /// The line `client` sends on, which keeps what went over it.
    private let line: TVLine
    private let picks: TVPicks
    private let ledgerFile: URL
    private let mayWrite: Bool
    private let reminderAt: Date?
    /// How long a reservation with a repeat is left to be looked at, in seconds.
    let look: TimeInterval
    private let now: @Sendable () -> Date
    private let say: @Sendable (String) -> Void

    /// What the check under way has made and not yet seen gone: each row as it was last read, and the
    /// ledger's entry it was made for.
    private var mine: [(row: TVScheduleRow, entry: Int)] = []
    /// The television's list as the check under way first read it, and as it last did.
    private var found: [TVScheduleRow]?
    private var last: [TVScheduleRow]?
    /// The entries of the check under way that stay open whatever becomes of their rows.
    private var keptOpen: Set<Int> = []
    /// The entries the check under way has written down, each as it wrote it: what an entry is known by
    /// again when it is struck out.
    private var noted: [Int: TVLedger.Entry] = [:]
    /// How many creates the check under way has sent.
    private var sent = 0
    /// What the check under way keeps of what the television says it is after each of its requests, when it
    /// is the one that asks that (`aChangeInStandby`); nil for every other check, which asks nothing between
    /// its requests.
    private var watching: Watching?

    /// What a check that asks what the television says it is after each of its requests keeps of it.
    private struct Watching {
        /// What the check is at, for saying when: the opening, the create, a change, the delete.
        var step = "the opening"
        /// How many requests the line had kept when it was last looked at: those after it are the check's
        /// own, not yet followed by the question.
        var seen: Int
        /// How many of the check's own requests have gone, the questions of what the television is aside.
        var requests = 0
        /// What the television said it is after each, in order: its status, or what kept it from being read.
        var readings: [String] = []
        /// Each point after which it said anything but standby, said as when and what.
        var otherwise: [String] = []
        /// Whether a request, the check's own or the question, has met no answer: nothing is asked after that.
        var silenced = false
        /// Whether the change was taken in standby, as it is said at the end; nil while it has not been sent.
        var verdict: String?
    }

    /// `line` is the transport `client` was built on: whoever makes the client makes it on a line and hands
    /// both in. `reminder` is the start of the viewing reservation the owner set for the sitting, for the
    /// checks that are about it. `look` is how long a reservation with a repeat is left on the television
    /// for the owner to read how its own list words it, never longer than `longestLook`. `now` and `say` are
    /// the clock and the terminal, which a rehearsal replaces.
    init(client: ScalarClient, line: TVLine, picks: TVPicks, ledger: URL, mayWrite: Bool, reminder: Date? = nil,
         look: TimeInterval = 0, now: @escaping @Sendable () -> Date = { Date() },
         say: @escaping @Sendable (String) -> Void) {
        self.client = client
        self.line = line
        self.picks = picks
        ledgerFile = ledger
        self.mayWrite = mayWrite
        reminderAt = reminder
        self.look = Self.looking(look)
        self.now = now
        self.say = say
    }

    // MARK: - what a sitting is given

    /// Whether a check may write: only when the leave it was given is the name of the very test that runs
    /// it, as `#function` gives that. A leave that only said yes would hold for every check a command
    /// happens to run -- the whole class, or whatever a later command runs with the variable still set --
    /// one after another with nobody watching.
    static func mayWrite(_ leave: String?, running test: String) -> Bool {
        leave == String(test.prefix { $0 != "(" })
    }

    /// The start the owner names the sitting's viewing reservation by, written `yyyy-MM-dd HH:mm` in Japan's
    /// time: the day and the minute its programme starts. Nil for anything else, a day that does not exist
    /// included.
    static func reminderStart(_ text: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = RecorderTime.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.isLenient = false
        guard let date = formatter.date(from: text), formatter.string(from: date) == text else { return nil }
        return date
    }

    /// How long a reservation is left to be looked at, for the seconds asked for: none for less than none
    /// or for no number, and never more than `longestLook`.
    static func looking(_ seconds: TimeInterval) -> TimeInterval {
        seconds.isNaN ? 0 : min(max(seconds, 0), longestLook)
    }

    /// Where what a sitting says is kept as well as said: beside the ledger, under the ledger's own path with
    /// `.said` on it, so that wherever the ledger may be kept this may be too.
    static func saidFile(beside ledger: URL) -> URL { ledger.appendingPathExtension("said") }

    /// The terminal of a sitting at a real television. Each line is put out as it is said and not when the
    /// test ends: under `swift test` the output is a pipe, and what waits in a buffer is lost with a run that
    /// is cut off, while the reservation it was saying it had made is still on the television. And each line
    /// is added to the end of the file beside the ledger, which is opened, written and closed for that one
    /// line: whatever runs the command may show its output only when the command has ended, and what a check
    /// says while it waits is said for the time it is waiting. A file that cannot be written costs the check
    /// nothing: the line is still put out.
    static func printer(beside ledger: URL) -> @Sendable (String) -> Void {
        let path = saidFile(beside: ledger).path
        return { line in
            print(line)
            // Every stream, standard output among them: Android's `stdout` is a variable Swift 6 will not read here.
            fflush(nil)
            guard let file = fopen(path, "a") else { return }
            fputs(line + "\n", file)
            fclose(file)
        }
    }

    /// The working tree this file is in: the nearest directory above it that has a `.git`, or the package's
    /// own directory when there is none.
    static let tree: URL = {
        var package = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { package.deleteLastPathComponent() }
        var directory = package
        while directory.path != "/" {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path) {
                return directory
            }
            directory.deleteLastPathComponent()
        }
        return package
    }()

    /// Whether a file of the sitting -- the picks, the ledger, the registration -- may be kept at `path`: an
    /// absolute path, and not one inside the working tree where git would pick the file up, which is
    /// anywhere in it but under `notes/`, the directory at its top that the repository ignores for what is
    /// not to be published. The picks and the ledger hold the stations a household receives, which say where
    /// it lives, and the registration is a key to its television: a relative path would put them beside the
    /// package, one `git add` from being public.
    static func mayKeep(at path: String, tree: URL = TVSitting.tree) -> Bool {
        guard path.hasPrefix("/") else { return false }
        func parts(_ url: URL) -> [String] { url.standardizedFileURL.resolvingSymlinksInPath().pathComponents }
        let file = URL(fileURLWithPath: path).standardizedFileURL
        let inside = parts(file.deletingLastPathComponent()) + [file.lastPathComponent], root = parts(tree)
        guard inside.starts(with: root) else { return true }
        return inside.count > root.count + 1 && inside[root.count] == "notes"
    }

    // MARK: - the checks, in the order they are run

    /// The stations, as the app asks for them: each kind of broadcast, page after page, and then one page
    /// past the end of the first kind that has any, which is what says how a list ends whose last page is
    /// full. A kind that is answered with an error is said and the others are still asked: not every
    /// television has all five. Makes nothing, and a television answers it in standby as well.
    func theStations() async throws {
        var read: [Int: [TVStation]] = [:]
        for kind in Self.kinds {
            guard let type = Codes.broadcasting[kind] else { continue }
            do {
                let stations = try await client.stations(of: type)
                read[type] = stations
                say("stations of \(kind): \(stations.count)")
            } catch {
                say("stations of \(kind): \(Self.said(error))")
            }
        }
        let channels = Set(picks.programmes.map(\.channel))
        let missing = channels.filter { channel in
            read[channel.broadcastingType]?.contains { $0.serviceID == channel.serviceID } != true
        }
        say("channels among the picks with no station on the television: \(missing.count) of \(channels.count)")

        let kind = Self.kinds.first { kind in Codes.broadcasting[kind].flatMap { read[$0] }?.isEmpty == false }
        guard let kind, let type = Codes.broadcasting[kind], let count = read[type]?.count else {
            throw Stopped(what: "no kind of broadcast has a station to ask a page past the end of")
        }
        do {
            let page = try await client.stationPage(of: type, from: count)
            say("rows in a page past the end of \(kind): \(page.rows)")
        } catch {
            say("a page past the end of \(kind): \(Self.said(error))")
        }
    }

    /// The eight requests of a whole write, in the order the app is to send them for one waiting row: the
    /// disk, the list, the stations, the question, the create, the list -- and then the delete of the row
    /// just read, and the list. The row read back is held against what was sent.
    func aWholeWrite() async throws {
        try await making {
            guard let disk = try await ask("getStorageList", { try await client.storage() }) else {
                throw Refused(why: "the television does not say its disk")
            }
            say("the disk: \(disk.mounted ? "mounted" : "not mounted")")
            guard disk.mounted else { throw Refused(why: "the television has no disk to record to") }
            let listed = try await list()
            say("the list: \(TVLedger.Counts(listed).said)")
            let (pick, station) = try choose(on: try await stations(of: Self.terrestrial), in: listed)
            let body = try body(pick, on: station)
            let created = try await create(leave(for: body), of: pick)
            say("the create: \(created.answer); rows made: \(created.rows.count)")
            for row in created.rows { say("the row read back: \(Self.held(row, against: body))") }
            try await takeOff()
            guard created.taken, created.rows.count == 1 else { throw Stopped(what: "the create did not make one row") }
        }
    }

    /// A reservation by its times alone, in `addSchedule` 1.0 -- what an older television has in place of 1.1 --
    /// and its delete in `deleteSchedule` 1.0, the row alone in the parameters: whether the television takes one
    /// with no `quality`, which the version's signature lists, and with `DR` where it does not; how it lists the
    /// row it made (a programme or none, the title sent or its own, its quality); and that the delete in 1.0 takes
    /// it off. The programme chosen is reserved by its times only, so the television follows nothing.
    func aTimeReservationInVersionOne() async throws {
        try await making {
            guard let disk = try await ask("getStorageList", { try await client.storage() }) else {
                throw Refused(why: "the television does not say its disk")
            }
            say("the disk: \(disk.mounted ? "mounted" : "not mounted")")
            guard disk.mounted else { throw Refused(why: "the television has no disk to record to") }
            let listed = try await list()
            say("the list: \(TVLedger.Counts(listed).said)")
            let (pick, station) = try choose(on: try await stations(of: Self.terrestrial), in: listed)
            let body = try body(pick, on: station)
            var created = try await create(leave(for: body), of: pick) { try await self.client.addSchedule(byTime: $0) }
            say("the create in 1.0 with no quality: \(created.answer); rows made: \(created.rows.count)")
            if !created.taken, created.rows.isEmpty {
                created = try await create(leave(for: body, "with DR: "), of: pick) {
                    try await self.client.addSchedule(byTime: $0, quality: "DR")
                }
                say("the create in 1.0 with quality DR: \(created.answer); rows made: \(created.rows.count)")
            }
            guard created.taken, created.rows.count == 1, let row = created.rows.first else {
                throw Stopped(what: "the create in 1.0 did not make one row")
            }
            say("the row: a programme \(row.eventId.map { $0.isEmpty ? "empty" : "there" } ?? "none"),"
                + " the title as sent \(row.title == body.title ? "yes" : "no"), quality \(row.quality ?? "none"),"
                + " repeat as sent \(row.repeatType == body.repeatType ? "yes" : "no")")
            try await takeOffInOnePointZero(row)
        }
    }

    /// The one row a check made, taken off by `deleteSchedule` 1.0 and looked for in the list afterwards: gone,
    /// its entry is struck and it is the check's no longer; there still, it stays the check's, for `takeOff` to
    /// take off in 1.1.
    private func takeOffInOnePointZero(_ row: TVScheduleRow) async throws {
        guard let held = mine.first(where: { $0.row.id == row.id }) else { return }
        do {
            try await client.deleteSchedule(row, version: "1.0")
            say("the delete in 1.0: taken")
        } catch {
            say("the delete in 1.0: \(Self.said(error))")
            await watched()
            return
        }
        await watched()
        let after = try await list()
        let gone = !after.contains { $0.id == row.id }
        say("the row after the delete in 1.0: \(gone ? "gone" : "still listed")")
        guard gone else { return }
        mine.removeAll { $0.row.id == row.id }
        try strike(held.entry)
    }

    /// A recording of the programme the household has a viewing reservation for: the question, the create,
    /// the list, the delete of the recording. Whether a viewing reservation stops the create, is named by
    /// the question, or is answered as the same programme a second time, is what it is run to see. The
    /// viewing reservation is the one the owner named (`theReminder`), the one row that is not the check's
    /// own that the question may name here, and is left as it was.
    func aRecordingWhereAViewingReservationIs() async throws {
        try await making {
            let listed = try await list()
            let reminder = try theReminder(in: listed)
            let pick = try programme(of: reminder)
            let stations = try await stations(of: pick.broadcastingType)
            guard let station = stations.first(where: { $0.serviceID == pick.serviceID }) else {
                throw Refused(why: "the television lists no station for the viewing reservation's channel")
            }
            let others = listed.filter { $0.id != reminder.id }
            guard Self.isFree(from: pick.start, to: pick.end, in: others, everyDay: false, now: now()) else {
                throw Refused(why: "the viewing reservation is less than twenty hours ahead, or something else"
                              + " is listed within three hours of it")
            }
            say("the viewing reservation: \(Self.when(reminder)); its uri is the station's own: "
                + (reminder.uri.utf8.elementsEqual(station.uri.utf8) ? "yes" : "no"))
            let body = try body(pick, on: station)
            say("rows of the programme before: \(Self.types(of: pick, in: listed))")
            let created = try await create(leave(for: body, sparing: reminder), of: pick)
            say("the create: \(created.answer); rows made: \(created.rows.count)")
            say("rows of the programme after: \(Self.types(of: pick, in: last ?? []))")
            try await takeOff()
        }
    }

    /// The same programme twice: the second create is to be answered as a reservation already there, and to
    /// make nothing, so that one row is what is deleted.
    func theSameProgrammeTwice() async throws {
        try await making {
            let listed = try await list()
            let (pick, station) = try choose(on: try await stations(of: Self.terrestrial), in: listed)
            let body = try body(pick, on: station)
            let first = try await create(leave(for: body, "the first: "), of: pick)
            say("the first create: \(first.answer); rows made: \(first.rows.count)")
            guard first.taken, first.rows.count == 1 else { throw Stopped(what: "the first did not make one row") }
            let second = try await create(leave(for: body, "the second: "), of: pick)
            let read = (second.failure as? ScalarError)?.failure == .alreadyThere
            say("the second: \(second.answer), read as already there: \(read ? "yes" : "no");"
                + " rows made: \(second.rows.count)")
            try await takeOff()
            guard read, second.rows.isEmpty else {
                throw Stopped(what: "the same programme a second time was not answered as already there")
            }
        }
    }

    /// The repeats, one at a time, on one programme: its own weekday, by its name, daily, Monday to Friday,
    /// Monday to Saturday -- and then the next weekday's code, which the app never sends and which is the
    /// one test there is of which weekday a code means. Each is asked about, made, read back, left for the
    /// owner to read on the television's own list, and deleted before the next. The programme is one every
    /// one of the five is sent for, a weekday's from four in the morning, at a time of day nothing is listed
    /// at on any day.
    func theRepeats() async throws {
        try await making {
            let listed = try await list()
            let stations = try await stations(of: Self.terrestrial)
            let (pick, station) = try choose(on: stations, in: listed, everyDay: true) {
                TVReservationBody.repeatType(for: "w15", start: $0.start) != nil
            }
            let own = (1...7).first { TVReservationBody.repeatType(for: "w\($0)", start: pick.start) != nil }
            guard let own else { throw Refused(why: "the programme chosen has no weekday code") }
            say("the programme: \(Self.when(pick.start))")
            var bodies = try ["w\(own)", "S001", "d", "w15", "w16"].map { try body(pick, on: station, repeating: $0) }
            var next = bodies[0]
            next.repeatType = "w\(own % 7 + 1)"
            bodies.append(next)
            for (round, body) in bodies.enumerated() {
                let name = "round \(round + 1), \(body.repeatType)"
                let created = try await create(leave(for: body, "\(name): "), of: pick)
                say("\(name) sent: \(created.answer); rows made: \(created.rows.count)")
                for row in created.rows {
                    say("  read back: repeatType \(row.repeatType ?? "none"), start \(Self.when(row))")
                }
                if !created.rows.isEmpty, look > 0 {
                    say("  on the television's own list for \(Int(look)) seconds: how is its repeat worded?")
                    try await Task.sleep(nanoseconds: UInt64(look * 1_000_000_000))
                }
                try await takeOff()
            }
        }
    }

    /// The repeats a television can be sent one of at a time, by a name a command can carry: the programme's
    /// own weekday, by its name, daily, Monday to Friday, Monday to Saturday.
    static let repeatsByName = ["weekly", "title", "daily", "weekdays", "weekdaysAndSaturday"]

    /// One repeat, alone, on the programme `theRepeats` uses: asked about, made, read back, left on the
    /// television until `looked` returns, and deleted. For an owner who reads the television's own list at
    /// their own pace, and cannot follow six in a row by the clock. Whoever hands `looked` in gives it an
    /// end: a reservation with a repeat is not left on a television on the strength of a word that may never
    /// come. A name that is not one of `repeatsByName` is refused before anything is sent.
    func oneRepeat(_ which: String, until looked: @Sendable () async -> Void) async throws {
        guard Self.repeatsByName.contains(which) else {
            throw Refused(why: "no such repeat to try: it is one of \(Self.repeatsByName.joined(separator: ", "))")
        }
        try await making {
            let listed = try await list()
            let stations = try await stations(of: Self.terrestrial)
            let (pick, station) = try choose(on: stations, in: listed, everyDay: true) {
                TVReservationBody.repeatType(for: "w15", start: $0.start) != nil
            }
            let own = (1...7).first { TVReservationBody.repeatType(for: "w\($0)", start: pick.start) != nil }
            guard let own else { throw Refused(why: "the programme chosen has no weekday code") }
            let codes = ["weekly": "w\(own)", "title": "S001", "daily": "d", "weekdays": "w15",
                         "weekdaysAndSaturday": "w16"]
            say("the programme: \(Self.when(pick.start))")
            let body = try body(pick, on: station, repeating: codes[which] ?? "1")
            let created = try await create(leave(for: body, "\(body.repeatType): "), of: pick)
            say("\(body.repeatType) sent: \(created.answer); rows made: \(created.rows.count)")
            for row in created.rows {
                say("  read back: repeatType \(row.repeatType ?? "none"), start \(Self.when(row))")
            }
            if !created.rows.isEmpty {
                say("  on the television's own list until it has been looked at: how is its repeat worded?")
                await looked()
                say("  looked at, and taken off now")
            }
            try await takeOff()
        }
    }

    /// Three at once, twice. First as it was measured by script: two at one time on two stations, and a
    /// third on a third station that starts later and overlaps them in part, in an empty slot. Then with the
    /// third starting before the two, beside the household's viewing reservation, which is on a station of
    /// its own inside the slot: whether the new row can be the one that loses, and whether the question can
    /// name a viewing reservation when both tuners are taken. Both arrangements are found before anything is
    /// made. The third is made only when every row the question names is the check's own: the first of the
    /// two is what a television was measured to name, and the third was taken all the same.
    func threeAtOnce() async throws {
        try await making {
            let listed = try await list()
            let reminder = try theReminder(in: listed)
            let stations = try await stations(of: Self.terrestrial)
            guard let later = three(startingLater: true, beside: nil, on: stations, in: listed) else {
                throw Refused(why: "no three programmes among the picks, the third starting later, are in an"
                              + " empty slot")
            }
            guard let earlier = three(startingLater: false, beside: reminder, on: stations, in: listed) else {
                throw Refused(why: "no three programmes among the picks, the third starting earlier, are beside"
                              + " the viewing reservation with nothing else within three hours")
            }
            try await arrange("the third later", later, beside: nil)
            try await arrange("the third earlier", earlier, beside: reminder)
        }
    }

    /// A create with the registered client id and a cookie the television never gave, sent by `stranger`,
    /// and the list read with the good one: that a create refused for its cookie made nothing, which is what
    /// lets the app send it again once with a newer cookie. The question before it is the sitting's own
    /// client's, like every other.
    func aCreateWithACookieNotTaken(sentBy stranger: ScalarClient) async throws {
        try await making {
            let listed = try await list()
            let (pick, station) = try choose(on: try await stations(of: Self.terrestrial), in: listed)
            let leave = try await leave(for: body(pick, on: station))
            let created = try await create(leave, of: pick, by: stranger)
            say("the create with a cookie the television never gave: \(created.answer);"
                + " rows made: \(created.rows.count)")
            try await takeOff()
            guard case .http(403, _)? = created.failure as? ScalarError, created.rows.isEmpty else {
                throw Stopped(what: "a create with a cookie the television never gave was not refused for it")
            }
        }
    }

    /// The question and one create on each station named when the picks were written -- a station the
    /// television lists and does not receive, a station of a kind no reservation has been sent for -- and
    /// its delete where a row was made. The code a television answers a station it cannot show with, if it
    /// has one, is what the app is to hold such a row for: where it is the question that is answered with
    /// one, that is said, no create is sent for that station, and the next is still asked about. A station
    /// the television does not list is sent nothing.
    func theStationsNamed() async throws {
        try await making {
            guard !picks.named.isEmpty else { throw Refused(why: "no station was named when the picks were written") }
            let listed = try await list()
            var read: [Int: [TVStation]] = [:]
            var unread: Set<Int> = []
            for (index, channel) in picks.named.enumerated() {
                let kind = Codes.broadcasting(code: channel.broadcastingType) ?? "an unknown kind"
                let name = "station \(index + 1) of \(picks.named.count) (\(kind))"
                if read[channel.broadcastingType] == nil, !unread.contains(channel.broadcastingType) {
                    do {
                        read[channel.broadcastingType] = try await client.stations(of: channel.broadcastingType)
                    } catch {
                        unread.insert(channel.broadcastingType)
                        say("\(name): the stations of its kind: \(Self.said(error))")
                    }
                }
                guard let stations = read[channel.broadcastingType] else { continue }
                guard stations.contains(where: { $0.serviceID == channel.serviceID }) else {
                    say("\(name): not in the television's list, so nothing is sent")
                    continue
                }
                let chosen = try? choose(on: stations, in: last ?? listed) { $0.channel == channel }
                guard let (pick, station) = chosen else {
                    say("\(name): none of its programmes among the picks is in an empty slot")
                    continue
                }
                let body = try body(pick, on: station)
                let asked: Asked
                do {
                    asked = try await question(body)
                } catch {
                    guard case .rpc? = error as? ScalarError else {
                        throw Stopped(what: "getConflictScheduleList: \(Self.said(error))")
                    }
                    say("\(name): the question: \(Self.said(error)), so no create is sent")
                    continue
                }
                say("\(name): \(asked.said)")
                guard let leave = asked.leave else {
                    say("\(name): a row that is not the check's own is named, so nothing is made")
                    continue
                }
                let created = try await create(leave, of: pick)
                say("\(name): \(created.answer); rows made: \(created.rows.count)")
                for row in created.rows { say("  the row read back: \(Self.held(row, against: body))") }
                try await takeOff()
            }
        }
    }

    /// One waiting reservation, sent as the app sends what waits for a television, to a television that is
    /// off. It is queued in a store of the check's own, kept in memory so that nothing of it is on a disk
    /// at any time, and sent by the queue's own flush with the sitting's client: the round the app ships --
    /// the disk, the list, the stations, the question, the create, the list. Then the same reservation is
    /// queued and flushed a second time, which is to find it on the television and send no create; and the
    /// row is taken off. Whether the round that ships goes through on a real television that is off, sent
    /// by the app's own client and transport, and what the panel, the lamp and the disk do meanwhile, is
    /// what it is run to see. How long the television has been off it does not ask. Run about a minute after
    /// one was switched off, it went through as written here: the stations read, one row made and read back
    /// as sent, no create in the second flush, and nothing seen to change on the television.
    ///
    /// It makes nothing unless the television says `standby`, and is not begun on one whose disk is not
    /// there. The programme is the first among the picks with an empty slot that does not start in the small
    /// hours (`startsInTheSmallHours`) and of which the television holds no recording, by the rule the round
    /// finds one by (`holding`): a recording of it the round would take for the reservation at its opening
    /// and send nothing, and that recording would be the household's.
    ///
    /// What the queue says of a flush does not say what the round sent: it says a row was found there
    /// already both for one the round's opening found in the list and for one whose create was answered as
    /// held already and then found in the list, and it says a row was passed over both for a create whose
    /// answer could not be read and for a question that came to no create at all. So what each flush sent
    /// is read from the line and said, and a flush that sent no create made nothing (`flush`). The second
    /// flush is to have sent none: a row the list has after a create, by the one rule there is for finding
    /// it, the list had at the opening. Where it sent one all the same, the check fails, once everything is
    /// taken off.
    ///
    /// Once the television has said it is in standby and the check has begun, it ends, however it ends, by
    /// asking once more what the television says it is (`sayWhatTheTelevisionSaysItIs`).
    func aWaitingRowInStandby() async throws {
        let from = await line.sent.count
        var began = false
        var failure: (any Error)?
        do {
            try await making(in: "standby") {
                // The guard has just asked the television what it says it is. A line that kept nothing of
                // that is not the one the client sends on: what a flush sent could not be said, and a second
                // flush that sent a create would pass for one that sent none.
                guard await line.sent.count > from else {
                    throw Refused(why: "the sitting was handed a line that its client does not send on")
                }
                began = true
                guard let disk = try await ask("getStorageList", { try await client.storage() }) else {
                    throw Refused(why: "the television does not say its disk")
                }
                say("the disk: \(disk.mounted ? "mounted" : "not mounted")")
                guard disk.mounted else { throw Refused(why: "the television has no disk to record to") }
                let listed = try await list()
                say("the list: \(TVLedger.Counts(listed).said)")
                let (pick, station) = try choose(on: try await stations(of: Self.terrestrial), in: listed) {
                    !Self.startsInTheSmallHours($0.start) && listed.holding(Self.request($0)) == nil
                }
                let body = try body(pick, on: station)
                let waiting = PendingReservation(request: Self.request(pick), serviceName: "", queuedAt: now(),
                                                 target: .tv)
                guard let store = try? GuideStore(path: ":memory:") else {
                    throw Refused(why: "the check's own queue could not be made")
                }

                let first = try await flush(waiting, of: pick, repeating: body.repeatType, through: store,
                                            "the first flush")
                for row in first.rows { say("the row read back: \(Self.held(row, against: body))") }
                guard first.outcome.sent.count == 1, first.rows.count == 1 else {
                    throw Stopped(what: "the first flush did not make one row")
                }
                let second = try await flush(waiting, of: pick, repeating: body.repeatType, through: store,
                                             "the second flush")
                try await takeOff()
                guard !second.sent.contains(where: { $0.method == "addSchedule" }) else {
                    throw Stopped(what: "the second flush sent a create: the row was to be found on the"
                                  + " television at the round's opening, with nothing sent for it")
                }
                guard second.outcome.alreadyThere.count == 1 else {
                    throw Stopped(what: "the same row a second time was not found on the television")
                }
            }
        } catch {
            failure = error
        }
        if began { await sayWhatTheTelevisionSaysItIs(since: from) }
        if let failure { throw failure }
    }

    /// Whether a programme starts in the small hours in Japan: from midnight until five in the morning. The
    /// check for a television in standby reserves none that does. Run early in the day, twenty hours ahead
    /// falls there. A station may be off the air then, a guide lists that as a programme like any other, and
    /// what a television answers a create for one has not been seen: a create turned down for it would say
    /// nothing of standby, and the check is not for finding it out.
    static func startsInTheSmallHours(_ start: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RecorderTime.timeZone
        return calendar.component(.hour, from: start) < 5
    }

    /// What the television says it is, asked once more as the check for one in standby ends, and said. The
    /// check asked at its beginning, and afterwards the eye cannot tell: `active` is not a lit panel, and a
    /// television that a write brought on with its panel dark would pass for one that stayed in standby. It
    /// fails nothing, whatever is said: it is part of what the check measured. A read that fails is said by
    /// its kind and not thrown.
    ///
    /// Not asked when anything sent since `from` met no answer, the check's own or the round's: after
    /// silence nothing is sent but what the rules allow, and this is not among it.
    private func sayWhatTheTelevisionSaysItIs(since from: Int) async {
        let sent = await line.sent.dropFirst(from)
        guard !sent.contains(where: { $0.answer == TVLine.noAnswer }) else { return }
        do {
            let power = try await client.powerStatus()
            say("the television says it is: \(power)")
        } catch {
            say("what the television says it is was not read: \(Self.said(error))")
        }
    }

    /// The count afterwards. Fails unless the ledger has every entry struck out, the list holds no
    /// recording an entry may have left behind -- a struck one as well: what a television answered with an
    /// error it may have made all the same -- and the list counts as it did before the first create. And
    /// fails, with nothing sent, on a ledger that holds nothing of a sitting: a file that is not the one the
    /// checks wrote in says of whatever is on the television that nothing was ever made. Nor is a ledger
    /// begun more than a day ago this sitting's. When nothing is wrong it says so, in one line that nothing
    /// else says: a run that was skipped looked at nothing, and reads as no failure all the same.
    func whatIsLeft() async throws {
        let ledger = try ledgerOfTheSitting()
        guard let before = ledger.before else {
            throw Stopped(what: "the ledger holds nothing of a sitting: no create was ever written down in it."
                          + " It is one file for the whole sitting, the one every check was given")
        }
        let listed = try await ask("getScheduleList") { try await client.schedules() }
        let counts = TVLedger.Counts(listed)
        let left = listed.filter { row in ledger.entries.contains { $0.mayHaveLeft(row) } }
        say("the list: \(counts.said); before the first create: \(before.said)")
        say("the ledger: entries \(ledger.entries.count), not struck out \(ledger.open);"
            + " recordings listed that one of them may have left: \(left.count)")
        var wrong: [String] = []
        if ledger.open > 0 { wrong.append("entries of the ledger not struck out: \(ledger.open)") }
        if !left.isEmpty { wrong.append("recordings listed that may be the sitting's: \(left.count)") }
        if before != counts { wrong.append("the list does not count as it did") }
        guard wrong.isEmpty else { throw Stopped(what: wrong.joined(separator: "; ")) }
        say("nothing of the sitting is left")
    }

    // MARK: - what every check that makes something is made of

    /// A check that makes something: behind the guard, and with what it made taken off again however it
    /// ends. A check that fails on the way does not leave what it had made by then, and what could not be
    /// taken off is said with what failed. Afterwards the list is to read as it did before the check began.
    /// `power` is what the television has to say it is for the check to run: on, unless the check is the one
    /// for a television in standby.
    private func making(in power: String = "active", _ check: () async throws -> Void) async throws {
        (mine, found, last, keptOpen, noted, sent) = ([], nil, nil, [], [:], 0)
        watching = nil
        try await mayMake(in: power)
        var failure: (any Error)?
        do { try await check() } catch { failure = error }
        var wrong: String?
        do { try await takeOff() } catch { wrong = Self.told(error) }
        if wrong == nil, let found, let last, found != last {
            let changed = found.filter { !last.contains($0) }.count
            wrong = "the list does not read as it did before the check: rows then \(found.count), now"
                + " \(last.count), of those gone or read otherwise \(changed)"
        }
        switch (failure, wrong) {
        case (nil, nil): say("the television's list reads as it did before the check")
        case (let failure?, nil): throw failure
        case (nil, let wrong?): throw Stopped(what: wrong)
        case (let failure?, let wrong?): throw Stopped(what: "\(Self.told(failure)); and \(wrong)")
        }
    }

    /// The guard, in the order that sends least: with no leave to write nothing is sent at all, and the
    /// ledger is not so much as read. An entry left open is not a check that merely did not run: something
    /// of the sitting may be on the television, so it is thrown as what stops the sitting, and the test
    /// fails. So it does beside a ledger that is another sitting's. Last, the television is asked what it
    /// says it is, and the check does not run unless that is `wanted`.
    private func mayMake(in wanted: String) async throws {
        guard mayWrite else { throw Refused(why: "writing to the television was not asked for") }
        let open = try ledgerOfTheSitting().open
        guard open == 0 else {
            throw Stopped(what: "entries of the ledger not struck out: \(open). Something of the sitting may be"
                          + " on the television: see on its own list that nothing of them is there, and strike"
                          + " them out, before anything more is made")
        }
        let power = try await ask("getPowerStatus") { try await client.powerStatus() }
        guard power == wanted else {
            throw Refused(why: "the television says it is \(power), and this is a check for one that is "
                          + (wanted == "active" ? "on" : "in standby"))
        }
    }

    /// One request, sent once. What goes wrong is thrown by its kind and its code alone: an error as it
    /// comes can carry the address it was sent to. Followed, in a check that asks it, by the question of what
    /// the television says it is (`watched`), whatever the answer.
    private func ask<T: Sendable>(_ method: String, _ request: () async throws -> T) async throws -> T {
        do {
            let answer = try await request()
            await watched()
            return answer
        } catch {
            await watched()
            throw Stopped(what: "\(method): \(Self.said(error))")
        }
    }

    /// After a request of a check that asks what the television says it is after each of its requests
    /// (`watching`): the television is asked, once, and what it said is said beside the request as the line
    /// kept it, numbered among the check's own. Anything but `standby` is kept with when it was said -- after
    /// which request, in which step -- and so is a question whose answer could not be read. Nothing is asked
    /// after a request that met no answer, the check's own or the question, nor after anything once one has:
    /// after silence nothing is sent but what the rules allow, and this is not among it. It throws nothing: it
    /// is asked from inside what makes, changes and takes off, whose own rules go on after it, and the check
    /// reads what was kept between its steps (`stillInStandby`). Several requests since the last question --
    /// the pages of the stations -- are said together and followed by one.
    private func watched() async {
        guard var watch = watching else { return }
        let kept = await line.sent
        let new = kept.dropFirst(watch.seen)
        guard let request = new.last else { return }
        watch.seen = kept.count
        watch.requests += new.count
        let said = "  \(watch.requests). " + new.map(\.said).joined(separator: ", ")
        if new.contains(where: { $0.answer == TVLine.noAnswer }) { watch.silenced = true }
        watching = watch
        guard !watch.silenced else { return say(said + "; nothing is asked after silence") }
        let reading: String
        do {
            reading = try await client.powerStatus()
            say(said + "; the television says it is: \(reading)")
        } catch {
            reading = "not read, \(Self.said(error))"
            say(said + "; what the television says it is was not read: \(Self.said(error))")
        }
        let asked = await line.sent
        watch.seen = asked.count
        watch.silenced = asked.last?.answer == TVLine.noAnswer
        watch.readings.append(reading)
        if reading != "standby" {
            watch.otherwise.append("after request \(watch.requests) (\(request.method), in \(watch.step)): \(reading)")
        }
        watching = watch
    }

    /// What ends a check that asks what the television says it is, before its next step, once it has said
    /// anything but `standby`: what it made is taken off as it ends (`making`), and nothing else is sent.
    static let leftStandby = "the check went no further once the television had said it is something other than"
        + " standby"

    private func stillInStandby() throws {
        guard watching?.otherwise.isEmpty == false else { return }
        throw Stopped(what: Self.leftStandby)
    }

    /// The television's list, read once, and kept as the last read: of the list, and of each row the check
    /// has made, which is deleted as it was last read.
    ///
    /// A row the check holds is read again from the row the list has under its id only while that row is
    /// still it (`TVScheduleRow.isStill`): on its channel and of its programme, which is what the app's own
    /// delete holds a television's row to. An id may have gone to another reservation since, and a delete
    /// sent for what stands under it now would take that one off. Such a row is the check's no longer: it
    /// is held no more, so that no delete is sent for it, its entry is left open, and the check ends here,
    /// once the list is kept. Not seen on a real television, whose ids only grew.
    @discardableResult
    private func list() async throws -> [TVScheduleRow] {
        let rows = try await ask("getScheduleList") { try await client.schedules() }
        var still: [(row: TVScheduleRow, entry: Int)] = []
        var others = 0
        for held in mine {
            let listed = rows.first { $0.id == held.row.id }
            if let listed, !held.row.isStill(listed) {
                keptOpen.insert(held.entry)
                others += 1
            } else {
                still.append((listed ?? held.row, held.entry))
            }
        }
        mine = still
        if found == nil { found = rows }
        last = rows
        guard others == 0 else {
            throw Stopped(what: "rows the check made whose id the list now has for another channel or programme:"
                          + " \(others). They are not the check's any more: no delete is sent for them, and their"
                          + " entries are left in the ledger")
        }
        return rows
    }

    private func stations(of broadcastingType: Int) async throws -> [TVStation] {
        try await ask("getContentList") { try await client.stations(of: broadcastingType) }
    }

    /// Leave to send one create: for the reservation the television has just been asked about, when every
    /// row its answer named may be named. Only `question` hands one out, and `create` sends nothing without
    /// one, which is what puts the question before every create there is.
    private struct Leave: Sendable {
        fileprivate let body: TVReservationBody
    }

    /// What the television answered the question before a create: the rows it named, and leave to send the
    /// create when there is nothing against it.
    private struct Asked: Sendable {
        var named: [TVScheduleRow]
        var leave: Leave?

        /// How many rows were named and of which types: never which.
        var said: String {
            "rows the question names: \(named.count)"
                + (named.isEmpty ? "" : ", of type \(named.map(\.type).joined(separator: ", "))")
        }
    }

    /// Asks what a reservation would stop from recording, once, by the sitting's own client whoever is to
    /// send the create. There is leave to send it when every row the answer names is one the check has made
    /// and not yet taken off, or is `reminder`, the sitting's viewing reservation, in the check that is
    /// about it: any other row is somebody's reservation that the create would cost them. An answer that
    /// cannot be read is thrown, and is no leave either.
    private func question(_ body: TVReservationBody, sparing reminder: TVScheduleRow? = nil) async throws -> Asked {
        let named = try await client.wouldPushOut(body)
        let own = Set(mine.map(\.row.id))
        let spared = named.allSatisfy { own.contains($0.id) || $0.id == reminder?.id }
        return Asked(named: named, leave: spared ? Leave(body: body) : nil)
    }

    /// The question before a create, said under `label`, and the leave it gives. Without leave the check
    /// goes no further: it did not run, when it has sent no create yet, and is stopped on the way otherwise,
    /// with what it made taken off as it ends.
    private func leave(for body: TVReservationBody, _ label: String = "",
                       sparing reminder: TVScheduleRow? = nil) async throws -> Leave {
        let asked = try await ask("getConflictScheduleList") { try await question(body, sparing: reminder) }
        var said = label + asked.said
        if let reminder {
            let among = asked.named.contains { $0.id == reminder.id }
            said += "; the viewing reservation among them: \(among ? "yes" : "no")"
        }
        say(said)
        guard let leave = asked.leave else {
            let why = "the television says the reservation would stop one that is not the check's own"
            guard sent > 0 else { throw Refused(why: why) }
            throw Stopped(what: "\(label)\(why), so it is not made")
        }
        return leave
    }

    /// What a create came to: the error it was answered with, or none when it was taken and then the number
    /// its answer said, and the rows the list shows it made.
    private struct Created {
        var failure: (any Error)?
        var annotation: Int?
        var rows: [TVScheduleRow]

        var taken: Bool { failure == nil }
        var answer: String { failure.map(TVSitting.said(_:)) ?? TVSitting.taken(annotation) }
    }

    /// One create, sent once, by `sender` or by the sitting's own client, with the leave the question before
    /// it gave: the ledger first, then the request, then the list, whatever the answer and after none
    /// (`made`).
    ///
    /// `sending` sends it in place of the create by its programme (`addSchedule` 1.1): a create by its times.
    private func create(_ leave: Leave, of pick: TVPick, by sender: ScalarClient? = nil,
                        sending: ((TVReservationBody) async throws -> Int?)? = nil) async throws -> Created {
        var listed = last
        if listed == nil { listed = try await list() }
        let before = Set((listed ?? []).map(\.id))
        let entry = try note(pick, repeating: leave.body.repeatType)
        var failure: (any Error)?
        var annotation: Int?
        sent += 1
        do {
            if let sending {
                annotation = try await sending(leave.body)
            } else {
                annotation = try await (sender ?? client).addSchedule(leave.body)
            }
        } catch {
            failure = error
        }
        await watched()
        let kind = (failure as? ScalarError)?.failure
        let sending = Sending(a: "a create", the: "the create",
                              answer: failure.map(Self.said(_:)) ?? Self.taken(annotation),
                              madeNothing: kind == .alreadyThere, mayBeTaken: failure == nil, silent: kind == .silent,
                              programme: nil, notItsOwn: "They are on another channel than it was sent for, or it"
                                  + " was answered as already there and made nothing")
        let rows = try await made(by: sending, noted: entry, of: pick, before: before)
        return Created(failure: failure, annotation: annotation, rows: rows)
    }

    /// Something sent that may have made a reservation, as far as its answer goes: a create, or a round of
    /// the queue's, which may have sent one. What the list read after it is held against (`made`).
    private struct Sending {
        /// What it is called where it is said, with `a` and with `the`: a create, the create.
        var a: String
        var the: String
        /// What it was answered, as that is said.
        var answer: String
        /// Whether nothing was made for it, as far as is known: a create answered as a reservation already
        /// there, or a round that sent no create or took none.
        var madeNothing: Bool
        /// Whether a create may have been taken, as far as its answer says.
        var mayBeTaken: Bool
        /// Whether a create met no answer.
        var silent: Bool
        /// The id of the programme a row it made is listed with, where that is known: of a round, which
        /// finds its own row by it, and whose reservation is made once. Nil for a create sent from here,
        /// which may carry a repeat: the ids a television lists a repeat's rows with were never looked at.
        var programme: String?
        /// What a recording that is new in the list and is not its own may be, as that is said.
        var notItsOwn: String
    }

    /// The list after something was sent that may have made a reservation, read once whatever was answered
    /// and after no answer, and the rows of it that are the check's own from here on.
    ///
    /// Those are the recordings whose ids the list read before did not have (`before`) and that are on the
    /// channel the reservation was sent for -- and, where what was sent says which programme a row of its
    /// own is listed with (`programme`), that carry that programme's id. Any other recording that is new
    /// was set by somebody else meanwhile, with the remote or from another device: it is not touched, the
    /// entry is left open so that somebody looks, and the check ends, its own row taken off as it does.
    ///
    /// A create answered as a reservation already there was measured to make nothing, and a round that took
    /// no create made nothing either, so no row is the check's own after one. A recording that is new then
    /// is somebody else's as well, on the channel or off it, and of the very programme as it may be: theirs
    /// for it, set a moment before, is what a television that answers "already there" is answering about.
    ///
    /// Where the list read here shows an id of the check's own rows gone to another reservation (`list`),
    /// nothing that is new in it is taken for the check's own either, and the entry is left open: a new id
    /// says that a row was made since the list before only while a television's ids do nothing but grow.
    ///
    /// An entry whose create was answered with an error and made nothing is struck out at once. One whose
    /// create was taken, or may have been, and shows nothing in the list is left open, and the check ends:
    /// something may be there that the list did not show. After silence the check ends as well: nothing is
    /// sent again, what the list showed of the create is taken off as the check ends, and where it showed
    /// nothing the entry is left open, since a television may carry out afterwards a create it never
    /// answered.
    private func made(by sending: Sending, noted entry: Int, of pick: TVPick,
                      before: Set<String>) async throws -> [TVScheduleRow] {
        let after: [TVScheduleRow]
        do {
            after = try await list()
        } catch {
            throw Stopped(what: "\(Self.told(error)) after \(sending.a) (\(sending.answer)):"
                          + " what it made is not known, and its entry is left in the ledger")
        }
        let new = after.filter { $0.type == "recording" && !before.contains($0.id) }
        let rows = sending.madeNothing ? [] : new.filter { row in
            TVScheduleRow.channel(of: row.uri).map { $0 == (pick.broadcastingType, pick.serviceID) } == true
                && (sending.programme == nil || row.eventId == sending.programme)
        }
        mine += rows.map { ($0, entry) }
        guard rows.count == new.count else {
            keptOpen.insert(entry)
            throw Stopped(what: "recordings new in the list that \(sending.the) did not make:"
                          + " \(new.count - rows.count). \(sending.notItsOwn): they are not the check's and are"
                          + " left alone; \(sending.the) (\(sending.answer)) made rows of its own: \(rows.count),"
                          + " and its entry is left in the ledger")
        }
        if rows.isEmpty, !sending.silent {
            guard !sending.mayBeTaken else {
                throw Stopped(what: "\(sending.a) (\(sending.answer)) shows nothing new in the list: its entry is"
                              + " left in the ledger")
            }
            try strike(entry)
        }
        if sending.silent {
            throw Stopped(what: "\(sending.a) met no answer, and nothing is sent again; rows it made: \(rows.count)"
                          + (rows.isEmpty ? ". The television may yet carry it out: its entry is left in the"
                              + " ledger" : ""))
        }
        return rows
    }

    /// What a flush of the check's own queue came to: what the queue said of the round, what went over the
    /// line for it, and the rows the list shows it made.
    private struct Flushed {
        var outcome: PendingQueue.Outcome
        var sent: [TVLine.Sent]
        var rows: [TVScheduleRow]
    }

    /// One waiting reservation, queued in `store` and sent by the queue's own flush with the sitting's
    /// client, once: the round the app ships. The create is the round's to send and not `create`'s, so what
    /// is kept around a create is kept around the flush, which may send one: the ledger first, then the
    /// flush, then the list, whatever the queue says of the round (`made`). What the flush sent is said
    /// first, as the line kept it: each request by its method and the kind of its answer, in order.
    ///
    /// Nothing was made, whatever is new in the list, by a flush that sent no create or took none. That it
    /// sent none the line says: no `addSchedule` went over it. What the queue says cannot say as much: a row
    /// the round passed over reads the same there whether its create was answered with something that
    /// cannot be read or its question was answered with an error code and no create followed, which a
    /// television in standby might do: the one that was asked answered the question. That a create it sent
    /// was not taken is what the queue says shows (`tookNoCreate`): one answered as held already, which was
    /// measured to make nothing, or turned down with a code. A recording that is new then is somebody else's,
    /// on the pick's own station and of the pick's own programme as well. Otherwise a create may have been
    /// taken, and a row of the check's own carries the pick's programme: the round finds its row by that id,
    /// and a television listed a reservation made once with the id it was sent. Silence that a create may
    /// have met is the round's stop for it. The question before the create is the round's own.
    private func flush(_ waiting: PendingReservation, of pick: TVPick, repeating repeatType: String,
                       through store: GuideStore, _ name: String) async throws -> Flushed {
        var listed = last
        if listed == nil { listed = try await list() }
        let before = Set((listed ?? []).map(\.id))
        do { try await store.queue(waiting) } catch { throw Stopped(what: "the check's own queue cannot be written") }
        let entry = try note(pick, repeating: repeatType)
        let from = await line.sent.count
        let outcome = await PendingQueue.flush(client: client, store: store, now: now())
        let sent = Array(await line.sent.dropFirst(from))
        say("\(name) sent: \(sent.isEmpty ? "nothing" : sent.map(\.said).joined(separator: ", "))")
        let answer = Self.said(ofARound: outcome)
        say("\(name): \(answer)")
        let noCreate = Self.tookNoCreate(outcome) || !sent.contains { $0.method == "addSchedule" }
        let sending = Sending(a: name, the: name, answer: answer, madeNothing: noCreate, mayBeTaken: !noCreate,
                              silent: outcome.stopped == .silent(afterSending: true),
                              programme: String(pick.eventID), notItsOwn: "They are on another channel than it was"
                                  + " sent for or of another programme, or it took no create and made nothing")
        let rows = try await made(by: sending, noted: entry, of: pick, before: before)
        say("\(name): rows made: \(rows.count)")
        return Flushed(outcome: outcome, sent: sent, rows: rows)
    }

    /// Takes off what the check has made and not yet seen gone: each row as it was last read, each delete
    /// sent once, and then the list, read once, to see them gone. An entry is struck out only when every
    /// delete sent for it was answered without an error and none of its rows is listed any more: a delete
    /// the television refused is of a row it no longer has under that number, which may be there under
    /// another. And nothing at all is struck out while the list holds a recording it did not have when the
    /// check began: a television may list again, under a new number, what it has just answered a delete of,
    /// and that cannot be told from a recording somebody set meanwhile. It is left alone, and somebody
    /// looks. Anything else stays in the ledger and is thrown; nothing is tried a second time.
    private func takeOff() async throws {
        let taking = mine
        mine = []
        guard !taking.isEmpty else { return }
        var unanswered: [Int] = []
        for held in taking {
            do {
                try await client.deleteSchedule(held.row)
            } catch {
                say("  a delete: \(Self.said(error))")
                unanswered.append(held.entry)
            }
            await watched()
        }
        let after: [TVScheduleRow]
        do {
            after = try await list()
        } catch {
            throw Stopped(what: "\(Self.told(error)) after the deletes: whether they took is not known,"
                          + " and their entries are left in the ledger")
        }
        let left = taking.filter { held in after.contains { $0.id == held.row.id } }
        let before = Set((found ?? []).map(\.id))
        let new = after.filter { $0.type == "recording" && !before.contains($0.id) }
        let open = Set(unanswered + left.map(\.entry)).union(keptOpen)
        if new.isEmpty {
            for entry in Set(taking.map(\.entry)) where !open.contains(entry) { try strike(entry) }
        }
        guard left.isEmpty, unanswered.isEmpty, new.isEmpty else {
            throw Stopped(what: "deletes that were not answered as taken: \(unanswered.count); rows the check made"
                          + " that are still listed after their delete: \(left.count); recordings listed that"
                          + " were not there before the check: \(new.count). "
                          + (new.isEmpty ? "Their entries are left in the ledger"
                              : "Nothing is struck out while one of those is listed: the entries of everything"
                              + " taken off are left in the ledger"))
        }
    }

    /// The question and the create for each of two at one time, then the question for a third, which is
    /// made when every row that question names is one of the two; then what each of them reads as, and all
    /// of them taken off.
    private func arrange(_ name: String, _ three: Three, beside reminder: TVScheduleRow?) async throws {
        var roles: [String: String] = [:]
        for (role, programme) in [("the first", three.a), ("the second", three.b)] {
            let leave = try await leave(for: body(programme.pick, on: programme.station), "\(name), \(role): ")
            let created = try await create(leave, of: programme.pick)
            say("\(name), \(role): \(created.answer); rows made: \(created.rows.count)")
            guard created.taken, created.rows.count == 1 else { throw Stopped(what: "\(role) did not make one row") }
            roles[created.rows[0].id] = role
        }
        let third = try body(three.c.pick, on: three.c.station)
        let asked = try await ask("getConflictScheduleList") { try await question(third) }
        let who = asked.named.map { row in
            roles[row.id] ?? (row.id == reminder?.id ? "the viewing reservation" : "another \(row.type)")
        }
        say("\(name), rows the question for the third names: \(asked.named.count)"
            + (who.isEmpty ? "" : " (\(who.joined(separator: ", ")))"))
        if let leave = asked.leave {
            if !asked.named.isEmpty { say("\(name): every row named is the check's own, so the third is made") }
            let created = try await create(leave, of: three.c.pick)
            say("\(name), the third: \(created.answer); rows made: \(created.rows.count)")
            for row in created.rows { roles[row.id] = "the third" }
        } else {
            say("\(name): a row that is not the check's own is named, so the third is not made")
        }
        let reads = (last ?? []).compactMap { row -> String? in
            let role = roles[row.id] ?? (row.id == reminder?.id ? "the viewing reservation" : nil)
            return role.map { "\($0) \(row.overlapStatus ?? "with no overlap status")" }
        }
        say("\(name), with them in place: \(reads.sorted().joined(separator: ", "))")
        try await takeOff()
    }

    // MARK: - what is chosen, and what is said

    /// A reservation of `pick` as the app asks for one, under the sitting's title.
    private static func request(_ pick: TVPick, repeating code: String = "1") -> ReservationRequest {
        ReservationRequest(title: title, start: pick.start, durationSec: pick.durationSec, repeatCode: code,
                           broadcastingType: pick.broadcastingType, serviceID: pick.serviceID,
                           qualityCode: Codes.quality["DR"] ?? 100, eventID: pick.eventID)
    }

    /// A reservation of `pick` on `station` as the app writes one, under the sitting's title.
    private func body(_ pick: TVPick, on station: TVStation, repeating code: String = "1") throws -> TVReservationBody {
        guard let body = TVReservationBody(Self.request(pick, repeating: code), on: station) else {
            throw Refused(why: "the repeat \(code) is not one a television is sent for the programme chosen")
        }
        return body
    }

    /// The first programme among the picks, by its start, that suits, has a station among `stations` and a
    /// slot the television has nothing in.
    private func choose(on stations: [TVStation], in listed: [TVScheduleRow], everyDay: Bool = false,
                        where suits: (TVPick) -> Bool = { _ in true }) throws -> (TVPick, TVStation) {
        let at = now()
        let inOrder = picks.programmes.sorted { ($0.start, $0.serviceID) < ($1.start, $1.serviceID) }
        for pick in inOrder where suits(pick) {
            let station = stations.first {
                $0.broadcastingType == pick.broadcastingType && $0.serviceID == pick.serviceID
            }
            guard let station,
                  Self.isFree(from: pick.start, to: pick.end, in: listed, everyDay: everyDay, now: at) else { continue }
            return (pick, station)
        }
        throw Refused(why: "no programme among the picks has a station on the television and an empty slot")
    }

    /// The viewing reservation of the sitting, as the list has it: the one reminder that starts within a
    /// minute of the start the owner named. Within a minute and not to the second: a television lists a
    /// reminder's start a second before its programme's. With none named, none found or more than one, the
    /// check does not run. It is never the newest in the list, or one found by its title: a check goes on to
    /// reserve the programme of whichever row this is, and a household has viewing reservations of its own.
    private func theReminder(in listed: [TVScheduleRow]) throws -> TVScheduleRow {
        guard let named = reminderAt else {
            throw Refused(why: "the sitting was not told which viewing reservation is its own: its start is"
                          + " given beside the command")
        }
        let near = listed.filter { row in
            row.type == "reminder"
                && RecorderTime.parse(row.startDateTime).map { abs($0.timeIntervalSince(named)) <= 60 } == true
        }
        guard near.count == 1 else {
            throw Refused(why: "viewing reservations listed that start within a minute of the start that was"
                          + " named: \(near.count), where one is looked for")
        }
        return near[0]
    }

    /// The programme of a viewing reservation among the picks: on its channel, with its programme id.
    private func programme(of reminder: TVScheduleRow) throws -> TVPick {
        let pick = picks.programmes.first { pick in
            TVScheduleRow.channel(of: reminder.uri).map { $0 == (pick.broadcastingType, pick.serviceID) } == true
                && reminder.eventId == String(pick.eventID)
        }
        guard let pick else { throw Refused(why: "the viewing reservation's programme is not among the picks") }
        return pick
    }

    private struct Three {
        var a, b, c: (pick: TVPick, station: TVStation)
    }

    /// Three terrestrial programmes on three stations: two that start together, and a third that overlaps
    /// them in part, starting later than the two or earlier. The first such by the start of the two, whose
    /// slot -- from the first start to the last end -- is empty. Beside `reminder`: both of the two overlap
    /// it, none of the three is on its station, and the slot is empty but for it.
    private func three(startingLater: Bool, beside reminder: TVScheduleRow?, on stations: [TVStation],
                       in listed: [TVScheduleRow]) -> Three? {
        let at = now()
        let others = listed.filter { $0.id != reminder?.id }
        let apart = reminder.flatMap { TVScheduleRow.channel(of: $0.uri) }?.serviceID
        let span = reminder.flatMap { row in
            RecorderTime.parse(row.startDateTime).map { ($0, $0.addingTimeInterval(TimeInterval(row.durationSec))) }
        }
        let programmes = picks.programmes.compactMap { pick -> (pick: TVPick, station: TVStation)? in
            guard pick.broadcastingType == Self.terrestrial, pick.serviceID != apart else { return nil }
            return stations.first { $0.serviceID == pick.serviceID }.map { (pick, $0) }
        }.sorted { ($0.pick.start, $0.pick.serviceID) < ($1.pick.start, $1.pick.serviceID) }
        func beside(_ pick: TVPick) -> Bool { span.map { pick.start < $0.1 && pick.end > $0.0 } ?? true }

        for (index, a) in programmes.enumerated() where beside(a.pick) {
            for b in programmes[(index + 1)...] {
                guard b.pick.start == a.pick.start else { break }
                guard b.pick.serviceID != a.pick.serviceID, beside(b.pick) else { continue }
                let c = programmes.first { c in
                    guard c.pick.serviceID != a.pick.serviceID, c.pick.serviceID != b.pick.serviceID,
                          startingLater
                            ? a.pick.start < c.pick.start && c.pick.start < min(a.pick.end, b.pick.end)
                            : c.pick.start < a.pick.start && a.pick.start < c.pick.end else { return false }
                    let from = min(a.pick.start, c.pick.start), to = max(a.pick.end, b.pick.end, c.pick.end)
                    return Self.isFree(from: from, to: to, in: others, everyDay: false, now: at)
                }
                if let c { return Three(a: a, b: b, c: c) }
            }
        }
        return nil
    }

    /// Whether a reservation from `start` to `end` would have the television's list to itself: twenty hours
    /// or more ahead of `now`, and no row of `listed` within three hours either side of it. `everyDay` for
    /// a repeat: no row at that time of day, on whatever day it is listed. A listed row that repeats is held
    /// to stand at its time of day on every day whichever is asked: the list shows one start of it.
    static func isFree(from start: Date, to end: Date, in listed: [TVScheduleRow], everyDay: Bool, now: Date) -> Bool {
        guard start >= now.addingTimeInterval(ahead) else { return false }
        let from = start.addingTimeInterval(-margin), length = end.timeIntervalSince(start) + 2 * margin
        return listed.allSatisfy { row in
            guard let begins = RecorderTime.parse(row.startDateTime) else { return false }
            let offset = begins.timeIntervalSince(from), lasts = TimeInterval(max(row.durationSec, 1))
            guard everyDay || row.repeatType != "1" else { return offset >= length || offset + lasts <= 0 }
            let day: TimeInterval = 86_400
            let intoTheDay = offset - (offset / day).rounded(.down) * day
            return intoTheDay >= length && intoTheDay + lasts <= day
        }
    }

    /// The fields of a row that was made, each held against what was sent: by their names, never their
    /// values. The uri byte for byte, the start as text. And whether the title read back is the one that was
    /// sent with its half-width spaces made full-width. A no is a television that lists a reservation under
    /// a title of its own for the programme, which is what a real one answered the sitting's creates with:
    /// the title itself is never said.
    static func held(_ row: TVScheduleRow, against body: TVReservationBody) -> String {
        let fields: [(String, Bool)] = [
            ("uri", row.uri.utf8.elementsEqual(body.uri.utf8)),
            ("startDateTime", row.startDateTime == body.startDateTime),
            ("durationSec", row.durationSec == body.durationSec), ("eventId", row.eventId == body.eventId),
            ("repeatType", row.repeatType == body.repeatType), ("type", row.type == "recording"),
            ("quality", row.quality == "DR"),
        ]
        let other = fields.filter { !$0.1 }.map(\.0)
        let widened = body.title.replacingOccurrences(of: " ", with: "\u{3000}")
        let title = row.title.map { $0.unicodeScalars.elementsEqual(widened.unicodeScalars) } == true
        return (other.isEmpty ? "every field as sent, in DR" : "not as sent: \(other.joined(separator: ", "))")
            + "; its title is the one sent with its spaces widened: \(title ? "yes" : "no")"
    }

    /// How many rows of each type a list has for a programme on its channel.
    private static func types(of pick: TVPick, in listed: [TVScheduleRow]) -> String {
        let rows = listed.filter { row in
            row.eventId == String(pick.eventID)
                && TVScheduleRow.channel(of: row.uri).map { $0 == (pick.broadcastingType, pick.serviceID) } == true
        }
        let counted = Dictionary(grouping: rows, by: \.type).map { "\($0.value.count) \($0.key)" }.sorted()
        return counted.isEmpty ? "none" : counted.joined(separator: ", ")
    }

    /// A weekday and a time of day, in Japan: all of a start that is said.
    static func when(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = RecorderTime.timeZone
        formatter.dateFormat = "EEEE HH:mm:ss"
        return formatter.string(from: date)
    }

    private static func when(_ row: TVScheduleRow) -> String {
        RecorderTime.parse(row.startDateTime).map(when) ?? "a start that is no time"
    }

    /// A create that was taken, with the number its answer said. Nought is all a television has been seen
    /// to say, so any other is something learnt, and it is said as it came.
    static func taken(_ annotation: Int?) -> String {
        "taken, " + (annotation.map { "annotation \($0)" } ?? "with no annotation")
    }

    /// An error by its kind and its code: what the television answered, and nothing of where it is.
    static func said(_ error: any Error) -> String {
        switch error as? ScalarError {
        case .transport: "no answer"
        case .badAddress: "an address nothing can be sent to"
        case .http(let status, _): "HTTP \(status)"
        case .rpc(_, _, let code, _): "error \(code)"
        case .unreadable: "an answer that cannot be read"
        case .notATelevision: "not a television"
        case .notRegistered: "nothing registered to send it with"
        case .fault(_, let code): "a refusal, UPnP error \(code)"
        case nil: "an error that is not the television's"
        }
    }

    /// What the queue said of a round of sending, by its counts and its stop. Never a reason as the round
    /// wrote it on a row, nor what the device said of the rows it made: those are sentences for the app's
    /// reader, and name the household's reservations by their titles. A reason is said by its kind.
    static func said(ofARound outcome: PendingQueue.Outcome) -> String {
        let reasons = outcome.refused.map { kind(ofAReason: $0.problem).said }.joined(separator: "; ")
        let stop: String
        switch outcome.stopped {
        case nil: stop = "not stopped"
        case .silent(let afterSending)?:
            stop = "stopped by silence, " + (afterSending ? "at a create or after it" : "before a create")
        case .needsPairing?: stop = "stopped: the registration is wanted again"
        case .cannotRecord?: stop = "stopped: no disk to record to"
        case .saysNothing?: stop = "stopped: answers that say nothing"
        case .notKnownThere?: stop = "stopped: not known whether the row is there"
        case .letGo?: stop = "stopped: the client was retired, its device let go of"
        }
        return "sent \(outcome.sent.count), found there already \(outcome.alreadyThere.count), held with a reason"
            + " \(outcome.refused.count)" + (reasons.isEmpty ? "" : " (\(reasons))")
            + ", passed over \(outcome.deferred.count), dropped as over \(outcome.expired.count), held from before"
            + " \(outcome.held.count), said of what was made \(outcome.remarks.count); \(stop)"
    }

    /// A reason the round wrote on a row, by its kind, and whether a row held for it is one no create was
    /// taken for. The one reason that says a create was taken is the one for a create answered as taken
    /// whose reservation the list does not have. A repeat held because the television has its programme
    /// reserved once, or with a repeat that takes in fewer days, had no create taken: either none was sent,
    /// or it was answered as held already, which was measured to make nothing. A reason not known here says
    /// neither.
    private static func kind(ofAReason reason: String?) -> (said: String, noCreateTaken: Bool) {
        guard let reason else { return ("no reason", false) }
        if reason.hasPrefix(ScalarClient.wouldStop) { return ("it would stop another from recording", true) }
        if let code = ScalarClient.refusals.first(where: { $0.value == reason })?.key {
            return ("turned down with error \(code)", true)
        }
        switch reason {
        case ScalarClient.stationNotListed: return ("its station is not in the television's list", true)
        case ScalarClient.saidThereNotListed: return ("answered as there already, and not in the list", true)
        case ScalarClient.acceptedNotListed: return ("answered as taken, and not in the list", false)
        case ScalarClient.needsAProgramme, ScalarClient.repeatNotTaken: return ("not one a television is sent", true)
        case ScalarClient.reservedOnceOnly:
            return ("a repeat of a programme the television has reserved once", true)
        case ScalarClient.reservedOnFewerDays:
            return ("a repeat of a programme the television has reserved on fewer days", true)
        default: return ("a reason of another kind", false)
        }
    }

    /// Whether what the queue said of a round shows that no create of it was taken: the reservation found on
    /// the television already, or held with a reason that says so; or the round stopped where none had gone
    /// out, for the disk or for silence before one. Anything else does not say, and is not taken for a no:
    /// a round passes a row over for a create whose answer it could not read, as it does for a question it
    /// could not, and which of the two it was only the line says (`flush`); and a stop for the registration,
    /// or for answers that say nothing, does not say where it came. A round stops as saying nothing, its row
    /// passed over or not, at its opening and at a question as well as where the list after a create it had
    /// taken could not be read: so that stop is never a no.
    static func tookNoCreate(_ outcome: PendingQueue.Outcome) -> Bool {
        guard outcome.sent.isEmpty, outcome.deferred.isEmpty else { return false }
        guard outcome.refused.isEmpty else {
            return outcome.refused.allSatisfy { kind(ofAReason: $0.problem).noCreateTaken }
        }
        if !outcome.alreadyThere.isEmpty { return true }
        switch outcome.stopped {
        case .cannotRecord?, .silent(afterSending: false)?: return true
        default: return false
        }
    }

    /// What answers at an address, by its kind alone. A television's model is not said: which one a
    /// household has is no more a check's to print than what it records.
    static func said(ofWhatAnswers presence: TVPresence) -> String {
        switch presence {
        case .nothing: "nothing"
        case .notATelevision: "something that is not a television"
        case .standby: "a television, in standby"
        case .on: "a television, on"
        }
    }

    /// What kept a recorder's guide from being read, by its kind alone: no answer, something that is not a
    /// recorder, an address nothing can be sent to, or an answer that could not be read. Never the error as
    /// it came, whose text has the address in it.
    static func said(ofTheRecorder error: any Error) -> String {
        if case .notARecorder? = error as? RecorderError { return "not a recorder" }
        switch (error as? any DeviceError)?.failure {
        case .silent?: return "no answer"
        case .badAddress?: return "an address nothing can be sent to"
        default: return "an answer that could not be read"
        }
    }

    /// What a check threw, in the words it was thrown with.
    private static func told(_ error: any Error) -> String {
        (error as? Refused)?.why ?? (error as? Stopped)?.what ?? said(error)
    }

    // MARK: - the ledger

    private func ledger() throws -> TVLedger {
        do { return try TVLedger.read(ledgerFile) } catch { throw Stopped(what: "the ledger cannot be read") }
    }

    /// The ledger, when it is this sitting's. One begun more than a day ago is not: it is thrown as what
    /// stops the sitting, with nothing sent. Taken up again, its count would be of another day's list and
    /// its entries of what another sitting made.
    private func ledgerOfTheSitting() throws -> TVLedger {
        let ledger = try ledger()
        if let begun = ledger.begun, now().timeIntervalSince(begun) > Self.longestSitting {
            throw Stopped(what: "the ledger was begun more than a day ago, and has entries not struck out:"
                          + " \(ledger.open). It is another sitting's: a sitting writes in a file of its own,"
                          + " one that is not there before its first check")
        }
        return ledger
    }

    /// Reads the ledger, changes it and writes it back. A change that throws writes nothing.
    private func change<T>(_ change: (inout TVLedger) throws -> T) throws -> T {
        var ledger = try ledger()
        let result = try change(&ledger)
        do { try ledger.write(to: ledgerFile) } catch { throw Stopped(what: "the ledger cannot be written") }
        return result
    }

    /// Writes down what is about to be made, before it is sent: a ledger that cannot be written ends the
    /// check with nothing sent. The first entry of a sitting has the list's counts written beside it, and
    /// the time.
    private func note(_ pick: TVPick, repeating repeatType: String) throws -> Int {
        let counts = last.map { TVLedger.Counts($0) }, at = now()
        let entry = TVLedger.Entry(broadcastingType: pick.broadcastingType, serviceID: pick.serviceID,
                                   eventID: pick.eventID, start: pick.start, durationSec: pick.durationSec,
                                   repeatType: repeatType)
        let place = try change { ledger in
            if ledger.before == nil { ledger.before = counts }
            if ledger.begun == nil { ledger.begun = at }
            ledger.entries.append(entry)
            return ledger.entries.count - 1
        }
        noted[place] = entry
        return place
    }

    /// Strikes out an entry the check under way wrote down, while it is in the file as it was written: at
    /// its place, and not yet struck out. The file is read and written with no lock, and an entry is known
    /// by its place in it. So a file taken away or written over meanwhile -- by hand, or by a second command
    /// run at the same moment -- is not the ledger this check wrote in: going by the place alone would
    /// strike out an entry that is somebody else's, and would stop the process where the place is gone, in
    /// the middle of a check, with what it had not yet taken off left on the television.
    private func strike(_ entry: Int) throws {
        try change { ledger in
            guard ledger.entries.indices.contains(entry), ledger.entries[entry] == noted[entry] else {
                throw Stopped(what: "the ledger is not the one this check wrote in: an entry it wrote down is not"
                              + " there as it was written, and nothing is struck out")
            }
            ledger.entries[entry].struck = true
        }
    }
}

// MARK: - the sitting that changes a reservation

/// The checks with which the request that changes a reservation the television holds meets a real one, the
/// owner watching: `addSchedule` in the version that takes the list's id, sent by the app's own client with the
/// row as the list gave it and a new repeat (`ScalarClient.changeSchedule`). Run by `LiveTVTests` against the
/// real television and, before that, against the invented one by `TVSittingTests`, by the same code.
///
/// Every rule of a check that makes something holds for them, and three more:
///
/// - **A change writes nothing in the ledger.** It makes nothing new. A row a check made keeps the entry its
///   create wrote, which finds the row by its start, and a change keeps the start: a change after which the
///   list has the row under another start ends the check. The owner's own reservation has no entry at all.
/// - **A change is sent to no row but the check's own**, and to one more: the reservation the owner made with
///   the remote for the sitting and named by its start, which is changed and changed back, never deleted, and
///   left as it was found or the check fails saying so.
/// - **After a change the list is read once, whatever the answer and after none**, and a recording new in it
///   ends the check: it may be somebody else's, or the changed row under a new id, so it is left alone, every
///   entry of the check left open until somebody has looked at the television's own list. After silence
///   nothing is sent again, and a row of the check's own is taken off as the check ends.
extension TVSitting {
    /// What a change came to: the error it was answered with, or none and then the number its answer said;
    /// and the row the list read after it has under the row's id.
    private struct Changed {
        var failure: (any Error)?
        var annotation: Int?
        var row: TVScheduleRow?

        var taken: Bool { failure == nil }
        var answer: String { failure.map(TVSitting.said(_:)) ?? TVSitting.taken(annotation) }
    }

    /// One change of `row`'s repeat to `repeatType`, the television's spelling of one, sent once by the
    /// sitting's own client with the row as it is handed in, and then the list, read once whatever the answer
    /// and after none. What it came to is said under `label`, with what the list then shows of the row
    /// (`readBack`). The check ends here on a list it cannot account for: a recording new in it; nothing under
    /// the row's id; the row under another start, which its entry would not find it by. And after silence.
    private func change(_ row: TVScheduleRow, to repeatType: String, _ label: String) async throws -> Changed {
        var listed = last
        if listed == nil { listed = try await list() }
        let before = Set((listed ?? []).map(\.id))
        var failure: (any Error)?
        var annotation: Int?
        do { annotation = try await client.changeSchedule(row, repeatType: repeatType) } catch { failure = error }
        await watched()
        let answer = failure.map(Self.said(_:)) ?? Self.taken(annotation)
        let after: [TVScheduleRow]
        do {
            after = try await list()
        } catch {
            throw Stopped(what: "\(Self.told(error)) after a change (\(answer)): what it did is not known")
        }
        let read = after.first { $0.id == row.id }
        say(label + answer + "; " + Self.readBack(read, of: row, in: after))
        let new = after.filter { $0.type == "recording" && !before.contains($0.id) }
        let silent = (failure as? ScalarError)?.failure == .silent
        guard new.isEmpty else {
            keptOpen.formUnion(mine.map(\.entry))
            throw Stopped(what: "recordings new in the list after a change\(silent ? " that met no answer" : ""):"
                          + " \(new.count). They may be somebody else's, or the changed row under a new id: they are"
                          + " left alone, and the check's entries are left in the ledger. Look at the television's"
                          + " own list")
        }
        if silent {
            throw Stopped(what: "a change met no answer, and nothing is sent again")
        }
        guard let read else { throw Stopped(what: "the list after a change has nothing under the row's id") }
        guard read.startDateTime == row.startDateTime else {
            throw Stopped(what: "the list after a change has the row under another start")
        }
        return Changed(failure: failure, annotation: annotation, row: read)
    }

    /// What the list read after a change shows of `row`, the row as it was sent, by yes and no and never by
    /// value but for the repeat: how many recordings it has on the row's channel, of its programme and at its
    /// start, where a change that made a second row would show two; whether the row under its id is still it
    /// (`TVScheduleRow.isStill`); the repeat read back; and whether its uri, start, length, programme and
    /// title are as they were sent, the title held scalar for scalar and never said.
    static func readBack(_ read: TVScheduleRow?, of row: TVScheduleRow, in listed: [TVScheduleRow]) -> String {
        let rows = listed.filter { other in
            other.type == "recording" && other.uri.utf8.elementsEqual(row.uri.utf8) && other.eventId == row.eventId
                && other.startDateTime == row.startDateTime
        }
        let counted = "rows of the programme at its start: \(rows.count)"
        guard let read else { return counted + "; nothing listed under its id" }
        func yes(_ value: Bool) -> String { value ? "yes" : "no" }
        let title = (read.title ?? "").unicodeScalars.elementsEqual((row.title ?? "").unicodeScalars)
        return counted + "; its id kept: \(yes(row.isStill(read)));"
            + " repeatType read back: \(read.repeatType ?? "none");"
            + " as before: uri \(yes(read.uri.utf8.elementsEqual(row.uri.utf8)))"
            + ", start \(yes(read.startDateTime == row.startDateTime))"
            + ", length \(yes(read.durationSec == row.durationSec))"
            + ", programme \(yes(read.eventId == row.eventId)), title \(yes(title))"
    }

    /// A change in place, by the request the app is to send. One reservation of a weekday's programme from
    /// four in the morning is made once, in a slot nothing is listed at on any day, as `theRepeats` chooses
    /// one. It is changed one request at a time, each read back: to its own weekday's code; to the same again,
    /// the same request a second time; by its name; daily, which is left on the television for `look` seconds
    /// while the owner reads how its own list words it; Monday to Friday; Monday to Saturday; to the next
    /// weekday's code, with which a create for another day's programme was refused; and back to once. Each is
    /// sent with the row as the list last gave it, its title the television's own.
    ///
    /// Where the first change is refused, the request the app is to send is not taken as it stands. Two more
    /// follow, each read back, to say what would be: the same change with the title the create was sent with,
    /// and with none. The rest is not run, the row is taken off and the check fails: what the app sends is to
    /// be decided from what was seen before anything is written on it. A refusal is the television's own
    /// error. Any other answer -- one that cannot be read, an HTTP status -- may come from a change that was
    /// carried out all the same: the check ends there with no other change sent, and the row is taken off.
    ///
    /// Then the row is taken off, and the change is sent once more for the row just deleted, by the path a
    /// create goes, since it may make what a create would (`changeOfARowGone`). A television that refuses it
    /// and lists nothing new has made nothing, and its entry is struck out. A row it lists instead is the
    /// check's own: it is taken off as the check ends, and the check fails.
    func aChangeInPlace() async throws {
        try await making {
            let listed = try await list()
            let stations = try await stations(of: Self.terrestrial)
            let (pick, station) = try choose(on: stations, in: listed, everyDay: true) {
                TVReservationBody.repeatType(for: "w15", start: $0.start) != nil
            }
            let own = (1...7).first { TVReservationBody.repeatType(for: "w\($0)", start: pick.start) != nil }
            guard let own else { throw Refused(why: "the programme chosen has no weekday code") }
            say("the programme: \(Self.when(pick.start))")
            let body = try body(pick, on: station)
            let created = try await create(leave(for: body, "the create: "), of: pick)
            say("the create: \(created.answer); rows made: \(created.rows.count)")
            for row in created.rows { say("the row read back: \(Self.held(row, against: body))") }
            guard created.taken, created.rows.count == 1 else { throw Stopped(what: "the create did not make one row") }

            let weekly = "w\(own)"
            let first = try await change(created.rows[0], to: weekly, "change 1, \(weekly): ")
            var row = first.row ?? created.rows[0]
            guard first.taken else {
                guard case .rpc? = first.failure as? ScalarError else {
                    throw Stopped(what: "the first change: \(first.answer)")
                }
                var retitled = row
                retitled.title = Self.title
                _ = try await change(retitled, to: weekly, "the same with the title the create was sent with: ")
                retitled.title = ""
                _ = try await change(retitled, to: weekly, "the same with no title: ")
                throw Stopped(what: "the first change was refused: the same was sent with the title the create was"
                              + " sent with and with none, and the rest of the check was not run")
            }
            for (index, code) in [weekly, "title", "d", "w15", "w16", "w\(own % 7 + 1)", "1"].enumerated() {
                let changed = try await change(row, to: code, "change \(index + 2), \(code): ")
                row = changed.row ?? row
                if code == "d", changed.taken, look > 0 {
                    say("  on the television's own list for \(Int(look)) seconds: how is its repeat worded?")
                    try await Task.sleep(nanoseconds: UInt64(look * 1_000_000_000))
                }
            }
            try await takeOff()

            let gone = try await changeOfARowGone(row, of: pick, on: station)
            say("the change of the deleted row: \(gone.answer); rows made: \(gone.rows.count)")
            try await takeOff()
            guard gone.rows.isEmpty else { throw Stopped(what: "the change of a deleted row made a row") }
        }
    }

    /// The change of a row the check has just deleted, sent once by the path a create goes, since it may make
    /// what a create would: leave from the question first, then the ledger, the request and the list, with
    /// its answer read as a create's is (`made`). It asks for once, so that whatever it might make records
    /// once; and what it might make is listed on the row's channel, for its programme, at its start, which is
    /// what the entry written for it is.
    private func changeOfARowGone(_ row: TVScheduleRow, of pick: TVPick,
                                  on station: TVStation) async throws -> Created {
        let leave = try await leave(for: body(pick, on: station), "the change of the deleted row: ")
        var listed = last
        if listed == nil { listed = try await list() }
        let before = Set((listed ?? []).map(\.id))
        let entry = try note(pick, repeating: leave.body.repeatType)
        var failure: (any Error)?
        var annotation: Int?
        do {
            annotation = try await client.changeSchedule(row, repeatType: leave.body.repeatType)
        } catch {
            failure = error
        }
        await watched()
        let kind = (failure as? ScalarError)?.failure
        let sending = Sending(a: "a change of a deleted row", the: "the change of the deleted row",
                              answer: failure.map(Self.said(_:)) ?? Self.taken(annotation),
                              madeNothing: kind == .alreadyThere, mayBeTaken: failure == nil, silent: kind == .silent,
                              programme: nil, notItsOwn: "They are on another channel than it was sent for, or it"
                                  + " was answered as already there and made nothing")
        let rows = try await made(by: sending, noted: entry, of: pick, before: before)
        return Created(failure: failure, annotation: annotation, rows: rows)
    }

    /// The reservation the owner made with the remote for the sitting, changed and changed back: whether one
    /// the app never made, its fields as the television wrote them, takes the app's change, and, for one made
    /// by its times, whether a change with no programme id is taken in place. `named` is its start, and
    /// `other` the start of the second the owner made, where there are two (`theOwnersRow`).
    ///
    /// It says whether the row has a programme id, and its repeat. It changes it to its own weekday's code --
    /// daily, for one that starts before four in the morning, which goes by no weekday -- and reads it back;
    /// leaves it so for `look` seconds while the owner looks at the television's own list; and changes it back
    /// to once and reads it back. Not by its name: that is not offered for a reservation made by its times. It
    /// is never deleted, and is to read as it began: otherwise the check fails, saying which repeat it reads
    /// with. A change that ends the check on the way may leave it on the new repeat, and the check then says
    /// which repeat the list last read it with, for the owner to set it back with the remote. A row that does
    /// not record once is not changed: the owner was asked for one that does, and a change to its own repeat
    /// would measure nothing.
    func aChangeOfARowMadeWithTheRemote(startingAt named: Date?, alsoNamed other: Date?) async throws {
        guard let named else {
            throw Refused(why: "the sitting was not told which reservation the owner made: its start is given beside"
                          + " the command")
        }
        try await making {
            let listed = try await list()
            let row = try theOwnersRow(startingAt: named, alsoNamed: other, in: listed)
            say("the owner's reservation: \(Self.when(row)); a programme id: \(row.eventId == nil ? "no" : "yes");"
                + " repeatType \(row.repeatType ?? "none")")
            guard row.repeatType == "1", let start = RecorderTime.parse(row.startDateTime) else {
                throw Refused(why: "the owner's reservation does not record once, and is not changed")
            }
            let code = (1...7).map { "w\($0)" }.first { TVReservationBody.repeatType(for: $0, start: start) != nil }
                ?? "d"
            func setBack(_ stopped: Stopped) -> Stopped {
                let read = last?.first { $0.id == row.id }
                let how = read.map { "was last read with repeatType \($0.repeatType ?? "none")" }
                    ?? "is not in the list as it was last read"
                return Stopped(what: stopped.what + "; the owner's reservation \(how): it is to be set back with the"
                               + " remote")
            }
            let changed: Changed
            do {
                changed = try await change(row, to: code, "the change to \(code): ")
            } catch let stopped as Stopped {
                throw setBack(stopped)
            }
            if changed.taken, look > 0 {
                say("  on the television's own list for \(Int(look)) seconds: how is its repeat worded?")
                try await Task.sleep(nanoseconds: UInt64(look * 1_000_000_000))
            }
            if let read = changed.row, read.repeatType != "1" {
                do {
                    _ = try await change(read, to: "1", "the change back to 1: ")
                } catch let stopped as Stopped {
                    throw setBack(stopped)
                }
            }
            let afterwards = last?.first { $0.id == row.id }
            guard let afterwards, Self.otherwise(afterwards, than: row).isEmpty else {
                let fields = afterwards.map { ", and otherwise in: " + Self.otherwise($0, than: row) } ?? ""
                throw Stopped(what: "the owner's reservation does not read as it began: it reads with repeatType"
                              + " \(afterwards?.repeatType ?? "none")\(fields). It is to be set back with the remote")
            }
        }
    }

    /// The names of the fields in which `read` is not `row`, each held as it came: the texts scalar for
    /// scalar, two spellings of one title being equal as strings and not the same bytes. Empty for none.
    private static func otherwise(_ read: TVScheduleRow, than row: TVScheduleRow) -> String {
        let fields: [(String, Bool)] = [
            ("id", read.id == row.id), ("type", read.type == row.type),
            ("uri", read.uri.utf8.elementsEqual(row.uri.utf8)),
            ("startDateTime", read.startDateTime == row.startDateTime),
            ("durationSec", read.durationSec == row.durationSec),
            ("title", read.title.map { Array($0.unicodeScalars) } == row.title.map { Array($0.unicodeScalars) }),
            ("channelName", read.channelName.map { Array($0.unicodeScalars) }
                == row.channelName.map { Array($0.unicodeScalars) }),
            ("repeatType", read.repeatType == row.repeatType),
            ("overlapStatus", read.overlapStatus == row.overlapStatus),
            ("recordingStatus", read.recordingStatus == row.recordingStatus), ("quality", read.quality == row.quality),
            ("eventId", read.eventId == row.eventId),
        ]
        return fields.filter { !$0.1 }.map(\.0).joined(separator: ", ")
    }

    /// The owner's reservation, as the list has it: the one recording that starts within a minute of the
    /// start named; the newest recording in the list by the number in its id, since a television's ids only
    /// grow and the owner made it last -- or, where the owner named two, the two newest are the two named; and
    /// nothing else in the list at its time of day on any day, twenty hours or more ahead (`isFree`), so that
    /// a weekly repeat put on it for a while costs nobody a recording. Otherwise the check does not run, with
    /// nothing sent but the reads: it is never a row found by its title, or one a check picks for itself, and
    /// it is somebody's reservation.
    private func theOwnersRow(startingAt named: Date, alsoNamed other: Date?,
                              in listed: [TVScheduleRow]) throws -> TVScheduleRow {
        let recordings = listed.filter { $0.type == "recording" }
        func near(_ start: Date) -> [TVScheduleRow] {
            recordings.filter { row in
                RecorderTime.parse(row.startDateTime).map { abs($0.timeIntervalSince(start)) <= 60 } == true
            }
        }
        let found = near(named)
        guard found.count == 1 else {
            throw Refused(why: "recordings listed that start within a minute of the start that was named:"
                          + " \(found.count), where one is looked for")
        }
        let row = found[0]
        var named = [row.id]
        if let other {
            let also = near(other)
            guard also.count == 1, also[0].id != row.id else {
                throw Refused(why: "recordings listed that start within a minute of the other start that was named:"
                              + " \(also.count), where one other is looked for")
            }
            named.append(also[0].id)
        }
        func number(_ row: TVScheduleRow) -> Int { row.id.split(separator: ".").last.flatMap { Int($0) } ?? -1 }
        let newest = recordings.sorted { number($0) > number($1) }.prefix(named.count).map(\.id)
        guard Set(newest) == Set(named) else {
            throw Refused(why: named.count == 1 ? "the recording at the start that was named is not the newest in"
                          + " the list" : "the recordings at the two starts that were named are not the two newest"
                          + " in the list")
        }
        guard let start = RecorderTime.parse(row.startDateTime),
              Self.isFree(from: start, to: start.addingTimeInterval(TimeInterval(row.durationSec)),
                          in: listed.filter { $0.id != row.id }, everyDay: true, now: now()) else {
            throw Refused(why: "the owner's reservation is less than twenty hours ahead, or something else is listed"
                          + " within three hours of its time of day on some day")
        }
        return row
    }

    /// A repeat added by a change on a day with two recordings at its time: whether it can cost a recording on
    /// that later day, whether the list marks it, and whether the question names it. Two programmes that start
    /// together on two stations, A and B, and one on a third station at that time of day the day before, C,
    /// are found before anything is made, each in a slot empty on every day. The three are made once, each
    /// after its question (`leave`), as `threeAtOnce` makes them. The television is asked what C would stop
    /// from recording every day, and the rows it names are said by role; C is changed to every day only where
    /// every one of them is the check's own. How the three read then is said by role, C is changed back to
    /// once, and all three are taken off.
    func aRepeatOnADayWithTwoAtItsTime() async throws {
        try await making {
            let listed = try await list()
            let stations = try await stations(of: Self.terrestrial)
            guard let found = twoTogetherAndOneTheDayBefore(on: stations, in: listed) else {
                throw Refused(why: "no two programmes among the picks start together a day after a third on a third"
                              + " station, each in a slot empty on every day")
            }
            var roles: [String: String] = [:]
            for (role, programme) in [("A", found.a), ("B", found.b), ("C", found.c)] {
                let created = try await create(leave(for: body(programme.pick, on: programme.station), "\(role): "),
                                               of: programme.pick)
                say("\(role): \(created.answer); rows made: \(created.rows.count)")
                guard created.taken, created.rows.count == 1 else {
                    throw Stopped(what: "\(role) did not make one row")
                }
                roles[created.rows[0].id] = role
            }
            let daily = try body(found.c.pick, on: found.c.station, repeating: "d")
            let asked = try await ask("getConflictScheduleList") { try await question(daily) }
            let who = asked.named.map { roles[$0.id] ?? "another \($0.type)" }
            say("the question for C every day names: \(asked.named.count)"
                + (who.isEmpty ? "" : " (\(who.joined(separator: ", ")))"))
            let c = (last ?? []).first { roles[$0.id] == "C" }
            guard asked.leave != nil, let c else {
                say("a row that is not the check's own is named, so C is not changed")
                return try await takeOff()
            }
            let changed = try await change(c, to: "d", "C every day: ")
            let reads = (last ?? []).compactMap { row in
                roles[row.id].map { "\($0) \(row.overlapStatus ?? "with no overlap status")" }
            }
            say("with C every day: \(reads.sorted().joined(separator: ", "))")
            if let read = changed.row, read.repeatType != "1" {
                _ = try await change(read, to: "1", "C once again: ")
            }
            try await takeOff()
        }
    }

    /// Two terrestrial programmes on two stations that start together, and a third on a third station that
    /// starts at that time of day on the day before: the first such by the start of the two, each of the
    /// three in a slot empty on every day (`isFree`).
    private func twoTogetherAndOneTheDayBefore(on stations: [TVStation], in listed: [TVScheduleRow]) -> Three? {
        let at = now()
        let programmes = picks.programmes.compactMap { pick -> (pick: TVPick, station: TVStation)? in
            guard pick.broadcastingType == Self.terrestrial else { return nil }
            return stations.first { $0.serviceID == pick.serviceID }.map { (pick, $0) }
        }.sorted { ($0.pick.start, $0.pick.serviceID) < ($1.pick.start, $1.pick.serviceID) }
        func free(_ pick: TVPick) -> Bool {
            Self.isFree(from: pick.start, to: pick.end, in: listed, everyDay: true, now: at)
        }
        for (index, a) in programmes.enumerated() where free(a.pick) {
            for b in programmes[(index + 1)...] {
                guard b.pick.start == a.pick.start else { break }
                guard b.pick.serviceID != a.pick.serviceID, free(b.pick) else { continue }
                let c = programmes.first { c in
                    c.pick.start == a.pick.start.addingTimeInterval(-86_400) && free(c.pick)
                        && c.pick.serviceID != a.pick.serviceID && c.pick.serviceID != b.pick.serviceID
                }
                if let c { return Three(a: a, b: b, c: c) }
            }
        }
        return nil
    }
}

// MARK: - the change in standby

extension TVSitting {
    /// The change of a reservation's repeat, as the app's change sends it, to a television that is off:
    /// whether it is taken in standby, and what the television says it is meanwhile, the panel being what
    /// the owner looks at and this the one reading of it from here. It makes nothing unless the television
    /// says `standby`, and is not begun on one whose disk is not there.
    ///
    /// Before anything it says that the television said `standby`, which is what let it run, and after every
    /// request it sends -- each read, the question, the create, each change, the delete, and every request of
    /// what takes off what it made where it ends early -- it asks the television what it says it is, and says
    /// that beside the request (`watched`). It goes no further than taking off what it made once the answer is
    /// anything but `standby`, and then fails, saying after which request it was said.
    ///
    /// It makes one reservation, once, of a terrestrial programme among the picks that does not start in the
    /// small hours and that the television holds no recording of, as the check of a waiting row chooses one,
    /// and at a time of day nothing is listed at on any day, as the change in place chooses one: the repeat
    /// it is changed to stands on that time of day in the weeks after, while it is there. The question before
    /// the create, the ledger first, the create and the list, as every create of a check (`create`).
    ///
    /// Then its repeat is changed to the programme's own weekday by what the app's change sends
    /// (`TVDriver.update`), by the same calls on the same client, and not by the driver, whose link would make
    /// sure of the television and connect in its own way before it: the list read; the row found in it under
    /// its id, still the one made; the door asked of it as the app asks it, and the repeat by the name a sheet
    /// offers it under, spelt as the app spells it; the change, `addSchedule` 1.2 with the row as the list gave
    /// it and only the repeat new, sent once; and the list read again (`change`). Nothing is asked first of
    /// what it would stop from recording: the app asks nothing. Read back, it is to have the same id, the new
    /// repeat and nothing else changed (`otherwise`). It is put back to once the same way, and is then to read
    /// as it did before the change. Then it is deleted, and its entry struck out, and the list is to read as
    /// it began.
    ///
    /// Its last two lines say plainly whether the change was taken in standby -- taken, read back as sent, the
    /// television saying `standby` before it and right after it -- and whether the television said `standby`
    /// throughout. Whatever ends it on the way, what it made is taken off before it ends, by every rule a
    /// check that makes something keeps: after silence nothing is sent again but the list and the delete of
    /// its own row.
    func aChangeInStandby() async throws {
        let from = await line.sent.count
        var began = false
        var failure: (any Error)?
        do {
            try await making(in: "standby") {
                // The guard has just asked the television what it says it is. A line that kept nothing of that
                // is not the one the client sends on, and what was said after each request would be of others.
                guard await line.sent.count > from else {
                    throw Refused(why: "the sitting was handed a line that its client does not send on")
                }
                began = true
                say("before anything, the television says it is: standby")
                watching = Watching(seen: await line.sent.count)
                do {
                    try await changingInStandby()
                } catch {
                    watching?.step = "taking off what the check made"
                    throw error
                }
            }
        } catch {
            failure = error
        }
        let watched = watching
        watching = nil
        guard began, let watched else {
            if let failure { throw failure }
            return
        }
        say("the change was taken in standby: \(watched.verdict ?? "no: it was not sent")")
        let throughout: String
        if let first = watched.otherwise.first {
            let all = watched.otherwise.count
            throughout = "no: " + first + (all > 1 ? "; points at which it did not, in all: \(all)" : "")
        } else if watched.readings.count < watched.requests {
            throughout = "not known: it was asked after \(watched.readings.count) of the \(watched.requests)"
                + " requests, and after none once one met no answer"
        } else {
            throughout = "yes, before anything and after every request, \(watched.requests) in all"
        }
        say("the television said standby throughout: \(throughout)")
        let wrong: String? = watched.otherwise.isEmpty ? nil
            : "the television did not say standby throughout: " + String(throughout.dropFirst("no: ".count))
        switch (failure, wrong) {
        case (nil, nil): return
        case (let failure?, nil): throw failure
        case (nil, let wrong?): throw Stopped(what: wrong)
        case (let failure?, let wrong?): throw Stopped(what: "\(Self.told(failure)); and \(wrong)")
        }
    }

    /// The steps of the change in standby, between the guard and the end (`aChangeInStandby`).
    private func changingInStandby() async throws {
        guard let disk = try await ask("getStorageList", { try await client.storage() }) else {
            throw Refused(why: "the television does not say its disk")
        }
        say("the disk: \(disk.mounted ? "mounted" : "not mounted")")
        try stillInStandby()
        guard disk.mounted else { throw Refused(why: "the television has no disk to record to") }
        let listed = try await list()
        say("the list: \(TVLedger.Counts(listed).said)")
        try stillInStandby()
        let stations = try await stations(of: Self.terrestrial)
        try stillInStandby()
        let (pick, station) = try choose(on: stations, in: listed, everyDay: true) {
            !Self.startsInTheSmallHours($0.start) && listed.holding(Self.request($0)) == nil
                && TVDriver.repeats(startingAt: $0.start).contains(Codes.weekdayRepeat(for: $0.start))
        }
        let weekday = Codes.weekdayRepeat(for: pick.start)
        say("the programme: \(Self.when(pick.start))")

        watching?.step = "the create"
        let body = try body(pick, on: station)
        let leave = try await leave(for: body, "the create: ")
        // What the television said it is after the question is read before anything is written or made.
        try stillInStandby()
        let created = try await create(leave, of: pick)
        say("the create: \(created.answer); rows made: \(created.rows.count)")
        for row in created.rows { say("the row read back: \(Self.held(row, against: body))") }
        guard created.taken, created.rows.count == 1 else { throw Stopped(what: "the create did not make one row") }
        try stillInStandby()

        let code = Codes.repeatCodes[weekday] ?? weekday
        watching?.step = "the change to \(code)"
        let label = "the change to \(code): "
        let (row, weekly) = try await theAppsChange(of: created.rows[0], to: weekday, label)
        let mark = watching?.readings.count ?? 0
        let first: Changed
        do {
            first = try await change(row, to: weekly, label)
        } catch {
            watching?.verdict = "no: \(Self.told(error))"
            throw error
        }
        let afterIt = watching?.readings.dropFirst(mark).first ?? "not asked"
        guard first.taken, let read = first.row else {
            watching?.verdict = "no: it was answered \(first.answer)"
            throw Stopped(what: "the change was not taken: \(first.answer)")
        }
        let changed = Self.otherwise(read, than: row)
        say("the row after the change: " + (changed.isEmpty ? "as before" : "otherwise than before in: \(changed)"))
        guard read.repeatType == weekly, changed == "repeatType" else {
            watching?.verdict = "no: it was answered \(first.answer), and the row does not read back with the new"
                + " repeat and nothing else changed"
            throw Stopped(what: "the row does not read back after the change with the new repeat and nothing else"
                          + " changed")
        }
        guard afterIt == "standby" else {
            watching?.verdict = "no: it was taken, and right after it the television said it is: \(afterIt)"
            throw Stopped(what: Self.leftStandby)
        }
        watching?.verdict = "yes"
        try stillInStandby()

        watching?.step = "the change back to 1"
        let back = "the change back to 1: "
        let (again, once) = try await theAppsChange(of: read, to: "none", back)
        let returned = try await change(again, to: once, back)
        guard returned.taken, let restored = returned.row else {
            throw Stopped(what: "the change back to once was not taken: \(returned.answer)")
        }
        let still = Self.otherwise(restored, than: row)
        say("the row after the change back: "
            + (still.isEmpty ? "as before the change" : "otherwise than before the change in: \(still)"))
        guard still.isEmpty else {
            throw Stopped(what: "the row does not read after the change back as it did before the change: it reads"
                          + " otherwise in \(still)")
        }
        try stillInStandby()

        watching?.step = "the delete"
        try await takeOff()
    }

    /// The row and the repeat the app's change would send for `held`, a row the check made, to the repeat a
    /// sheet names `name` (`Codes.repeatCodes`): the list read, as the app reads it first; the row in it under
    /// `held`'s id, while it is still `held` (`TVScheduleRow.isStill`); the door the app asks of it
    /// (`TVDriver.whyNot(changing:)`); the repeat among those it offers at the row's start
    /// (`TVDriver.repeats(startingAt:)`), in the television's spelling (`TVReservationBody.repeatType`).
    /// Anything the app would not send ends the check, with nothing sent for it.
    private func theAppsChange(of held: TVScheduleRow, to name: String,
                               _ label: String) async throws -> (row: TVScheduleRow, repeatType: String) {
        let listed = try await list()
        guard let row = listed.first(where: { $0.id == held.id }), held.isStill(row) else {
            throw Stopped(what: "\(label)the list read before it does not have the check's row under its id")
        }
        let at = now()
        guard let reservation = row.reservation(now: at), TVDriver.whyNot(changing: reservation, now: at) == nil,
              TVDriver.repeats(startingAt: reservation.start).contains(name), let code = Codes.repeatCodes[name],
              let repeatType = TVReservationBody.repeatType(for: code, start: reservation.start) else {
            throw Stopped(what: "\(label)the app would send no such change for the row as the list has it")
        }
        try stillInStandby()
        return (row, repeatType)
    }
}
