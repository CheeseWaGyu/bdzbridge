import Foundation
import XCTest
@testable import RecorderKit

/// A link at work on the local network: the packet before the first ask, the wait for the local network
/// permission instead of a waking, the waking that gets no answer, and the search for a recorder the router has
/// moved. The app's own tests run with nothing on the LAN, where none of this happens; here the link is handed a
/// world of the test's own, which puts down what it was asked to do and answers as the test says. Also one rule
/// whose moment the app's tests cannot reach: silence met after another network sets the looks going again. And
/// one of a link's own life: let go of, it goes, though its driver is kept.
@MainActor
final class DeviceLinkTests: XCTestCase {
    /// The recorder's MAC and the UDN that ends with it: Sony's OUI and the rest zeroed, as everywhere in this
    /// repository, with a last digit of its own.
    static let mac = "f8:4e:17:00:00:01"
    static let udn = "uuid:00000000-0000-0000-0000-f84e17000001"
    /// Where the router moves the recorder to, in the tests that move it.
    static let moved = "192.0.2.20"
    static let noAnswer = "レコーダーが応答しません。電源とネットワーク接続を確かめてください。"

    /// A recorder at one address: it says who it is as the recorder of the vectors does, under the UDN it is
    /// given -- with `givesAGuide` false, as a model that gives no guide says it, `EPG_CAP` 00 -- and refuses the
    /// rest, which an attach does without, but for its network settings when it is given a wireless MAC to report
    /// in them. Each ask is put down in the world.
    actor Recorder: HTTPTransport {
        private let host: String
        private let description: String
        private let wireless: String?
        private var silent: Bool
        private var busy = false
        private weak var world: LinkWorld?

        init(at host: String, udn: String, givesAGuide: Bool = true, wireless: String? = nil, silent: Bool = false,
             world: LinkWorld? = nil) {
            self.host = host
            self.wireless = wireless
            self.silent = silent
            self.world = world
            let xml = (try? Vectors.load("description.json"))?.string("description_xml") ?? ""
            let named = xml.replacingOccurrences(of: "uuid:00000000-0000-0000-0000-000000000000", with: udn)
            description = givesAGuide ? named : named.replacingOccurrences(of: ">01</s-bras:EPG_CAP>",
                                                                           with: ">00</s-bras:EPG_CAP>")
        }

        func goSilent(_ value: Bool = true) { silent = value }
        /// Busy with somebody else's request, which it says to every ask, the client's tries again included.
        func goBusy() { busy = true }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse {
            let asked = request.url.lastPathComponent
            await world?.put("ask \(asked) at \(host)")
            if silent { throw RecorderError.transport("The request timed out.") }
            if busy { return HTTPResponse(statusCode: 503) }
            if let wireless, request.headers["SOAPACTION"]?.contains("#X_GetPrivateIp") == true {
                let settings = "<network><macAddress>f8:4e:17:00:00:01</macAddress>"
                    + "<wirelessMacAddress>\(wireless)</wirelessMacAddress></network>"
                let body = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\">"
                    + "<s:Body><u:X_GetPrivateIpResponse xmlns:u=\"\(Upnp.pvrService)\"><Result>\(Soap.escape(settings))"
                    + "</Result></u:X_GetPrivateIpResponse></s:Body></s:Envelope>"
                return HTTPResponse(statusCode: 200, body: Data(body.utf8))
            }
            guard asked == "description.xml" else { return HTTPResponse(statusCode: 500) }
            return HTTPResponse(statusCode: 200, body: Data(description.utf8))
        }
    }

    /// A link to the recorder at `Stub.host`, woken by `mac` when there is one, whose waking gives up after a
    /// twentieth of a second rather than half a minute.
    private func makeLink(mac: String? = nil, wirelessMac: String? = nil, _ world: LinkWorld) -> DeviceLink {
        let link = DeviceLink(host: Stub.host, session: SessionState(mac: mac, wirelessMac: wirelessMac),
                              driver: RecorderDriver(holdingTheQueueWith: "held", wakingLimit: 0.05,
                                                     wakingInterval: .milliseconds(10), busyRetryDelay: 0...0),
                              environment: world.environment)
        link.owner = world
        return link
    }

    /// Puts the recorder at `host`, and hands it back for the test to silence or keep busy.
    @discardableResult
    private func place(at host: String = Stub.host, silent: Bool = false, in world: LinkWorld) -> Recorder {
        let recorder = Recorder(at: host, udn: Self.udn, silent: silent, world: world)
        world.devices[host] = recorder
        return recorder
    }

    /// The recorder at `host`, as a search of the subnet finds it.
    private func foundAt(_ host: String) -> RecorderDescription {
        RecorderDescription(host: host, port: 64220, friendlyName: "サンプルレコーダー", product: "BDZ",
                            model: "BDZ-SAMPLE", udn: Self.udn, epgCapable: true,
                            location: "http://\(host):64220/description.xml", via: "scan")
    }

