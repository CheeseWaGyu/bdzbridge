import Foundation

/// An invented Sony BRAVIA: it answers the methods the app uses, in the shapes a real one gives them, and remembers
/// what it was told -- the clients registered with it, the cookies it gave out, the stations it receives, and
/// the reservations put on it or made on it by a request until they are deleted, and the recordings on its disk.
/// For the tests of the package and of the app, and for the demo, as `DemoRecorder` is for the recorder. Every
/// value in it is invented.
///
/// Where a real one was sent the app's own requests and what it answered was written down, this one answers
/// the same and is no kinder: a reservation made by a request is listed under a title of the television's
/// own, a third recording at one time costs the one made first its recording, a station the household is not
/// subscribed to and a weekly repeat of another weekday are refused. Each such rule says beside it what was
/// seen of a real one and what is taken without having been seen.
///
/// Each request is put down in `calls` as its method and whether a cookie or a PIN came with it, which is what the
/// tests read: what was asked, never the cookie itself; a key of its remote as `X_SendIRCC` and the key's name
/// (`ircc`). Its body is kept beside it, in `bodies`.
public actor DemoTV: HTTPTransport {
    /// Sony's OUI and the rest zeroed, as everywhere in this repository, with a last digit of its own.
    public static let mac = "f8:4e:17:00:00:0a"
    public static let model = "KJ-SAMPLE"
    public static let pin = "1234"
    /// The error it answers a request with that is not written as a real one has been sent it. What a real one
    /// makes of such a request has not been seen, so the code is one no television gives: nothing can come to
    /// read it as a real one's.
    public static let inventedError = 99999

    /// `standby` or `active`. It shows its PIN, and so can be registered by one, only when active. Its remote's
    /// power key turns it over (`ircc`).
    public var power: String
    public private(set) var mac: String
    private var silent = false
    private var cookies: Set<String> = []
    private var registered: Set<String> = []
    private var issued = 0
    /// What it holds, in the order they were put or made, each as it was put or made: what the television
    /// itself has since made of a row's overlap is worked out when it is read (`schedules`).
    private var held: [Schedule] = []
    /// The ids of the recordings a request made, which are the ones that cost others their recording.
    private var made: Set<String> = []
    /// The stations it receives, in the order they were put: none until a test puts some.
    public private(set) var stations: [Station] = []
    /// The highest number anything it has held was listed under, a reminder included. What it makes is
    /// numbered one above, so a number is never given twice, whatever was deleted in between: a real one's
    /// ids were seen only to grow.
    private var numbered = 0
    /// Whether the disk it records to is there.
    private var mounted = true
    /// What is on that disk, in the order it came into the list, which a real one's was not by date: one by one
    /// as `Recording` writes them. Worked into the disk's free space (`usedMB`).
    public private(set) var recordings: [Recording]
    /// The size of the disk in the television's MB.
    private let diskMB: Int
    /// The recordings left out of the list for now, by their uris (`leavesOutOfItsList`).
    private var leftOut: Set<String> = []
    /// What the next create comes to in place of what it would, when a test has said so.
    private var nextCreate: NextCreate?
    /// The titles it lists a reservation of a programme under, by the programme, as a real one lists its guide's:
    /// none unless it was made with some (`title(of:on:)`).
    private let titles: [Programme: String]
    public private(set) var calls: [String] = []
    /// The body of each request as it came, in step with `calls`: what a test holds against what was to be
    /// sent, to the byte.
    public private(set) var bodies: [String] = []

    /// `stations` and `holding` are what `receives` and `put` would give it, `recordings` what is on its disk, and
    /// `titles` what it lists a reservation of a programme under: given as it is made, for whoever makes it where
    /// nothing can be awaited, as the app makes the demo's television in its transport. Each is empty unless given.
    ///
    /// `older` makes it a television of the 2014 sets' kind: it has the methods those list, in their versions, and
    /// answers error 12 to any other -- no `getStorageList` at all, the recording service in 1.0 alone.
    public init(power: String = "standby", mac: String = DemoTV.mac, stations: [Station] = [],
                holding: [Schedule] = [], titles: [Programme: String] = [:], recordings: [Recording] = [],
                diskMB: Int = 1000, older: Bool = false) {
        self.older = older
        self.power = power
        self.mac = mac
        self.stations = stations
        held = holding
        numbered = holding.map(\.number).max() ?? 0
        self.titles = titles
        self.recordings = recordings
        self.diskMB = diskMB
    }

    /// A programme as a guide knows it: the station's service id and the programme's id, which a reservation
    /// that follows a programme is sent with.
    public struct Programme: Hashable, Sendable {
        public var serviceID: Int
        public var eventId: Int

        public init(serviceID: Int, eventId: Int) {
            self.serviceID = serviceID
            self.eventId = eventId
        }
    }

    /// Says nothing from now on, as a television does that has left the network, or answers again.
    public func goSilent(_ value: Bool = true) { silent = value }
    /// Answers as another television would, with a MAC of its own.
    public func becomeAnother(mac: String) { self.mac = mac }
    /// Is switched on with its remote, or off: `active` or `standby` from now on.
    public func turn(_ power: String) { self.power = power }
    /// Has the disk it records to taken away from now on, or put back. Without it the disk is said as a real
    /// one was seen to say it, and a create is answered with the invented error and makes nothing: no real
    /// one has been sent a create with its disk away -- the official app does not send one -- so a client
    /// that sends one is caught here rather than told something no television said.
    public func unmount(_ value: Bool = true) { mounted = !value }

    /// One recording on the invented television's disk, as a real one wrote a row of its list: version 1.5, with
    /// every field a real one gave but `index`, which is the row's place. Being recorded, it says nought for its
    /// length and size, whatever `durationSec` and `sizeMB` say of it, and fills the disk all the same.
    public struct Recording: Sendable, Equatable {
        /// What its uri is made of, as a real one's was: `usb:recStorage?contentId=<n>`.
        public var contentID: Int
        public var title: String
        public var station: String
        public var start: Date
        public var durationSec: Int
        public var sizeMB: Int
        public var protected: Bool
        public var played: Bool
        public var recording: Bool
        /// The text, where it has any: a real one left the field out, or wrote it empty, where it had none.
        public var summary: String?
        public var details: String?
        public var genre: Int?

        public init(contentID: Int, title: String = "サンプル番組", station: String = "サンプルテレビ", start: Date,
                    durationSec: Int = 1800, sizeMB: Int = 3000, protected: Bool = false, played: Bool = false,
                    recording: Bool = false, summary: String? = nil, details: String? = nil, genre: Int? = nil) {
            self.contentID = contentID
            self.title = title
            self.station = station
            self.start = start
            self.durationSec = durationSec
            self.sizeMB = sizeMB
            self.protected = protected
            self.played = played
            self.recording = recording
            self.summary = summary
            self.details = details
            self.genre = genre
        }

        public var uri: String { "\(DemoTV.recordingsSource)?contentId=\(contentID)" }

        /// Its row as the list gives it, at `index`: a real one's flags as strings, the length in an object, and
        /// -1 for `fileSizeByte` where the size does not fit in 32 bits, as a real one wrote it on recordings of
        /// three gigabytes and more; where the line runs is taken, not seen. Its MB is 1,048,576 bytes.
        func fields(at index: Int) -> [String: Any] {
            let size = recording ? 0 : sizeMB
            let bytes = size * TVStorage.bytesPerMB
            var fields: [String: Any] = [
                "title": title, "channelName": station, "uri": uri, "index": index,
                "startDateTime": DemoTV.startText(start), "duration": ["durationSec": recording ? 0 : durationSec],
                "sizeMB": size, "fileSizeByte": bytes > Int(Int32.max) ? -1 : bytes,
                "isProtected": String(protected), "isAlreadyPlayed": String(played),
                "recordingInfo": ["isRecording": String(recording)],
            ]
            if summary != nil || details != nil {
                fields["description"] = ["summary": summary ?? "", "detail": details ?? ""]
            }
            if let genre { fields["broadcastGenreInfo"] = [["genreId": genre]] }
            return fields
        }

        /// The row as 1.2 and 1.0 list it (`olderRecordingPage`).
        func olderFields(at index: Int) -> [String: Any] {
            let bytes = (recording ? 0 : sizeMB) * TVStorage.bytesPerMB
            return [
                "title": title, "channelName": station, "uri": uri, "index": index,
                "startDateTime": DemoTV.startText(start), "durationSec": recording ? 0 : durationSec,
                "fileSizeByte": bytes > Int(Int32.max) ? -1 : bytes,
                "isProtected": protected, "isAlreadyPlayed": played,
            ]
        }
    }

    /// Holds these recordings and no others, each kept in the order given.
    public func records(_ recordings: [Recording]) { self.recordings = recordings }

    /// Leaves these uris out of its list from now on, and only these, while its disk goes on counting them: as a
    /// real one's list was short of rows its own screen showed, and empty for a minute or two after a restart, a
    /// disk full of recordings all the same.
    public func leavesOutOfItsList(_ uris: Set<String>) { leftOut = uris }

    /// What one create can be made to come to, in place of what it would: the things a television or the
    /// network between can do to a create that no test can otherwise bring about.
    public enum NextCreate: Sendable, Equatable {
        /// It is carried out as it would be, and its answer never arrives: the request ends as one nothing
        /// answered.
        case carriedOutAndNotAnswered
        /// It is answered as taken, and nothing is made. No real one was seen to do this.
        case answeredAndNotKept
        /// It is answered with the error of this code, and nothing is made.
        case answered(code: Int)
    }

    /// The next create that is written as a real one has been sent it, with a cookie it knows and the disk
    /// there, comes to `once`; the ones after it are answered as ever. A create that is refused before that
    /// -- for its cookie, its shape, the disk -- does not use it up.
    public func atTheNextCreate(_ once: NextCreate) { nextCreate = once }

    /// A client registered with its PIN before, holding `cookie`.
    public func knows(_ clientID: String, cookie: String) {
        registered.insert(clientID)
        cookies.insert(cookie)
    }

    /// One thing the invented television is set to do: a recording, or a reminder to watch (`type`
    /// `reminder`, and no `quality`), which a real one lists among them. Said with an id and a start alone it
    /// is a single recording made by its times; an `eventId` makes it one that follows its programme.
    public struct Schedule: Sendable, Equatable {
        /// `recording.<n>` or `reminder.<n>`, as a real one numbers them.
        public var id: String
        public var type: String
        /// The kind of broadcast, as a uri spells it: `isdbt`, `isdbbs`, `isdbcs`, `isdbs3bs`, `isdbs3cs`.
        public var scheme: String
        public var serviceID: Int
        public var station: String
        public var title: String
        public var start: Date
        public var durationSec: Int
        public var repeatType: String
        public var overlapStatus: String
        public var recordingStatus: String
        public var quality: String?
        public var eventId: Int?

        public init(id: String, type: String = "recording", scheme: String = "isdbt", serviceID: Int = 1024,
                    station: String = "サンプルテレビ", title: String = "サンプル番組", start: Date,
                    durationSec: Int = 1800, repeatType: String = "1", overlapStatus: String = "notOverlapped",
                    recordingStatus: String = "notStarted", quality: String? = "DR", eventId: Int? = nil) {
            self.id = id
            self.type = type
            self.scheme = scheme
            self.serviceID = serviceID
            self.station = station
            self.title = title
            self.start = start
            self.durationSec = durationSec
            self.repeatType = repeatType
            self.overlapStatus = overlapStatus
            self.recordingStatus = recordingStatus
            self.quality = quality
            self.eventId = eventId
        }

        /// Its channel, as a real one writes one (`DemoTV.uri`).
        var uri: String { DemoTV.uri(scheme: scheme, serviceID: serviceID, station: station) }

        /// Its start, as a real one writes one (`DemoTV.startText`).
        var startDateTime: String { DemoTV.startText(start) }

        /// The mode as the list gives it: only what is recorded has one, whatever this was made with.
        private var listedQuality: String? { type == "recording" ? quality : nil }

        /// Its row as the list gives it: twelve fields, less the two a real one leaves out where there is
        /// nothing to say -- the mode of a reminder, the programme of a reservation made by its times.
        var fields: [String: Any] {
            var fields: [String: Any] = [
                "id": id, "type": type, "uri": uri, "title": title, "channelName": station,
                "startDateTime": startDateTime, "durationSec": durationSec, "repeatType": repeatType,
                "overlapStatus": overlapStatus, "recordingStatus": recordingStatus,
            ]
            if let listedQuality { fields["quality"] = listedQuality }
            if let eventId { fields["eventId"] = String(eventId) }
            return fields
        }

        /// Its row as a client reads it from the list, for a test to hold against what one did read.
        public var row: TVScheduleRow {
            TVScheduleRow(id: id, type: type, uri: uri, startDateTime: startDateTime, durationSec: durationSec,
                          title: title, channelName: station, repeatType: repeatType, overlapStatus: overlapStatus,
                          recordingStatus: recordingStatus, quality: listedQuality,
                          eventId: eventId.map { String($0) })
        }

        /// Its row as the question before a create names it: seven fields, as a real one named a row --
        /// without the station's name, the two statuses, the mode and the programme.
        var named: [String: Any] {
            ["id": id, "type": type, "uri": uri, "title": title, "startDateTime": startDateTime,
             "durationSec": durationSec, "repeatType": repeatType]
        }

        /// The number in its id, which the list goes by: the newest reservation first.
        var number: Int { id.split(separator: ".").last.flatMap { Int($0) } ?? 0 }

        /// The time it takes, by the one start it is listed with: the later days of a repeat are not played.
        fileprivate var slot: Slot { Slot(from: start, durationSec: durationSec) }
    }

    /// What it is set to record and to remind of, in the order they were put or made, each as the list reads
    /// it now. A row reads as it was put or made, but for its overlap where a request has since made a
    /// recording at its time: the reservations made by a request are gone through in the order they were
    /// made, and each marks what it cost a recording (`pushedOut`) and the viewing reservations it overlaps
    /// in part. Worked out afresh each time, so that a row reads as it did once what marked it is deleted.
    ///
    /// What was seen of a real one: with a viewing reservation on a station of its own beside three
    /// recordings that each overlapped it in part, the viewing reservation read `partlyOverlapped`, and
    /// `notOverlapped` again once the three were deleted. Taken, not seen: that one such recording is enough
    /// to mark it, and that it is marked for as long as that recording is listed, a recording that has itself
    /// lost to others included. A recording that covers a viewing reservation whole has not been seen beside
    /// one: here it leaves the viewing reservation as it reads. And only what a request made marks anything:
    /// rows put read as they were put, whatever stands at their time, since what is put is whatever a test
    /// says a television holds.
    public var schedules: [Schedule] {
        var reads = held
        var there = held.indices.filter { !made.contains(held[$0].id) }
        let inOrder = held.indices.filter { made.contains(held[$0].id) }
            .sorted { held[$0].number < held[$1].number }
        for new in inOrder {
            let slot = held[new].slot
            for loser in Self.pushedOut(by: slot, among: reads, at: there) {
                reads[loser].overlapStatus = "fullyOverlapped"
            }
            for index in there where reads[index].type == "reminder" && slot.overlapsInPart(reads[index].slot) {
                reads[index].overlapStatus = "partlyOverlapped"
            }
            there.append(new)
        }
        return reads
    }

    /// Holds these and nothing else, as if they had been made on it with its remote. A row handed back just
    /// as `schedules` gave it is the row it was, a recording a request made included: what the television
    /// made of its overlap is not put on it for good, and goes on being worked out.
    public func put(_ schedules: [Schedule]) {
        let reads = self.schedules
        var stillMade: Set<String> = []
        held = schedules.map { row in
            guard let index = reads.firstIndex(of: row) else { return row }
            if made.contains(held[index].id) { stillMade.insert(held[index].id) }
            return held[index]
        }
        made = stillMade
        numbered = max(numbered, schedules.map(\.number).max() ?? 0)
    }

    /// The time a reservation takes, from its start to its end.
    fileprivate struct Slot {
        var from: Date
        var to: Date

        init(from: Date, durationSec: Int) {
            self.from = from
            to = from.addingTimeInterval(TimeInterval(durationSec))
        }

        func overlaps(_ other: Slot) -> Bool { from < other.to && other.from < to }

        /// Whether this one and `other` share some of their time and this one does not take up all of
        /// `other`'s.
        func overlapsInPart(_ other: Slot) -> Bool {
            overlaps(other) && !(from <= other.from && other.to <= to)
        }

        /// Whether there is a moment all three are under way at.
        static func meet(_ one: Slot, _ other: Slot, _ third: Slot) -> Bool {
            max(one.from, other.from, third.from) < min(one.to, other.to, third.to)
        }
    }

    /// The recordings a new one at `slot` would stop from recording, among the rows of `rows` at `there`, as
    /// their places in `rows` and in the order they lose.
    ///
    /// What was seen of a real one, in two arrangements: with two recordings at one time on two stations,
    /// neither marked, the question for a third on a third station that overlapped them in part named one
    /// row, the one of the two that was made first -- with the third starting later than the two, and with
    /// it starting earlier. The third was taken all the same, and that first one then read
    /// `fullyOverlapped`; the second and the third, `notOverlapped`. A viewing reservation at that time was
    /// not named. So: two record at one time, a third costs the one made first of those it meets its
    /// recording, and the new one never loses.
    ///
    /// Taken, not seen: that "made first" goes by the number in the id; that a recording which has lost
    /// already is not counted among those under way; that the stations do not matter, two recordings on one
    /// station counting as two; that a recording that only overlaps the new one, and is never under way
    /// with it and another at one moment, loses nothing; and that where the new one would be a third at more
    /// than one time, a row is named for each. No real one has named more than one row.
    private static func pushedOut(by slot: Slot, among rows: [Schedule], at there: [Int]) -> [Int] {
        var underWay = there.filter { index in
            rows[index].type == "recording" && rows[index].overlapStatus != "fullyOverlapped"
                && rows[index].slot.overlaps(slot)
        }
        var losers: [Int] = []
        while true {
            let crowded = underWay.filter { one in
                underWay.contains { other in other != one && Slot.meet(rows[one].slot, rows[other].slot, slot) }
            }
            guard let loser = crowded.min(by: { rows[$0].number < rows[$1].number }) else { return losers }
            losers.append(loser)
            underWay.removeAll { $0 == loser }
        }
    }

    /// One station the invented television receives: a row of the list a real one gives of a kind of
    /// broadcast, and what a reservation made by a request is made on.
    public struct Station: Sendable, Equatable {
        /// The kind of broadcast, as a uri spells it: one of the five a schedule's can be.
        public var scheme: String
        public var serviceID: Int
        public var name: String
        /// A real one has been seen to say `tv`, `radio` and nothing at all.
        public var programMediaType: String
        /// Whether the household is subscribed to it. A real one listed a station it was not subscribed to
        /// among the others, answered the question about a reservation on it with nothing, and refused the
        /// create with error 7: seen for two such stations, of two kinds of broadcast.
        public var subscribed: Bool

        public init(scheme: String = "isdbt", serviceID: Int = 1024, name: String = "サンプルテレビ",
                    programMediaType: String = "tv", subscribed: Bool = true) {
            self.scheme = scheme
            self.serviceID = serviceID
            self.name = name
            self.programMediaType = programMediaType
            self.subscribed = subscribed
        }

        /// As a schedule on it writes it: what a reservation for it has to be sent with, to the letter.
        var uri: String { DemoTV.uri(scheme: scheme, serviceID: serviceID, station: name) }

        /// Its row as the list gives it, the `index`th of its kind: seven fields. The number it is shown
        /// under is made of the service id, and it has no button of the remote, as a real one's subchannel
        /// has none.
        func fields(at index: Int) -> [String: Any] {
            ["uri": uri, "title": name, "index": index, "dispNum": String(format: "%03d", serviceID % 1000),
             "tripletStr": "65534.65533.\(serviceID)", "programMediaType": programMediaType,
             "directRemoteNum": -1]
        }
    }

    /// Receives these stations and no others, each kind of broadcast in the order given.
    public func receives(_ stations: [Station]) { self.stations = stations }

    /// A channel's uri: the station's name goes in as it is, as a real one writes it. The network and the
    /// transport stream before the service are invented numbers, the same for every station.
    static func uri(scheme: String, serviceID: Int, station: String) -> String {
        "tv:\(scheme)?trip=65534.65533.\(serviceID)&srvName=\(station)"
    }

    /// A start as a real one writes it: Japan's time, the offset with no colon. Written here and not by the
    /// client's own function: a television that shared that could not catch the client writing a start wrong.
    static func startText(_ date: Date) -> String { startFormatter().string(from: date) }

    /// The time a start names, when it is written just as a real one writes it. Nil for any other spelling
    /// of the same time: a real one has never been sent one.
    static func startTime(_ text: String) -> Date? {
        guard let date = startFormatter().date(from: text),
              startText(date).unicodeScalars.elementsEqual(text.unicodeScalars) else { return nil }
        return date
    }

    private static func startFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = RecorderTime.timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss'+0900'"
        return formatter
    }

    public func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        if request.url.path == "/sony/ircc" { return try ircc(request) }
        let object = (try? JSONSerialization.jsonObject(with: request.body ?? Data())) as? [String: Any] ?? [:]
        let method = object["method"] as? String ?? ""
        let id = object["id"] as? Int ?? 0
        let cookie = request.headers["Cookie"].map { String($0.dropFirst("auth=".count)) }
        calls.append("\(method) cookie=\(cookie == nil ? "no" : "yes") pin=\(request.headers["Authorization"] == nil ? "no" : "yes")")
        bodies.append(String(decoding: request.body ?? Data(), as: UTF8.self))
        if silent { throw RecorderError.transport("The request timed out.") }
        let service = String(request.url.path.dropFirst("/sony/".count))
        if older, !["getVersions", "getMethodTypes"].contains(method),
           !(Self.olderSpeaks[service] ?? []).contains(where: { $0 == (method, object["version"] as? String ?? "") }) {
            return unknown(method, id)
        }
        switch method {
        case "getPowerStatus":
            return ok(#"[{"status":"\#(power)"}]"#, id)
        case "getInterfaceInformation":
            return ok(#"[{"productCategory":"tv","productName":"BRAVIA","modelName":"\#(Self.model)","serverName":"","interfaceVersion":"5.7.0"}]"#, id)
        case "getRecordingStatus":
            // What a real one said whenever it was asked, on and in standby.
            return ok(#"[{"status":"notStarted"}]"#, id)
        case "getSystemSupportedFunction":
            return ok(#"[[{"option":"WOL","value":"\#(mac)"}]]"#, id)
        case "getRemoteControllerInfo":
            // A real one listed its keys with no cookie and with one alike.
            let rows = Self.remoteKeys.map { ["name": $0.name, "value": $0.code] }
            return json(["result": [["bundled": true, "type": "IR_REMOTE_BUNDLE_TYPE_RESERVED01"], rows], "id": id])
        case "getStorageList":
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            // A real one whose disk was not there was seen to say that and nothing of its size.
            guard mounted else { return ok(#"[[{"uri":"usb:recStorage","mounted":"unmounted"}]]"#, id) }
            return ok(#"[[{"uri":"usb:recStorage","mounted":"mounted","wholeCapacityMB":\#(diskMB),"#
                      + #""freeCapacityMB":\#(diskMB - usedMB)}]]"#, id)
        case "getScheduleList":
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            // A newer one lists 1.0 among its methods and answers it so, with the registration and lit.
            if !older, Self.asks(request, object, of: "recording", version: "1.0") {
                return json(["error": [7, "Illegal State"], "id": id])
            }
            // An older one lists its reservations in 1.0 alone, whose rows carry no programme.
            let rows = listed.map(\.fields).map { older ? $0.filter { $0.key != "eventId" } : $0 }
            return json(["result": [rows], "id": id])
        case "deleteSchedule":
            // A real one was seen to refuse the two reads above for their cookie, and a create. A delete has
            // not been sent to one with a cookie it does not take: that it is refused the same way is taken,
            // not seen.
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            return delete(object, id, inOne: Self.asks(request, object, of: "recording", version: "1.0"))
        case "getContentList":
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            if Self.asks(request, object, of: "avContent", version: "1.5") { return recordingPage(object, id) }
            if Self.asks(request, object, of: "avContent", version: "1.2")
                || Self.asks(request, object, of: "avContent", version: "1.0"),
               Self.parameter(of: object)?["source"] as? String == Self.recordingsSource {
                return olderRecordingPage(object, id)
            }
            guard Self.asks(request, object, of: "avContent", version: "1.0") else { return unknown(method, id) }
            return stationPage(object, id)
        case "getContentCount":
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            guard Self.asks(request, object, of: "avContent", version: "1.0")
                    || Self.asks(request, object, of: "avContent", version: "1.1") else { return unknown(method, id) }
            return recordingCount(object, id)
        case "setDeleteProtection":
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            guard Self.asks(request, object, of: "avContent", version: "1.0") else { return unknown(method, id) }
            return setProtection(object, id)
        case "deleteContent":
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            guard Self.asks(request, object, of: "avContent", version: "1.0") else { return unknown(method, id) }
            return deleteRecording(object, id)
        case "getConflictScheduleList":
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            guard Self.asks(request, object, of: "recording", version: "1.0") else { return unknown(method, id) }
            return wouldPushOut(object, id)
        case "addSchedule":
            // A real one answered a create with a cookie it never gave with HTTP 403, and made nothing. A
            // change has not been sent to one with a cookie it does not take: that it is refused the same way
            // is taken, not seen.
            guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
            if Self.asks(request, object, of: "recording", version: "1.2") { return change(object, id) }
            if Self.asks(request, object, of: "recording", version: "1.0") { return addByTime(object, id) }
            guard Self.asks(request, object, of: "recording", version: "1.1") else { return unknown(method, id) }
            return try add(object, id)
        case "actRegister":
            return register(object, request, id)
        case "getVersions":
            guard let listed = (older ? Self.olderSpeaks : Self.speaks)[service] else {
                return HTTPResponse(statusCode: 404)
            }
            let versions = Array(Set(listed.map(\.version))).sorted().map { "\"\($0)\"" }.joined(separator: ",")
            return ok("[[\(versions)]]", id)
        case "getMethodTypes":
            guard let listed = (older ? Self.olderSpeaks : Self.speaks)[service] else {
                return HTTPResponse(statusCode: 404)
            }
            let rows = listed.map { #"["\#($0.method)",[],[],"\#($0.version)"]"# }.joined(separator: ",")
            return HTTPResponse(statusCode: 200, body: Data(#"{"results":[\#(rows)],"id":\#(id)}"#.utf8))
        default:
            return unknown(method, id)
        }
    }

    /// What it says it speaks (`getVersions`, `getMethodTypes`): the methods the app sends it, at the versions it
    /// answers them in, with no types written out.
    private static let speaks: [String: [(method: String, version: String)]] = [
        "system": [("getPowerStatus", "1.0"), ("getInterfaceInformation", "1.0"), ("getSystemSupportedFunction", "1.0"),
                   ("getStorageList", "1.1"), ("getRemoteControllerInfo", "1.0")],
        "recording": [("getRecordingStatus", "1.0"), ("getConflictScheduleList", "1.0"), ("getScheduleList", "1.1"),
                      ("deleteSchedule", "1.1"), ("addSchedule", "1.1"), ("addSchedule", "1.2")],
        "avContent": [("deleteContent", "1.0"), ("setDeleteProtection", "1.0"), ("getContentCount", "1.0"),
                      ("getContentList", "1.5")],
        "accessControl": [("actRegister", "1.0")],
    ]

    /// What an older one speaks, as a 2014 set lists it: no `getStorageList`, the recording service in 1.0 alone,
    /// and the recordings' list in 1.0 and 1.2. No `getRemoteControllerInfo` either, so that it lists no keys:
    /// whether a set of that kind lists them has not been seen.
    private static let olderSpeaks: [String: [(method: String, version: String)]] = [
        "system": [("getPowerStatus", "1.0"), ("getInterfaceInformation", "1.0"), ("getSystemSupportedFunction", "1.0")],
        "recording": [("getRecordingStatus", "1.0"), ("getConflictScheduleList", "1.0"), ("getScheduleList", "1.0"),
                      ("deleteSchedule", "1.0"), ("addSchedule", "1.0")],
        "avContent": [("deleteContent", "1.0"), ("setDeleteProtection", "1.0"), ("getContentCount", "1.0"),
                      ("getContentCount", "1.1"), ("getContentList", "1.0"), ("getContentList", "1.2")],
        "accessControl": [("actRegister", "1.0")],
    ]

    /// Whether it is one of the older kind (`init(older:)`).
    private let older: Bool

    /// What a real one answers a method, or a version of one, that it does not have.
    private func unknown(_ method: String, _ id: Int) -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: Data(#"{"error":[12,"\#(method)"],"id":\#(id)}"#.utf8))
    }

    /// Whether a request went to `service` in `version`: a version of a method the app sends, at the service
    /// it sends it to. A real one has other versions of these methods, which mean other things and which the
    /// app does not send: here they are answered as a method it does not have.
    private static func asks(_ request: HTTPRequest, _ object: [String: Any], of service: String,
                             version: String) -> Bool {
        request.url.path == "/sony/\(service)" && object["version"] as? String == version
    }

    /// The kinds of broadcast a real one lists stations of.
    private static let schemes = ["isdbt", "isdbbs", "isdbcs", "isdbs3bs", "isdbs3cs"]
    /// The repeats a real one says it takes.
    private static let repeatTypes: Set = ["1", "d", "w1", "w2", "w3", "w4", "w5", "w6", "w7", "w15", "w16", "title"]

    /// The one thing in a request's parameters, which is all these three methods are sent.
    private static func parameter(of object: [String: Any]) -> [String: Any]? {
        guard let params = object["params"] as? [Any], params.count == 1 else { return nil }
        return params[0] as? [String: Any]
    }

    private func refused(_ id: Int) -> HTTPResponse {
        json(["error": [Self.inventedError, "not as a real one has been sent it"], "id": id])
    }

    /// One page of the stations of a kind of broadcast, as a real one lists them: from `stIdx`, as many as
    /// `cnt` says and never more than fifty, the most a real one has been asked for in one answer. Past the
    /// last station it answers an empty page, as a real one answered a page asked for past the end of its
    /// list. A station the household is not subscribed to is listed among the others. A source that is no
    /// kind of broadcast is answered with error 3, as a real one answers it; a request with other fields
    /// than these three, with the invented error.
    private func stationPage(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        guard let sent = Self.parameter(of: object), Set(sent.keys) == ["source", "stIdx", "cnt"],
              let source = sent["source"] as? String, let from = sent["stIdx"] as? Int, from >= 0,
              let count = sent["cnt"] as? Int, count > 0 else { return refused(id) }
        guard source.hasPrefix("tv:"), Self.schemes.contains(String(source.dropFirst("tv:".count))) else {
            return json(["error": [3, "no such source"], "id": id])
        }
        let page = stations.filter { "tv:\($0.scheme)" == source }.enumerated()
            .dropFirst(from).prefix(min(count, 50))
        return json(["result": [page.map { $0.element.fields(at: $0.offset) }], "id": id])
    }

    /// The source a real one's recordings are read from.
    static let recordingsSource = "usb:recStorage"
    /// What its disk holds with nothing on it. A real one's used 72 MB; this one's has always read 600, which is
    /// below the margin the app allows all the same (`TVDriver.titlesMarginMB`).
    private static let emptyDiskMB = 600

    /// What its disk has used, of `diskMB`: every recording on it, listed or not, and one being recorded though its
    /// row says nought.
    private var usedMB: Int { recordings.reduce(Self.emptyDiskMB) { $0 + $1.sizeMB } }

    /// The list as it stands: what is on the disk less what it leaves out.
    private var listedRecordings: [Recording] { recordings.filter { !leftOut.contains($0.uri) } }

    /// What a real one answered with its disk not there.
    private func noDisk(_ id: Int) -> HTTPResponse {
        json(["error": [41020, "Storage doesn't exist."], "id": id])
    }

    /// One page of the recordings, as a real one lists them: from `stIdx`, as many as `cnt` says and never more
    /// than fifty, the most it was read at. Past the end it answers an empty page. With other fields than these
    /// three, or another source, it answers with the invented error, as for the stations.
    private func recordingPage(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        guard let sent = Self.parameter(of: object), Set(sent.keys) == ["uri", "stIdx", "cnt"],
              sent["uri"] as? String == Self.recordingsSource, let from = sent["stIdx"] as? Int, from >= 0,
              let count = sent["cnt"] as? Int, count > 0 else { return refused(id) }
        guard mounted else { return noDisk(id) }
        let page = listedRecordings.enumerated().dropFirst(from).prefix(min(count, 50))
        return json(["result": [page.map { $0.element.fields(at: $0.offset) }], "id": id])
    }

    /// A page of the recordings in 1.2 or 1.0, by `source`, as a real one lists them there: fewer fields than 1.5 --
    /// no text, no genre, nothing of a recording under way -- the length at the top, the size only in bytes and -1
    /// past what a 32-bit number holds, and the two flags as booleans rather than text.
    private func olderRecordingPage(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        guard let sent = Self.parameter(of: object), Set(sent.keys) == ["source", "stIdx", "cnt"],
              let from = sent["stIdx"] as? Int, from >= 0,
              let count = sent["cnt"] as? Int, count > 0 else { return refused(id) }
        guard mounted else { return noDisk(id) }
        let page = listedRecordings.enumerated().dropFirst(from).prefix(min(count, 50))
        return json(["result": [page.map { $0.element.olderFields(at: $0.offset) }], "id": id])
    }

    /// How many recordings the list holds, as a real one counted them: `source`, with `target` or without it.
    private func recordingCount(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        guard let sent = Self.parameter(of: object), Set(sent.keys).subtracting(["target"]) == ["source"],
              sent["source"] as? String == Self.recordingsSource else { return refused(id) }
        guard mounted else { return noDisk(id) }
        return json(["result": [["count": listedRecordings.count]], "id": id])
    }

    /// `write`, with the place of the recording it names by its uri, or what such a write is answered instead:
    /// 41001 for one it does not have, as a real one answered a delete. A row left out of the list is on the disk,
    /// and is found.
    ///
    /// What was seen of a real one is of a write to a recording that was over, with its panel on and in standby
    /// alike, which it stayed in. Taken, not seen: that a protect of an unknown uri is answered as a delete is; and
    /// that a disk that is away is 41020 here as it is for the list. A write to a row being recorded, which the app
    /// does not send, is answered with the invented error, so that a client that sends one is caught.
    private func writing(_ uri: Any?, _ id: Int, _ write: (Int) -> HTTPResponse) -> HTTPResponse {
        guard let uri = uri as? String else { return refused(id) }
        guard mounted else { return noDisk(id) }
        guard let index = recordings.firstIndex(where: { $0.uri == uri }) else {
            return json(["error": [41001, "no such content"], "id": id])
        }
        return recordings[index].recording ? refused(id) : write(index)
    }

    /// Protects a recording or lifts that, for `{uri, isProtected}` and nothing else, and gives nothing back.
    private func setProtection(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        guard let sent = Self.parameter(of: object), Set(sent.keys) == ["uri", "isProtected"],
              let on = sent["isProtected"] as? Bool else { return refused(id) }
        return writing(sent["uri"], id) { index in
            recordings[index].protected = on
            return json(["result": [Any](), "id": id])
        }
    }

    /// Takes a recording off the disk, for `{uri}` and nothing else, and gives nothing back. One that is protected
    /// is answered with 41000 and stays, as a real one answered.
    private func deleteRecording(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        guard let sent = Self.parameter(of: object), Set(sent.keys) == ["uri"] else { return refused(id) }
        return writing(sent["uri"], id) { index in
            guard !recordings[index].protected else { return json(["error": [41000, "protected"], "id": id]) }
            recordings.remove(at: index)
            return json(["result": [Any](), "id": id])
        }
    }

    /// What a create and the question before it both say of a reservation. The title has to be there and is
    /// not kept: what is made is listed under the television's own.
    private typealias Asked = (station: Station, title: String, start: Date, durationSec: Int, repeatType: String)

    /// What a body says of a reservation, when it has just the fields in `keys`. Nil unless each is as a real
    /// one has been sent it: a uri that is one of this television's stations' to the letter, a title, the
    /// start in the television's own spelling, the length as a number, and a repeat it takes. Whether the
    /// repeat suits the programme's day, and whether the household is subscribed to the station, are not
    /// looked at here: a real one answered the question whichever, and refused the create (`make`).
    private func reservation(in sent: [String: Any], keys: Set<String>) -> Asked? {
        guard Set(sent.keys) == keys, let uri = sent["uri"] as? String,
              let station = stations.first(where: { $0.uri.unicodeScalars.elementsEqual(uri.unicodeScalars) }),
              let title = sent["title"] as? String,
              let start = (sent["startDateTime"] as? String).flatMap(Self.startTime),
              let durationSec = sent["durationSec"] as? Int, durationSec > 0,
              let repeatType = sent["repeatType"] as? String, Self.repeatTypes.contains(repeatType) else {
            return nil
        }
        return (station, title, start, durationSec, repeatType)
    }

    /// The question of what a reservation would stop from recording, asked as a real one has been asked it:
    /// the five fields and no others. Its answer is the recordings that would lose to it (`pushedOut`), each
    /// in the seven fields a real one named a row with, and an empty list when none would. It changes
    /// nothing, and never names a viewing reservation: a real one did not name the one that read
    /// `partlyOverlapped` once the reservation asked about was made.
    private func wouldPushOut(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        let keys: Set = ["uri", "title", "startDateTime", "durationSec", "repeatType"]
        guard let sent = Self.parameter(of: object), let asked = reservation(in: sent, keys: keys) else {
            return refused(id)
        }
        let reads = schedules
        let losers = Self.pushedOut(by: Slot(from: asked.start, durationSec: asked.durationSec), among: reads,
                                    at: Array(reads.indices))
        return json(["result": [losers.map { reads[$0].named }], "id": id])
    }

    /// Makes a recording, for a create written as a real one has been sent it and no other way: the five
    /// fields of the question, `type` saying `recording` and the programme's id as decimal text, seven and no
    /// others -- no mode among them. Anything else is answered with the invented error, and nothing is made.
    /// So is any create while the disk is away (`unmount`). What a test has said the next create comes to
    /// (`atTheNextCreate`) is done in place of the rest (`make`), once.
    private func add(_ object: [String: Any], _ id: Int) throws -> HTTPResponse {
        let keys: Set = ["type", "uri", "title", "startDateTime", "durationSec", "repeatType", "eventId"]
        guard let sent = Self.parameter(of: object), let asked = reservation(in: sent, keys: keys),
              sent["type"] as? String == "recording", let programme = sent["eventId"] as? String,
              !programme.isEmpty, programme.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }),
              let eventId = Int(programme), mounted else { return refused(id) }
        let once = nextCreate
        nextCreate = nil
        switch once {
        case .answered(let code)?:
            return json(["error": [code, "as it was told to answer"], "id": id])
        case .answeredAndNotKept?:
            return ok(#"[{"annotation":0}]"#, id)
        case .carriedOutAndNotAnswered?:
            _ = make(asked, eventId: eventId, id)
            throw RecorderError.transport("The request timed out.")
        case nil:
            return make(asked, eventId: eventId, id)
        }
    }

    /// What a create comes to once it is written as it should be, as a real one answered the app's own:
    ///
    /// - On a station the household is not subscribed to, and with a weekly repeat that is not the code of
    ///   the start's weekday, it is error 7 and nothing is made. Seen: two such stations, of two kinds of
    ///   broadcast; and Tuesday's code on a Monday's programme, where Monday's was taken.
    /// - The same station, start and programme a second time is error 41222, whatever the repeat, and the
    ///   first stays the only one. A viewing reservation for the programme does not stand in the way: a real
    ///   one took a recording of a programme it held a viewing reservation for.
    /// - Anything else is taken, answered with `annotation` 0 and no id, and listed in DR, under a number of
    ///   its own (`numbered`) and under a title of the television's own (`title(of:on:)`), never the one sent.
    ///   It is taken as well when it costs another reservation its recording, which the list then shows
    ///   (`schedules`).
    ///
    /// Taken, not seen: that the weekday is the start's by the calendar in Japan, a start before four in the
    /// morning included, which a guide counts to the day before -- no real one has been sent a weekly repeat
    /// for one; that Monday to Friday and Monday to Saturday are taken on any day, as they were on a
    /// Monday's programme; that error 7 comes before 41222 where both would; and that a create whose start
    /// has passed is taken as any other is. This one has no clock and does not tell such a create from one
    /// still ahead: what a real one answers it, and does on getting it while switched off, has not been
    /// seen yet.
    /// A reservation by its times alone: `addSchedule` 1.0, which an older television has, the six fields of a
    /// create without its programme, and `quality` beside them or not. Made as a create by its programme is, under
    /// the title sent, there being no programme to take a title from.
    ///
    /// Taken, not seen: that a real one takes it with no `quality`, whose signature lists one; that it keeps the
    /// title sent; and that the same station and start by their times a second time is error 41222.
    private func addByTime(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        let keys: Set = ["type", "uri", "title", "startDateTime", "durationSec", "repeatType"]
        guard let sent = Self.parameter(of: object), sent["type"] as? String == "recording",
              let asked = reservation(in: sent.filter { $0.key != "quality" }, keys: keys),
              sent["quality"] == nil || sent["quality"] is String, mounted else { return refused(id) }
        return make(asked, eventId: nil, id)
    }

    private func make(_ asked: Asked, eventId: Int?, _ id: Int) -> HTTPResponse {
        let station = asked.station
        guard station.subscribed, Self.suitsItsDay(asked.repeatType, start: asked.start) else {
            return json(["error": [7, "not to be reserved"], "id": id])
        }
        let there = held.contains { schedule in
            schedule.type == "recording" && schedule.uri.unicodeScalars.elementsEqual(station.uri.unicodeScalars)
                && schedule.start == asked.start && schedule.eventId == eventId
        }
        guard !there else { return json(["error": [41222, "already scheduled"], "id": id]) }
        numbered += 1
        let schedule = Schedule(id: "recording.\(numbered)", scheme: station.scheme, serviceID: station.serviceID,
                                station: station.name,
                                title: eventId.map { title(of: $0, on: station) } ?? asked.title,
                                start: asked.start, durationSec: asked.durationSec,
                                repeatType: asked.repeatType, eventId: eventId)
        held.append(schedule)
        made.insert(schedule.id)
        return ok(#"[{"annotation":0}]"#, id)
    }

    /// The weekly codes by the day of the week as a calendar counts it, from Sunday. Monday's is `w1`: a real
    /// one took `w1` and refused `w2` for a Monday's programme, and took `w7` for a Sunday's and `w4` for a
    /// Thursday's. The other four are taken to run on in order. Written here as a table, and not as the
    /// client works a code out: a television that shared that could not catch the client working it out wrong.
    private static let weekly = ["w7", "w1", "w2", "w3", "w4", "w5", "w6"]

    /// Whether a repeat can be the repeat of a programme that starts at `start`: a weekly code only when it
    /// is the code of that day in Japan, anything else always.
    private static func suitsItsDay(_ repeatType: String, start: Date) -> Bool {
        guard weekly.contains(repeatType) else { return true }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = RecorderTime.timeZone
        return weekly[calendar.component(.weekday, from: start) - 1] == repeatType
    }

    /// The title this television lists a reservation of a programme under. A real one listed every
    /// reservation that followed a programme under a title of its own for the programme and not under the
    /// one it was sent: so a row is not to be found again by the title it was made with. A real one's comes
    /// from its guide; this one's from the table it was made with (`titles`), as the demo's television has
    /// its guide's, and otherwise from `title(ofProgramme:)`.
    private func title(of eventId: Int, on station: Station) -> String {
        titles[Programme(serviceID: station.serviceID, eventId: eventId)] ?? Self.title(ofProgramme: eventId)
    }

    /// The title it makes for a programme its table does not name: the programme's id, with an ideographic
    /// space and an enclosed character in it, both of which a real one's titles were seen to have and a
    /// delete has to send back as they are.
    public static func title(ofProgramme eventId: Int) -> String {
        "サンプル番組\u{3000}\(eventId)\u{1F211}"
    }

    /// A client it lists gets a new cookie, in standby as well, and the ones given before stay good. One it does
    /// not list is answered 401 while the display is on, as the real one answers while it shows its PIN, and is
    /// registered by the request that carries the PIN. In standby nothing is shown: such a client is turned down
    /// with error 40005 and no cookie, as the real one turns down a request with nothing on it -- and, it is
    /// taken, one with a PIN, which has not been tried.
    private func register(_ object: [String: Any], _ request: HTTPRequest, _ id: Int) -> HTTPResponse {
        let clientID = ((object["params"] as? [Any])?.first as? [String: Any])?["clientid"] as? String ?? ""
        if !registered.contains(clientID) {
            guard power == "active" else {
                return HTTPResponse(statusCode: 200, body: Data(#"{"error":[40005,"display off"],"id":\#(id)}"#.utf8))
            }
            guard request.headers["Authorization"] == "Basic " + Data(":\(Self.pin)".utf8).base64EncodedString() else {
                return HTTPResponse(statusCode: 401)
            }
            registered.insert(clientID)
        }
        issued += 1
        let value = "invented-\(issued)"
        cookies.insert(value)
        return HTTPResponse(statusCode: 200, body: Data(#"{"result":[],"id":\#(id)}"#.utf8),
                            headers: ["Set-Cookie": "auth=\(value); Path=/sony/; Max-Age=1209600"])
    }

    /// The order a real one was seen to list them in: what it is to record, the newest first by its
    /// numbering. The one reminder ever seen on a real one came after those, and here every reminder does.
    private var listed: [Schedule] {
        let newestFirst = schedules.sorted { $0.number > $1.number }
        return newestFirst.filter { $0.type == "recording" } + newestFirst.filter { $0.type != "recording" }
    }

    /// Takes off the row whose six fields are all as they were sent, and answers anything else as a real one
    /// answers a row it does not have: HTTP 200 and error 41200. That is stricter than a real one, which has
    /// only been seen to go by the id -- it has never been sent a right id with another field wrong, so what
    /// it makes of one is not known. Here a client that sends anything but the row as it read it is caught:
    /// the texts are held scalar against scalar, since two spellings of one title are equal as strings and
    /// are not the same bytes. One row to a request, as the app sends them.
    ///
    /// In 1.0 (`inOne`) the row is the one object of the parameters; in 1.1 it is in a list of its own inside them.
    private func delete(_ object: [String: Any], _ id: Int, inOne: Bool = false) -> HTTPResponse {
        let first = (object["params"] as? [Any])?.first
        let sent = (inOne ? first as? [String: Any] : (first as? [Any])?.first as? [String: Any]) ?? [:]
        func sentAs(_ field: String, _ held: String) -> Bool {
            (sent[field] as? String).map { $0.unicodeScalars.elementsEqual(held.unicodeScalars) } ?? false
        }
        let found = held.firstIndex { schedule in
            sentAs("id", schedule.id) && sentAs("startDateTime", schedule.startDateTime)
                && sentAs("title", schedule.title) && sent["durationSec"] as? Int == schedule.durationSec
                && sentAs("type", schedule.type) && sentAs("uri", schedule.uri)
        }
        guard let found else { return json(["error": [41200, "no such schedule"], "id": id]) }
        made.remove(held.remove(at: found).id)
        return json(["result": [Any](), "id": id])
    }

    /// Changes the repeat of a recording it holds, for a change written as the app writes one and no other
    /// way: `addSchedule` 1.2 with one object, the row as it holds it and a repeat it takes. Its id, type,
    /// uri, title and start, each scalar for scalar as it holds them; its length; its programme as decimal
    /// text where it has one, and no programme where it has none; and no other field. The row keeps its id,
    /// its place in the list and its title, and only its repeat is new: it is the same reservation, and one
    /// a request made stays one, so what it costs others is worked out as before (`schedules`).
    ///
    /// What was seen of a real one: sent a create's seven fields and the list's id, it changed a row's repeat
    /// in place, keeping the id and the count, and answered `annotation` 0; Thursday's code was taken so for
    /// a Thursday's programme. Sent an id it no longer had, it answered error 41200 and made nothing. Here
    /// every id it holds no recording under is answered so, one it never gave as well.
    ///
    /// Taken, not seen, and stricter than a real one where it may be: that the list's own title is taken
    /// (the create's was sent then); that any field otherwise than as held is refused, which here is the
    /// invented error, as a delete is held to the row as it reads; a repeat by the programme's name for a
    /// reservation made by its times, which no television has been sent and the app does not send, answered
    /// with the invented error; any change while the disk is away answered so as well, as a create is; and a
    /// weekly code that is not the code of the start's weekday in Japan, error 7 with nothing changed, as for
    /// a create (`make`).
    private func change(_ object: [String: Any], _ id: Int) -> HTTPResponse {
        let keys: Set = ["id", "type", "uri", "title", "startDateTime", "durationSec", "repeatType"]
        guard let sent = Self.parameter(of: object), Set(sent.keys).subtracting(["eventId"]) == keys,
              sent["id"] is String, let repeatType = sent["repeatType"] as? String,
              Self.repeatTypes.contains(repeatType), mounted else { return refused(id) }
        func sentAs(_ field: String, _ held: String) -> Bool {
            (sent[field] as? String).map { $0.unicodeScalars.elementsEqual(held.unicodeScalars) } ?? false
        }
        guard let index = held.firstIndex(where: { $0.type == "recording" && sentAs("id", $0.id) }) else {
            return json(["error": [41200, "no such schedule"], "id": id])
        }
        let schedule = held[index]
        guard sentAs("type", schedule.type), sentAs("uri", schedule.uri), sentAs("title", schedule.title),
              sentAs("startDateTime", schedule.startDateTime), sent["durationSec"] as? Int == schedule.durationSec,
              schedule.eventId.map({ sentAs("eventId", String($0)) }) ?? (sent["eventId"] == nil),
              schedule.eventId != nil || repeatType != "title" else { return refused(id) }
        guard Self.suitsItsDay(repeatType, start: schedule.start) else {
            return json(["error": [7, "not to be reserved"], "id": id])
        }
        held[index].repeatType = repeatType
        return ok(#"[{"annotation":0}]"#, id)
    }

    private func ok(_ result: String, _ id: Int) -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: Data(#"{"result":\#(result),"id":\#(id)}"#.utf8))
    }

    // MARK: - the remote

    /// The keys of its remote as it lists them (`getRemoteControllerInfo`): the 53 keys of Sony's own app's
    /// television remote and the power key, `TvPower`, by their names and in the order a real one listed them
    /// among its 152. The names are Sony's and say nothing of a household. The codes are invented, each a frame
    /// in the shape of Sony's -- a kind, a device and a command, four bytes each, and an end of 3 -- for a device
    /// of this one's own numbering, the command its place in the list.
    public static let remoteKeys: [TVRemoteKey] = [
        "Num1", "Num2", "Num3", "Num4", "Num5", "Num6", "Num7", "Num8", "Num9", "Num0", "Num11", "Enter",
        "ChannelUp", "ChannelDown", "VolumeUp", "VolumeDown", "Mute", "TvPower", "MediaAudioTrack", "Tv", "TvInput",
        "Right", "Left", "Display", "Home", "Confirm", "Up", "Down", "EPG", "TenKey", "BSCS", "Ddata", "Stop", "Pause",
        "Play", "Rewind", "Forward", "Rec", "Return", "Blue", "Red", "Green", "Yellow", "SubTitle", "Digital", "Prev",
        "Next", "Mode3D", "SyncMenu", "OneTouchView", "FootballMode", "ActionMenu", "Help", "TvSatellite",
    ].enumerated().map { place, name in
        TVRemoteKey(name: name, code: Data([0, 0, 0, 1, 0, 0, 0, 0x7f, 0, 0, 0, UInt8(place + 1), 3])
            .base64EncodedString())
    }

    /// A key pressed, `X_SendIRCC` posted to `/sony/ircc`, as a real one was seen to answer one: refused with a
    /// bare 403 with no cookie, or one it did not give, and taken with an empty `X_SendIRCCResponse` with its own.
    /// It is put down in `calls` by the name its list gives the code, `?` for a code it does not list, beside
    /// whether a cookie or a PIN came. The power key turns its power over, from standby to active and back; every
    /// other key it takes changes nothing, in standby as well, as a real one took `VolumeUp` and `Home` there.
    /// A request that is not the action, or a code it does not list, is turned down with a fault carrying the
    /// invented error: what a real one answers either has not been seen.
    private func ircc(_ request: HTTPRequest) throws -> HTTPResponse {
        let sent = try? XmlNode.parse(request.body ?? Data())
        let code = sent?.firstDescendantText("IRCCCode")
        let name = Self.remoteKeys.first { $0.code == code }?.name
        let cookie = request.headers["Cookie"].map { String($0.dropFirst("auth=".count)) }
        calls.append("X_SendIRCC \(name ?? "?") cookie=\(cookie == nil ? "no" : "yes")"
                     + " pin=\(request.headers["Authorization"] == nil ? "no" : "yes")")
        bodies.append(String(decoding: request.body ?? Data(), as: UTF8.self))
        if silent { throw RecorderError.transport("The request timed out.") }
        guard let cookie, cookies.contains(cookie) else { return HTTPResponse(statusCode: 403) }
        guard request.method == "POST", request.headers["SOAPACTION"] == "\"\(ScalarClient.irccService)#X_SendIRCC\"",
              sent?.firstDescendant("X_SendIRCC") != nil, let name else {
            let fault = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\">"
                + "<s:Body><s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail>"
                + "<UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>\(Self.inventedError)</errorCode>"
                + "</UPnPError></detail></s:Fault></s:Body></s:Envelope>"
            return HTTPResponse(statusCode: 500, body: Data(fault.utf8))
        }
        if name == TVDriver.powerKey { power = power == "active" ? "standby" : "active" }
        let taken = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
            + "<u:X_SendIRCCResponse xmlns:u=\"\(ScalarClient.irccService)\"></u:X_SendIRCCResponse>"
            + "</s:Body></s:Envelope>"
        return HTTPResponse(statusCode: 200, body: Data(taken.utf8))
    }

    /// An answer whose values have to be escaped: titles and station names are whatever was put.
    private func json(_ object: [String: Any]) -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }
}
