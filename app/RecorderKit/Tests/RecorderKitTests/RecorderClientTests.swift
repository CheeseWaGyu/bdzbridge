import XCTest
@testable import RecorderKit

final class RecorderClientTests: XCTestCase {
    private func reservationItem() throws -> String {
        try Vectors.load("xsrs.json").dictionary("parse_reservation").string("item")
    }

    func testReservationListSendsTheRightRequestAndParsesTheAnswer() async throws {
        let item = try reservationItem()
        let transport = StubTransport(always: Stub.soap("X_GetRecordScheduleList",
                                                        result: "<xsrs>\(item)</xsrs>", totalMatches: 1))
        let client = RecorderClient(host: Stub.host, transport: transport)

        let reservations = try await client.reservations()

        XCTAssertEqual(reservations.count, 1)
        XCTAssertEqual(reservations.first?.id, "0x00000000000a9432")
        XCTAssertEqual(reservations.first?.serviceID, 0x400)

        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "http://192.0.2.10:64220/XSRS")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["SOAPACTION"], "\"\(Upnp.xsrsService)#X_GetRecordScheduleList\"")
        XCTAssertEqual(request.headers["Content-Type"], "text/xml; charset=\"utf-8\"")
        XCTAssertEqual(request.headers["Accept-Language"], "ja")

        let bodies = await transport.bodies
        let body = try XCTUnwrap(bodies.first)
        XCTAssertTrue(body.contains("<u:X_GetRecordScheduleList xmlns:u=\"\(Upnp.xsrsService)\">"), body)
        XCTAssertTrue(body.contains("<SortCriteria>-scheduledStartDateTime</SortCriteria>"), body)
    }

    func testAllTitlesFollowsTotalMatches() async throws {
        let first = "<xsrs>" + (0..<2).map { titleItem(id: "0x\($0)") }.joined() + "</xsrs>"
        let second = "<xsrs>\(titleItem(id: "0x2"))</xsrs>"
        let transport = StubTransport { _, index in
            Stub.soap("X_GetTitleList", result: index == 0 ? first : second, totalMatches: 3)
        }
        let client = RecorderClient(host: Stub.host, transport: transport)

        let titles = try await client.allTitles(pageSize: 2)

        XCTAssertEqual(titles.map(\.id), ["0x0", "0x1", "0x2"])
        let bodies = await transport.bodies
        XCTAssertEqual(bodies.count, 2)
        XCTAssertTrue(bodies[0].contains("<StartingIndex>0</StartingIndex>"))
        XCTAssertTrue(bodies[1].contains("<StartingIndex>2</StartingIndex>"))
        // no criteria, as the official client sends for the internal disk; the recorder answers a
        // criteria it cannot parse with everything, so a filter here could never be seen to fail
        XCTAssertTrue(bodies[0].contains("<SearchCriteria></SearchCriteria>"))
    }

    func testAFaultBecomesAnErrorThatNamesTheCode() async throws {
        let client = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.fault("402")))
        do {
            _ = try await client.reservations()
            XCTFail("a fault should throw")
        } catch let error as RecorderError {
            guard case .soap(let action, let status, let code, _) = error else { return XCTFail("wrong case") }
            XCTAssertEqual(action, "X_GetRecordScheduleList")
            XCTAssertEqual(status, 500)
            XCTAssertEqual(code, "402")
            XCTAssertTrue(error.explanation.contains("402"))
        }
    }

    func testRequestsNeverOverlapBecauseTheRecorderAnswers503ToConcurrentCalls() async throws {
        let item = try reservationItem()
        let transport = StubTransport { _, _ in
            try await Task.sleep(for: .milliseconds(20))
            return Stub.soap("X_GetRecordScheduleList", result: "<xsrs>\(item)</xsrs>", totalMatches: 1)
        }
        let client = RecorderClient(host: Stub.host, transport: transport)

        try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<5 {
                group.addTask { try await client.reservations().count }
            }
            for try await count in group { XCTAssertEqual(count, 1) }
        }

        let sent = await transport.requests.count
        let overlap = await transport.maxConcurrent
        XCTAssertEqual(sent, 5)
        XCTAssertEqual(overlap, 1, "requests overlapped; the recorder would answer 503")
    }

    /// A 503 is the recorder busy with somebody else's request, so the same request goes again, twice, and
    /// an answer on the way is taken as if nothing had happened.
    func testA503IsSentAgainAndAnAnswerAfterItIsTheAnswer() async throws {
        let item = try reservationItem()
        let transport = StubTransport { _, index in
            index < 2 ? HTTPResponse(statusCode: 503)
                : Stub.soap("X_GetRecordScheduleList", result: "<xsrs>\(item)</xsrs>", totalMatches: 1)
        }
        let client = RecorderClient(host: Stub.host, transport: transport, busyRetryDelay: 0...0)

        expectEqual(try await client.reservations().count, 1)
        expectEqual(await transport.requests.count, 3, "the first try and the two after it")
    }

    /// Still busy after that, it is said to be busy: not a fault in the request, not silence, and not a
    /// request the recorder refused.
    func testA503ThatDoesNotClearIsThrownAsBusy() async throws {
        let transport = StubTransport(always: HTTPResponse(statusCode: 503))
        let client = RecorderClient(host: Stub.host, transport: transport, busyRetryDelay: 0...0)

        do {
            _ = try await client.reservations()
            XCTFail("busy all three times")
        } catch let error as RecorderError {
            XCTAssertEqual(error, .busy(action: "X_GetRecordScheduleList"))
            XCTAssertEqual(error.failure, .busy, "the recorder answered, and said nothing about the request")
        }
        expectEqual(await transport.requests.count, 1 + RecorderClient.busyRetries)
        let heard = await client.lastAnswer
        XCTAssertNotNil(heard, "a 503 is an answer")
    }

    /// Nothing else of the client's goes in between a request and its tries after a 503, so they do not
    /// meet a request of its own and make it busy in turn.
    func testTheTriesAfterA503KeepTheirPlaceInTheQueue() async throws {
        let item = try reservationItem()
        let transport = StubTransport { request, index in
            let body = String(decoding: request.body ?? Data(), as: UTF8.self)
            if body.contains("X_GetRecordScheduleList"), index == 0 { return HTTPResponse(statusCode: 503) }
            return body.contains("X_GetRecordScheduleList")
                ? Stub.soap("X_GetRecordScheduleList", result: "<xsrs>\(item)</xsrs>", totalMatches: 1)
                : Stub.soap("X_DeleteTitle")
        }
        let client = RecorderClient(host: Stub.host, transport: transport, busyRetryDelay: 0.05...0.05)

        async let list = client.reservations()
        try await Task.sleep(for: .milliseconds(10))
        async let delete: Void = client.deleteTitle(id: "0x1")
        _ = try await (list, delete)

        let actions = await transport.bodies.map { $0.contains("X_DeleteTitle") ? "delete" : "list" }
        XCTAssertEqual(actions, ["list", "list", "delete"])
    }

    /// A recorder busy answering somebody else is still a recorder. Read as any other answer that was not a
    /// description, the app said the recorder at the saved address was not a Sony recorder.
    func testDescribeAnswered503IsBusyRatherThanNotARecorder() async throws {
        let client = RecorderClient(host: Stub.host, transport: StubTransport(always: HTTPResponse(statusCode: 503)),
                                    busyRetryDelay: 0...0)
        do {
            _ = try await client.describe(timeout: RecorderClient.probeTimeout)
            XCTFail("busy is not a description")
        } catch let error as RecorderError {
            XCTAssertEqual(error, .busy(action: "description.xml"))
            XCTAssertFalse(error.explanation.contains("ソニー製レコーダーとして応答しませんでした"), error.explanation)
        }
    }

    func testGuideFileUrlHasTwoSlashesAndMissingChannelsAreNotAnError() async throws {
        let transport = StubTransport { _, index in
            index == 0 ? HTTPResponse(statusCode: 200, body: Data([0x01, 0x02])) : HTTPResponse(statusCode: 416)
        }
        // The port is given, so nothing goes looking for it: this test is about the path, and the looking
        // has a test of its own.
        let client = RecorderClient(host: Stub.host, transport: transport, streamPort: 60151)

        let terrestrial = try await client.epgFile("td")
        let missing = try await client.epgFile("bs4k")
        XCTAssertEqual(terrestrial?.count, 2)
        XCTAssertNil(missing, "a broadcasting type the recorder cannot receive is not a failure")

        let urls = await transport.requests.map(\.url.absoluteString)
        XCTAssertEqual(urls.first, "http://192.0.2.10:60151//EPG_TRDEPG_FILE.dat")
        XCTAssertEqual(urls.last, "http://192.0.2.10:60151//EPG_ADVBSDEPG_FILE.dat")
    }

    /// The port the guide files are served on is looked for when a guide file is wanted, not on the way in:
    /// `describe` is what the app probes with while waking a recorder, and a walk of the DLNA tree behind it
    /// made a two-second probe take minutes. Asked once, whatever the tree says.
    func testTheStreamPortIsLookedForOnTheFirstGuideFileAndNotOnDescribe() async throws {
        let description = try Vectors.load("description.json").string("description_xml")
        let transport = StubTransport { request, _ in
            if request.url.path == "/description.xml" {
                return HTTPResponse(statusCode: 200, body: Data(description.utf8))
            }
            if request.url.path.hasPrefix("/DMSContentDirectory") {
                return Stub.soap("Browse", result: Stub.didl(resourcePort: 60152))
            }
            return HTTPResponse(statusCode: 200, body: Data([0x01]))
        }
        let client = RecorderClient(host: Stub.host, transport: transport)

        _ = try await client.describe()
        expectEqual(await transport.requests.map(\.url.absoluteString), ["http://192.0.2.10:64220/description.xml"],
                    "describing a recorder is one request")

        _ = try await client.epgFile("td")
        _ = try await client.epgFile("bs")
        let paths = await transport.requests.map(\.url.absoluteString)
        XCTAssertEqual(paths.filter { $0.contains("DMSContentDirectory") }.count, 1,
                       "the tree is walked once per client, not once per file")
        XCTAssertEqual(paths.last, "http://192.0.2.10:60152//EPG_BSEPG_FILE.dat")
    }

    func testStreamPortIsTakenFromTheDlnaTree() async throws {
        let transport = StubTransport { request, _ in
            let body = String(decoding: request.body ?? Data(), as: UTF8.self)
            if body.contains("<ObjectID>0</ObjectID>") {
                return Stub.soap("Browse", result: Stub.didl(containers: ["1", "2"]))
            }
            return Stub.soap("Browse", result: Stub.didl(resourcePort: 60152))
        }
        let client = RecorderClient(host: Stub.host, transport: transport)

        let detected = try await client.detectStreamPort()
        let remembered = await client.streamPort
        let fileURL = try await client.guideFileURL(named: "x.dat")
        XCTAssertEqual(detected, 60152)
        XCTAssertEqual(remembered, 60152)
        XCTAssertEqual(fileURL.absoluteString, "http://192.0.2.10:60152//x.dat")
    }

    func testDescribeAcceptsARecorderAndRejectsAnythingElse() async throws {
        let description = try Vectors.load("description.json").string("description_xml")
        let transport = StubTransport { request, _ in
            request.url.path == "/description.xml"
                ? HTTPResponse(statusCode: 200, body: Data(description.utf8))
                : Stub.soap("Browse", result: Stub.didl(resourcePort: 60151))
        }
        let client = RecorderClient(host: Stub.host, transport: transport)

        let info = try await client.describe(via: "scan")
        let remembered = await client.info
        XCTAssertEqual(info.product, "BDZ-FBT4100")
        XCTAssertTrue(info.epgCapable)
        XCTAssertEqual(remembered?.udn, info.udn)
        XCTAssertEqual(info.via, "scan")

        let television = "<root xmlns=\"urn:schemas-upnp-org:device-1-0\"><device>"
            + "<manufacturer>Sony Corporation</manufacturer><friendlyName>TV</friendlyName></device></root>"
        let other = RecorderClient(host: "192.0.2.11",
                                   transport: StubTransport(always: HTTPResponse(statusCode: 200,
                                                                                 body: Data(television.utf8))))
        do {
            _ = try await other.describe()
            XCTFail("a television is not a recorder")
        } catch let error as RecorderError {
            XCTAssertEqual(error, .notARecorder(host: "192.0.2.11"))
        }
    }

    func testTitleDetailReadsTheSummaryAndTheDetailParagraphs() async throws {
        let detail = "<detail><summary>あらすじ</summary><detail1>本文1</detail1><detail2>本文2</detail2></detail>"
        let client = RecorderClient(host: Stub.host,
                                    transport: StubTransport(always: Stub.soap("X_GetTitleDetail", result: detail)))
        let (summary, details) = try await client.titleDetail(id: "0x1")
        XCTAssertEqual(summary, "あらすじ")
        XCTAssertEqual(details, ["本文1", "本文2"])
    }

    /// How long the recorder has been quiet is what decides whether to make sure it is up before asking it
    /// for something, so every answer has to count -- a fault included, since only a recorder that is up
    /// can refuse -- and silence must not.
    func testTheLastAnswerIsKeptAndSilenceLeavesItAlone() async throws {
        let silent = RecorderClient(host: Stub.host, transport: StubTransport { _, _ in
            throw RecorderError.transport("timed out")
        })
        _ = try? await silent.reservations()
        expectNil(await silent.lastAnswer, "nothing answered, so nothing was heard")

        let refusing = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.fault("402")))
        let before = Date()
        _ = try? await refusing.reservations()
        let heard = await refusing.lastAnswer
        let refused = try XCTUnwrap(heard, "a fault is an answer")
        XCTAssertGreaterThanOrEqual(refused, before)

        let answering = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.soap("X_DeleteTitle")))
        try await answering.deleteTitle(id: "0x1")
        let answered = await answering.lastAnswer
        XCTAssertNotNil(answered)
    }

    func testFreeSpaceComesBackInBytes() async throws {
        // The capacity arrives in an element of its own, not in Result, and is escaped XML like Result is.
        let info = "<RecordDestinationInfo totalCapacity=\"4294967296000\" availableCapacity=\"790273982464\"/>"
        let response = Stub.soap("X_HDLnkGetRecordDestinationInfo",
                                 extra: "<RecordDestinationInfo>\(Soap.escape(info))</RecordDestinationInfo>")
        let client = RecorderClient(host: Stub.host, transport: StubTransport(always: response))
        let capacity = try await client.recordDestinationInfo()
        XCTAssertEqual(capacity.totalBytes, 4_294_967_296_000)
        XCTAssertEqual(capacity.freeBytes, 790_273_982_464)
    }

    /// Read as zeros, an answer in another shape was a full disk: 残り 0.0 GB, and a low-space warning.
    func testFreeSpaceThatCannotBeReadIsThrownRatherThanReadAsZero() async throws {
        let wrapped = { (inner: String) in "<RecordDestinationInfo>\(Soap.escape(inner))</RecordDestinationInfo>" }
        let answers = [
            "",
            "<RecordDestinationInfo></RecordDestinationInfo>",
            wrapped("<RecordDestinationInfo totalCapacity=\"4294967296000\""),
            wrapped("<RecordDestinationInfo totalCapacity=\"4294967296000\"/>"),
            wrapped("<RecordDestinationInfo totalCapacity=\"4 TB\" availableCapacity=\"790273982464\"/>"),
        ]
        for extra in answers {
            let response = Stub.soap("X_HDLnkGetRecordDestinationInfo", extra: extra)
            let client = RecorderClient(host: Stub.host, transport: StubTransport(always: response))
            do {
                let capacity = try await client.recordDestinationInfo()
                XCTFail("\(extra) read as \(capacity)")
            } catch let error as RecorderError {
                XCTAssertEqual(error, .unexpectedAnswer(action: "X_HDLnkGetRecordDestinationInfo"), extra)
                XCTAssertNotEqual(error.failure, .silent, "the recorder answered: \(extra)")
            }
        }
    }

    /// The firmware and the free space are only shown, and a model that will not give them is still a
    /// recorder that is there. Whatever it answers leaves the value unknown; only silence gets out.
    func testOnlySilenceGetsOutOfAReadTheAppCanDoWithout() async throws {
        let firmware = Stub.soap("X_GetFirmwareVersion",
                                 result: "<firmware><version>35.003.1</version></firmware>")
        let answering = RecorderClient(host: Stub.host, transport: StubTransport(always: firmware))
        expectEqual(try await RecorderError.silenceOnly { try await answering.firmwareVersion() }, "35.003.1")

        let refusing = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.fault("401")))
        let refused = try await RecorderError.silenceOnly { try await refusing.firmwareVersion() }
        XCTAssertNil(refused, "a model without the call")

        let unreadable = RecorderClient(host: Stub.host,
                                        transport: StubTransport(always: Stub.soap("X_HDLnkGetRecordDestinationInfo")))
        let capacity = try await RecorderError.silenceOnly { try await unreadable.recordDestinationInfo() }
        XCTAssertNil(capacity, "an answer in another shape")

        let silent = RecorderClient(host: Stub.host, transport: StubTransport { _, _ in
            throw RecorderError.transport("timed out")
        })
        do {
            _ = try await RecorderError.silenceOnly { try await silent.recordDestinationInfo() }
            XCTFail("silence was taken for an answer")
        } catch let error as RecorderError {
            XCTAssertEqual(error.failure, .silent)
        }
    }

    private func titleItem(id: String) -> String {
        "<item id=\"\(id)\"><title>t</title><scheduledStartDateTime>2026-09-13T21:00:00+0900</scheduledStartDateTime>"
            + "<scheduledDuration>60</scheduledDuration></item>"
    }
}