    /// Waits for `condition`, half a minute at most, which a machine that stands still for seconds does not use
    /// up: for what the link's own tasks get round to.
    private func until(_ what: String, within seconds: Double = 30, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < end else { return XCTFail(what) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    // MARK: - the packet

    /// The packet goes before the first ask, from a connect and from the check before an operation: a recorder
    /// asleep is on its way up while the ask waits, and one awake ignores it. One that answered a moment ago is
    /// not made sure of at all.
    func testThePacketGoesBeforeTheFirstAsk() async {
        let world = LinkWorld()
        place(in: world)
        let link = makeLink(mac: Self.mac, world)
        let packetThenAsk = ["packet \(Self.mac) for \(Stub.host)", "ask description.xml at \(Stub.host)"]

        await link.connect()
        XCTAssertTrue(link.session.connected)
        XCTAssertEqual(world.onTheNetwork, packetThenAsk)

        world.events = []
        let up = await link.ensureUp()
        XCTAssertTrue(up)
        XCTAssertEqual(world.onTheNetwork, [], "a recorder that has just answered was made sure of")

        let madeSure = await link.ensureUp(evenIfRecent: true)
        XCTAssertTrue(madeSure)
        XCTAssertEqual(world.onTheNetwork, packetThenAsk)
    }

    /// A recorder does not say whether it is on the network by wire or by Wi-Fi, and one on Wi-Fi wakes only to
    /// its wireless MAC (issue #185): the packet goes to both, the one kept first, before the first ask.
    func testThePacketGoesToTheWirelessMACAsWell() async {
        let world = LinkWorld()
        place(in: world)
        let wireless = "f8:4e:17:00:00:02"
        let link = makeLink(mac: Self.mac, wirelessMac: wireless, world)

        await link.connect()

        XCTAssertTrue(link.session.connected)
        XCTAssertEqual(world.onTheNetwork, ["packet \(Self.mac) for \(Stub.host)", "packet \(wireless) for \(Stub.host)",
                                            "ask description.xml at \(Stub.host)"])
    }

    /// An attach hands the host the wireless MAC the recorder reports beside the other, as it came, for the host to
    /// keep or, when it is none, to leave the one kept.
    func testAnAttachHandsTheHostTheWirelessMACTheRecorderReports() async {
        for reported in ["f8:4e:17:00:00:02", ""] {
            let world = LinkWorld()
            world.devices[Stub.host] = Recorder(at: Stub.host, udn: Self.udn, wireless: reported, world: world)
            let link = makeLink(world)

            await link.connect()

            XCTAssertTrue(link.session.connected)
            XCTAssertEqual(world.wirelessMAC, reported)
        }
    }

    /// With no MAC there is nothing to send a packet to.
    func testWithNoMACNoPacketIsSent() async {
        let world = LinkWorld()
        place(in: world)
        let link = makeLink(world)

        await link.connect()

        XCTAssertTrue(link.session.connected)
        XCTAssertEqual(world.count("packet"), 0)
    }

    // MARK: - what the recorder says of itself

    /// An attach tells the host whether the recorder it took up gives a guide, as its description says, either
    /// way.
    func testAnAttachTellsTheHostWhetherTheRecorderGivesAGuide() async {
        for gives in [false, true] {
            let world = LinkWorld()
            world.devices[Stub.host] = Recorder(at: Stub.host, udn: Self.udn, givesAGuide: gives, world: world)
            let link = makeLink(world)

            await link.connect()

            XCTAssertTrue(link.session.connected)
            XCTAssertEqual(link.session.info?.epgCapable, gives, "set up wrong")
            XCTAssertEqual(world.givesAGuide, gives)
        }
    }

    // MARK: - the local network permission

    /// After a silent first ask the permission is asked about, and when it is what is in the way the app waits
    /// for it: no waking, which would be half a minute of nothing, and no search. The attempt stays given up until
    /// the permission comes, and then it connects.
    func testSilenceThatIsThePermissionWaitsForItInsteadOfWaking() async {
        let world = LinkWorld()
        let recorder = place(silent: true, in: world)
        world.blocked = true
        world.near = [Self.moved]
        world.found = foundAt(Self.moved)
        let link = makeLink(mac: Self.mac, world)

        await link.connect()

        XCTAssertEqual(world.count("permission at \(Stub.host)"), 1)
        XCTAssertTrue(link.session.connectBlocked)
        XCTAssertTrue(link.session.gaveUp)
        XCTAssertEqual(world.waitingAt, Stub.host)
        XCTAssertEqual(world.count("ask description.xml"), 1, "woken behind a permission that stops every ask")
        XCTAssertEqual(world.count("search"), 0)
        XCTAssertNil(world.problem)

        await recorder.goSilent(false)
        world.blocked = false
        await link.permissionArrived(true, at: Stub.host)

        XCTAssertTrue(link.session.connected)
        XCTAssertFalse(link.session.connectBlocked)
        XCTAssertFalse(link.session.gaveUp)
    }

    /// The permission that comes for an address the link has left connects nothing.
    func testThePermissionForAnAddressLeftConnectsNothing() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        place(at: Self.moved, in: world)
        world.blocked = true
        let link = makeLink(world)
        await link.connect()
        XCTAssertTrue(link.session.connectBlocked)

        link.host = Self.moved
        await link.permissionArrived(true, at: Stub.host)

        XCTAssertEqual(world.count("ask description.xml at \(Self.moved)"), 0)
        XCTAssertFalse(link.session.connected)
        XCTAssertFalse(link.session.connectBlocked)
    }

    /// The check before an operation asks about the permission too, and waits for it rather than wake.
    func testTheCheckBeforeAnOperationAsksAboutThePermissionToo() async {
        let world = LinkWorld()
        let recorder = place(in: world)
        let link = makeLink(mac: Self.mac, world)
        await link.connect()
        XCTAssertTrue(link.session.connected)

        await recorder.goSilent()
        world.blocked = true
        world.events = []
        let up = await link.ensureUp(evenIfRecent: true)

        XCTAssertFalse(up)
        XCTAssertTrue(link.session.connectBlocked)
        XCTAssertEqual(world.waitingAt, Stub.host)
        XCTAssertEqual(world.count("packet"), 1, "woken behind the permission")
        XCTAssertEqual(world.count("ask description.xml"), 1, "woken behind the permission")
    }

    /// A connect is what the wait was waiting to find out, one way or the other: it ends the wait.
    func testAConnectEndsTheWaitForThePermission() async {
        let world = LinkWorld()
        let recorder = place(silent: true, in: world)
        world.blocked = true
        let link = makeLink(world)
        await link.connect()
        XCTAssertEqual(world.waitingAt, Stub.host)

        await recorder.goSilent(false)
        world.blocked = false
        await link.connect()

        XCTAssertNil(world.waitingAt, "the wait for the permission went on beside a connect")
        XCTAssertTrue(link.session.connected)
    }

    /// So does letting go of the device: the permission that came would connect to a device the app has left.
    func testForgettingTheDeviceEndsTheWaitForThePermission() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        world.blocked = true
        let link = makeLink(world)
        await link.connect()
        XCTAssertEqual(world.waitingAt, Stub.host)

        link.forgetTheDevice()

        XCTAssertNil(world.waitingAt)
        XCTAssertFalse(link.session.connectBlocked)
    }

    // MARK: - silence

    /// Silence met after the phone was on another network for a while -- the Wi-Fi went and came back while a
    /// request was out -- is no reason to stay given up at home, where the phone is the same as before and after:
    /// the looks at the network start again, and the first finds that it moved since the last attempt. Without
    /// them the app stayed given up whenever the looks set going by the reports had run out first.
    func testSilenceAfterAnotherNetworkLooksAtTheNetworkAgain() async throws {
        let world = LinkWorld()
        place(in: world)
        let link = makeLink(world)
        await link.connect()
        XCTAssertTrue(link.session.connected)

        // A look while the phone was elsewhere, as a report of the Wi-Fi going leaves it.
        link.session.noted(network: "elsewhere")
        link.lost()
        XCTAssertTrue(link.session.gaveUp)

        try await until("the app stayed given up at home") { link.session.connected && !link.session.gaveUp }
    }

    // MARK: - waking, and a recorder that has moved

    /// A recorder that answered, if only to say it is busy, is there: it is neither woken nor looked for, and not
    /// given up on.
    func testARecorderThatAnswersBusyIsNeitherWokenNorLookedFor() async {
        let world = LinkWorld()
        await place(in: world).goBusy()
        world.near = [Self.moved]
        world.found = foundAt(Self.moved)
        let link = makeLink(mac: Self.mac, world)

        await link.connect()

        XCTAssertEqual(world.count("packet"), 1, "a recorder that answered was woken")
        XCTAssertEqual(world.count("search"), 0)
        XCTAssertFalse(link.session.gaveUp)
        XCTAssertFalse(link.session.connected)
    }

