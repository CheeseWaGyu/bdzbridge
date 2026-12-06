import Foundation
import XCTest
@testable import RecorderKit

/// A television's control API as the client speaks it: the envelope, the answers in their two depths, the
/// errors, the registration with its cookie, its reservations read and deleted, its stations, a reservation
/// asked about and made, and the remote's keys read and pressed. The answers are written here in the
/// television's shapes with invented values: nothing in them comes from a real one but a few of the remote's
/// keys, which are Sony's names and codes, as a television listed them, and say nothing of a household.
final class ScalarClientTests: XCTestCase {
    private func ok(_ result: String, id: Int = 1) -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: Data(#"{"result":\#(result),"id":\#(id)}"#.utf8))
    }

    private func failed(_ code: Int, _ message: String) -> HTTPResponse {
        HTTPResponse(statusCode: 200, body: Data(#"{"error":[\#(code),"\#(message)"],"id":1}"#.utf8))
    }

    private func client(_ transport: StubTransport, _ credentials: TVCredentials? = nil) -> (ScalarClient, MemoryTVCredentials) {
        let store = MemoryTVCredentials(credentials)
        return (ScalarClient(host: Stub.host, transport: transport, credentials: store), store)
    }

    private func json(_ request: HTTPRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.body)) as? [String: Any])
    }

    /// Every request is a POST of `{method, id, params, version}` to `/sony/<service>` on port 80, and the id
    /// counts up.
    func testTheEnvelope() async throws {
        let transport = StubTransport(always: ok(#"[{"status":"standby"}]"#))
        let (tv, _) = client(transport)

        let status = try await tv.powerStatus()
        _ = try await tv.powerStatus()

        XCTAssertEqual(status, "standby")
        let sent = await transport.requests
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent[0].method, "POST")
        XCTAssertEqual(sent[0].url.absoluteString, "http://\(Stub.host):80/sony/system")
        XCTAssertEqual(sent[0].headers["Content-Type"], "application/json")
        XCTAssertNil(sent[0].headers["Cookie"], "a request that needs no registration carried the cookie")
        let first = try json(sent[0]), second = try json(sent[1])
        XCTAssertEqual(first["method"] as? String, "getPowerStatus")
        XCTAssertEqual(first["version"] as? String, "1.0")
        XCTAssertEqual((first["params"] as? [Any])?.count, 0)
        XCTAssertNotEqual(first["id"] as? Int, second["id"] as? Int)
    }

    /// What the television says it is, and the MAC it wakes on, which tells it from any other.
    func testWhatTheTelevisionSaysOfItself() async throws {
        let transport = StubTransport { request, _ in
            let method = (try? JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any])?["method"] as? String
            if method == "getInterfaceInformation" {
                return HTTPResponse(statusCode: 200, body: Data(#"""
                {"result":[{"productCategory":"tv","productName":"BRAVIA","modelName":"KJ-SAMPLE","serverName":"","interfaceVersion":"5.7.0"}],"id":1}
                """#.utf8))
            }
            return HTTPResponse(statusCode: 200, body: Data(#"""
            {"result":[[{"option":"WOL","value":"f8:4e:17:00:00:02"}]],"id":2}
            """#.utf8))
        }
        let (tv, _) = client(transport)

        let interface = try await tv.interface()
        let mac = try await tv.wakeOnLANAddress()

        XCTAssertEqual(interface, TVInterface(productCategory: "tv", productName: "BRAVIA", modelName: "KJ-SAMPLE",
                                              interfaceVersion: "5.7.0"))
        XCTAssertEqual(mac, "f8:4e:17:00:00:02")
    }

    /// What is at an address, asked with nothing registered and nothing changed there: a television, in
    /// standby or on, by its model; nothing, where nothing answers or the address is not one, which is sent
    /// nothing; and something that is no television, by what it calls itself or by answering as none does.
    func testWhatIsAtAnAddress() async {
        let standby = DemoTV(), on = DemoTV(power: "active"), silent = DemoTV()
        await silent.goSilent()
        let recorder = StubTransport(always: ok(#"[{"status":"active","productCategory":"recorder"}]"#))
        let stranger = StubTransport(always: HTTPResponse(statusCode: 404))
        let cases: [(any HTTPTransport, String, TVPresence)] = [
            (standby, Stub.host, .standby(model: DemoTV.model)), (on, Stub.host, .on(model: DemoTV.model)),
            (silent, Stub.host, .nothing), (standby, "192.0.2.10:80", .nothing),
            (recorder, Stub.host, .notATelevision), (stranger, Stub.host, .notATelevision),
        ]
        for (transport, host, expected) in cases {
            let tv = ScalarClient(host: host, transport: transport, credentials: MemoryTVCredentials(Self.kept))
            expectEqual(await tv.presence(), expected, "\(expected) at \(host)")
        }
        expectEqual(await standby.calls, ["getPowerStatus cookie=no pin=no",
                                          "getInterfaceInformation cookie=no pin=no"])
        expectEqual(await stranger.requests.count, 1, "asked on after an answer no television gives")

        // Short, and the caller's to say: the reader is waiting at a sheet for it.
        let asked = StubTransport(always: ok(#"[{"status":"active","productCategory":"tv","modelName":"KJ-SAMPLE"}]"#))
        let tv = ScalarClient(host: Stub.host, transport: asked, credentials: MemoryTVCredentials())
        _ = await tv.presence()
        _ = await tv.presence(timeout: 2)
        expectEqual(await asked.requests.map(\.timeout), [5, 5, 2, 2])
    }

    /// The method's own errors come as HTTP 200, and are read by code: only the codes seen from the methods the
    /// app calls mean anything to the rules.
    func testErrorsAreReadByTheirCode() async throws {
        let cases: [(HTTPResponse, DeviceFailure)] = [
            (failed(40005, "not power-on"), .needsPower),
            (failed(41222, "Overlapped with Other Schedules"), .alreadyThere),
            (failed(41200, "Schedule not found"), .unknownItem),
            (HTTPResponse(statusCode: 403), .needsPairing),
            (HTTPResponse(statusCode: 503), .busy),
        ]
        for (answer, expected) in cases {
            let (tv, _) = client(StubTransport(always: answer))
            do {
                _ = try await tv.powerStatus()
                XCTFail("no error for \(expected)")
            } catch let error as ScalarError {
                XCTAssertEqual(error.failure, expected)
            }
        }
        let (tv, _) = client(StubTransport(always: failed(7, "Illegal Request")))
        do {
            _ = try await tv.powerStatus()
            XCTFail("no error")
        } catch let error as ScalarError {
            XCTAssertEqual(error, .rpc(method: "getPowerStatus", version: "1.0", code: 7, message: "Illegal Request"))
            guard case .unexpected = error.failure else { return XCTFail("an unknown code read as \(error.failure)") }
            XCTAssertFalse(error.failure.turnsTheRequestDown, "an unknown code held a request back for good")
        }
    }

    /// Nothing answering is silence; an address that is not one sends nothing.
    func testSilenceAndABadAddress() async throws {
        let silent = StubTransport { _, _ in throw RecorderError.transport("The request timed out.") }
        let (tv, _) = client(silent)
        do {
            _ = try await tv.powerStatus()
            XCTFail("no error")
        } catch let error as ScalarError {
            XCTAssertEqual(error.failure, .silent)
            XCTAssertTrue(error.explanation.contains("テレビ"), error.explanation)
        }

        let nothing = StubTransport(always: ok("[]"))
        let bad = ScalarClient(host: "192.0.2.10:80", transport: nothing, credentials: MemoryTVCredentials())
        do {
            _ = try await bad.powerStatus()
            XCTFail("no error")
        } catch let error as ScalarError {
            XCTAssertEqual(error.failure, .badAddress)
        }
        let sent = await nothing.requests
        XCTAssertTrue(sent.isEmpty)
    }

    /// Unregistered, the television answers 401 and the app asks for the PIN; the same request with the PIN
    /// as a Basic password registers, and the cookie it brings is kept with its Max-Age. Neither carries a cookie.
    func testRegistering() async throws {
        let transport = StubTransport { request, _ in
            guard request.headers["Authorization"] != nil else {
                return HTTPResponse(statusCode: 401, body: Data(#"{"error":[401,"Unauthorized"],"id":1}"#.utf8),
                                    headers: ["WWW-Authenticate": #"Basic realm="Private Page""#])
            }
            return HTTPResponse(statusCode: 200, body: Data(#"{"result":[],"id":2}"#.utf8),
                                headers: ["Set-Cookie": "auth=invented-cookie; Path=/sony/; Max-Age=1209600; Expires=x"])
        }
        let (tv, store) = client(transport)

        let first = try await tv.register(clientID: "BDBridge:test", nickname: "RecBridge", pin: nil)
        XCTAssertEqual(first, .pinNeeded)
        XCTAssertNil(store.load(), "a 401 kept something")

        let before = Date()
        let second = try await tv.register(clientID: "BDBridge:test", nickname: "RecBridge", pin: "1234")
        XCTAssertEqual(second, .registered)
        let kept = try XCTUnwrap(store.load())
        XCTAssertEqual(kept.clientID, "BDBridge:test")
        XCTAssertEqual(kept.cookie, "invented-cookie")
        XCTAssertEqual(kept.cookieMaxAge, 1_209_600)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(kept.cookieReceived), before)

        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, ["/sony/accessControl", "/sony/accessControl"])
        XCTAssertNil(sent[0].headers["Authorization"])
        XCTAssertEqual(sent[1].headers["Authorization"], "Basic " + Data(":1234".utf8).base64EncodedString())
        XCTAssertTrue(sent.allSatisfy { $0.headers["Cookie"] == nil }, "the registration carried a cookie")
        let params = try XCTUnwrap(try json(sent[1])["params"] as? [Any])
        let client = try XCTUnwrap(params.first as? [String: Any])
        XCTAssertEqual(client["clientid"] as? String, "BDBridge:test")
        XCTAssertEqual(client["level"] as? String, "private")
    }

    /// A renewal is a registration with no PIN for the client id in the store, and its cookie is kept only while
    /// the store still holds that registration: one taken away while the request was out stays away.
    func testARenewalIsKeptOnlyWhileTheRegistrationIs() async throws {
        let renewed = HTTPResponse(statusCode: 200, body: Data(#"{"result":[],"id":1}"#.utf8),
                                   headers: ["Set-Cookie": "auth=renewed; Path=/sony/; Max-Age=1209600"])
        let (tv, store) = client(StubTransport(always: renewed), TVCredentials(clientID: "BDBridge:test", cookie: "kept"))
        let kept = try await tv.renew(nickname: "RecBridge")
        XCTAssertTrue(kept)
        XCTAssertEqual(store.load()?.clientID, "BDBridge:test")
        XCTAssertEqual(store.load()?.cookie, "renewed")

        let taken = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "kept"))
        let away = ScalarClient(host: Stub.host, transport: StubTransport { _, _ in
            taken.remove()
            return renewed
        }, credentials: taken)
        let keptAfterwards = try await away.renew(nickname: "RecBridge")
        XCTAssertFalse(keptAfterwards)
        XCTAssertNil(taken.load(), "a registration taken away while the renewal was out came back")
    }

    /// With its display off the television shows no PIN: a client it does not list is turned down with error
    /// 40005, which is not the television asking for its PIN, and nothing is kept. A renewal turned down -- that
    /// way, or with a 401 by a television that has let go of the app -- leaves the cookie in hand as it was.
    func testARegistrationTurnedDownKeepsNothing() async throws {
        let displayOff = failed(40005, "display off")
        let (tv, store) = client(StubTransport(always: displayOff))
        do {
            _ = try await tv.register(clientID: "BDBridge:test", nickname: "RecBridge", pin: nil)
            XCTFail("a registration turned down passed for one that wants a PIN")
        } catch let error as ScalarError {
            XCTAssertEqual(error.failure, .needsPower)
        }
        XCTAssertNil(store.load())

        let kept = TVCredentials(clientID: "BDBridge:test", cookie: "kept")
        let (off, held) = client(StubTransport(always: displayOff), kept)
        do {
            _ = try await off.renew(nickname: "RecBridge")
            XCTFail("a renewal turned down passed for one that went through")
        } catch let error as ScalarError {
            XCTAssertEqual(error.failure, .needsPower)
        }
        XCTAssertEqual(held.load(), kept)

        let (asked, same) = client(StubTransport(always: HTTPResponse(statusCode: 401)), kept)
        let renewed = try await asked.renew(nickname: "RecBridge")
        XCTAssertFalse(renewed)
        XCTAssertEqual(same.load(), kept)
    }

    /// A registration the phone could not keep -- the store keeps nothing, as a Keychain that cannot write keeps
    /// nothing and says nothing -- is not answered as made: what the store holds is read back once the cookie
    /// is saved, by the cookie and when it arrived, and the registration fails with a sentence of its own, what
    /// was kept before left as it was. So with nothing kept before, and with the same client id kept before
    /// with the very cookie the television gives again. A renewal the phone could not keep says it was not
    /// kept, the cookie before left in hand.
    func testARegistrationThePhoneCouldNotKeepIsNotAnsweredAsMade() async throws {
        let mac = ok(#"[[{"option":"WOL","value":"\#(DemoTV.mac)"}]]"#)
        let given = HTTPResponse(statusCode: 200, body: Data(#"{"result":[],"id":2}"#.utf8),
                                 headers: ["Set-Cookie": "auth=invented-cookie; Path=/sony/; Max-Age=1209600"])
        let before = TVCredentials(clientID: "BDBridge:test", cookie: "invented-cookie",
                                   cookieReceived: Date(timeIntervalSince1970: 1_793_000_000), cookieMaxAge: 1_209_600)
        for (name, kept) in [("nothing kept before", nil), ("the same cookie kept before", before)] {
            let store = KeepsNothing(kept)
            let tv = ScalarClient(host: Stub.host, transport: StubTransport { _, index in index == 0 ? mac : given },
                                  credentials: store)

            let enrolled = await tv.enrol(clientID: "BDBridge:test", nickname: "RecBridge", pin: "1234")

            XCTAssertNotEqual(enrolled, .registered(mac: DemoTV.mac), "\(name): answered as registered")
            XCTAssertEqual(enrolled, .failed(ScalarClient.registrationNotKept), name)
            XCTAssertEqual(store.load(), kept, "\(name): what was kept before changed")
        }

        let renewing = KeepsNothing(before)
        let tv = ScalarClient(host: Stub.host, transport: StubTransport(always: given), credentials: renewing)
        let renewed = try await tv.renew(nickname: "RecBridge")
        XCTAssertFalse(renewed, "a renewal the phone could not keep was said to be kept")
        XCTAssertEqual(renewing.load(), before)
    }

    /// What is read back once the cookie is saved is a cookie for the registration's client id that the store did
    /// not hold before: this one, the same value given again with when it arrived, or a renewal of the same
    /// registration another client saved between the save and the read, as the app's link renews through a
    /// client of its own on the same store. Not one of another client id's saved in between, nor a cookie or a
    /// time the store left out.
    func testWhatIsReadBackIsACookieForTheClientIDTheStoreDidNotHoldBefore() async throws {
        let mac = ok(#"[[{"option":"WOL","value":"\#(DemoTV.mac)"}]]"#)
        let given = HTTPResponse(statusCode: 200, body: Data(#"{"result":[],"id":2}"#.utf8),
                                 headers: ["Set-Cookie": "auth=invented-cookie; Path=/sony/; Max-Age=1209600"])
        let before = TVCredentials(clientID: "BDBridge:test", cookie: "invented-cookie",
                                   cookieReceived: Date(timeIntervalSince1970: 1_793_000_000), cookieMaxAge: 1_209_600)
        let renewal = TVCredentials(clientID: "BDBridge:test", cookie: "renewed-cookie",
                                    cookieReceived: Date(timeIntervalSince1970: 1_793_000_600), cookieMaxAge: 1_209_600)
        let another = TVCredentials(clientID: "BDBridge:another", cookie: "another-cookie",
                                    cookieReceived: Date(timeIntervalSince1970: 1_793_000_600))
        let ways: [(String, TVEnrolment, @Sendable (TVCredentials) -> [TVCredentials])] = [
            ("the same value given again", .registered(mac: DemoTV.mac), { [$0] }),
            ("renewed by another client in between", .registered(mac: DemoTV.mac), { [$0, renewal] }),
            ("another client id's saved in between", .failed(ScalarClient.registrationNotKept), { [$0, another] }),
            ("the cookie left out", .failed(ScalarClient.registrationNotKept), { saved in
                [TVCredentials(clientID: saved.clientID, cookieReceived: saved.cookieReceived)] }),
            ("the time left out", .failed(ScalarClient.registrationNotKept), { saved in
                [TVCredentials(clientID: saved.clientID, cookie: saved.cookie)] }),
        ]
        for (name, expected, saving) in ways {
            let tv = ScalarClient(host: Stub.host, transport: StubTransport { _, index in index == 0 ? mac : given },
                                  credentials: SavesOver(before, saving))
            let enrolled = await tv.enrol(clientID: "BDBridge:test", nickname: "RecBridge", pin: "1234")
            XCTAssertEqual(enrolled, expected, name)
        }

        let renewing = SavesOver(before) { [$0, renewal] }
        let tv = ScalarClient(host: Stub.host, transport: StubTransport(always: given), credentials: renewing)
        let renewed = try await tv.renew(nickname: "RecBridge")
        XCTAssertTrue(renewed, "a renewal renewed again in between was said not to be kept")
        XCTAssertEqual(renewing.load(), renewal)
    }

    /// What asking to be registered comes to, as the steps of it, each on an invented television. One that is
    /// on and does not list the app wants its PIN; the same request with the PIN registers, the cookie is kept
    /// and the MAC it wakes on is handed back in the form the app keeps, or none when it gives none. One whose
    /// display is off turns the request down, which is said as that and not as the error it answered with.
    /// One that does not answer is found out at the first ask, the MAC, and the registration is not sent.
    func testWhatAskingToBeRegisteredComesTo() async {
        let first = "getSystemSupportedFunction cookie=no pin=no"
        let bare = "actRegister cookie=no pin=no", withPIN = "actRegister cookie=no pin=yes"
        // The MAC as a television might spell it, which is not how the app keeps one.
        let on = DemoTV(power: "active", mac: DemoTV.mac.uppercased().replacingOccurrences(of: ":", with: "-"))
        let noMAC = DemoTV(power: "active", mac: ""), off = DemoTV(), silent = DemoTV(power: "active")
        await silent.goSilent()
        let noAnswer = ScalarError.transport("no answer").explanation
        let turnedDown = ScalarError.rpc(method: "actRegister", version: "1.0", code: 40005, message: "display off")
        XCTAssertNotEqual(ScalarClient.screenIsOff, turnedDown.explanation)
        let cases: [(String, DemoTV, String?, TVEnrolment, [String])] = [
            ("no PIN", on, nil, .pinNeeded, [first, bare]),
            ("the PIN", on, DemoTV.pin, .registered(mac: DemoTV.mac), [first, withPIN]),
            ("no MAC given", noMAC, DemoTV.pin, .registered(mac: nil), [first, withPIN]),
            ("the display off", off, nil, .failed(ScalarClient.screenIsOff), [first, bare]),
            ("nothing answering", silent, DemoTV.pin, .failed(noAnswer), [first]),
        ]
        for (name, television, pin, expected, sent) in cases {
            let store = MemoryTVCredentials()
            let tv = ScalarClient(host: Stub.host, transport: television, credentials: store)
            let before = await television.calls.count

            expectEqual(await tv.enrol(clientID: "BDBridge:test", nickname: "RecBridge", pin: pin), expected, name)

            expectEqual(Array(await television.calls.dropFirst(before)), sent, name)
            guard case .registered = expected else {
                XCTAssertNil(store.load(), "\(name): something was kept")
                continue
            }
            XCTAssertEqual(store.load()?.clientID, "BDBridge:test", name)
            expectNil(await failure { _ = try await tv.storage() }, "\(name): the cookie kept is not taken")
        }

        // The first ask is short, and the caller's to say: the reader is waiting at a sheet for it. The
        // registration waits as long as any request.
        let mac = ok(#"[[{"option":"WOL","value":"\#(DemoTV.mac)"}]]"#)
        let asked = StubTransport { _, index in index % 2 == 0 ? mac : HTTPResponse(statusCode: 401) }
        let (tv, _) = client(asked)
        _ = await tv.enrol(clientID: "BDBridge:test", nickname: "RecBridge", pin: nil)
        _ = await tv.enrol(clientID: "BDBridge:test", nickname: "RecBridge", pin: nil, timeout: 2)
        expectEqual(await asked.requests.map(\.timeout), [5, ScalarClient.timeout, 2, ScalarClient.timeout])
    }

    /// With a television saved, one that answers with another MAC is refused before it is asked to register, at
    /// the first press with no PIN as with the PIN: it would not be taken up once registered, and no PIN is to
    /// come up on its panel for a registration the app then refuses. Nothing is kept. The MAC saved
    /// spelled otherwise is the same television, which registers as one does with none saved; so does a
    /// television that gives no MAC, taken for the one saved as an attach takes it.
    func testAnotherTelevisionThanTheOneSavedIsRefusedBeforeItIsAskedToRegister() async {
        let first = "getSystemSupportedFunction cookie=no pin=no", withPIN = "actRegister cookie=no pin=yes"
        let saved = DemoTV.mac.uppercased().replacingOccurrences(of: ":", with: "-")
        let other = "f8:4e:17:00:00:0b"
        let refused = TVEnrolment.failed(ScalarClient.anotherTelevision)
        let cases: [(String, DemoTV, String?, String?, TVEnrolment, [String])] = [
            ("another", DemoTV(power: "active", mac: other), saved, DemoTV.pin, refused, [first]),
            ("another, at the first press", DemoTV(power: "active", mac: other), saved, nil, refused, [first]),
            ("the one saved", DemoTV(power: "active"), saved, DemoTV.pin, .registered(mac: DemoTV.mac),
             [first, withPIN]),
            ("no MAC given", DemoTV(power: "active", mac: ""), saved, DemoTV.pin, .registered(mac: nil),
             [first, withPIN]),
            ("none saved", DemoTV(power: "active", mac: other), nil, DemoTV.pin, .registered(mac: other),
             [first, withPIN]),
        ]
        for (name, television, expecting, pin, expected, sent) in cases {
            let store = MemoryTVCredentials()
            let tv = ScalarClient(host: Stub.host, transport: television, credentials: store)

            expectEqual(await tv.enrol(clientID: "BDBridge:test", nickname: "RecBridge", pin: pin,
                                       expecting: expecting), expected, name)

            expectEqual(await television.calls, sent, name)
            if case .failed = expected { XCTAssertNil(store.load(), "\(name): something was kept") }
        }
    }

    /// A read that needs the registration sends the cookie kept, and sends nothing without one.
    func testWhatNeedsTheRegistrationSendsTheCookie() async throws {
        let transport = StubTransport(always: ok(#"[[{"uri":"usb:recStorage","mounted":"mounted","wholeCapacityMB":1000,"freeCapacityMB":400}]]"#))
        let (tv, _) = client(transport, TVCredentials(clientID: "BDBridge:test", cookie: "kept"))

        let storage = try await tv.storage()

        XCTAssertEqual(storage, TVStorage(mounted: true, freeMB: 400, totalMB: 1000))
        let sent = await transport.requests
        XCTAssertEqual(sent.first?.headers["Cookie"], "auth=kept")
        XCTAssertEqual(try json(XCTUnwrap(sent.first))["version"] as? String, "1.1")

        let nothing = StubTransport(always: ok("[]"))
        let (unregistered, _) = client(nothing)
        do {
            _ = try await unregistered.storage()
            XCTFail("no error")
        } catch let error as ScalarError {
            XCTAssertEqual(error.failure, .needsPairing)
        }
        let none = await nothing.requests
        XCTAssertTrue(none.isEmpty, "sent without a registration")
    }

    /// A 403 is sent again once when another client has renewed the cookie in between, with the new one; a 403
    /// with the cookie the store still holds is a cookie the television no longer takes.
    func testA403IsSentAgainOnceWithANewerCookie() async throws {
        let store = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "old"))
        let transport = StubTransport { request, index in
            if index == 0 {
                store.save(TVCredentials(clientID: "BDBridge:test", cookie: "new"))
                return HTTPResponse(statusCode: 403)
            }
            return HTTPResponse(statusCode: 200, body: Data(#"{"result":[[{"uri":"usb:recStorage","mounted":"unmounted"}]],"id":2}"#.utf8))
        }
        let tv = ScalarClient(host: Stub.host, transport: transport, credentials: store)

        let storage = try await tv.storage()

        XCTAssertEqual(storage, TVStorage(mounted: false, freeMB: nil, totalMB: nil))
        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.headers["Cookie"] }, ["auth=old", "auth=new"])

        let refusing = StubTransport(always: HTTPResponse(statusCode: 403))
        let (gone, _) = client(refusing, TVCredentials(clientID: "BDBridge:test", cookie: "kept"))
        do {
            _ = try await gone.storage()
            XCTFail("no error")
        } catch let error as ScalarError {
            XCTAssertEqual(error.failure, .needsPairing)
        }
        let once = await refusing.requests
        XCTAssertEqual(once.count, 1, "sent again with the same cookie")
    }

    // MARK: - reservations

    private static let uri = "tv:isdbt?trip=65534.65533.1024&srvName=サンプルテレビ"
    private static let kept = TVCredentials(clientID: "BDBridge:test", cookie: "kept")

    /// What an operation failed as, for the rules; nil when it went through.
    private func failure(of operation: () async throws -> Void) async -> DeviceFailure? {
        do {
            try await operation()
            return nil
        } catch {
            return (error as? any DeviceError)?.failure ?? .unexpected(String(describing: error))
        }
    }

    /// The list is asked for once, 130 rows from the first, with the cookie; and each row is kept as it was
    /// written -- one that follows its programme, one made by its times, which has no `eventId`, and a reminder
    /// to watch, which has no `quality` and starts a second early.
    func testTheReservationsAreReadInOneRequest() async throws {
        let transport = StubTransport(always: ok(#"""
        [[{"id":"recording.31","type":"recording","uri":"\#(Self.uri)","title":"サンプル劇場",
           "channelName":"サンプルテレビ","startDateTime":"2026-11-01T21:00:00+0900","durationSec":3600,
           "repeatType":"w7","overlapStatus":"fullyOverlapped","recordingStatus":"notStarted","quality":"DR",
           "eventId":"12345"},
          {"id":"recording.30","type":"recording","uri":"\#(Self.uri)","title":"サンプル天気",
           "channelName":"サンプルテレビ","startDateTime":"2026-11-02T06:30:00+0900","durationSec":900,
           "repeatType":"1","overlapStatus":"notOverlapped","recordingStatus":"notStarted","quality":"DR"},
          {"id":"reminder.22","type":"reminder","uri":"\#(Self.uri)","title":"サンプル劇場",
           "channelName":"サンプルテレビ","startDateTime":"2026-11-01T20:59:59+0900","durationSec":3600,
           "repeatType":"1","overlapStatus":"notOverlapped","recordingStatus":"notStarted","eventId":"12345"}]]
        """#))
        let (tv, _) = client(transport, Self.kept)

        let rows = try await tv.schedules()

        XCTAssertEqual(rows, [
            TVScheduleRow(id: "recording.31", type: "recording", uri: Self.uri,
                          startDateTime: "2026-11-01T21:00:00+0900", durationSec: 3600, title: "サンプル劇場",
                          channelName: "サンプルテレビ", repeatType: "w7", overlapStatus: "fullyOverlapped",
                          recordingStatus: "notStarted", quality: "DR", eventId: "12345"),
            TVScheduleRow(id: "recording.30", type: "recording", uri: Self.uri,
                          startDateTime: "2026-11-02T06:30:00+0900", durationSec: 900, title: "サンプル天気",
                          channelName: "サンプルテレビ", repeatType: "1", overlapStatus: "notOverlapped",
                          recordingStatus: "notStarted", quality: "DR"),
            TVScheduleRow(id: "reminder.22", type: "reminder", uri: Self.uri,
                          startDateTime: "2026-11-01T20:59:59+0900", durationSec: 3600, title: "サンプル劇場",
                          channelName: "サンプルテレビ", repeatType: "1", overlapStatus: "notOverlapped",
                          recordingStatus: "notStarted", eventId: "12345"),
        ])
        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, ["/sony/recording"], "read a second page, or another service")
        XCTAssertEqual(sent[0].headers["Cookie"], "auth=kept")
        let body = try json(sent[0])
        XCTAssertEqual(body["method"] as? String, "getScheduleList")
        XCTAssertEqual(body["version"] as? String, "1.1")
        XCTAssertEqual(body["params"] as? NSArray, [["stIdx": 0, "cnt": 130]] as NSArray)
    }

    /// A row without one of the five fields every row has, or with a start that is no time, is left out and
    /// the rest of the list is read; an empty list is one; and an answer that is no list of rows is not taken
    /// for a television with nothing reserved.
    func testARowThatCannotBeReadIsLeftOut() async throws {
        let whole: [String: Any] = ["id": "recording.31", "type": "recording", "uri": Self.uri,
                                    "startDateTime": "2026-11-01T21:00:00+0900", "durationSec": 3600]
        var rows: [Any] = whole.keys.sorted().map { field in whole.filter { $0.key != field } }
        rows.append(whole.merging(["startDateTime": "あした"]) { $1 })
        rows.append(7)
        rows.append(whole)
        let answer = HTTPResponse(statusCode: 200,
                                  body: try JSONSerialization.data(withJSONObject: ["result": [rows], "id": 1]))
        let (tv, _) = client(StubTransport(always: answer), Self.kept)

        let read = try await tv.schedules()

        XCTAssertEqual(rows.count, 8)
        XCTAssertEqual(read, [TVScheduleRow(id: "recording.31", type: "recording", uri: Self.uri,
                                            startDateTime: "2026-11-01T21:00:00+0900", durationSec: 3600)])

        let (empty, _) = client(StubTransport(always: ok("[[]]")), Self.kept)
        let none = try await empty.schedules()
        XCTAssertEqual(none, [])
        for shape in ["[]", #"[{"id":"recording.31"}]"#, #"{"rows":[]}"#] {
            let (other, _) = client(StubTransport(always: ok(shape)), Self.kept)
            do {
                _ = try await other.schedules()
                XCTFail("\(shape) was read as a list")
            } catch let error as ScalarError {
                XCTAssertEqual(error, .unreadable(method: "getScheduleList"))
            }
        }
    }

    /// A delete sends the row back as it was read, in a list of its own inside the parameters: the six fields
    /// and no others, the start as the television wrote it, the title in the television's form whatever is in
    /// it -- a character outside the BMP, an ideographic space, a slash, a quotation mark -- and not escaped
    /// into ASCII. A row that came with no title sends an empty one.
    func testADeleteSendsTheRowBackAsItWasRead() async throws {
        let title = "\u{1F211}サンプル劇場\u{3000}第５話/前編 \"夜\""
        let listed: [String: Any] = [
            "id": "recording.31", "type": "recording", "uri": Self.uri, "title": title, "channelName": "サンプルテレビ",
            "startDateTime": "2026-11-01T20:59:59+0900", "durationSec": 3541, "repeatType": "1",
            "overlapStatus": "notOverlapped", "recordingStatus": "notStarted", "quality": "DR", "eventId": "12345",
        ]
        let list = try JSONSerialization.data(withJSONObject: ["result": [[listed]], "id": 1])
        let transport = StubTransport { _, index in
            HTTPResponse(statusCode: 200, body: index == 0 ? list : Data(#"{"result":[],"id":2}"#.utf8))
        }
        let (tv, _) = client(transport, Self.kept)

        let row = try await tv.schedules()[0]
        try await tv.deleteSchedule(row)
        var untitled = row
        untitled.title = nil
        try await tv.deleteSchedule(untitled)

        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, Array(repeating: "/sony/recording", count: 3))
        XCTAssertEqual(sent[1].headers["Cookie"], "auth=kept")
        let body = try json(sent[1])
        XCTAssertEqual(body["method"] as? String, "deleteSchedule")
        XCTAssertEqual(body["version"] as? String, "1.1")
        var expected: [String: Any] = ["id": "recording.31", "startDateTime": "2026-11-01T20:59:59+0900",
                                       "title": title, "durationSec": 3541, "type": "recording", "uri": Self.uri]
        XCTAssertEqual(body["params"] as? NSArray, [[expected]] as NSArray)
        expectTrue(await transport.bodies[1].contains("\u{1F211}サンプル劇場\u{3000}第５話/前編"), "escaped")
        expected["title"] = ""
        XCTAssertEqual(try json(sent[2])["params"] as? NSArray, [[expected]] as NSArray)
    }

    /// The start goes back as the string that was read, and is not written again from the time it names: here
    /// one spelled with a colon in its offset, as the television has not been seen to spell one.
    func testADeleteSendsTheStartAsItWasSpelled() async throws {
        let start = "2026-11-01T21:00:00+09:00"
        let list = ok(#"""
        [[{"id":"recording.34","type":"recording","uri":"\#(Self.uri)","startDateTime":"\#(start)","durationSec":1800}]]
        """#)
        let done = ok("[]")
        let transport = StubTransport { _, index in index == 0 ? list : done }
        let (tv, _) = client(transport, Self.kept)

        let row = try await tv.schedules()[0]
        try await tv.deleteSchedule(row)

        XCTAssertEqual(row.reservation()?.start, Date(timeIntervalSince1970: 1_793_534_400))
        let params = try json(await transport.requests[1])["params"] as? [[[String: Any]]]
        XCTAssertEqual(params?.first?.first?["startDateTime"] as? String, start)
    }

    /// An answer of 130 rows, all that was asked for, is not read on from: one request, as for any other.
    func testAFullAnswerIsNotReadOnFrom() async throws {
        let rows: [[String: Any]] = (100..<230).map { number in
            ["id": "recording.\(number)", "type": "recording", "uri": Self.uri,
             "startDateTime": "2026-11-01T21:00:00+0900", "durationSec": 1800]
        }
        let answer = HTTPResponse(statusCode: 200,
                                  body: try JSONSerialization.data(withJSONObject: ["result": [rows], "id": 1]))
        let transport = StubTransport(always: answer)
        let (tv, _) = client(transport, Self.kept)

        let read = try await tv.schedules()

        XCTAssertEqual(read.map(\.id), (100..<230).map { "recording.\($0)" })
        expectEqual(await transport.requests.count, 1)
    }

    /// The same against the invented television, which holds what it is given: the rows put on it are read
    /// back in its order, a reminder among them; a delete takes one off; the same delete again, and a row sent
    /// with another title, are answered as a row it does not have; and a cookie it does not know is refused,
    /// for the list and for a delete.
    func testReadingAndDeletingOnTheInventedTelevision() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let followed = DemoTV.Schedule(id: "recording.24", start: start, eventId: 12345)
        let weekly = DemoTV.Schedule(id: "recording.105", scheme: "isdbbs", serviceID: 2048, station: "サンプルBS",
                                     title: "サンプル音楽館", start: start.addingTimeInterval(3600), repeatType: "w7")
        let reminder = DemoTV.Schedule(id: "reminder.23", type: "reminder", start: start.addingTimeInterval(-1),
                                       quality: nil, eventId: 12345)
        await television.put([followed, reminder, weekly])
        let tv = ScalarClient(host: Stub.host, transport: television, credentials: MemoryTVCredentials(Self.kept))

        let rows = try await tv.schedules()
        XCTAssertEqual(rows, [weekly.row, followed.row, reminder.row])

        try await tv.deleteSchedule(rows[1])
        expectEqual(await television.schedules, [reminder, weekly])
        expectEqual(await failure { try await tv.deleteSchedule(rows[1]) }, .unknownItem)
        var retitled = rows[0]
        retitled.title = "サンプル討論"
        expectEqual(await failure { try await tv.deleteSchedule(retitled) }, .unknownItem)

        let stale = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "stale"))
        let stranger = ScalarClient(host: Stub.host, transport: television, credentials: stale)
        expectEqual(await failure { _ = try await stranger.schedules() }, .needsPairing)
        expectEqual(await failure { try await stranger.deleteSchedule(rows[0]) }, .needsPairing)
        expectEqual(await television.schedules, [reminder, weekly])
    }

    /// The invented television takes a delete only for the row as it holds it. One that differs in any of the
    /// six fields is answered as a row it does not have, and the row stays: the id among them, a start that
    /// names the same time in another spelling, and a title that is the same text in other scalars. A reminder
    /// it holds is listed without a mode, whatever it was made with.
    func testTheInventedTelevisionTakesOnlyTheRowAsItHoldsIt() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        let held = DemoTV.Schedule(id: "recording.24", start: Date(timeIntervalSince1970: 1_790_000_000),
                                   eventId: 12345)
        await television.put([held])
        let tv = ScalarClient(host: Stub.host, transport: television, credentials: MemoryTVCredentials(Self.kept))
        let decomposed = "サンフ\u{309A}ル番組"
        XCTAssertEqual(decomposed, held.title, "the same text to a comparison of strings")
        let changes: [(String, (inout TVScheduleRow) -> Void)] = [
            ("id", { $0.id = "recording.25" }),
            ("startDateTime", { $0.startDateTime = String($0.startDateTime.dropLast(5)) + "+09:00" }),
            ("title", { $0.title = decomposed }),
            ("durationSec", { $0.durationSec += 1 }),
            ("type", { $0.type = "reminder" }),
            ("uri", { $0.uri += "2" }),
        ]
        for (field, change) in changes {
            var row = held.row
            change(&row)
            expectEqual(await failure { try await tv.deleteSchedule(row) }, .unknownItem, field)
            expectEqual(await television.schedules, [held], field)
        }
        try await tv.deleteSchedule(held.row)
        expectEqual(await television.schedules, [])

        let reminder = DemoTV.Schedule(id: "reminder.23", type: "reminder", start: held.start, quality: "DR")
        await television.put([reminder])
        expectEqual(try await tv.schedules().map(\.quality), [nil])
        XCTAssertNil(reminder.row.quality)
    }

    func testTheCookieIsReadFromItsHeader() {
        let read = ScalarClient.authCookie("auth=abc123; Path=/sony/; Max-Age=1209600; Expires=x, 1 1月 2026 00:00:00 GMT+00:00")
        XCTAssertEqual(read?.value, "abc123")
        XCTAssertEqual(read?.maxAge, 1_209_600)
        XCTAssertNil(ScalarClient.authCookie("other=1; Path=/"))
        XCTAssertNil(ScalarClient.authCookie("auth=; Path=/sony/"))
    }

    /// A cookie is renewed once it is past half its life, and one whose age is not known is renewed.
    func testWhenACookieIsRenewed() {
        let received = Date(timeIntervalSince1970: 1_000_000)
        let credentials = TVCredentials(clientID: "x", cookie: "c", cookieReceived: received, cookieMaxAge: 14 * 86_400)
        XCTAssertFalse(credentials.renewalDue(now: received.addingTimeInterval(6 * 86_400)))
        XCTAssertTrue(credentials.renewalDue(now: received.addingTimeInterval(8 * 86_400)))
        XCTAssertTrue(TVCredentials(clientID: "x", cookie: "c").renewalDue(now: received))
        XCTAssertFalse(TVCredentials(clientID: "x").renewalDue(now: received), "renewed with no cookie to renew")
    }

    // MARK: - stations, and making a reservation

    /// A station's row as a television lists one: seven fields.
    private static func stationRow(_ index: Int) -> [String: Any] {
        let triplet = "65534.65533.\(1500 + index)"
        return ["uri": "tv:isdbbs?trip=\(triplet)&srvName=サンプル局\(index)", "title": "サンプル局\(index)", "index": index,
                "dispNum": "999", "tripletStr": triplet, "programMediaType": "tv", "directRemoteNum": -1]
    }

    /// A television with `count` stations of one kind: each request is answered with the page it asks for,
    /// by its `stIdx` and its `cnt`, and with an empty page past the end.
    private static func television(stations count: Int) -> StubTransport {
        StubTransport { request, _ in
            let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
            let asked = (body?["params"] as? [[String: Any]])?.first ?? [:]
            let rows = (0..<count).dropFirst(asked["stIdx"] as? Int ?? 0).prefix(asked["cnt"] as? Int ?? 0)
                .map(stationRow)
            return HTTPResponse(statusCode: 200,
                                body: try JSONSerialization.data(withJSONObject: ["result": [rows], "id": 1]))
        }
    }

    private static let start = Date(timeIntervalSince1970: 1_793_534_400)

    /// A reservation as it is sent: a programme on the station of `uri`, once unless said.
    private func body(repeating: String = "1", title: String = "サンプル劇場") throws -> TVReservationBody {
        let request = ReservationRequest(title: title, start: Self.start, durationSec: 1800, repeatCode: repeating,
                                         broadcastingType: 2, serviceID: 1024, qualityCode: 100, eventID: 12345)
        return try XCTUnwrap(TVReservationBody(request, on: TVStation(broadcastingType: 2, serviceID: 1024,
                                                                      uri: Self.uri)))
    }

    /// The stations of one kind of broadcast are asked for fifty at a time, from `/sony/avContent` and with
    /// the cookie. A page of fifty is followed by the one after it; a shorter one ends the list and is not
    /// read on from; and so does an empty one, after a last page of exactly fifty. Each kind is asked for
    /// under the television's name for it, and a kind it has no name for is not asked for: it has no stations.
    /// A page is as long as the rows the television sent, whatever they read as.
    func testTheStationsAreReadFiftyAtATime() async throws {
        let cases: [(Int, [Int])] = [(0, [0]), (3, [0]), (49, [0]), (50, [0, 50]), (61, [0, 50]), (100, [0, 50, 100])]
        for (count, pages) in cases {
            let transport = Self.television(stations: count)
            let (tv, _) = client(transport, Self.kept)

            let stations = try await tv.stations(of: 3)

            XCTAssertEqual(stations.map(\.serviceID), (0..<count).map { 1500 + $0 }, "\(count) stations")
            XCTAssertEqual(stations.map(\.uri), (0..<count).map { Self.stationRow($0)["uri"] as? String })
            XCTAssertTrue(stations.allSatisfy { $0.broadcastingType == 3 }, "\(count) stations")
            let sent = await transport.requests
            XCTAssertEqual(sent.map { $0.url.path }, pages.map { _ in "/sony/avContent" }, "\(count) stations")
            XCTAssertTrue(sent.allSatisfy { $0.headers["Cookie"] == "auth=kept" }, "\(count) stations")
            for (request, from) in zip(sent, pages) {
                let body = try json(request)
                XCTAssertEqual(body["method"] as? String, "getContentList")
                XCTAssertEqual(body["version"] as? String, "1.0")
                XCTAssertEqual(body["params"] as? NSArray,
                               [["source": "tv:isdbbs", "stIdx": from, "cnt": 50]] as NSArray, "\(count) stations")
            }
        }

        let none = StubTransport(always: ok("[[]]"))
        let (tv, _) = client(none, Self.kept)
        let sources = [(2, "tv:isdbt"), (3, "tv:isdbbs"), (4, "tv:isdbcs"), (23, "tv:isdbs3bs"), (24, "tv:isdbs3cs")]
        for type in sources.map(\.0) + [0, 1, 5, 25] {
            expectEqual(try await tv.stations(of: type), [], "type \(type)")
        }
        let asked = try await none.requests.map { (try json($0)["params"] as? [[String: Any]])?.first?["source"] }
        XCTAssertEqual(asked.map { $0 as? String }, sources.map(\.1))

        // A row that is no station is left out and counted all the same. Of fifty-three rows the eighth has
        // no triplet: the first page is still a full one, the next starts fifty rows on and not forty-nine,
        // and every station that reads is in the list once.
        let holed = StubTransport { request, _ in
            let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
            let from = (body?["params"] as? [[String: Any]])?.first?["stIdx"] as? Int ?? 0
            let rows = (0..<53).dropFirst(from).prefix(50).map { index in
                index == 7 ? Self.stationRow(index).filter { $0.key != "tripletStr" } : Self.stationRow(index)
            }
            return HTTPResponse(statusCode: 200,
                                body: try JSONSerialization.data(withJSONObject: ["result": [rows], "id": 1]))
        }
        let (holedTV, _) = client(holed, Self.kept)
        expectEqual(try await holedTV.stations(of: 3).map(\.serviceID), (0..<53).filter { $0 != 7 }.map { 1500 + $0 },
                    "a page with a row that is no station")
        let pages = try await holed.requests.map { (try json($0)["params"] as? [[String: Any]])?.first?["stIdx"] }
        XCTAssertEqual(pages.map { $0 as? Int }, [0, 50], "a page with a row that is no station")
    }

    /// A list that cannot be read whole is not read at all. A failure on any page is thrown -- on the first,
    /// and on the one after a full page, where it is not taken for the end of the list: what a television
    /// answers a page past the end with has not been seen -- and nothing is asked after it. Nor is a list
    /// whose every page is full read on for ever.
    func testAStationListThatCannotBeReadWholeIsNotRead() async throws {
        let full = try JSONSerialization.data(withJSONObject: ["result": [(0..<50).map(Self.stationRow)], "id": 1])
        // Each with what it is thrown as; no answer at all, and no error to hold it against, for silence.
        let failures: [(String, HTTPResponse?, ScalarError?)] = [
            ("the method's own error", failed(3, "Illegal Argument"),
             .rpc(method: "getContentList", version: "1.0", code: 3, message: "Illegal Argument")),
            ("a cookie not taken", HTTPResponse(statusCode: 403), .http(status: 403, method: "getContentList")),
            ("an answer that is no list", ok("[]"), .unreadable(method: "getContentList")),
            ("silence", nil, nil),
        ]
        for (name, answer, expected) in failures {
            for before in [0, 1] {
                let transport = StubTransport { _, index in
                    if index < before { return HTTPResponse(statusCode: 200, body: full) }
                    guard let answer else { throw RecorderError.transport("The request timed out.") }
                    return answer
                }
                let (tv, _) = client(transport, Self.kept)
                do {
                    let read = try await tv.stations(of: 3)
                    XCTFail("\(name) after \(before) full pages was read as a list of \(read.count)")
                } catch let error as ScalarError {
                    XCTAssertEqual(error.failure, expected?.failure ?? .silent, "\(name) after \(before) full pages")
                    if let expected { XCTAssertEqual(error, expected, "\(name) after \(before) full pages") }
                }
                expectEqual(await transport.requests.count, before + 1, "asked on after \(name)")
            }
        }

        let endless = StubTransport(always: HTTPResponse(statusCode: 200, body: full))
        let (tv, _) = client(endless, Self.kept)
        do {
            let read = try await tv.stations(of: 3)
            XCTFail("a list that did not end was read as one of \(read.count)")
        } catch let error as ScalarError {
            XCTAssertEqual(error, .unreadable(method: "getContentList"))
        }
        let asked = try await endless.requests.map { (try json($0)["params"] as? [[String: Any]])?.first?["stIdx"] }
        XCTAssertEqual(asked.map { $0 as? Int }, (0..<20).map { $0 * 50 }, "twenty pages, and no more")
    }

    /// The question of what a reservation would stop from recording is five fields and no others, in the
    /// version that takes them. An empty list is nothing lost. The rows named are handed back as they came,
    /// each of them: a reminder as well as a recording, for the caller to say what it means.
    func testTheClashQuestionIsFiveFieldsAndEveryRowNamedComesBack() async throws {
        let named = #"""
        [[{"id":"recording.31","type":"recording","uri":"\#(Self.uri)","title":"サンプル天気",
           "startDateTime":"2026-11-01T20:45:00+0900","durationSec":1800,"repeatType":"w7"},
          {"id":"reminder.22","type":"reminder","uri":"\#(Self.uri)","title":"サンプル音楽館",
           "startDateTime":"2026-11-01T20:59:59+0900","durationSec":3600,"repeatType":"1"}]]
        """#
        let transport = StubTransport { _, index in
            HTTPResponse(statusCode: 200, body: Data(#"{"result":\#(index == 0 ? "[[]]" : named),"id":1}"#.utf8))
        }
        let (tv, _) = client(transport, Self.kept)
        let asked = try body()

        expectEqual(try await tv.wouldPushOut(asked), [])
        expectEqual(try await tv.wouldPushOut(asked), [
            TVScheduleRow(id: "recording.31", type: "recording", uri: Self.uri,
                          startDateTime: "2026-11-01T20:45:00+0900", durationSec: 1800, title: "サンプル天気",
                          repeatType: "w7"),
            TVScheduleRow(id: "reminder.22", type: "reminder", uri: Self.uri,
                          startDateTime: "2026-11-01T20:59:59+0900", durationSec: 3600, title: "サンプル音楽館",
                          repeatType: "1"),
        ])

        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, ["/sony/recording", "/sony/recording"])
        XCTAssertEqual(sent[0].headers["Cookie"], "auth=kept")
        let question = try json(sent[0])
        XCTAssertEqual(question["method"] as? String, "getConflictScheduleList")
        XCTAssertEqual(question["version"] as? String, "1.0")
        XCTAssertEqual(question["params"] as? NSArray, [[
            "uri": Self.uri, "title": "サンプル劇場", "startDateTime": "2026-11-01T21:00:00+0900", "durationSec": 1800,
            "repeatType": "1",
        ]] as NSArray)
    }

    /// An answer to the question that cannot be read is not taken for "nothing would be lost": one that is no
    /// list of rows, and one with a row among them that is no row, which left out would pass for a reservation
    /// that costs nobody anything.
    func testAClashAnswerThatCannotBeReadIsNotTakenForNone() async throws {
        let row = #"{"id":"recording.31","type":"recording","uri":"\#(Self.uri)","title":"サンプル天気","#
            + #""startDateTime":"2026-11-01T20:45:00+0900","durationSec":1800,"repeatType":"1"}"#
        let shapes = ["[]", #"[{"annotation":0}]"#, #"{"rows":[]}"#, "[[7]]", #"[[\#(row),{"id":"recording.32"}]]"#,
                      #"[[{"id":"reminder.22","type":"reminder","uri":"x","startDateTime":"あした","durationSec":60}]]"#]
        let asked = try body()
        for shape in shapes {
            let (tv, _) = client(StubTransport(always: ok(shape)), Self.kept)
            do {
                let named = try await tv.wouldPushOut(asked)
                XCTFail("\(shape) was read as \(named.count) rows")
            } catch let error as ScalarError {
                XCTAssertEqual(error, .unreadable(method: "getConflictScheduleList"), shape)
            }
        }
        let (tv, _) = client(StubTransport(always: ok("[[\(row)]]")), Self.kept)
        expectEqual(try await tv.wouldPushOut(asked).map(\.id), ["recording.31"], "and a row that reads is read")
    }

    /// A create is seven fields and no others, in the version that follows a programme by its id: the start
    /// with its offset as the television writes one, the length a number, the programme id text, and no mode.
    /// The repeat by the programme's name goes as `title`. The television's answer to the same programme a
    /// second time is read as that; and nothing is sent a second time, for silence or for a cookie not taken.
    func testACreateIsSevenFieldsInTheTelevisionsSpellings() async throws {
        let transport = StubTransport(always: ok(#"[{"annotation":0}]"#))
        let (tv, _) = client(transport, Self.kept)

        try await tv.addSchedule(try body())
        try await tv.addSchedule(try body(repeating: "S001"))

        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, ["/sony/recording", "/sony/recording"])
        XCTAssertEqual(sent[0].headers["Cookie"], "auth=kept")
        let create = try json(sent[0])
        XCTAssertEqual(create["method"] as? String, "addSchedule")
        XCTAssertEqual(create["version"] as? String, "1.1")
        var expected: [String: Any] = [
            "type": "recording", "uri": Self.uri, "title": "サンプル劇場", "startDateTime": "2026-11-01T21:00:00+0900",
            "durationSec": 1800, "repeatType": "1", "eventId": "12345",
        ]
        XCTAssertEqual(create["params"] as? NSArray, [expected] as NSArray)
        expected["repeatType"] = "title"
        XCTAssertEqual(try json(sent[1])["params"] as? NSArray, [expected] as NSArray)

        let again = StubTransport(always: failed(41222, "Overlapped with Other Schedules"))
        let silent = StubTransport { _, _ in throw RecorderError.transport("The request timed out.") }
        let refusing = StubTransport(always: HTTPResponse(statusCode: 403))
        let cases: [(StubTransport, DeviceFailure)] = [
            (again, .alreadyThere), (silent, .silent), (refusing, .needsPairing),
        ]
        for (transport, expected) in cases {
            let (tv, _) = client(transport, Self.kept)
            let asked = try body()
            expectEqual(await failure { try await tv.addSchedule(asked) }, expected)
            expectEqual(await transport.requests.count, 1, "sent again after \(expected)")
        }
    }

    /// A create hands back the number its answer says, as it came: nought, which is all a television has been
    /// seen to say, and any other. An answer that says none -- an object with nothing in it, a list with
    /// nothing in it, a number written as text -- hands back nothing, and is a create taken all the same.
    func testACreateHandsBackWhatItsAnswerSays() async throws {
        let cases: [(String, Int?)] = [
            (#"[{"annotation":0}]"#, 0), (#"[{"annotation":1}]"#, 1), ("[{}]", nil), ("[]", nil),
            (#"[{"annotation":"1"}]"#, nil),
        ]
        for (answer, expected) in cases {
            let transport = StubTransport(always: ok(answer))
            let (tv, _) = client(transport, Self.kept)
            expectEqual(try await tv.addSchedule(try body()), expected, answer)
            expectEqual(await transport.requests.count, 1, answer)
        }
    }

    // MARK: - changing a reservation

    /// A change is `addSchedule` in the version that takes the list's id, at the service a create goes to and
    /// with the cookie, and its parameters are one object: the row's id, type, uri, title, start, length and
    /// programme, each as the list gave it, and the new repeat as it is handed in. The title goes in the
    /// television's form whatever is in it -- a character outside the BMP, an ideographic space, a slash, a
    /// quotation mark -- and is not escaped into ASCII. The start goes back as the string read, one spelled
    /// with a colon in its offset as well, and the programme as text. No mode, though the row has one, and
    /// nothing else the list alone gives.
    func testAChangeSendsTheRowAsItWasReadWithItsNewRepeat() async throws {
        let title = "\u{1F211}サンプル劇場\u{3000}第５話/前編 \"夜\""
        let listed: [[String: Any]] = [
            ["id": "recording.31", "type": "recording", "uri": Self.uri, "title": title, "channelName": "サンプルテレビ",
             "startDateTime": "2026-11-01T21:00:00+0900", "durationSec": 3541, "repeatType": "1",
             "overlapStatus": "fullyOverlapped", "recordingStatus": "notStarted", "quality": "DR", "eventId": "12345"],
            ["id": "recording.34", "type": "recording", "uri": Self.uri, "title": "サンプル天気",
             "channelName": "サンプルテレビ", "startDateTime": "2026-11-02T06:30:00+09:00", "durationSec": 900,
             "repeatType": "w1", "overlapStatus": "notOverlapped", "recordingStatus": "notStarted", "quality": "DR",
             "eventId": "12346"],
        ]
        let list = try JSONSerialization.data(withJSONObject: ["result": [listed], "id": 1])
        let transport = StubTransport { _, index in
            HTTPResponse(statusCode: 200, body: index == 0 ? list : Data(#"{"result":[{"annotation":0}],"id":2}"#.utf8))
        }
        let (tv, _) = client(transport, Self.kept)

        let rows = try await tv.schedules()
        try await tv.changeSchedule(rows[0], repeatType: "w7")
        try await tv.changeSchedule(rows[1], repeatType: "title")

        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, Array(repeating: "/sony/recording", count: 3))
        XCTAssertEqual(sent[1].headers["Cookie"], "auth=kept")
        let change = try json(sent[1])
        XCTAssertEqual(change["method"] as? String, "addSchedule")
        XCTAssertEqual(change["version"] as? String, "1.2")
        XCTAssertEqual(change["params"] as? NSArray, [[
            "id": "recording.31", "type": "recording", "uri": Self.uri, "title": title,
            "startDateTime": "2026-11-01T21:00:00+0900", "durationSec": 3541, "repeatType": "w7", "eventId": "12345",
        ]] as NSArray)
        expectTrue(await transport.bodies[1].contains("\u{1F211}サンプル劇場\u{3000}第５話/前編"), "escaped")
        XCTAssertEqual(try json(sent[2])["params"] as? NSArray, [[
            "id": "recording.34", "type": "recording", "uri": Self.uri, "title": "サンプル天気",
            "startDateTime": "2026-11-02T06:30:00+09:00", "durationSec": 900, "repeatType": "title",
            "eventId": "12346",
        ]] as NSArray)
    }

    /// A reservation made by its times was read with no programme, and its change sends none: seven fields,
    /// and no empty programme in place of one. A row that came with no title sends an empty one, the field
    /// being one the method is always given.
    func testAChangeOfARowMadeByItsTimesSendsNoProgramme() async throws {
        let list = ok(#"""
        [[{"id":"recording.36","type":"recording","uri":"\#(Self.uri)","startDateTime":"2026-11-03T05:00:00+0900",
           "durationSec":1800,"repeatType":"1","overlapStatus":"notOverlapped","recordingStatus":"notStarted",
           "quality":"DR"}]]
        """#)
        let taken = ok(#"[{"annotation":0}]"#)
        let transport = StubTransport { _, index in index == 0 ? list : taken }
        let (tv, _) = client(transport, Self.kept)

        let row = try await tv.schedules()[0]
        try await tv.changeSchedule(row, repeatType: "d")

        XCTAssertNil(row.eventId)
        XCTAssertNil(row.title)
        let sent = await transport.requests
        XCTAssertEqual(try json(sent[1])["params"] as? NSArray, [[
            "id": "recording.36", "type": "recording", "uri": Self.uri, "title": "",
            "startDateTime": "2026-11-03T05:00:00+0900", "durationSec": 1800, "repeatType": "d",
        ]] as NSArray)
    }

    /// A change hands back the number its answer says, as a create does, and nothing when it says none. A
    /// row the television no longer has is error 41200, read as that; error 7 says nothing of the
    /// reservation in this method, and holds nothing back for good. Nothing is sent a second time for
    /// silence or for a cookie the television does not take -- but for a 403 when another client has renewed
    /// the cookie in between, sent again once with the newer one, and only once however often it is renewed.
    func testAChangeHandsBackWhatItsAnswerSaysAndIsSentOnce() async throws {
        let row = TVScheduleRow(id: "recording.31", type: "recording", uri: Self.uri,
                                startDateTime: "2026-11-01T21:00:00+0900", durationSec: 1800, title: "サンプル劇場",
                                repeatType: "1", eventId: "12345")
        let answers: [(String, Int?)] = [
            (#"[{"annotation":0}]"#, 0), (#"[{"annotation":1}]"#, 1), ("[{}]", nil), ("[]", nil),
        ]
        for (answer, expected) in answers {
            let transport = StubTransport(always: ok(answer))
            let (tv, _) = client(transport, Self.kept)
            expectEqual(try await tv.changeSchedule(row, repeatType: "w7"), expected, answer)
            expectEqual(await transport.requests.count, 1, answer)
        }

        let gone = StubTransport(always: failed(41200, "Unmatched Request"))
        let illegal = StubTransport(always: failed(7, "Illegal State"))
        let silent = StubTransport { _, _ in throw RecorderError.transport("The request timed out.") }
        let refusing = StubTransport(always: HTTPResponse(statusCode: 403))
        let cases: [(String, StubTransport, DeviceFailure)] = [
            ("41200", gone, .unknownItem),
            ("7", illegal, .unexpected("テレビがエラーを返しました (7: addSchedule)")),
            ("silence", silent, .silent), ("a cookie not taken", refusing, .needsPairing),
        ]
        for (name, transport, expected) in cases {
            let (tv, _) = client(transport, Self.kept)
            expectEqual(await failure { try await tv.changeSchedule(row, repeatType: "w7") }, expected, name)
            expectEqual(await transport.requests.count, 1, "sent again after \(name)")
        }
        do {
            let (tv, _) = client(illegal, Self.kept)
            _ = try await tv.changeSchedule(row, repeatType: "w7")
            XCTFail("an error was taken for a change made")
        } catch let error as ScalarError {
            XCTAssertEqual(error, .rpc(method: "addSchedule", version: "1.2", code: 7, message: "Illegal State"))
            XCTAssertFalse(error.failure.turnsTheRequestDown, "an unknown code held a change back for good")
        }

        // Renewed by another client after each 403: sent again once with the newer cookie, and no more.
        let store = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "renewed-0"))
        let renewing = StubTransport { _, index in
            store.save(TVCredentials(clientID: "BDBridge:test", cookie: "renewed-\(index + 1)"))
            return HTTPResponse(statusCode: 403)
        }
        let tv = ScalarClient(host: Stub.host, transport: renewing, credentials: store)
        expectEqual(await failure { try await tv.changeSchedule(row, repeatType: "w7") }, .needsPairing)
        expectEqual(await renewing.requests.map { $0.headers["Cookie"] }, ["auth=renewed-0", "auth=renewed-1"])
        let taken = ok(#"[{"annotation":0}]"#)
        let renewed = StubTransport { _, index in
            guard index > 0 else {
                store.save(TVCredentials(clientID: "BDBridge:test", cookie: "newer"))
                return HTTPResponse(statusCode: 403)
            }
            return taken
        }
        let again = ScalarClient(host: Stub.host, transport: renewed, credentials: store)
        expectEqual(try await again.changeSchedule(row, repeatType: "w7"), 0)
        expectEqual(await renewed.requests.count, 2)
    }

    /// The bytes of a request are the same every time it is written: the keys in order at every depth, so
    /// that what a television was sent once is what it is sent ever after. Each request the client has, by
    /// what goes on the wire.
    func testTheKeysOfEveryBodyAreInOrder() async throws {
        let answers = [
            "getPowerStatus": #"[{"status":"active"}]"#,
            "getStorageList": #"[[{"uri":"usb:recStorage","mounted":"mounted"}]]"#,
            "getScheduleList": "[[]]", "getContentList": "[[]]", "getConflictScheduleList": "[[]]",
            "addSchedule": #"[{"annotation":0}]"#, "deleteSchedule": "[]", "actRegister": "[]",
        ]
        let transport = StubTransport { request, _ in
            let body = try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any]
            let result = answers[body?["method"] as? String ?? ""] ?? "[]"
            return HTTPResponse(statusCode: 200, body: Data(#"{"result":\#(result),"id":1}"#.utf8),
                                headers: ["Set-Cookie": "auth=kept; Path=/sony/; Max-Age=1209600"])
        }
        let (tv, _) = client(transport, Self.kept)
        let asked = try body()

        _ = try await tv.powerStatus()
        _ = try await tv.storage()
        _ = try await tv.schedules()
        _ = try await tv.stations(of: 2)
        _ = try await tv.wouldPushOut(asked)
        try await tv.addSchedule(asked)
        try await tv.deleteSchedule(TVScheduleRow(id: "recording.31", type: "recording", uri: Self.uri,
                                                  startDateTime: "2026-11-01T21:00:00+0900", durationSec: 1800,
                                                  title: "サンプル劇場"))
        _ = try await tv.register(clientID: "BDBridge:test", nickname: "RecBridge", pin: nil)
        try await tv.changeSchedule(TVScheduleRow(id: "recording.31", type: "recording", uri: Self.uri,
                                                  startDateTime: "2026-11-01T21:00:00+0900", durationSec: 1800,
                                                  title: "サンプル劇場", repeatType: "1", eventId: "12345"),
                                    repeatType: "w7")

        let reservation = #""repeatType":"1","startDateTime":"2026-11-01T21:00:00+0900","title":"サンプル劇場","#
        expectEqual(await transport.bodies, [
            #"{"id":1,"method":"getPowerStatus","params":[],"version":"1.0"}"#,
            #"{"id":2,"method":"getStorageList","params":[{"uri":"usb:recStorage"}],"version":"1.1"}"#,
            #"{"id":3,"method":"getScheduleList","params":[{"cnt":130,"stIdx":0}],"version":"1.1"}"#,
            #"{"id":4,"method":"getContentList","params":[{"cnt":50,"source":"tv:isdbt","stIdx":0}],"version":"1.0"}"#,
            #"{"id":5,"method":"getConflictScheduleList","params":[{"durationSec":1800,"#
                + reservation + #""uri":"\#(Self.uri)"}],"version":"1.0"}"#,
            #"{"id":6,"method":"addSchedule","params":[{"durationSec":1800,"eventId":"12345","#
                + reservation + #""type":"recording","uri":"\#(Self.uri)"}],"version":"1.1"}"#,
            #"{"id":7,"method":"deleteSchedule","params":[[{"durationSec":1800,"id":"recording.31","#
                + #""startDateTime":"2026-11-01T21:00:00+0900","title":"サンプル劇場","type":"recording","#
                + #""uri":"\#(Self.uri)"}]],"version":"1.1"}"#,
            #"{"id":8,"method":"actRegister","params":[{"clientid":"BDBridge:test","level":"private","#
                + #""nickname":"RecBridge"},[{"function":"WOL","value":"no"}]],"version":"1.0"}"#,
            #"{"id":9,"method":"addSchedule","params":[{"durationSec":1800,"eventId":"12345","id":"recording.31","#
                + #""repeatType":"w7","startDateTime":"2026-11-01T21:00:00+0900","title":"サンプル劇場","#
                + #""type":"recording","uri":"\#(Self.uri)"}],"version":"1.2"}"#,
        ])
    }

    // MARK: - the recordings on its disk

    /// A page of a content list is asked for in the version given, with the parameters given as its one object and
    /// with the cookie, and its rows come back as the television wrote them: a string, a whole number, a number with
    /// a fraction (a whole one written with one, `1800.0`, among them), a boolean, a list, an object and a null each
    /// kept as what it was written as. A count is read likewise, and each is sent with the timeout given.
    func testAContentPageAndCountAreSentAsGivenAndReadAsWritten() async throws {
        let rows = #"[[{"uri":"usb:recStorage?id=7","title":"サンプル","durationSec":1800,"#
            + #""isProtected":false,"isNew":"true","position":{"value":0.5},"audioCodec":["aac"],"output":null},"#
            + #"{"uri":"usb:recStorage?id=8","durationSec":1799.5},"#
            + #"{"uri":"usb:recStorage?id=9","durationSec":1800.0}]]"#
        let counted = ok(#"[{"count":2}]"#), listed = ok(rows)
        let transport = StubTransport { request, _ in
            let method = (try? JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any])?["method"]
            return method as? String == "getContentCount" ? counted : listed
        }
        let (tv, _) = client(transport, Self.kept)

        let page = try await tv.contentPage(version: "1.5", params: ["uri": "usb:recStorage", "stIdx": 0, "cnt": 50],
                                            timeout: 30)
        let count = try await tv.contentCount(version: "1.1", params: ["source": "usb:recStorage", "target": "all"],
                                              timeout: 30)

        XCTAssertEqual(page, [
            ["uri": "usb:recStorage?id=7", "title": "サンプル", "durationSec": 1800, "isProtected": false,
             "isNew": "true", "position": .object(["value": .double(0.5)]), "audioCodec": .list(["aac"]),
             "output": .null],
            ["uri": "usb:recStorage?id=8", "durationSec": .double(1799.5)],
            ["uri": "usb:recStorage?id=9", "durationSec": .double(1800)],
        ])
        XCTAssertEqual(page.first?["isProtected"]?.kind, "bool")
        XCTAssertEqual(page.first?["durationSec"]?.kind, "int")
        XCTAssertEqual(page[1]["durationSec"]?.kind, "double")
        XCTAssertEqual(page[2]["durationSec"]?.kind, "double", "a whole number written with a fraction")
        XCTAssertEqual(count, 2)
        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, ["/sony/avContent", "/sony/avContent"])
        XCTAssertEqual(sent.map(\.timeout), [30, 30])
        XCTAssertTrue(sent.allSatisfy { $0.headers["Cookie"] == "auth=kept" })
        let list = try json(sent[0]), countAsked = try json(sent[1])
        XCTAssertEqual(list["method"] as? String, "getContentList")
        XCTAssertEqual(list["version"] as? String, "1.5")
        XCTAssertEqual(list["params"] as? NSArray, [["uri": "usb:recStorage", "stIdx": 0, "cnt": 50]] as NSArray)
        XCTAssertEqual(countAsked["method"] as? String, "getContentCount")
        XCTAssertEqual(countAsked["version"] as? String, "1.1")
        XCTAssertEqual(countAsked["params"] as? NSArray, [["source": "usb:recStorage", "target": "all"]] as NSArray)
    }

    /// The television's error is thrown with its code, 41020 for a disk not connected; an answer that is not a list
    /// of objects in a list, or a count that is not a whole number, cannot be read; and with nothing registered,
    /// nothing is sent.
    func testAContentPageThatIsNoListIsUnreadableAndAnErrorKeepsItsCode() async throws {
        let notThere = StubTransport(always: failed(41020, "Storage doesn't exist."))
        let (tv, _) = client(notThere, Self.kept)
        do {
            _ = try await tv.contentPage(version: "1.0", params: ["source": "usb:recStorage", "stIdx": 0, "cnt": 50])
            XCTFail("no error")
        } catch let error as ScalarError {
            XCTAssertEqual(error, .rpc(method: "getContentList", version: "1.0", code: 41020,
                                       message: "Storage doesn't exist."))
        }

        for (name, answer) in [("no list", #"[{"uri":"x"}]"#), ("a row that is no object", #"[["x"]]"#),
                               ("nothing", "[]")] {
            let (odd, _) = client(StubTransport(always: ok(answer)), Self.kept)
            expectEqual(await failure { _ = try await odd.contentPage(version: "1.0", params: [:]) },
                        ScalarError.unreadable(method: "getContentList").failure, name)
        }
        let (whole, _) = client(StubTransport(always: ok(#"[{"uri":"x","n":1}]"#)), Self.kept)
        let result = try await whole.contentResult(version: "1.0", params: [:])
        XCTAssertEqual(result, .list([.object(["uri": "x", "n": 1])]), "the result as it came, though no page")
        for (name, answer) in [("a count with a fraction", #"[{"count":1.5}]"#), ("no count", #"[{}]"#),
                               ("a count as a string", #"[{"count":"2"}]"#)] {
            let (odd, _) = client(StubTransport(always: ok(answer)), Self.kept)
            expectEqual(await failure { _ = try await odd.contentCount(version: "1.0", params: [:]) },
                        ScalarError.unreadable(method: "getContentCount").failure, name)
        }

        let nothing = StubTransport(always: ok("[[]]"))
        let (unregistered, _) = client(nothing)
        expectEqual(await failure { _ = try await unregistered.contentPage(version: "1.0", params: [:]) },
                    .needsPairing)
        let none = await nothing.requests
        XCTAssertTrue(none.isEmpty, "sent without a registration")
    }

    /// What the live tests say of a television's rows holds back their text: a uri is said by its scheme, its
    /// masked form and its query's names, with a value that holds a `&` counted, not named; a start by its form;
    /// a key that is data by `<key>`; and a row's values only where the field neither names the programme, the
    /// channel nor the item. An answer that is no page is said by its types.
    func testWhatIsSaidOfATelevisionsRowsHoldsBackTheirText() {
        let row: [String: ScalarValue] = [
            "uri": "usb:recStorage?id=12&srvName=AB&CD", "title": "News", "channelName": "ABC", "dispNum": "011",
            "startDateTime": "2026-10-28T21:00:00+0900", "durationSec": .double(1800), "isProtected": "false",
            "eventId": "1234", "stateInfo": .object(["state": "stopped"]), "byStation": .object(["NHK G": 1]),
        ]
        let said = (RecordingRows.shape(of: [row]) + RecordingRows.each([row])).joined(separator: "\n")
        for text in ["recStorage", "srvName=AB", "News", "ABC", "011", "1234", "NHK", "21:00:00"] {
            XCTAssertFalse(said.contains(text), "said \(text)")
        }
        XCTAssertTrue(said.contains("usb, a:a?a=d&a=a&a with id,srvName and 1 other"), said)
        XCTAssertTrue(said.contains("dddd-dd-ddTdd:dd:dd+dddd offset +0900"), said)
        XCTAssertTrue(said.contains("key byStation.<key>"), said)
        XCTAssertTrue(said.contains("row 1: starts 21:00, 30 min, protected \"false\""), said)
        XCTAssertTrue(said.contains("stateInfo.state=\"stopped\""), said)
        XCTAssertEqual(RecordingRows.uriForm("/mnt/disk1/録画"), "no scheme, /a/ad/a")
        XCTAssertEqual(RecordingRows.uriForm("Usb:x"), "a scheme of another form, a:a")
        XCTAssertEqual(RecordingRows.startForm("2026-10-28T21:00:00+09:00 JST"),
                       "dddd-dd-ddTdd:dd:dd+dd:dd xxT offset of another form")
        XCTAssertEqual(RecordingRows.structure(of: .list([.object(["count": 1, "名": "x"])])),
                       "list of 1 [object {count: int, <key>: string}, ...]")
    }

    /// The recording status is asked for without the cookie; a protect and a delete with it, each with the uri as
    /// the list gave it, in version 1.0 as the television's signatures say.
    func testTheRecordingStatusAProtectAndADeleteAreSentAsTheSignaturesSay() async throws {
        let status = ok(#"[{"status":"notStarted"}]"#), done = ok("[]")
        let transport = StubTransport { request, _ in
            let method = (try? JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any])?["method"]
            return method as? String == "getRecordingStatus" ? status : done
        }
        let (tv, _) = client(transport, Self.kept)

        let said = try await tv.recordingStatus()
        try await tv.setDeleteProtection(uri: "usb:recStorage?id=7", true)
        try await tv.setDeleteProtection(uri: "usb:recStorage?id=7", false)
        try await tv.deleteContent(uri: "usb:recStorage?id=7")

        XCTAssertEqual(said, "notStarted")
        let sent = await transport.requests
        XCTAssertEqual(sent.map { $0.url.path }, ["/sony/recording", "/sony/avContent", "/sony/avContent",
                                                  "/sony/avContent"])
        XCTAssertEqual(sent.map { $0.headers["Cookie"] }, [nil, "auth=kept", "auth=kept", "auth=kept"])
        let bodies = try sent.map { try json($0) }
        XCTAssertEqual(bodies.map { $0["method"] as? String },
                       ["getRecordingStatus", "setDeleteProtection", "setDeleteProtection", "deleteContent"])
        XCTAssertEqual(bodies.map { $0["version"] as? String }, ["1.0", "1.0", "1.0", "1.0"])
        XCTAssertEqual(bodies.map { $0["params"] as? NSArray }, [
            [] as NSArray,
            [["uri": "usb:recStorage?id=7", "isProtected": true]] as NSArray,
            [["uri": "usb:recStorage?id=7", "isProtected": false]] as NSArray,
            [["uri": "usb:recStorage?id=7"]] as NSArray,
        ])
    }

    // MARK: - the remote

    /// An answer of `getRemoteControllerInfo` in the shape a television gave it: an object that describes the
    /// remote, then the list of its keys. Their names and codes are Sony's own, as that television listed them,
    /// and two of them share a code, as two did there.
    private static let remote = #"[{"bundled":true,"type":"IR_REMOTE_BUNDLE_TYPE_RESERVED01"},"#
        + #"[{"name":"Num1","value":"AAAAAQAAAAEAAAAAAw=="},{"name":"Num12","value":"AAAAAQAAAAEAAAALAw=="},"#
        + #"{"name":"Enter","value":"AAAAAQAAAAEAAAALAw=="},{"name":"VolumeUp","value":"AAAAAQAAAAEAAAASAw=="},"#
        + #"{"name":"TvPower","value":"AAAAAQAAAAEAAAAVAw=="}]]"#
    private static let volumeUp = "AAAAAQAAAAEAAAASAw=="

    /// A key pressed, as Sony's own app was answered: an empty `X_SendIRCCResponse`.
    private static let pressed = HTTPResponse(statusCode: 200, body: Data((
        #"<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" "#
            + #"s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>"#
            + #"<u:X_SendIRCCResponse xmlns:u="urn:schemas-sony-com:service:IRCC:1"></u:X_SendIRCCResponse>"#
            + "</s:Body></s:Envelope>").utf8))

    /// The keys are asked for in one request, `system.getRemoteControllerInfo` 1.0 with nothing in its
    /// parameters, with no cookie unless the cookie is asked for; and every key comes back in the television's
    /// order, two that share a code included.
    func testTheRemotesKeysAreReadInItsOrderWithNoCookieUnlessAsked() async throws {
        let transport = StubTransport(always: ok(Self.remote))
        let (tv, _) = client(transport, Self.kept)

        let keys = try await tv.remoteKeys()
        let withTheCookie = try await tv.remoteKeys(withTheCookie: true)

        XCTAssertEqual(keys.map(\.name), ["Num1", "Num12", "Enter", "VolumeUp", "TvPower"])
        XCTAssertEqual(keys.first, TVRemoteKey(name: "Num1", code: "AAAAAQAAAAEAAAAAAw=="))
        XCTAssertEqual(keys[1].code, keys[2].code)
        XCTAssertEqual(withTheCookie, keys)
        let sent = await transport.requests
        XCTAssertEqual(sent.map(\.url.absoluteString), Array(repeating: "http://\(Stub.host):80/sony/system", count: 2))
        XCTAssertEqual(sent.map(\.method), ["POST", "POST"])
        XCTAssertEqual(sent.map { $0.headers["Content-Type"] }, ["application/json", "application/json"])
        XCTAssertEqual(sent.map { $0.headers["Cookie"] }, [nil, "auth=kept"])
        for request in sent {
            let body = try json(request)
            XCTAssertEqual(body["method"] as? String, "getRemoteControllerInfo")
            XCTAssertEqual(body["version"] as? String, "1.0")
            XCTAssertEqual(body["params"] as? NSArray, [] as NSArray)
        }
    }

    /// A list with no keys is a remote with none; a row that is no key is left out; a result with no list in it
    /// cannot be read. Asked for with the cookie, nothing is sent without one, and a television without the
    /// method answers that it cannot.
    func testARemoteWithNoKeysRowsThatAreNoKeysAndAnAnswerWithNoList() async throws {
        let (none, _) = client(StubTransport(always: ok(#"[{"bundled":true,"type":"x"},[]]"#)))
        let empty = try await none.remoteKeys()
        XCTAssertEqual(empty, [])

        let rows = #"[{"bundled":true},[{"name":"Num1"},{"value":"AAAAAQAAAAEAAAAAAw=="},{"name":"","value":"x"},"#
            + #"{"name":"Mute","value":1},"Num2",{"name":"VolumeUp","value":"\#(Self.volumeUp)"}]]"#
        let (some, _) = client(StubTransport(always: ok(rows)))
        let kept = try await some.remoteKeys()
        XCTAssertEqual(kept, [TVRemoteKey(name: "VolumeUp", code: Self.volumeUp)])

        for (name, answer) in [("no list", #"[{"bundled":true,"type":"x"}]"#), ("nothing", "[]"),
                               ("an object", #"{"keys":[]}"#)] {
            let (odd, _) = client(StubTransport(always: ok(answer)))
            expectEqual(await failure { _ = try await odd.remoteKeys() },
                        ScalarError.unreadable(method: "getRemoteControllerInfo").failure, name)
        }

        let nothing = StubTransport(always: ok(Self.remote))
        let (unregistered, _) = client(nothing)
        expectEqual(await failure { _ = try await unregistered.remoteKeys(withTheCookie: true) }, .needsPairing)
        expectEqual(await nothing.requests.count, 0, "sent without a registration")

        let (older, _) = client(StubTransport(always: failed(12, "No Such Method")))
        let cannot = await failure { _ = try await older.remoteKeys() }
        guard case .deviceCannot? = cannot else { return XCTFail("error 12 read as \(String(describing: cannot))") }
    }

    /// A key is Sony's IRCC: a SOAP `X_SendIRCC` posted to `/sony/ircc` on port 80, its code the one argument,
    /// with the SOAP action and the content type Sony's own app sent, and the cookie; or with no cookie, where
    /// that is asked for to measure. The code is written as text, whatever it holds. Nothing is sent with
    /// nothing registered, nor to an address that is not one.
    func testAKeyIsSentAsSonysIRCC() async throws {
        let transport = StubTransport(always: Self.pressed)
        let (tv, _) = client(transport, Self.kept)

        try await tv.sendKey(Self.volumeUp)
        try await tv.sendKey(Self.volumeUp, withTheCookie: false)
        try await tv.sendKey("<a&b>")

        let sent = await transport.requests
        XCTAssertEqual(sent.count, 3)
        let envelope = #"<?xml version="1.0" encoding="utf-8"?><s:Envelope "#
            + #"s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/" "#
            + #"xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>"#
            + #"<u:X_SendIRCC xmlns:u="urn:schemas-sony-com:service:IRCC:1">"#
            + "<IRCCCode>\(Self.volumeUp)</IRCCCode></u:X_SendIRCC></s:Body></s:Envelope>"
        for request in sent {
            XCTAssertEqual(request.method, "POST")
            XCTAssertEqual(request.url.absoluteString, "http://\(Stub.host):80/sony/ircc")
            XCTAssertEqual(request.timeout, ScalarClient.timeout)
        }
        let soap = ["Content-Type": "text/xml; charset=UTF-8",
                    "SOAPACTION": #""urn:schemas-sony-com:service:IRCC:1#X_SendIRCC""#]
        XCTAssertEqual(sent[0].headers, soap.merging(["Cookie": "auth=kept"]) { $1 })
        XCTAssertEqual(sent[1].headers, soap)
        XCTAssertEqual(sent.prefix(2).map { String(decoding: $0.body ?? Data(), as: UTF8.self) }, [envelope, envelope])
        XCTAssertEqual(try XmlNode.parse(XCTUnwrap(sent[2].body)).firstDescendantText("IRCCCode"), "<a&b>")

        let nothing = StubTransport(always: Self.pressed)
        let (unregistered, _) = client(nothing)
        expectEqual(await failure { try await unregistered.sendKey(Self.volumeUp) }, .needsPairing)
        let bad = ScalarClient(host: "192.0.2.10:80", transport: nothing, credentials: MemoryTVCredentials(Self.kept))
        expectEqual(await failure { try await bad.sendKey(Self.volumeUp) }, .badAddress)
        expectEqual(await nothing.requests.count, 0, "sent with nothing registered, or to no address")
    }

    /// What a key is answered with, read as the client reads every request: an empty `X_SendIRCCResponse` is the
    /// key pressed; a UPnP fault, at whatever status, the key turned down with its code; 401 and 403 the
    /// registration wanted, and 503 busy, whatever the body; any other status that status; and an answer that is
    /// not the action's, a fault whose code is no number among them, one that cannot be read. Silence is
    /// silence, and nothing is sent a second time for it.
    func testWhatAKeyIsAnsweredWith() async throws {
        let fault = { (code: String, status: Int) in HTTPResponse(statusCode: status, body: Stub.fault(code).body) }
        let codeless = HTTPResponse(statusCode: 500, body: Data((
            #"<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>"#
                + "<s:Fault><faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring></s:Fault>"
                + "</s:Body></s:Envelope>").utf8))
        let another = HTTPResponse(statusCode: 200, body: Data((
            #"<?xml version="1.0"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/"><s:Body>"#
                + #"<u:X_GetStatusResponse xmlns:u="urn:schemas-sony-com:service:IRCC:1"></u:X_GetStatusResponse>"#
                + "</s:Body></s:Envelope>").utf8))
        let unreadable = ScalarError.unreadable(method: "X_SendIRCC").failure
        let cases: [(String, HTTPResponse, DeviceFailure?)] = [
            ("pressed", Self.pressed, nil),
            ("a fault at 500", fault("401", 500), .refused(reason: "テレビがエラーを返しました (401: X_SendIRCC)")),
            ("a fault at 200", fault("800", 200), .refused(reason: "テレビがエラーを返しました (800: X_SendIRCC)")),
            ("401", HTTPResponse(statusCode: 401), .needsPairing),
            ("403 with a fault", fault("606", 403), .needsPairing),
            ("503", HTTPResponse(statusCode: 503), .busy),
            ("a fault with no code", codeless, ScalarError.http(status: 500, method: "X_SendIRCC").failure),
            ("404", HTTPResponse(statusCode: 404), ScalarError.http(status: 404, method: "X_SendIRCC").failure),
            ("a 200 that is no XML", HTTPResponse(statusCode: 200, body: Data("OK".utf8)), unreadable),
            ("an empty 200", HTTPResponse(statusCode: 200), unreadable),
            ("another action's answer", another, unreadable),
            ("a code that is no number", fault("x1", 500), unreadable),
        ]
        for (name, answer, expected) in cases {
            let (tv, _) = client(StubTransport(always: answer), Self.kept)
            expectEqual(await failure { try await tv.sendKey(Self.volumeUp) }, expected, name)
        }

        let (refusing, _) = client(StubTransport(always: fault("401", 500)), Self.kept)
        do {
            try await refusing.sendKey(Self.volumeUp)
            XCTFail("no error")
        } catch let error as ScalarError {
            XCTAssertEqual(error, .fault(action: "X_SendIRCC", code: 401))
            XCTAssertTrue(error.failure.turnsTheRequestDown, "a key turned down was not read as a refusal")
        }

        let silent = StubTransport { _, _ in throw RecorderError.transport("The request timed out.") }
        let (unanswered, _) = client(silent, Self.kept)
        expectEqual(await failure { try await unanswered.sendKey(Self.volumeUp) }, .silent)
        expectEqual(await silent.requests.count, 1, "a key met by silence was sent again")

        let forbidden = StubTransport(always: HTTPResponse(statusCode: 403))
        let (bare, _) = client(forbidden, Self.kept)
        expectEqual(await failure { try await bare.sendKey(Self.volumeUp, withTheCookie: false) }, .needsPairing)
        expectEqual(await forbidden.requests.count, 1, "a key with no cookie was sent again")
    }

    /// A 403 is sent again once when another client has renewed the cookie in between, as any request that needs
    /// the registration is; with the cookie the store still holds, it is not.
    func testAKeyAnswered403IsSentAgainOnceWithANewerCookie() async throws {
        let store = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "old"))
        let transport = StubTransport { _, index in
            guard index == 0 else { return Self.pressed }
            store.save(TVCredentials(clientID: "BDBridge:test", cookie: "new"))
            return HTTPResponse(statusCode: 403)
        }
        let tv = ScalarClient(host: Stub.host, transport: transport, credentials: store)

        try await tv.sendKey(Self.volumeUp)

        expectEqual(await transport.requests.map { $0.headers["Cookie"] }, ["auth=old", "auth=new"])
    }

    /// A key waits its turn behind a request that is out, as every request does: one at a time, in the order
    /// they were handed over.
    func testAKeyWaitsItsTurnBehindARequestThatIsOut() async throws {
        let (held, release) = AsyncStream<Void>.makeStream()
        let power = ok(#"[{"status":"active"}]"#)
        let transport = StubTransport { request, index in
            if index == 0 { for await _ in held { break } }
            return request.url.path == "/sony/ircc" ? Self.pressed : power
        }
        let (tv, _) = client(transport, Self.kept)

        let asking = Task { try await tv.powerStatus() }
        expectTrue(await eventually { await transport.requests.count == 1 }, "the first request never went")
        let pressing = Task { try await tv.sendKey(Self.volumeUp) }
        expectTrue(await eventually { await tv.requestsInLine == 2 }, "the key was never queued")
        expectEqual(await transport.requests.count, 1, "the key went beside the request that was out")
        release.yield()
        release.finish()

        _ = try await asking.value
        try await pressing.value
        expectEqual(await transport.requests.map(\.url.path), ["/sony/system", "/sony/ircc"])
        expectEqual(await transport.maxConcurrent, 1)
    }

    // MARK: - the same on the invented television

    /// What the invented television answers a request put to it as it is written here, which the client
    /// could not be made to write.
    private func answer(of television: DemoTV, _ service: String, _ method: String, _ version: String,
                        _ asked: [String: Any]) async throws -> [String: Any] {
        let body = try JSONSerialization.data(
            withJSONObject: ["method": method, "id": 1, "params": [asked], "version": version] as [String: Any])
        let url = try XCTUnwrap(URL(string: "http://\(Stub.host):80/sony/\(service)"))
        let answer = try await television.send(HTTPRequest(url: url, method: "POST", headers: ["Cookie": "auth=kept"],
                                                           body: body))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: answer.body) as? [String: Any])
    }

    /// The code of the error such a request was answered with, or nil when it was taken.
    private func refusal(by television: DemoTV, _ service: String, _ method: String, _ version: String,
                         _ asked: [String: Any]) async throws -> Int? {
        (try await answer(of: television, service, method, version, asked)["error"] as? [Any])?.first as? Int
    }

    /// The invented television lists the stations put on it by their kind, fifty to a page whatever more is
    /// asked for, and an empty page past the end; its rows are read as stations, each with the uri a
    /// reservation on it is sent with. It is asked as a real one has been: the three fields, in the version
    /// and at the service the client sends, with a cookie it knows.
    func testTheInventedTelevisionListsItsStationsInPages() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        let terrestrial = DemoTV.Station(name: "サンプル\u{3000}テレビ")
        let satellite = (0..<61).map { DemoTV.Station(scheme: "isdbbs", serviceID: 1500 + $0, name: "サンプルBS \($0)") }
        await television.receives([terrestrial] + satellite)
        let tv = ScalarClient(host: Stub.host, transport: television, credentials: MemoryTVCredentials(Self.kept))

        expectEqual(try await tv.stations(of: 3),
                    satellite.map { TVStation(broadcastingType: 3, serviceID: $0.serviceID, uri: $0.uri) })
        expectEqual(try await tv.stations(of: 2),
                    [TVStation(broadcastingType: 2, serviceID: 1024, uri: terrestrial.uri)])
        expectEqual(try await tv.stations(of: 4), [])
        let page = "getContentList cookie=yes pin=no"
        expectEqual(await television.calls, [page, page, page, page])

        let whole: [String: Any] = ["source": "tv:isdbbs", "stIdx": 0, "cnt": 50]
        func with(_ change: [String: Any]) -> [String: Any] { whole.merging(change) { $1 } }
        let most = try await answer(of: television, "avContent", "getContentList", "1.0", with(["cnt": 200]))
        XCTAssertEqual((most["result"] as? [[Any]])?.first?.count, 50, "more than fifty stations in one answer")
        let cases: [(String, String, String, [String: Any], Int?)] = [
            ("as a real one has been asked", "avContent", "1.0", whole, nil),
            ("another version", "avContent", "1.2", whole, 12),
            ("another service", "recording", "1.0", whole, 12),
            ("a source that is no kind of broadcast", "avContent", "1.0", with(["source": terrestrial.uri]), 3),
            ("a field more", "avContent", "1.0", with(["target": "all"]), DemoTV.inventedError),
            ("a field less", "avContent", "1.0", whole.filter { $0.key != "cnt" }, DemoTV.inventedError),
            ("an index that is no number", "avContent", "1.0", with(["stIdx": "0"]), DemoTV.inventedError),
        ]
        for (name, service, version, asked, expected) in cases {
            expectEqual(try await refusal(by: television, service, "getContentList", version, asked), expected, name)
        }
        let stale = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "stale"))
        let stranger = ScalarClient(host: Stub.host, transport: television, credentials: stale)
        expectEqual(await failure { _ = try await stranger.stations(of: 3) }, .needsPairing)

        await television.receives(Array(satellite.prefix(50)))
        let before = await television.calls.count
        expectEqual(try await tv.stations(of: 3).count, 50)
        expectEqual(await television.calls.count, before + 2, "a list of exactly fifty did not end with an empty page")
        expectEqual(try await tv.stationPage(of: 3, from: 50).rows, 0)
        expectEqual(try await tv.stationPage(of: 3, from: 40).stations.map(\.serviceID), Array(1540..<1550))
    }

    /// The invented television makes a recording for a create, listed under a number above any it has held,
    /// in DR, under a title of the television's own; the same programme a second time is answered as a real
    /// one answers it, whatever the repeat, and a reminder for it does not stand in the way, not even one
    /// at the programme's own start; a number is not given twice, whatever was deleted; the question before
    /// a create is answered with nothing; and a cookie it does not know is refused for both, with nothing made.
    func testTheInventedTelevisionMakesARecordingAndNumbersItAfresh() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        await television.receives([DemoTV.Station()])
        let other = DemoTV.Schedule(id: "recording.41", serviceID: 1032, start: Self.start)
        let reminder = DemoTV.Schedule(id: "reminder.43", type: "reminder", start: Self.start, quality: nil,
                                       eventId: 12345)
        await television.put([other, reminder])
        let tv = ScalarClient(host: Stub.host, transport: television, credentials: MemoryTVCredentials(Self.kept))
        let asked = try body(title: "サンプル劇場 前編")

        expectEqual(try await tv.wouldPushOut(asked), [])
        try await tv.addSchedule(asked)
        let made = DemoTV.Schedule(id: "recording.44", title: DemoTV.title(ofProgramme: 12345), start: Self.start,
                                   eventId: 12345)
        expectEqual(await television.schedules, [other, reminder, made])
        expectEqual(try await tv.schedules().first, made.row)

        var weekly = asked
        weekly.repeatType = "w7"
        expectEqual(await failure { try await tv.addSchedule(asked) }, .alreadyThere)
        expectEqual(await failure { try await tv.addSchedule(weekly) }, .alreadyThere, "whatever the repeat")
        expectEqual(await television.schedules, [other, reminder, made])

        try await tv.deleteSchedule(made.row)
        try await tv.addSchedule(weekly)
        expectEqual(await television.schedules.map(\.id), ["recording.41", "reminder.43", "recording.45"])
        expectEqual(await television.schedules.last?.repeatType, "w7")

        let stale = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "stale"))
        let stranger = ScalarClient(host: Stub.host, transport: television, credentials: stale)
        var another = asked
        another.eventId = "12346"
        expectEqual(await failure { _ = try await stranger.wouldPushOut(another) }, .needsPairing)
        expectEqual(await failure { try await stranger.addSchedule(another) }, .needsPairing)
        expectEqual(await television.schedules.count, 3)
    }

    /// The invented television lists a reservation that follows a programme under a title of its own for the
    /// programme, as a real one was seen to, and never under the one it was sent: whatever that was -- one
    /// with a guide's marks in brackets, one with a space, a plain one, none at all. So no row is found again
    /// by the title it was made with; and each is deleted as it was read, the ideographic space and the
    /// enclosed character of its title as they came.
    func testTheInventedTelevisionListsAReservationUnderATitleOfItsOwn() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        await television.receives([DemoTV.Station()])
        let tv = ScalarClient(host: Stub.host, transport: television, credentials: MemoryTVCredentials(Self.kept))
        let titles = ["サンプル劇場[字]", "[二][S]サンプル映画 [再]", "サンプル劇場 前編", "サンプル紀行", ""]
        for (index, sent) in titles.enumerated() {
            var asked = try body(title: sent)
            asked.eventId = String(12345 + index)
            try await tv.addSchedule(asked)
            let listed = try await tv.schedules()
            let own = DemoTV.title(ofProgramme: 12345 + index)
            XCTAssertEqual(listed.first?.title.map { Array($0.unicodeScalars) }, Array(own.unicodeScalars), sent)
            XCTAssertNotEqual(own, sent)
            XCTAssertFalse(listed.contains { $0.title == sent }, "a row is found by the title it was sent: \(sent)")
        }
        XCTAssertEqual(Set((0..<5).map { DemoTV.title(ofProgramme: 12345 + $0) }).count, 5, "one title for all")
        XCTAssertTrue(DemoTV.title(ofProgramme: 12345).unicodeScalars.contains { $0 == "\u{3000}" })
        XCTAssertTrue(DemoTV.title(ofProgramme: 12345).unicodeScalars.contains { $0.value > 0xFFFF })

        for row in try await tv.schedules() { try await tv.deleteSchedule(row) }
        expectEqual(await television.schedules, [])
    }

    /// The invented television takes a create, and the question before it, only as a real one has been sent
    /// them: the seven fields and the five, each in its spelling and its type, in the version and at the
    /// service the client sends. Anything else is answered with an error no real one gives -- another version
    /// or service as a method it does not have -- and nothing is made.
    func testTheInventedTelevisionTakesACreateOnlyAsARealOneHasBeenSentIt() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        await television.receives([DemoTV.Station()])
        let create: [String: Any] = [
            "type": "recording", "uri": Self.uri, "title": "サンプル劇場", "startDateTime": "2026-11-01T21:00:00+0900",
            "durationSec": 1800, "repeatType": "1", "eventId": "12345",
        ]
        let question = create.filter { $0.key != "type" && $0.key != "eventId" }
        var changes: [(String, [String: Any])] = create.keys.sorted().map { field in
            ("no \(field)", create.filter { $0.key != field })
        }
        changes += [
            ("a mode among them", ["quality": "DR"]), ("a reminder", ["type": "reminder"]),
            ("a station it does not receive", ["uri": Self.uri + "2"]),
            ("the start as the recorder spells one", ["startDateTime": "2026-11-01T21:00:00+09:00"]),
            ("the start with no offset", ["startDateTime": "2026-11-01T21:00:00"]),
            ("the length as text", ["durationSec": "1800"]), ("no length to speak of", ["durationSec": 0]),
            ("the programme as a number", ["eventId": 12345]), ("the programme not in decimal", ["eventId": "0x3039"]),
            ("the programme with a sign", ["eventId": "+12345"]),
            ("a repeat as the recorder spells it", ["repeatType": "S001"]),
        ].map { ($0.0, create.merging($0.1) { $1 }) }
        for (name, body) in changes {
            expectEqual(try await refusal(by: television, "recording", "addSchedule", "1.1", body),
                        DemoTV.inventedError, name)
        }
        // 1.0, which a real one has, is a reservation by its times: the create's programme is not one of its fields.
        expectEqual(try await refusal(by: television, "recording", "addSchedule", "1.0", create), DemoTV.inventedError,
                    "a programme sent in 1.0")
        expectEqual(try await refusal(by: television, "avContent", "addSchedule", "1.1", create), 12, "avContent 1.1")

        let asked: [(String, String, String, [String: Any], Int?)] = [
            ("as a real one has been asked", "recording", "1.0", question, nil),
            ("the create's seven", "recording", "1.0", create, DemoTV.inventedError),
            ("the programme left in", "recording", "1.0", question.merging(["eventId": "12345"]) { $1 },
             DemoTV.inventedError),
            ("no title", "recording", "1.0", question.filter { $0.key != "title" }, DemoTV.inventedError),
            ("a repeat as the recorder spells it", "recording", "1.0", question.merging(["repeatType": "S001"]) { $1 },
             DemoTV.inventedError),
            ("another version", "recording", "1.1", question, 12),
        ]
        for (name, service, version, body, expected) in asked {
            expectEqual(try await refusal(by: television, service, "getConflictScheduleList", version, body),
                        expected, name)
        }

        expectEqual(await television.schedules, [], "something was made of a request it does not take")
        expectNil(try await refusal(by: television, "recording", "addSchedule", "1.1", create))
        expectEqual(await television.schedules.map(\.id), ["recording.1"])
    }

    /// The invented television takes a change only as the app writes one: the row as it holds it, in the
    /// version that takes the id. Each of the six fields held against the row otherwise than as held -- a
    /// title that is the same text in other scalars, a start that names the same time in another spelling,
    /// a programme as a number -- a field left out, a field more, a programme sent for a row made by its
    /// times or left off one that follows a programme, a repeat it does not take, and a create's body sent
    /// in this version, which has no id: each is answered with an error no real one gives, and nothing is
    /// changed. A cookie it does not know is refused, as for a create. Sent as written, the change is made.
    func testTheInventedTelevisionTakesAChangeOnlyAsItHoldsTheRow() async throws {
        let television = DemoTV()
        await television.knows("BDBridge:test", cookie: "kept")
        let followed = DemoTV.Schedule(id: "recording.24", start: Self.start, eventId: 12345)
        let timed = DemoTV.Schedule(id: "recording.25", start: Self.start.addingTimeInterval(7200))
        await television.put([followed, timed])
        let change: [String: Any] = [
            "id": "recording.24", "type": "recording", "uri": Self.uri, "title": "サンプル番組",
            "startDateTime": "2026-11-01T21:00:00+0900", "durationSec": 1800, "repeatType": "w7", "eventId": "12345",
        ]
        let byItsTimes = change.merging(["id": "recording.25", "startDateTime": "2026-11-01T23:00:00+0900"]) { $1 }
            .filter { $0.key != "eventId" }
        var changes: [(String, [String: Any])] = change.keys.sorted().map { field in
            ("no \(field)", change.filter { $0.key != field })
        }
        changes += [
            ("another type", ["type": "reminder"]), ("another station", ["uri": Self.uri + "2"]),
            ("the title in other scalars", ["title": "サンフ\u{309A}ル番組"]),
            ("the start as the recorder spells one", ["startDateTime": "2026-11-01T21:00:00+09:00"]),
            ("another length", ["durationSec": 1801]), ("the length as text", ["durationSec": "1800"]),
            ("another programme", ["eventId": "12346"]), ("the programme as a number", ["eventId": 12345]),
            ("a mode among them", ["quality": "DR"]), ("an override", ["override": true]),
            ("a repeat as the recorder spells it", ["repeatType": "S001"]), ("the id as a number", ["id": 24]),
        ].map { ($0.0, change.merging($0.1) { $1 }) }
        changes += [
            ("a programme sent for a row made by its times", byItsTimes.merging(["eventId": "12345"]) { $1 }),
            ("a create's body", change.filter { $0.key != "id" }),
        ]
        XCTAssertEqual(DemoTV.Schedule(id: "x", start: Self.start).uri, Self.uri)
        for (name, body) in changes {
            expectEqual(try await refusal(by: television, "recording", "addSchedule", "1.2", body),
                        DemoTV.inventedError, name)
            expectEqual(await television.schedules, [followed, timed], name)
        }

        let stale = MemoryTVCredentials(TVCredentials(clientID: "BDBridge:test", cookie: "stale"))
        let stranger = ScalarClient(host: Stub.host, transport: television, credentials: stale)
        expectEqual(await failure { try await stranger.changeSchedule(followed.row, repeatType: "w7") }, .needsPairing)
        expectEqual(await television.schedules, [followed, timed])

        expectNil(try await refusal(by: television, "recording", "addSchedule", "1.2", change))
        expectNil(try await refusal(by: television, "recording", "addSchedule", "1.2", byItsTimes))
        expectEqual(await television.schedules.map(\.repeatType), ["w7", "w7"])
        expectEqual(await television.schedules.map(\.id), ["recording.24", "recording.25"])
    }
}

/// A television's registration kept in memory, through a save that keeps nothing: as a Keychain that cannot write
/// keeps nothing and says nothing. What it held from the first is read as it is.
private struct KeepsNothing: TVCredentialStore {
    let kept: MemoryTVCredentials

    init(_ credentials: TVCredentials?) {
        kept = MemoryTVCredentials(credentials)
    }

    func load() -> TVCredentials? { kept.load() }
    func save(_ credentials: TVCredentials) {}
    func remove() { kept.remove() }
}

/// A television's registration kept in memory, each save made into what `saving` says is held after it: as a
/// store that leaves part of it out, or one another client saves into between a save and the read after it.
private struct SavesOver: TVCredentialStore {
    let kept: MemoryTVCredentials
    let saving: @Sendable (TVCredentials) -> [TVCredentials]

    init(_ credentials: TVCredentials?, _ saving: @escaping @Sendable (TVCredentials) -> [TVCredentials]) {
        kept = MemoryTVCredentials(credentials)
        self.saving = saving
    }

    func load() -> TVCredentials? { kept.load() }
    func save(_ credentials: TVCredentials) { saving(credentials).forEach(kept.save) }
    func remove() { kept.remove() }
}