extension RecorderClientTests {
    func testDeletingAReservationSendsItsIDAndNothingElse() async throws {
        let transport = StubTransport(always: Stub.soap("X_DeleteRecordSchedule"))
        let client = RecorderClient(host: Stub.host, transport: transport)

        try await client.deleteReservation(id: "0x00000000000d37f7")

        let requests = await transport.requests
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "http://192.0.2.10:64220/XSRS")
        XCTAssertEqual(request.headers["SOAPACTION"], "\"\(Upnp.xsrsService)#X_DeleteRecordSchedule\"")
        let body = String(decoding: request.body ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains("<RecordScheduleID>0x00000000000d37f7</RecordScheduleID>"), body)
    }
}

// MARK: - the remote's keys

extension RecorderClientTests {
    /// A key is `X_InputRemoteKey` posted to the PVR service, the key's name its one argument and nothing else;
    /// an 880 is the recorder in standby, any other code the key turned down, and silence is not sent again.
    func testAKeyIsSentByItsNameAsTheRecordersRemoteKey() async throws {
        let transport = StubTransport(always: Stub.soap("X_InputRemoteKey"))
        let client = RecorderClient(host: Stub.host, transport: transport)

        try await client.sendKey(.guide)

        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url.absoluteString, "http://192.0.2.10:64220/X_PvrControl")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["SOAPACTION"], "\"\(Upnp.pvrService)#X_InputRemoteKey\"")
        let body = try XmlNode.parse(XCTUnwrap(request.body))
        let action = try XCTUnwrap(body.firstDescendant("X_InputRemoteKey"))
        XCTAssertEqual(action.children.map(\.name), ["RemoteKey"])
        XCTAssertEqual(action.firstDescendantText("RemoteKey"), "PROGRAM_LIST")

        for (code, expected) in [("880", DeviceFailure.needsPower), ("803", nil)] {
            let refusing = RecorderClient(host: Stub.host, transport: StubTransport(always: Stub.fault(code)))
            do {
                try await refusing.sendKey(.home)
                XCTFail("a fault \(code) was taken for a key pressed")
            } catch let error as RecorderError {
                if let expected { XCTAssertEqual(error.failure, expected, code) }
                XCTAssertTrue(expected != nil || error.failure.turnsTheRequestDown, "\(code): \(error.failure)")
            }
        }
        let silent = StubTransport { _, _ in throw RecorderError.transport("timed out") }
        do {
            try await RecorderClient(host: Stub.host, transport: silent).sendKey(.home)
            XCTFail("silence was taken for a key pressed")
        } catch let error as RecorderError {
            XCTAssertEqual(error.failure, .silent)
        }
        expectEqual(await silent.requests.count, 1, "a key met by silence was sent again")
    }

    /// The keys are the 53 names Sony's own app was seen to send, in the order its buttons were pressed, each once;
    /// the number keys by their buttons, 1 to 12, the tenth sending `10KEY_0`.
    func testTheRecordersKeysAreTheNamesSonysAppSent() {
        XCTAssertEqual(RecorderRemoteKey.all.map(\.name), [
            "HOME", "PROGRAM_LIST", "TITLE_INFO", "DISPLAY", "UP", "DOWN", "LEFT", "RIGHT", "EXEC", "BACK", "TOOL",
            "CH_UP", "CH_DOWN", "D", "CLEAR", "DTRR", "BS", "CS", "BSCS4K", "BS_10KEY",
            "10KEY_1", "10KEY_2", "10KEY_3", "10KEY_4", "10KEY_5", "10KEY_6", "10KEY_7", "10KEY_8", "10KEY_9",
            "10KEY_0", "10KEY_11", "10KEY_12",
            "BLUE", "RED", "GREEN", "YELLOW", "PREV", "NEXT", "REPLAY", "SKIP", "FR", "PLAY", "FF", "REC", "PAUSE",
            "PLAY_STOP", "MARK", "AUDIO_SELECT", "CAPTION_SELECT", "DVD_MENU", "OPEN_CLOSE", "INPUT_SELECT", "POWER",
        ])
        XCTAssertEqual(Set(RecorderRemoteKey.all).count, 53)
        XCTAssertEqual(RecorderRemoteKey.number(1)?.name, "10KEY_1")
        XCTAssertEqual(RecorderRemoteKey.number(10)?.name, "10KEY_0")
        XCTAssertEqual(RecorderRemoteKey.number(12)?.name, "10KEY_12")
        XCTAssertNil(RecorderRemoteKey.number(0))
        XCTAssertNil(RecorderRemoteKey.number(13))
        XCTAssertEqual(RecorderRemoteKey.power.name, "POWER")
    }
}
