import Foundation

/// One recorder on the LAN. Every request goes through a serial queue because the recorder answers 503 to
/// concurrent calls, so hold on to a single client per device rather than making one per request.
public actor RecorderClient {
    /// Readable without waiting on the actor: it never changes, and a caller deciding whether this is the
    /// client for the address it wants should not have to give up its turn to find out.
    public nonisolated let host: String
    public let upnpPort: Int
    /// Where the EPG and logo files are served. Confirmed from the DLNA tree (`detectStreamPort`).
    public private(set) var streamPort: Int
    public private(set) var info: RecorderDescription?
    /// When the recorder last answered anything at all. A fault counts: only a recorder that is up can refuse
    /// something. Nil until the first answer. A BDZ-FBT4100 leaves the network after a quarter of an hour or so
    /// with nothing asked of it, and then says nothing, so how long it has been quiet tells a caller whether to
    /// make sure of it before asking. Recorded here, where every request passes, so that no answer is missed.
    public private(set) var lastAnswer: Date?

    private let transport: any HTTPTransport
    private let queue = SerialQueue()
    /// How many requests have been handed to the queue and are not back (`SerialQueue.inLine`): the one going,
    /// and those waiting behind it. Read by the tests, which wait for a request to be queued behind another.
    nonisolated var requestsInLine: Int {
        get async { await queue.inLine }
    }
    /// How long to wait, in seconds, before sending again what the recorder answered 503 to. See `send`.
    private let busyRetryDelay: ClosedRange<Double>
    /// How many times a request answered 503 is sent again before the 503 is thrown.
    static let busyRetries = 2
    /// How long the USB slot is waited for in the queue's round before a row that names it is sent
    /// (`send(_:consented:in:)`).
    public nonisolated let slotSettling: SlotSettling
    private var streamPortConfirmed: Bool
    /// Whether the DLNA tree has already been walked looking for the port. A tree that gives nothing away
    /// leaves `streamPortConfirmed` false, and asking again for every one of the eight guide files would
    /// cost eight fruitless walks, so it is asked once per client and the default stands after that.
    private var streamPortTried = false

    private static let soapTimeout: TimeInterval = 30
    private static let fileTimeout: TimeInterval = 120
    /// Long enough for a recorder that is there, short enough not to sit through a recorder that is not.
    /// A recorder off the network does not refuse a connection, it says nothing at all, so this is the
    /// whole wait before the caller can conclude it has gone.
    public static let probeTimeout: TimeInterval = 5

    /// While waiting for a recorder to come back from a magic packet. It answers in milliseconds once it is
    /// up, so a long timeout only makes the app notice late: with this, each look costs at most two seconds
    /// and the waking is seen almost as soon as it happens.
    public static let wakeProbeTimeout: TimeInterval = 2

    /// Its place among the clients of the link that made it, nil for a client made outside any link
    /// (`LinkClients`).
    nonisolated let place: LinkPlace?
    /// How long at most a request waits for the wire, nil for its own timeout (`LinkEnvironment.wireWaitLimit`).
    private let wireWaitLimit: TimeInterval?

    public init(host: String, transport: any HTTPTransport = URLSessionTransport(),
                upnpPort: Int = Upnp.port, streamPort: Int? = nil, busyRetryDelay: ClosedRange<Double> = 0.5...1,
                slotSettling: SlotSettling = .afterAWaking) {
        self.init(host: host, transport: transport, upnpPort: upnpPort, streamPort: streamPort,
                  busyRetryDelay: busyRetryDelay, slotSettling: slotSettling, madeBy: nil)
    }

    /// A client of a link's, given its place among the clients the link has made (`clients`), and how long at
    /// most a request of it waits for the wire (`onTheWire`), nil for its own timeout.
    init(host: String, transport: any HTTPTransport, upnpPort: Int = Upnp.port, streamPort: Int? = nil,
         busyRetryDelay: ClosedRange<Double>, slotSettling: SlotSettling, madeBy clients: LinkClients?,
         waitingForTheWireAtMost wireWaitLimit: TimeInterval? = nil) {
        place = clients?.enrol()
        self.wireWaitLimit = wireWaitLimit
        self.host = host
        self.upnpPort = upnpPort
        self.transport = transport
        self.busyRetryDelay = busyRetryDelay
        self.slotSettling = slotSettling
        self.streamPort = streamPort ?? Upnp.defaultStreamPort
        self.streamPortConfirmed = streamPort != nil
    }

    // MARK: - identity

    /// Reads `description.xml`, which is also how a candidate found by a scan is confirmed to be a recorder.
    ///
    /// One request, and a short `timeout` really does bound it: the walk for the port the guide files are
    /// served on, up to eight SOAP browses which the timeout would not reach, happens where its answer is
    /// needed, in `guideFile`. Done here, it made a probe meant to cost two seconds cost minutes. A 503 is the
    /// recorder busy, not something else at its address: it is thrown as `busy` (see `send`).
    @discardableResult
    public func describe(via: String = "manual", timeout: TimeInterval? = nil) async throws
        -> RecorderDescription {
        try await describe(via: via, timeout: timeout, keepingTheWire: false)
    }

    /// `describe`, for an attach, which has yet to hear which recorder this is: a description read keeps the
    /// wire at the address (`onTheWire`) until the attach lets it go (`letTheWireGo`), once the session has heard
    /// who answered and retired the clients that were the last recorder's. Let go of before that, what was queued
    /// on a client of the last one would go in between, to the recorder that has just described itself. Kept
    /// only when the description reads. What this client is handed meanwhile goes at once, and keeps the wire
    /// from the other clients as well until it is back: theirs once the attach has let it go and nothing of
    /// this client's is out.
    func describe(via: String = "manual", timeout: TimeInterval?, keepingTheWire: Bool) async throws
        -> RecorderDescription {
        let location = try url(port: upnpPort, path: "/description.xml")
        let response = try await send(HTTPRequest(url: location, timeout: timeout ?? Self.soapTimeout),
                                      asking: "description.xml", keepingTheWire: keepingTheWire)
        guard response.statusCode == 200,
              let described = Discovery.parseDescription(response.text, host: host, port: upnpPort,
                                                         location: location.absoluteString, via: via)
        else {
            if keepingTheWire { letTheWireGo() }
            throw RecorderError.notARecorder(host: host)
        }
        info = described
        return described
    }

    /// Lets go of the wire a description kept (`describe(via:timeout:keepingTheWire:)`): whoever waits for it at
    /// the address goes, once nothing else of this client's is out there. Nothing when it keeps none.
    nonisolated func letTheWireGo() {
        guard let place else { return }
        place.clients.letGoOfTheKept(at: host, by: place.number)
    }

    /// Walks the DLNA tree until an item carries a `<res>` URL; its port is where the guide files live.
    /// Keeps the current port when the tree gives nothing away.
    @discardableResult
    public func detectStreamPort(maxRequests: Int = 8) async throws -> Int {
        var queue = ["0"]
        var requests = 0
        while let objectID = queue.first, requests < maxRequests {
            queue.removeFirst()
            requests += 1
            let didl = try await browseChildren(objectID: objectID)
            guard let root = try? XmlNode.parse(didl) else { continue }
            for res in root.descendants("res") {
                if let port = URL(string: res.text.trimmingCharacters(in: .whitespacesAndNewlines))?.port {
                    streamPort = port
                    streamPortConfirmed = true
                    return port
                }
            }
            queue += root.descendants("container").compactMap { $0.attributes["id"] }
        }
        return streamPort
    }

    // MARK: - reservations

    public func reservations(count: Int = 200) async throws -> [Reservation] {
        try await reservationList(count: count).reservations
    }

    /// The list as `reservations` reads it, one request, with how many items the recorder returned -- counted
    /// before any is read, so that one that does not read as a reservation is counted all the same -- and how
    /// many it says it holds (`TotalMatches`), nil where it says none.
    func reservationList(count: Int = 200) async throws
        -> (reservations: [Reservation], returned: Int, total: Int?) {
        let answer = try await resultText(Upnp.xsrsControlURL, Upnp.xsrsService, "X_GetRecordScheduleList",
                                          [("SearchCriteria", ""), ("StartingIndex", "0"), ("RequestedCount", "\(count)"),
                                           ("SortCriteria", "-scheduledStartDateTime"), ("Filter", "*")])
        let items = try XsrsParse.items(inResult: answer.result)
        return (items.compactMap(XsrsParse.reservation), items.count, answer.totalMatches.flatMap { Int($0) })
    }

    /// Reservations that would clash with this one; the payload is the same as for creating it.
    public func conflicts(elements: String) async throws -> [Reservation] {
        let result = try await resultText(Upnp.xsrsControlURL, Upnp.xsrsService, "X_GetConflictList",
                                          [("Elements", elements)]).result
        return try XsrsParse.items(inResult: result).compactMap(XsrsParse.reservation)
    }

    /// Creates a reservation. The recorder answers with the new reservation's id, which nothing needs: the
    /// list read afterwards has it.
    public func create(_ request: ReservationRequest) async throws {
        _ = try await call(Upnp.xsrsControlURL, Upnp.xsrsService, "X_CreateRecordSchedule",
                           [("Elements", XsrsElements.create(request))])
    }

    /// Changes quality or repeat in place; the payload is the create item with its id filled in.
    public func updateReservation(id: String, _ request: ReservationRequest) async throws {
        _ = try await call(Upnp.xsrsControlURL, Upnp.xsrsService, "X_UpdateRecordSchedule",
                           [("Elements", XsrsElements.update(id: id, request))])
    }

    public func deleteReservation(id: String) async throws {
        _ = try await call(Upnp.xsrsControlURL, Upnp.xsrsService, "X_DeleteRecordSchedule",
                           [("RecordScheduleID", id)])
    }

    // MARK: - recordings

    /// One page of the recordings asked for by `destination`, as the recorder gives it: rows of any disk.
    public func titles(count: Int = 200, startingAt start: Int = 0,
                       on destination: String = RecorderDisk.internalID) async throws -> [RecordedTitle] {
        try await titlePage(count: count, start: start, on: destination).titles
    }

    /// Every recording, newest first, asked for as the internal disk's always were. One call returns at most 200,
    /// so this follows `TotalMatches`, by each page's own count. With no disk named every row the recorder gives
    /// is kept, as it always was: which list the recordings screen shows is not this function's to narrow. With
    /// one named, only the rows that say they are on it are kept, since the recorder takes a criteria it does not
    /// know for one that matches everything and so may answer the slot's with the internal disk's rows.
    public func allTitles(pageSize: Int = 200, on destination: String? = nil) async throws -> [RecordedTitle] {
        var all: [RecordedTitle] = []
        var start = 0
        while true {
            let page = try await titlePage(count: pageSize, start: start, on: destination ?? RecorderDisk.internalID)
            all += page.titles.filter { destination == nil || $0.destination == destination }
            start += page.count
            if page.count == 0 || start >= page.total { return all }
        }
    }

    private func titlePage(count: Int, start: Int,
                           on destination: String) async throws -> (titles: [RecordedTitle], count: Int, total: Int) {
        // No SearchCriteria for the internal disk, as the official client sends none, and for any other disk its
        // id in the form that client sends for a USB one, `recordDestinationID="USBHDD"` (no spaces, quoted). A
        // criteria the recorder cannot parse silently matches everything (docs/upnp/service-sweep.md).
        let criteria = destination == RecorderDisk.internalID ? "" : "recordDestinationID=\"\(destination)\""
        let answer = try await resultText(Upnp.xsrsControlURL, Upnp.xsrsService, "X_GetTitleList",
                                          [("SearchCriteria", criteria),
                                           ("StartingIndex", "\(start)"),
                                           ("RequestedCount", "\(count)"), ("SortCriteria", "-scheduledStartDateTime"),
                                           ("Filter", "*")])
        let items = try XsrsParse.items(inResult: answer.result)
        return (items.compactMap(XsrsParse.title), items.count, Int(answer.totalMatches ?? "") ?? 0)
    }

    /// Renames a recording or changes its protect / new flag. Send only what should change.
    public func updateTitle(id: String, title: String? = nil, protected: Bool? = nil, isNew: Bool? = nil) async throws {
        _ = try await call(Upnp.xsrsControlURL, Upnp.xsrsService, "X_UpdateTitle",
                           [("Elements", XsrsElements.titleUpdate(id: id, title: title, protected: protected,
                                                                  isNew: isNew))])
    }

    /// Deletes a recording. The recorder refuses protected ones, but answers success for an id it does not
    /// know, so check the recording exists first if that matters.
    public func deleteTitle(id: String) async throws {
        _ = try await call(Upnp.xsrsControlURL, Upnp.xsrsService, "X_DeleteTitle", [("TitleID", id)])
    }

    /// The programme description stored with a recording. Also the cheapest way to tell whether an id exists:
    /// an unknown one answers with UPnP error 820.
    public func titleDetail(id: String) async throws -> (summary: String, details: [String]) {
        let root = try XmlNode.parse(try await pvr("X_GetTitleDetail", [("Id", id)]))
        var summary = ""
        var details: [String] = []
        for child in root.children {
            let text = child.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if child.name == "summary" {
                summary = text
            } else if child.name.hasPrefix("detail") {
                details.append(text)
            }
        }
        return (summary, details)
    }

    // MARK: - the box itself

    public func playStatus() async throws -> [String: String] {
        let root = try XmlNode.parse(try await pvr("X_GetPlayStatus"))
        return Dictionary(root.children.map { ($0.name, $0.text) }, uniquingKeysWith: { first, _ in first })
    }

    public func firmwareVersion() async throws -> String {
        try XmlNode.parse(try await pvr("X_GetFirmwareVersion")).firstDescendantText("version") ?? ""
    }

    /// The recorder's own network settings. `macAddress` is the wired side, `wireless` the Wi-Fi side, and the
    /// answer does not say which of them the recorder is on the network by: a magic packet goes to both (issue
    /// #185: one on Wi-Fi did not wake to the wired one). Worth reading while the recorder is answering, because
    /// it is the only way an iOS app can learn the addresses to wake it at later: ARP is off limits.
    public func networkSettings() async throws -> NetworkSettings {
        let root = try XmlNode.parse(try await pvr("X_GetPrivateIp"))
        return NetworkSettings(mac: root.firstDescendantText("macAddress") ?? "",
                               wireless: root.firstDescendantText("wirelessMacAddress") ?? "",
                               address: root.firstDescendantText("ipAddress") ?? "",
                               usesDhcp: root.firstDescendantText("useDhcp") == "1")
    }

    /// Wakes the recorder out of network standby. `PowerOn` and `On` do not work, only `on`.
    @discardableResult
    public func powerOn() async throws -> String {
        try XmlNode.parse(try await pvr("X_PowerControl", [("Operation", "on")]))
            .firstDescendantText("powerstatus") ?? ""
    }

    /// Playback on the television attached to the recorder. `pause` toggles, so it resumes as well; `play`
    /// starts from the beginning whatever position is given. The recorder has to be fully on: in network
    /// standby it answers 880.
    public func playControl(titleID: String, operation: String, position: Int = 0) async throws {
        _ = try await call(Upnp.pvrControlURL, Upnp.pvrService, "X_PlayControlTitle",
                           [("TitleID", titleID), ("Operation", operation), ("Position", "\(position)")])
    }

    /// How long a play waits for a recorder in standby to come on (`RecorderDriver.play`, the driver's own limit
    /// unless it is given another), and so does a key of the remote that switches it on (`RecorderDriver.press`).
    /// How long a BDZ-FBT4100 takes has not been timed, so this is as generous as the wait for a magic packet;
    /// the wait ends as soon as it says it is on.
    public static let powerOnLimit: TimeInterval = 30

    /// Presses one key of the recorder's remote: `X_InputRemoteKey`, its one argument the key's name
    /// (`RecorderRemoteKey.name`), and nothing in the answer. Sony's own app was seen to send the names
    /// `RecorderRemoteKey.all` lists to a recorder that was on, and each was answered as taken. What a recorder
    /// in network standby answers a key, and what it answers a name it does not know, have not been seen: a fault
    /// is thrown as any call's is, so that an 880 reads as standby (`DeviceFailure.needsPower`) and any other code
    /// as the key turned down. Nothing is sent a second time for silence: a key pressed twice is pressed twice.
    public func sendKey(_ key: RecorderRemoteKey) async throws {
        _ = try await call(Upnp.pvrControlURL, Upnp.pvrService, "X_InputRemoteKey", [("RemoteKey", key.name)])
    }

    // MARK: - the recorder's own keyword conditions (おまかせ・まる録)

    /// Filter must be "*": unlike the title and reservation lists this one honours it, and an empty one drops
    /// the quality and the destination without a word.
    public func recorderRules() async throws -> [RecorderRule] {
        let result = try await pvr("X_GetPrefRecSettingList",
                                   [("SearchCriteria", ""), ("Filter", "*"), ("StartingIndex", "0"),
                                    ("RequestedCount", "200"), ("SortCriteria", ""), ("Format", "")])
        return try XsrsParse.objects(inResult: result).map(XsrsParse.recorderRule)
    }

    /// Answers with the new condition's id. The recorder renumbers a condition whenever its own screen edits it.
    public func createRecorderRule(_ request: RecorderRuleRequest) async throws -> String {
        let root = try await call(Upnp.pvrControlURL, Upnp.pvrService, "X_CreatePrefRecSetting",
                                  [("Elements", XsrsElements.recorderRule(request)), ("Format", "")])
        return root.firstDescendantText("SearchSettingID") ?? ""
    }

    public func deleteRecorderRule(id: String) async throws {
        _ = try await call(Upnp.pvrControlURL, Upnp.pvrService, "X_DeletePrefRecSetting", [("SearchSettingID", id)])
    }

    /// What the recorder says of one of the disks it records to, or nil when its answer describes none. Faults
    /// are thrown as any call's are. Whether a USB disk is there is `RecorderDriver.usbDisk`'s to decide, which
    /// lets nothing but silence out.
    public func disk(_ destination: String) async throws -> RecorderDisk? {
        let result = try await pvr("X_GetMediaInfo", [("recordDestinationID", destination)])
        return XsrsParse.disk(result, destination: destination)
    }

    public func liveChannelIDs(broadcastingType: Int) async throws -> [Int] {
        let root = try XmlNode.parse(try await pvr("X_GetLiveChList",
                                                   [("BroadcastType", "\(broadcastingType)"), ("SkipChannel", "0")]))
        let list = root.firstDescendantText("channelList") ?? ""
        return list.split(separator: "_").compactMap { Int($0) }
    }

    /// Capacity of a recording destination, in bytes. An answer without both numbers in it is thrown as
    /// `unexpectedAnswer`: read as nothing of either, it would be a full disk on screen and a warning that the
    /// recorder was running out of room. Only the internal disk's: whatever id it is given, a BDZ-FBT4100
    /// answers with its own disk's figures (`disk` reads the USB one).
    public func recordDestinationInfo(destination: String = RecorderDisk.internalID) async throws
        -> (totalBytes: Int, freeBytes: Int) {
        let action = "X_HDLnkGetRecordDestinationInfo"
        let root = try await call(Upnp.contentDirectoryControlURL, Upnp.contentDirectoryService, action,
                                  [("RecordDestinationID", destination)])
        guard let text = root.firstDescendantText("RecordDestinationInfo"),
              let info = try? XmlNode.parse(text),
              let total = info.attributes["totalCapacity"].flatMap({ Int($0) }),
              let free = info.attributes["availableCapacity"].flatMap({ Int($0) })
        else { throw RecorderError.unexpectedAnswer(action: action) }
        return (total, free)
    }

    /// Raw DIDL-Lite for a container's children.
    public func browseChildren(objectID: String, count: Int = 5,
                               controlPath: String = Upnp.contentDirectoryControlURL) async throws -> String {
        try await resultText(controlPath, Upnp.contentDirectoryService, "Browse",
                             [("ObjectID", objectID), ("BrowseFlag", "BrowseDirectChildren"), ("Filter", "*"),
                              ("StartingIndex", "0"), ("RequestedCount", "\(count)"), ("SortCriteria", "")]).result
    }

    // MARK: - guide files

    /// The raw EPG file for one broadcasting type, or nil when the recorder has no such channels, which it
    /// reports as HTTP 416.
    public func epgFile(_ broadcasting: String) async throws -> Data? {
        guard let name = Codes.epgFiles[broadcasting] else { return nil }
        return try await guideFile(named: name)
    }

    /// The guide for one broadcasting type, decoded. Nil when the recorder has no such channels.
    public func guide(_ broadcasting: String) async throws -> [GuideService]? {
        guard let file = try await epgFile(broadcasting) else { return nil }
        return try Epg.decode(file)
    }

    /// The station logos for one broadcasting type, decoded. The recorder rebuilds this file overnight, so a
    /// station whose logo has not been received yet is simply missing from the result.
    public func logos(_ broadcasting: String) async throws -> [StationLogo]? {
        guard let file = try await logoFile(broadcasting) else { return nil }
        return try LogoFile.decode(file)
    }

    public func logoFile(_ broadcasting: String) async throws -> Data? {
        guard let name = Codes.logoFiles[broadcasting] else { return nil }
        return try await guideFile(named: name)
    }

    /// The path really does start with two slashes; the media server does not answer otherwise.
    func guideFileURL(named name: String) throws -> URL {
        try url(port: streamPort, path: "//\(name)")
    }

    private func guideFile(named name: String) async throws -> Data? {
        if let info, !info.epgCapable { return nil }
        // The port is 60151 on every recorder seen so far, but it is asked for rather than assumed -- here,
        // where a guide file is actually wanted, and not on the way in.
        if !streamPortConfirmed, !streamPortTried {
            streamPortTried = true
            _ = try? await detectStreamPort()
        }
        let response = try await send(HTTPRequest(url: try guideFileURL(named: name), timeout: Self.fileTimeout),
                                      asking: name)
        switch response.statusCode {
        case 200: return response.body
        case 404, 416: return nil
        // Not `badResponse`: nothing here wanted XML. The recorder has simply got no file to give yet.
        default: throw RecorderError.guideFileMissing(name: name, status: response.statusCode)
        }
    }

    // MARK: - plumbing

    /// Throws rather than crashing on an address no URL can be made of: the address is saved as soon as it is
    /// set and read again at every launch, so a crash here would be a crash for good. Thrown before anything is
    /// sent, and not as silence: nothing was asked, so a magic packet would answer nothing.
    private func url(port: Int, path: String) throws -> URL {
        guard let url = RecorderAddress.url(host: host, port: port, path: path) else {
            throw RecorderError.badAddress(host: host)
        }
        return url
    }

    /// Every request goes through here, one at a time.
    ///
    /// A 503 is the recorder busy with another request -- from the official app, another phone, or this app's
    /// overnight run -- and says nothing about this one. So it is sent again, up to `busyRetries` times: after
    /// a random pause, so that two clients that met are not in step when they ask again, and inside the queue,
    /// so that nothing else of this client's goes in between. A 503 after that is thrown as `busy`, naming
    /// `asking`, rather than left to the callers, each of which would read it as it reads other statuses.
    ///
    /// A client of a link's sends nothing once it is retired (`LinkClients`): asked just before the request
    /// goes and before each time it is sent again, inside the queue, so that what was handed over before the
    /// device was let go of and waited its turn is not sent to whatever answers at the address now. Nor does it
    /// send beside another client of the same link that has a request on the wire at the same address, which
    /// the recorder would answer 503 or answer out of order (`onTheWire`).
    private func send(_ request: HTTPRequest, asking: String,
                      keepingTheWire: Bool = false) async throws -> HTTPResponse {
        let transport = self.transport
        let delay = busyRetryDelay
        let place = self.place, host = self.host
        let waitingAtMost = min(request.timeout, wireWaitLimit ?? request.timeout)
        let response = try await queue.run {
            var response = try await Self.onTheWire(request, through: transport, as: place, at: host,
                                                    waitingAtMost: waitingAtMost, keeping: keepingTheWire)
            var retries = 0
            while response.statusCode == 503, retries < Self.busyRetries {
                retries += 1
                try await Task.sleep(for: .seconds(Double.random(in: delay)))
                response = try await Self.onTheWire(request, through: transport, as: place, at: host,
                                                    waitingAtMost: waitingAtMost, keeping: keepingTheWire)
            }
            return response
        }
        lastAnswer = Date()
        if response.statusCode == 503 { throw RecorderError.busy(action: asking) }
        return response
    }

    /// Sends `request` once, as the client of a link's at `place`, or as any other client with no place. One of a
    /// link's sends nothing once retired, and waits while another client of the same link has a request on the
    /// wire at `host` -- from the moment it is sent until its transport returns, however it returns -- in the
    /// order the waits began: a new client's describe, and its reads, behind what the client before it still has
    /// out, which is at most that request's own timeout, a guide file's being for its whole transfer. A wait goes
    /// on no longer than `request`'s own timeout (`waitingAtMost`, which a test can make shorter): past it, the
    /// request goes as it would have, beside the other.
    /// Only what is on the wire is waited for, so nothing waits for a request that is waiting itself; and the
    /// wire is claimed afresh for each try after a 503, so that the other client's request can go in between.
    /// `keeping`: an answer other than a 503 keeps the wire, for the caller to let go (`letTheWireGo`). What
    /// the client sends meanwhile goes at once, and does not give the kept wire up as it comes back: the wire is
    /// the other clients' once the caller has let it go and nothing of this client's is out.
    private static func onTheWire(_ request: HTTPRequest, through transport: any HTTPTransport,
                                  as place: LinkPlace?, at host: String, waitingAtMost limit: TimeInterval,
                                  keeping: Bool) async throws -> HTTPResponse {
        guard let place else { return try await transport.send(request) }
        try place.mayStillSend()
        let claimed = await place.clients.claimTheWire(at: host, for: place.number, waitingAtMost: limit)
        var kept = false
        defer {
            if claimed, kept {
                place.clients.keep(at: host, by: place.number)
            } else if claimed {
                place.clients.release(at: host, by: place.number)
            }
        }
        // Retired while it waited: what let the device go came in the meantime.
        try place.mayStillSend()
        let response = try await transport.send(request)
        kept = keeping && response.statusCode != 503
        return response
    }

    /// One SOAP call. Throws when the recorder answers a fault, which it does with an HTTP 500 and an
    /// `errorCode` in the body.
    private func call(_ controlPath: String, _ service: String, _ action: String,
                      _ arguments: [(String, String)] = []) async throws -> XmlNode {
        let request = HTTPRequest(url: try url(port: upnpPort, path: controlPath), method: "POST",
                                  headers: Soap.headers(service: service, action: action),
                                  body: Data(Soap.body(service: service, action: action, arguments: arguments).utf8),
                                  timeout: Self.soapTimeout)
        let response = try await send(request, asking: action)
        guard let root = try? XmlNode.parse(response.body) else {
            throw RecorderError.badResponse(status: response.statusCode)
        }
        let code = Soap.errorCode(in: root)
        if response.statusCode != 200 || code != nil {
            throw RecorderError.soap(action: action, status: response.statusCode, code: code,
                                     body: String(response.text.prefix(500)))
        }
        return root
    }

    private func resultText(_ controlPath: String, _ service: String, _ action: String,
                            _ arguments: [(String, String)] = []) async throws
        -> (result: String, totalMatches: String?) {
        let root = try await call(controlPath, service, action, arguments)
        return (root.firstDescendantText("Result") ?? "", root.firstDescendantText("TotalMatches"))
    }

    private func pvr(_ action: String, _ arguments: [(String, String)] = []) async throws -> String {
        let root = try await call(Upnp.pvrControlURL, Upnp.pvrService, action, arguments)
        return root.firstDescendantText("Result") ?? ""
    }
}