    /// A waking that gets no answer, and a search that finds nothing after it, give up and say why: the waking's
    /// line, put back after the search.
    func testAWakingThatGetsNoAnswerGivesUpAndSaysSo() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        world.near = [Self.moved]
        let link = makeLink(mac: Self.mac, world)

        await link.connect()

        XCTAssertGreaterThan(world.count("ask description.xml"), 1, "not asked again after the packet")
        XCTAssertEqual(world.count("search"), 1)
        XCTAssertTrue(link.session.gaveUp)
        XCTAssertEqual(world.problem, Self.noAnswer)
    }

    /// Silence is said once, at a waking too. What a write or a reservation that met silence left on the line --
    /// that it may have arrived, which is all the reader has to go by -- is not cleared as the waking begins,
    /// nor written over by its giving up, nor by the search after it; any other line is, as above.
    func testAWakingThatGetsNoAnswerLeavesWhatSomethingSentSaid() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        world.near = [Self.moved]
        let link = makeLink(mac: Self.mac, world)

        for said in [RecorderDriver.mayHaveArrived, RecorderDriver.heldAfterSilence] {
            world.problem = said
            world.events = []
            await link.connect()

            XCTAssertGreaterThan(world.count("ask description.xml"), 1, "not asked again after the packet")
            XCTAssertEqual(world.count("search"), 1)
            XCTAssertTrue(link.session.gaveUp)
            XCTAssertEqual(world.problem, said, "the waking wrote over what was sent and may have arrived")
        }

        world.problem = "left by the request before"
        await link.connect()
        XCTAssertEqual(world.problem, Self.noAnswer)
    }

    /// The wireless MAC alone is enough to wake by, as it is to send the first packet by: a recorder on Wi-Fi whose
    /// wired MAC was never kept is woken and waited for, not left silent after one ask. It is not looked for at
    /// another address, which goes by the wired MAC its UDN ends with.
    func testARecorderKnownByItsWirelessMACAloneIsWoken() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        world.near = [Self.moved]
        world.found = foundAt(Self.moved)
        let wireless = "f8:4e:17:00:00:02"
        let link = makeLink(wirelessMac: wireless, world)

        await link.connect()

        XCTAssertEqual(world.count("packet"), 2, "the waking sent no packet of its own")
        XCTAssertEqual(world.count("packet \(wireless) for \(Stub.host)"), 2)
        XCTAssertTrue(world.begun.contains("レコーダーを起動しています（0 秒）"), "the recorder was not waited for")
        XCTAssertGreaterThan(world.count("ask description.xml"), 1, "not asked again after the packet")
        XCTAssertEqual(world.count("search"), 0, "looked for by a MAC it has not got")
        XCTAssertTrue(link.session.gaveUp)
        XCTAssertEqual(world.problem, Self.noAnswer)
    }

    /// The packet the waking sends again, after the attempt's own, goes to both MACs as the first did, the one kept
    /// first, and after the first ask.
    func testThePacketTheWakingSendsAgainGoesToBothMACs() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        let wireless = "f8:4e:17:00:00:02"
        let link = makeLink(mac: Self.mac, wirelessMac: wireless, world)

        await link.connect()

        let both = ["packet \(Self.mac) for \(Stub.host)", "packet \(wireless) for \(Stub.host)"]
        let ask = "ask description.xml at \(Stub.host)"
        XCTAssertEqual(Array(world.onTheNetwork.prefix(5)), both + [ask] + both)
        XCTAssertEqual(world.count("packet"), 4)
        XCTAssertTrue(link.session.gaveUp)
    }

    /// A recorder silent where it was, and not woken there, is looked for once on the subnet by the MAC its UDN
    /// ends with. Found, it is the recorder the app had and nothing of it is forgotten: the address moves --
    /// written down, then where the MAC was read -- and it is attached there with a client of its own.
    func testARecorderThatMovedIsFoundByItsMACAndFollowed() async {
        let world = LinkWorld()
        let recorder = place(in: world)
        let link = makeLink(mac: Self.mac, world)
        await link.connect()
        XCTAssertTrue(link.session.connected)

        await recorder.goSilent()
        place(at: Self.moved, in: world)
        world.near = [Self.moved]
        world.found = foundAt(Self.moved)
        world.events = []
        await link.connect()

        XCTAssertEqual(link.host, Self.moved)
        XCTAssertEqual(link.client?.host, Self.moved)
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        XCTAssertFalse(link.session.gaveUp)
        XCTAssertEqual(link.session.mac, Self.mac)
        XCTAssertEqual(world.macReadAt, Self.moved)
        XCTAssertEqual(world.count("search"), 1)
        XCTAssertEqual(world.count("another device"), 0, "the recorder that moved was taken for another")
        let saves = world.events.filter { $0.hasPrefix("address") || $0.hasPrefix("MAC read at") }
        XCTAssertEqual(Array(saves.prefix(2)), ["address \(Self.moved)", "MAC read at \(Self.moved)"])
        let search = world.events.firstIndex { $0.hasPrefix("search") } ?? 0
        let lastAskWhereItWas = world.events.lastIndex { $0 == "ask description.xml at \(Stub.host)" } ?? .max
        XCTAssertLessThan(lastAskWhereItWas, search, "looked for before the waking was over")
    }

    /// Not looked for while the MAC kept was read at another address: after the reader types another recorder's
    /// address the MAC is still the last one's, and the search would go back to the recorder just left.
    func testNoSearchWhileTheMACWasReadAtAnotherAddress() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        world.near = [Self.moved]
        world.found = foundAt(Self.moved)
        world.macReadAt = "192.0.2.99"
        let link = makeLink(mac: Self.mac, world)

        await link.connect()

        XCTAssertEqual(world.count("search"), 0)
        XCTAssertEqual(link.host, Stub.host)
        XCTAssertTrue(link.session.gaveUp)
    }

    /// Nor where the app gives nowhere to look: in the demo, in the background, on a Wi-Fi the address is not on.
    func testNoSearchWithNowhereToLook() async {
        let world = LinkWorld()
        place(silent: true, in: world)
        world.found = foundAt(Self.moved)
        let link = makeLink(mac: Self.mac, world)

        await link.connect()

        XCTAssertEqual(world.count("search"), 0)
        XCTAssertTrue(link.session.gaveUp)
    }

    /// The check before an operation wakes the recorder but does not look for it elsewhere: silence after the
    /// waking leaves the app offline, given up, where it was.
    func testTheCheckBeforeAnOperationDoesNotLookElsewhere() async {
        let world = LinkWorld()
        let recorder = place(in: world)
        let link = makeLink(mac: Self.mac, world)
        await link.connect()

        await recorder.goSilent()
        place(at: Self.moved, in: world)
        world.near = [Self.moved]
        world.found = foundAt(Self.moved)
        world.events = []
        let up = await link.ensureUp(evenIfRecent: true)

        XCTAssertFalse(up)
        XCTAssertGreaterThan(world.count("packet"), 1, "not woken")
        XCTAssertEqual(world.count("search"), 0)
        XCTAssertEqual(link.host, Stub.host)
        XCTAssertTrue(link.session.gaveUp)
        XCTAssertTrue(link.offline)
    }

    /// The check's probe out when the reader chooses another address and the recorder there is connected to,
    /// and then met with silence. The silence is the recorder's let go of: the one connected to now is neither
    /// marked silent nor given up on, nothing is said over the line its connect left, and the check answers that
    /// the device was let go of. The same when the connect to the new address met silence itself: what that
    /// connect said stays, with nothing of the check's said over it. And the same with a MAC kept, which goes
    /// with the recorder and not with its address: the check does nothing more about a silence that is not the
    /// device in play's -- the permission is not asked about, and the recorder let go of is not woken, which
    /// would clear the line, send packets and ask the address it left, and then say that it did not answer.
    func testACheckThatMeetsSilenceAfterTheRecorderWasLetGoOfLeavesTheNewcomerAlone() async throws {
        let rows: [(newcomerAnswers: Bool, mac: String?)] = [(true, nil), (false, nil), (true, Self.mac),
                                                             (false, Self.mac)]
        for (newcomerAnswers, mac) in rows {
            let world = LinkWorld()
            let first = try ScriptedRecorder(at: Stub.host, udn: Self.udn, world: world)
            world.devices[Stub.host] = first
            place(at: Self.moved, silent: !newcomerAnswers, in: world)
            let link = makeLink(mac: mac, world)
            await link.connect()
            XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")

            await first.hold()
            let checking = Task { await link.check(evenIfRecent: true) }
            await first.whenHeld()
            link.forgetTheDevice()
            link.host = Self.moved
            await link.connect()
            XCTAssertEqual(link.session.connected, newcomerAnswers)
            let left = "left by the connect to the new address"
            world.problem = left
            let gaveUp = link.session.gaveUp
            let since = world.events.count
            await first.answer(.silence)
            await first.letGo()

            let came = await checking.value
            let what = (newcomerAnswers ? "the newcomer connected" : "the newcomer silent too")
                + (mac == nil ? "" : ", a MAC kept")
            if case .notUp(.letGo) = came {} else { XCTFail("the check answered \(came): \(what)") }
            XCTAssertEqual(link.session.connected, newcomerAnswers, "the check's silence was taken: \(what)")
            XCTAssertEqual(link.session.unreachable, !newcomerAnswers, what)
            XCTAssertEqual(link.session.gaveUp, gaveUp, what)
            XCTAssertEqual(world.problem, left, "the check's silence was said: \(what)")
            XCTAssertEqual(Array(world.events[since...]), [],
                           "the check went on after a silence that was not the newcomer's: \(what)")
        }
    }

    // MARK: - a television that has moved

    /// Another television's MAC: Sony's OUI and the rest zeroed, with a last digit of its own.
    static let otherTV = "f8:4e:17:00:00:0b"
    /// An address of the subnet where nothing answers, beside the one the television moves to.
    static let nobodyHere = "192.0.2.19"

    /// The television, saved by its MAC as a launch has it, registered with a cookie it gave out a moment ago:
    /// no renewal is due, so a registration sent to anything is a wrong one.
    private func registeredTelevision(at host: String? = Stub.host, in world: LinkWorld) async -> DemoTV {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        if let host { world.devices[host] = television }
        return television
    }

    /// A link to the television saved at `Stub.host`, known by the MAC saved with it unless `saved` is nil.
    private func makeTVLink(saved: String? = DemoTV.mac, _ world: LinkWorld) -> DeviceLink {
        let credentials = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept",
                                                            cookieReceived: Date(), cookieMaxAge: 1_209_600))
        let link = DeviceLink(host: Stub.host, session: SessionState(device: saved),
                              driver: TVDriver(credentials: credentials, nickname: "RecBridge", inFront: { true }),
                              environment: world.environment)
        link.owner = world
        return link
    }

    /// What a device that is not the television heard, as long as it asked nothing but which television it is:
    /// a request of the one method that needs no registration, with no cookie and no PIN.
    private func onlyAskedWhichItIs(_ heard: [HTTPRequest]) -> Bool {
        heard.allSatisfy { request in
            request.headers["Cookie"] == nil && request.headers["Authorization"] == nil
                && String(decoding: request.body ?? Data(), as: UTF8.self).contains(#""getSystemSupportedFunction""#)
        }
    }

    private static let askedWhich = "getSystemSupportedFunction cookie=no pin=no"

    /// A television silent where it was saved is looked for once on its subnet, by the MAC it wakes on, with the
    /// strip saying so while the look is out and the line of what went wrong taken down until the look is over;
    /// found, it is the television the app had: the address moves -- written down -- and a client of its own
    /// attaches there, asking which television it is before anything carries the cookie. Nothing is woken and
    /// nothing registers.
    func testATelevisionSilentWhereItWasIsFoundByItsMACAndFollowed() async {
        let world = LinkWorld()
        let television = await registeredTelevision(in: world)
        let link = makeTVLink(world)
        await link.connect()
        XCTAssertTrue(link.session.connected)
        let before = link.client

        world.devices[Stub.host] = nil
        // The look asks every address at once and is over at the first that is the television saved, whatever
        // is still out at the others. What the strip says while it looks is read from inside the ask where
        // nobody is, so the television answers only once that has been read.
        world.devices[Self.moved] = StubTransport { request, _ in
            await eventually { await world.count("problem while looking") == 1 }
            return try await television.send(request)
        }
        world.devices[Self.nobodyHere] = StubTransport { _, _ in
            let line = await world.line
            let problem = await world.problem
            await world.put("line while looking: \(line ?? "none")")
            await world.put("problem while looking: \(problem ?? "none")")
            throw RecorderError.transport("Nothing is here.")
        }
        world.near = [Self.nobodyHere, Self.moved]
        world.events = []
        let calls = await television.calls.count
        await link.connect()

        XCTAssertEqual(link.host, Self.moved)
        XCTAssertEqual(link.client?.host, Self.moved)
        XCTAssertFalse(link.client === before, "the last client was kept")
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        XCTAssertFalse(link.session.gaveUp)
        XCTAssertNil(world.problem)
        XCTAssertEqual(world.count("search for television"), 1)
        XCTAssertTrue(world.events.contains("address \(Self.moved)"), "the new address was not written down")
        XCTAssertTrue(world.events.contains("line while looking: \(TVDriver.lookingLine)"), "the strip said nothing")
        XCTAssertTrue(world.events.contains("problem while looking: none"), "the silence was said while looking")
        XCTAssertNil(world.line, "a line was left up")
        XCTAssertEqual(world.count("packet"), 0)
        let heard = Array(await television.calls.dropFirst(calls))
        XCTAssertEqual(Array(heard.prefix(2)), [Self.askedWhich, Self.askedWhich], "the look, then the attach")
        XCTAssertEqual(heard.dropFirst(2).first, "getInterfaceInformation cookie=no pin=no")
        XCTAssertFalse(heard.contains { $0.hasPrefix("actRegister") || $0.hasPrefix("setPowerStatus") })
    }

    /// Another television on the subnet, and only that, is not the one saved: nothing is taken, the app gives up
    /// as on silence, and the line the attach left is put back. It was asked which television it is, and
    /// nothing else.
    func testAnotherTelevisionOnTheSubnetIsNotTakenForTheOneSaved() async {
        let world = LinkWorld()
        let other = DemoTV(mac: Self.otherTV)
        await other.knows("BDBridge:test", cookie: "kept")
        world.devices[Self.moved] = other
        world.near = [Self.moved]
        let link = makeTVLink(world)

        await link.connect()

        XCTAssertEqual(link.host, Stub.host)
        XCTAssertFalse(link.session.connected)
        XCTAssertTrue(link.session.gaveUp)
        XCTAssertEqual(world.count("search for television"), 1)
        XCTAssertEqual(world.problem, ScalarError.transport("no answer").explanation)
        XCTAssertEqual(world.count("address"), 0, "an address was written down")
        expectEqual(await other.calls, [Self.askedWhich])
    }

    /// Something that is not the television saved, answering at its address, is the television not being there:
    /// another television, by its MAC, or a device that is no television -- a printer, a router's page --
    /// which answers on port 80 with a status no television gives. The television is looked for past it and
    /// followed, and what answered at the old address was asked which television it is and nothing else: no
    /// cookie, no PIN, at most twice (the attach, and the look).
    func testATelevisionIsFollowedPastWhateverAnswersWhereItWas() async {
        let strangers: [(String, any HTTPTransport)] = [
            ("another television", DemoTV(mac: Self.otherTV)),
            ("a page on port 80", StubTransport(always: HTTPResponse(statusCode: 404))),
        ]
        for (what, stranger) in strangers {
            let world = LinkWorld()
            let television = await registeredTelevision(at: Self.moved, in: world)
            let heard = StubTransport { request, _ in try await stranger.send(request) }
            world.devices[Stub.host] = heard
            world.near = [Stub.host, Self.nobodyHere, Self.moved]
            let link = makeTVLink(world)

            await link.connect()

            XCTAssertEqual(link.host, Self.moved, what)
            XCTAssertTrue(link.session.connected, "\(what): \(world.problem ?? "no reason given")")
            XCTAssertNil(world.problem, what)
            XCTAssertEqual(world.count("search for television"), 1, what)
            let asked = await heard.requests
            XCTAssertTrue(onlyAskedWhichItIs(asked), "\(what) was asked more than which television it is")
            XCTAssertLessThanOrEqual(asked.count, 2, what)
            let calls = await television.calls
            XCTAssertEqual(calls.first, Self.askedWhich, what)
            XCTAssertFalse(calls.contains { $0.hasPrefix("actRegister") }, what)
            XCTAssertEqual(world.count("packet"), 0, what)
        }
    }

    /// With the television nowhere on the subnet, what answered at its address is not taken up and the app gives
    /// up as on silence, saying what answered: another television, or the status of a device that is no
    /// television. A television that refuses its first ask as a television does -- refusing the cookie, busy, in
    /// standby with its display off -- is the television, and is neither looked past nor given up on. A call for
    /// a PIN is looked past once, and with the television not found it is the registration wanted: nothing is
    /// given up on there either.
    func testWhatAnswersWhereTheTelevisionWasIsSaidWhenItIsNotFound() async {
        let page = ScalarError.http(status: 404, method: "getSystemSupportedFunction").explanation
        let strangers: [(String, any HTTPTransport, String)] = [
            ("another television", DemoTV(mac: Self.otherTV), TVDriver.anotherAnswered),
            ("a page on port 80", StubTransport(always: HTTPResponse(statusCode: 404)), page),
        ]
        for (what, stranger, line) in strangers {
            let world = LinkWorld()
            world.devices[Stub.host] = stranger
            world.near = [Stub.host, Self.nobodyHere]
            let link = makeTVLink(world)

            await link.connect()

            XCTAssertFalse(link.session.connected, what)
            XCTAssertTrue(link.session.gaveUp, what)
            XCTAssertEqual(world.count("search for television"), 1, what)
            XCTAssertEqual(world.problem, line, what)
        }

        let method = "getSystemSupportedFunction"
        let displayOff = HTTPResponse(statusCode: 200, body: Data(#"{"error":[40005,"display off"],"id":1}"#.utf8))
        let refusals: [(String, HTTPResponse, ScalarError)] = [
            ("asking for the registration", HTTPResponse(statusCode: 401), .http(status: 401, method: method)),
            ("refusing the cookie", HTTPResponse(statusCode: 403), .http(status: 403, method: method)),
            ("busy", HTTPResponse(statusCode: 503), .http(status: 503, method: method)),
            ("its display off", displayOff, .rpc(method: method, version: "1.0", code: 40005, message: "display off")),
        ]
        for (what, answer, error) in refusals {
            let world = LinkWorld()
            world.devices[Stub.host] = StubTransport(always: answer)
            world.near = [Stub.host, Self.nobodyHere]
            let link = makeTVLink(world)

            await link.connect()

            XCTAssertFalse(link.session.gaveUp, "a television \(what) was given up on")
            XCTAssertFalse(link.session.unreachable, what)
            XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, error.failure == .needsPairing, what)
            XCTAssertEqual(world.problem, error.explanation, what)
            let looks = error == .http(status: 401, method: method) ? 1 : 0
            XCTAssertEqual(world.count("search for television"), looks, "the looks past a television \(what)")
        }
    }

    /// Nothing is looked for while the session does not know which television this is: one that gave no MAC
    /// when it was registered.
    func testNoLookForATelevisionNotKnownByItsMAC() async {
        let world = LinkWorld()
        let television = await registeredTelevision(at: Self.moved, in: world)
        world.near = [Self.moved]
        let link = makeTVLink(saved: nil, world)

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 0)
        XCTAssertEqual(link.host, Stub.host)
        XCTAssertTrue(link.session.gaveUp)
        expectEqual(await television.calls, [])
    }

    /// Nor where the app gives nowhere to look: in the demo, in the background, on a Wi-Fi the address is not on.
    func testNoLookForATelevisionWithNowhereToLook() async {
        let world = LinkWorld()
        let television = await registeredTelevision(at: Self.moved, in: world)
        let link = makeTVLink(world)

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 0)
        XCTAssertNil(world.line, "the strip said it was looking")
        XCTAssertEqual(link.host, Stub.host)
        XCTAssertTrue(link.session.gaveUp)
        expectEqual(await television.calls, [])
    }

    /// A connect looks once, and a second time only when the network changed under its first attempt, which it
    /// then makes again; the check before an operation never looks elsewhere.
    func testATelevisionIsLookedForOncePerAttemptAndNeverByTheCheck() async {
        let world = LinkWorld()
        world.devices[Self.nobodyHere] = StubTransport { _, _ in
            await MainActor.run { world.network = "another" }
            throw RecorderError.transport("Nothing is here.")
        }
        world.near = [Self.nobodyHere]
        let link = makeTVLink(world)

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 2, "not looked for again on the network it moved to")
        XCTAssertTrue(link.session.gaveUp)

        let checked = LinkWorld()
        let television = await registeredTelevision(in: checked)
        let checking = makeTVLink(checked)
        await checking.connect()
        XCTAssertTrue(checking.session.connected)
        await television.goSilent()
        _ = await registeredTelevision(at: Self.moved, in: checked)
        checked.near = [Self.moved]

        let up = await checking.ensureUp(evenIfRecent: true)

        XCTAssertFalse(up)
        XCTAssertEqual(checked.count("search for television"), 0)
        XCTAssertEqual(checking.host, Stub.host)
        XCTAssertTrue(checking.session.gaveUp)
    }

    /// A look that found nothing is not made again on the same network, whatever brings the next connect, until
    /// the television has said it is the one saved: a television silent in standby would otherwise cost a look
    /// through the subnet at every launch, return and pull. Once it has answered, its next silence is looked
    /// past again; and another network is looked on afresh.
    func testALookThatFoundNothingIsNotMadeAgainOnTheSameNetwork() async {
        let world = LinkWorld()
        let television = await registeredTelevision(in: world)
        await television.goSilent()
        world.near = [Self.nobodyHere]
        let link = makeTVLink(world)

        await link.connect()
        await link.connect()
        XCTAssertEqual(world.count("search for television"), 1, "looked again on a network that had nothing")

        await television.goSilent(false)
        await link.connect()
        XCTAssertTrue(link.session.connected)
        await television.goSilent()
        await link.connect()
        await link.connect()
        XCTAssertEqual(world.count("search for television"), 2, "not looked for after it answered and went silent")

        world.network = "another"
        await link.connect()
        XCTAssertEqual(world.count("search for television"), 3, "not looked for on another network")
        XCTAssertEqual(world.count("packet"), 0)
        let calls = await television.calls
        XCTAssertFalse(calls.contains { $0.hasPrefix("actRegister") || $0.hasPrefix("setPowerStatus") })
    }

    /// What makes a look worth making again is the television saying it is the one saved, which it does before
    /// anything needs the registration: one that then turns the cookie down has still said it, and its next
    /// silence is looked past.
    func testALookIsMadeAgainOnceTheTelevisionSaidWhichItIsThoughItWantsTheRegistration() async {
        let world = LinkWorld()
        let television = DemoTV()   // knows no cookie of the app's
        world.devices[Stub.host] = television
        await television.goSilent()
        world.near = [Self.nobodyHere]
        let link = makeTVLink(world)
        await link.connect()
        XCTAssertEqual(world.count("search for television"), 1)

        await television.goSilent(false)
        await link.connect()
        XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, true)
        XCTAssertEqual(world.count("search for television"), 1)

        await television.goSilent()
        await link.connect()

        XCTAssertEqual(world.count("search for television"), 2, "not looked for after it said which it is")
    }

    /// An address as a router hands it out: what is behind it now answers each request, to a client made before
    /// the change as well.
    private actor Address: HTTPTransport {
        private var device: any HTTPTransport

        init(_ device: any HTTPTransport) { self.device = device }

        func handTo(_ device: any HTTPTransport) { self.device = device }

        func send(_ request: HTTPRequest) async throws -> HTTPResponse { try await device.send(request) }
    }

    /// The address changing hands while the app is connected, and the phone then joining another Wi-Fi with the
    /// same subnet: the check that follows asks which television answers, and reads another television -- one
    /// that would take the very cookie -- as something else in its place. The host is told, the app is not
    /// connected to it and not given up on, and nothing that needs the registration is asked from then on: the
    /// next operation is refused, and its check too. What answered heard which television it is and nothing
    /// else, never the cookie.
    func testTheCookieGoesToNothingThatTookTheAddressWhileConnected() async {
        let other = DemoTV(mac: Self.otherTV)
        await other.knows("BDBridge:test", cookie: "kept")
        let world = LinkWorld()
        let address = Address(await registeredTelevision(at: nil, in: world))
        world.devices[Stub.host] = address
        let link = makeTVLink(world)
        let driver = link.driver as? TVDriver
        await link.connect()
        XCTAssertEqual(driver?.canBeAsked, true)

        let heard = StubTransport { request, _ in try await other.send(request) }
        await address.handTo(heard)
        world.network = "another"
        world.events = []
        await link.networkChangedWhileOpen()

        XCTAssertEqual(world.count("another device on the check"), 1, "the host was not told")
        XCTAssertEqual(driver?.canBeAsked, false)
        XCTAssertFalse(link.session.connected)
        XCTAssertFalse(link.session.gaveUp, "another television was given up on as silence")
        expectNil(await driver?.reservations(), "the list was read")
        let up = await link.ensureUp(evenIfRecent: true)
        XCTAssertFalse(up, "the next check let the operation through")
        let asked = await heard.requests
        XCTAssertFalse(asked.isEmpty, "another television was not asked which television it is")
        XCTAssertTrue(onlyAskedWhichItIs(asked), "another television was asked more than which television it is")
    }

    /// A reservation the television holds, for a read to find and a delete to send.
    private static let held = DemoTV.Schedule(id: "recording.41", title: "サンプル劇場",
                                              start: Date().addingTimeInterval(7200), eventId: 12345)

    /// A link connected to the television saved, behind an address that can be handed to something else.
    private func connectedBehindAnAddress(_ world: LinkWorld) async -> (DeviceLink, TVDriver?, DemoTV, Address) {
        let television = await registeredTelevision(at: nil, in: world)
        await television.put([Self.held])
        let address = Address(television)
        world.devices[Stub.host] = address
        let link = makeTVLink(world)
        await link.connect()
        return (link, link.driver as? TVDriver, television, address)
    }

    /// A call for the registration at the check before an operation -- 401 or 403 to the ask of which television
    /// answers, from the television or from whatever has taken its address -- is read as an attach reads it: the
    /// registration is wanted, and said. Nothing is given up on and nothing is taken for another device, and
    /// nothing that carries the cookie is sent from then on: a read and a delete asked next send nothing at all.
    /// What answered heard which television it is and nothing else.
    func testACallForTheRegistrationAtTheCheckWantsItAndTheCookieGoesNowhere() async throws {
        for status in [401, 403] {
            let what = "HTTP \(status)"
            let world = LinkWorld()
            let (link, driver, _, address) = await connectedBehindAnAddress(world)
            let list = await driver?.reservations()
            let held = try XCTUnwrap(list?.first, what)

            let refusing = StubTransport(always: HTTPResponse(statusCode: status))
            await address.handTo(refusing)
            world.network = "another"
            world.events = []
            await link.networkChangedWhileOpen()

            XCTAssertEqual(driver?.facts.needsPairing, true, "\(what): the registration was not wanted")
            XCTAssertEqual(world.problem,
                           ScalarError.http(status: status, method: "getSystemSupportedFunction").explanation, what)
            XCTAssertFalse(link.session.gaveUp, what)
            XCTAssertEqual(world.count("another device on the check"), 0, what)
            expectNil(await driver?.reservations(), "\(what): the list was read")
            expectEqual(await driver?.cancel(held).deleted, Altered.notDone(ScalarError.notRegistered.explanation),
                        what)
            let asked = await refusing.requests
            XCTAssertEqual(asked.count, 1, "\(what): asked again")
            XCTAssertTrue(onlyAskedWhichItIs(asked), "\(what) was asked more than which television it is")
        }
    }

    /// A fault at the check before an operation -- busy, an HTTP status a television does not give, a page --
    /// says nothing of which device gave it. It is said as itself, as an attach says it, and not as another
    /// device; nothing is given up on and the app stays connected. Nothing that carries the cookie is sent on
    /// its strength: the read asked next, though the address answered a moment ago, asks again which television
    /// answers, and sends nothing after the same fault. Once the television answers there again, the next read
    /// asks the same and then goes.
    func testAFaultAtTheCheckIsSaidAsItselfAndTheNextOperationAsksAgain() async {
        let faults: [(String, Int)] = [("busy", 503), ("a fault", 500), ("a page on port 80", 404)]
        for (what, status) in faults {
            let world = LinkWorld()
            let (link, driver, television, address) = await connectedBehindAnAddress(world)

            let faulty = StubTransport(always: HTTPResponse(statusCode: status))
            await address.handTo(faulty)
            world.network = "another"
            world.events = []
            await link.networkChangedWhileOpen()

            XCTAssertEqual(world.problem,
                           ScalarError.http(status: status, method: "getSystemSupportedFunction").explanation, what)
            XCTAssertEqual(world.count("another device on the check"), 0, "\(what) was said to be another device")
            XCTAssertTrue(link.session.connected, what)
            XCTAssertFalse(link.session.gaveUp, "\(what) was given up on")
            XCTAssertEqual(driver?.facts.needsPairing, false, what)
            expectNil(await driver?.reservations(), "\(what): the list was read")
            let asked = await faulty.requests
            XCTAssertEqual(asked.count, 2, "\(what): the read did not ask again")
            XCTAssertTrue(onlyAskedWhichItIs(asked), "\(what): the cookie went")

            await address.handTo(television)
            let calls = await television.calls.count
            let list = await driver?.reservations()
            XCTAssertEqual(list?.count, 1, what)
            XCTAssertNil(world.problem, what)
            expectEqual(Array(await television.calls.dropFirst(calls)),
                        [Self.askedWhich, "getScheduleList cookie=yes pin=no"], what)
        }
    }

    /// A call for a PIN where the television was, with its MAC saved, is looked past as silence is: the
    /// television is looked for by its MAC and followed where it answers. The first ask needs no registration,
    /// and a television has been seen to call for a PIN only when it is asked to register, with its panel on: a
    /// router's or a camera's login answers so. What called for it heard which television it is and nothing
    /// else.
    func testATelevisionIsFollowedPastACallForAPINWhereItWas() async {
        let world = LinkWorld()
        let television = await registeredTelevision(at: Self.moved, in: world)
        let login = StubTransport(always: HTTPResponse(statusCode: 401))
        world.devices[Stub.host] = login
        world.near = [Stub.host, Self.nobodyHere, Self.moved]
        let link = makeTVLink(world)

        await link.connect()

        XCTAssertEqual(link.host, Self.moved)
        XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
        XCTAssertNil(world.problem)
        XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, false)
        XCTAssertEqual(world.count("search for television"), 1)
        let asked = await login.requests
        XCTAssertTrue(onlyAskedWhichItIs(asked), "what called for a PIN was asked more than which television it is")
        XCTAssertLessThanOrEqual(asked.count, 2)
        let calls = await television.calls
        XCTAssertEqual(calls.first, Self.askedWhich)
        XCTAssertFalse(calls.contains { $0.hasPrefix("actRegister") })
    }

    /// Found by the look where the call for a PIN came from, the television is the one calling for it there: the
    /// registration is wanted, as an attach that makes no look says, and it is not asked again. Nothing is given
    /// up on, and the next connect on the same network makes no look.
    func testACallForAPINWhereTheTelevisionStillIsWantsTheRegistrationAfterTheLook() async {
        let world = LinkWorld()
        let television = await registeredTelevision(at: nil, in: world)
        // Every ask calls for a PIN but the look's, which the television answers.
        let calling = StubTransport { request, index in
            guard index == 1 else { return HTTPResponse(statusCode: 401) }
            return try await television.send(request)
        }
        world.devices[Stub.host] = calling
        world.near = [Stub.host, Self.nobodyHere]
        let link = makeTVLink(world)
        let pin = ScalarError.http(status: 401, method: "getSystemSupportedFunction").explanation

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 1)
        XCTAssertTrue(world.begun.contains(TVDriver.lookingLine), "the strip said nothing")
        XCTAssertEqual(link.host, Stub.host)
        XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, true)
        XCTAssertEqual(world.problem, pin)
        XCTAssertFalse(link.session.gaveUp)
        XCTAssertFalse(link.session.unreachable)
        var asked = await calling.requests
        XCTAssertEqual(asked.count, 2, "asked again after the look")
        XCTAssertTrue(onlyAskedWhichItIs(asked))

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 1, "looked again on the same network")
        XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, true)
        XCTAssertEqual(world.problem, pin)
        XCTAssertFalse(link.session.gaveUp)
        asked = await calling.requests
        XCTAssertEqual(asked.count, 3)
        XCTAssertTrue(onlyAskedWhichItIs(asked))
    }

    /// With no MAC saved there is nothing to look for the television by: a call for a PIN at the first ask is the
    /// registration wanted, as ever. Nothing is looked for, and the session never goes through silence.
    func testACallForAPINWithNoMACSavedWantsTheRegistrationWithoutALook() async {
        let world = LinkWorld()
        let television = await registeredTelevision(at: Self.moved, in: world)
        world.devices[Stub.host] = StubTransport(always: HTTPResponse(statusCode: 401))
        world.near = [Self.moved]
        let link = makeTVLink(saved: nil, world)

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 0)
        XCTAssertEqual(world.count("permission"), 0, "looked past as silence")
        XCTAssertEqual(link.host, Stub.host)
        XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, true)
        XCTAssertEqual(world.problem, ScalarError.http(status: 401, method: "getSystemSupportedFunction").explanation)
        XCTAssertFalse(link.session.gaveUp)
        expectEqual(await television.calls, [])
    }

    /// A read whose check passed just before a connect put a client of its own in the link, and the address
    /// handed meanwhile to another television: the read sends nothing with the cookie to the new client, which
    /// has not heard which television answers there.
    func testAReadWhoseCheckPassedBeforeAConnectSendsNothingToItsNewClient() async throws {
        guard #available(macOS 26, iOS 26, *) else { throw XCTSkip("Task.immediate is wanted to start the read first") }
        let world = LinkWorld()
        let (link, driver, _, address) = await connectedBehindAnAddress(world)
        XCTAssertEqual(driver?.canBeAsked, true)
        let other = DemoTV(mac: Self.otherTV)
        await other.knows("BDBridge:test", cookie: "kept")
        let heard = StubTransport { request, _ in try await other.send(request) }
        await address.handTo(heard)

        let read = Task.immediate { await driver?.reservations() }
        await link.connect()
        _ = await read.value

        let asked = await heard.requests
        XCTAssertTrue(onlyAskedWhichItIs(asked), "the cookie went to another television")
        XCTAssertEqual(world.problem, TVDriver.anotherAnswered)
    }

    /// A call for a PIN where the television was, with a MAC saved and nowhere to look (the demo, the
    /// background, no subnet): the registration is wanted, as before there was a look, and nothing is given up.
    func testACallForAPINWithNowhereToLookWantsTheRegistration() async {
        let world = LinkWorld()
        _ = await registeredTelevision(at: Self.moved, in: world)
        world.devices[Stub.host] = StubTransport(always: HTTPResponse(statusCode: 401))
        world.near = []
        let link = makeTVLink(world)

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 0)
        XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, true, "the registration was not wanted")
        XCTAssertFalse(link.session.gaveUp, "given up as silence")
        XCTAssertEqual(world.problem, ScalarError.http(status: 401, method: "getSystemSupportedFunction").explanation)
    }

    /// A television followed past a call for a PIN to an address where it calls for one too: the registration
    /// is wanted there, nothing is given up, and the next connect on the same network makes no second look.
    func testATelevisionFollowedPastACallForAPINThatCallsForOneToo() async {
        let world = LinkWorld()
        let television = await registeredTelevision(at: nil, in: world)
        world.devices[Stub.host] = StubTransport(always: HTTPResponse(statusCode: 401))
        // The look's ask is answered by the television; the attach's after it calls for a PIN.
        world.devices[Self.moved] = StubTransport { request, index in
            guard index == 0 else { return HTTPResponse(statusCode: 401) }
            return try await television.send(request)
        }
        world.near = [Stub.host, Self.moved]
        let link = makeTVLink(world)

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 1)
        XCTAssertEqual(link.host, Self.moved)
        XCTAssertEqual((link.driver as? TVDriver)?.facts.needsPairing, true, "the registration was not wanted")
        XCTAssertFalse(link.session.gaveUp, "given up as silence")
        XCTAssertFalse(link.session.unreachable)

        await link.connect()

        XCTAssertEqual(world.count("search for television"), 1, "looked again on the same network")
    }

    // MARK: - a connect held off

    /// A connect the host holds off -- asked for on a return to the app, or by hand, each on a link of its own --
    /// asks nothing, and is owed: made once the host says the hold has lifted, and only once. Once too when the
    /// recorder refuses it before its attach -- busy with somebody else through every try -- though no attach
    /// has gone through to drop what was owed: a refusal is no silence, and the link has not given up.
    func testAConnectHeldOffIsMadeOnceTheHoldLifts() async {
        let asks: [(what: String, ask: @MainActor (DeviceLink) async -> Void)] = [
            ("on a return to the app", { await $0.returned(wasAway: true, busy: false) }),
            ("by hand", { await $0.connect() }),
        ]
        for (what, ask) in asks {
            let world = LinkWorld()
            place(in: world)
            let link = makeLink(world)

            world.holdsOffConnect = true
            await ask(link)
            XCTAssertEqual(world.count("ask description.xml"), 0, "a connect asked for \(what) was made while held off")
            XCTAssertFalse(link.session.connected, what)

            world.holdsOffConnect = false
            await link.connectIfOwed()
            XCTAssertEqual(world.count("ask description.xml"), 1,
                           "the connect asked for \(what) was not made once the hold lifted")
            XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
            await link.connectIfOwed()
            XCTAssertEqual(world.count("ask description.xml"), 1, "the connect asked for \(what) was made twice")
        }

        let world = LinkWorld()
        let recorder = place(in: world)
        await recorder.goBusy()
        let link = makeLink(world)
        world.holdsOffConnect = true
        await link.connect()
        XCTAssertEqual(world.count("ask description.xml"), 0, "a connect asked for by hand was made while held off")
        world.holdsOffConnect = false
        await link.connectIfOwed()
        let asked = world.count("ask description.xml")
        XCTAssertGreaterThan(asked, 0, "the connect refused was not made once the hold lifted")
        XCTAssertFalse(link.session.connected, "a recorder busy with somebody else was connected")
        XCTAssertFalse(link.session.gaveUp, "a refusal was given up on as silence")
        await link.connectIfOwed()
        XCTAssertEqual(world.count("ask description.xml"), asked, "the connect refused was made twice")
    }

    /// A connect held off is owed no more once something has done what it would have, or made it pointless: an
    /// attach meanwhile, a let-go of the device it was asked for, the app's leaving, silence met after it was
    /// owed. The hold lifted, nothing is asked.
    func testAConnectHeldOffIsDroppedByAnAttachALetGoTheAppsLeavingOrASilence() async {
        let world = LinkWorld()
        place(in: world)
        let link = makeLink(world)
        let ways: [(what: String, drop: @MainActor () async -> Void)] = [
            ("an attach meanwhile", {
                await link.connect()
                XCTAssertTrue(link.session.connected, world.problem ?? "no reason given")
            }),
            ("a let-go", { link.forgetTheDevice() }),
            ("the app's leaving", { link.dropTheConnectOwed() }),
            ("a silence after it was owed", { link.lost() }),
        ]
        for (what, drop) in ways {
            world.holdsOffConnect = true
            await link.returned(wasAway: true, busy: false)
            await link.connect()
            world.holdsOffConnect = false
            await drop()
            let asked = world.count("ask description.xml")
            await link.connectIfOwed()
            XCTAssertEqual(world.count("ask description.xml"), asked, "a connect held off was made after \(what)")
        }
    }

    // MARK: - letting go

    /// A link goes when the app lets go of it, though its driver is kept: the link holds the driver, and the
    /// driver holds its link only as long as something else does. Held both ways neither would ever go, and a
    /// recorder taken out of the app would leave its link behind with its client and its session.
    func testALinkLetGoOfGoesThoughItsDriverIsKept() async {
        let world = LinkWorld()
        place(in: world)
        let driver: any LinkDriver
        weak var link: DeviceLink?
        do {
            let made = makeLink(world)
            await made.connect()
            XCTAssertTrue(made.session.connected)
            XCTAssertTrue(made.driver is RecorderDriver)
            XCTAssertTrue(made.driver.link === made, "the driver was not told whose it is")
            driver = made.driver
            link = made
        }

        XCTAssertNil(link, "the driver keeps its link")
        XCTAssertNil(driver.link)
    }
}
