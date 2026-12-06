import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// The recorder the phone knows: it keeps everything the phone holds of it, wherever and however it answers.
extension WhichRecorderTests {
    /// The first answer after this was written down: a phone that has used one recorder all along, with its
    /// guide, a recording's text and a reservation waiting, and nothing saying whose they are. The recorder
    /// that answers is the one: it is written down as the owner and everything is as it was -- above all the
    /// queue, which goes to it as it always did. Nothing is guessed from the MAC kept for waking, whatever it
    /// is and wherever it was read: a model's UDN need not end in it, and the reader may have typed it.
    func testTheFirstAnswerAfterTheOwnerIsKeptTakesTheCacheAsItIs() async throws {
        // A MAC the recorder's UDN does not carry, read at this address; read at another, as after the
        // recorder's new address was typed in; with no note of where it was read, as the first versions left
        // it; and no MAC at all.
        let installations: [(mac: String?, readAt: String?)] = [
            ("f8:4e:17:00:00:09", Bench.host), ("f8:4e:17:00:00:09", Bench.otherHost),
            ("f8:4e:17:00:00:09", nil), (nil, nil),
        ]
        for installation in installations {
            let bench = try aBench()
            let recorder = NamedRecorder(1)
            try await bench.cacheAGuide()
            recording = "0x0000010000000001"
            try await store(bench).setTitleSummary(recording, "あらすじ")
            if let mac = installation.mac { bench.keep(mac: mac, readAt: installation.readAt) }
            leaveMarks(in: bench)
            let model = bench.model(recorders: [Bench.host: recorder])
            // Held until the reservation is in the queue, so that the first connect finds it waiting.
            await recorder.hold()
            await model.start()
            try await queueAReservation(bench, model)
            expectNil(try await kept(bench).owner)
            await recorder.letGo()
            try await untilConnected(model)

            let what = "MAC \(installation.mac ?? "none"), read at \(installation.readAt ?? "nowhere noted")"
            try await expect(bench, keeps: .all(of: 1), what)
            expectEqual(await recorder.asked("X_CreateRecordSchedule"), 1,
                        "the queue did not go to the recorder it was made for: \(what)")
            XCTAssertTrue(model.pending.isEmpty, what)
            expectEqual(await recorder.asked("EPG_TRDEPG_FILE.dat"), 0,
                        "a guide already in the cache was fetched again: \(what)")
            XCTAssertEqual(model.mac, installation.mac, what)
            XCTAssertNil(model.flushReport?.range(of: "別のレコーダー"), what)
            XCTAssertFalse(model.anotherTookOver, what)
        }
    }

    /// A later launch, and 再接続 after it: the recorder the phone knows answers, and nothing is asked of it
    /// that was not asked before. Its recordings are read once, by the screen that shows them.
    func testALaterLaunchAndAReconnectReadNothingAgain() async throws {
        let (bench, recorder, _) = try await atHome()
        let atFirst = await recorder.asked

        let later = bench.model(recorders: [Bench.host: recorder])
        await later.start()
        try await untilConnected(later, "the later launch never connected")
        await later.loadTitles()
        let before = await recorder.asked
        await later.connect()

        XCTAssertTrue(later.connected, "the connect failed: \(later.problem(for: .recorder) ?? "no reason given")")
        XCTAssertTrue(later.titlesLoaded)
        expectEqual(await recorder.asked("X_GetTitleList", since: before), 0,
                    "the recordings were read again from the recorder they were read from")
        expectEqual(await recorder.asked("EPG_TRDEPG_FILE.dat", since: atFirst), 0)
        try await expect(bench, keeps: .all(of: 1))
        XCTAssertNil(later.flushReport)
    }

    /// Silence, and the same recorder back: it is the one the lists were read from, however long it said
    /// nothing, and they stand.
    func testTheSameRecorderBackAfterSilenceKeepsItsLists() async throws {
        let (bench, recorder, model) = try await atHome()
        await recorder.goQuiet(for: 1)
        await model.loadTitles(force: true)
        XCTAssertTrue(model.gaveUp)
        let before = await recorder.asked

        await model.connect()

        XCTAssertTrue(model.connected, "the connect failed: \(model.problem(for: .recorder) ?? "no reason given")")
        XCTAssertTrue(model.titlesLoaded)
        XCTAssertFalse(model.titles.isEmpty)
        expectEqual(await recorder.asked("X_GetTitleList", since: before), 0,
                    "the recordings were read again from the recorder they were read from")
        try await expect(bench, keeps: .all(of: 1))
    }

    /// The check before an operation, answered by the recorder the phone knows, goes on as it always did:
    /// at once when it is up, and after a waking when it was asleep -- attached once more, and not turned
    /// away from, nor connected to a second time.
    func testTheCheckAnsweredByTheSameRecorderGoesOn() async throws {
        let (bench, recorder, model) = try await atHome(wakeable: true)
        let attached = model.timesAttached
        let before = await recorder.asked

        expectTrue(await makeSure(model), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertEqual(model.timesAttached, attached)

        await recorder.goQuiet(for: 1)
        expectTrue(await makeSure(model), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertEqual(model.timesAttached, attached + 1)
        XCTAssertTrue(model.titlesLoaded)
        XCTAssertNil(model.problem(for: .recorder))
        XCTAssertEqual(model.mac, Self.firstsMAC)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.timesAttached, attached + 1, "a connect was set going after the check")
        expectEqual(await recorder.asked("X_GetTitleList", since: before), 0)
    }

    /// The recorder the phone knows, answering without saying which it is -- its description gives no UDN
    /// from here on. It cannot be told from any other, and is taken for the one known: its lists stand, the
    /// cache stays its own and what waits goes to it. Read the other way, it would be a stranger each time it
    /// answered.
    func testTheRecorderKnownIsStillTheOneWhenItStopsSayingWhichItIs() async throws {
        let (bench, recorder, model) = try await atHome(waiting: true)
        let before = await recorder.asked

        await recorder.stopSayingWhich()
        await model.connect()
        try await untilIdle(model)

        XCTAssertEqual(model.info?.udn, "", model.problem(for: .recorder) ?? "no reason given")
        XCTAssertTrue(model.titlesLoaded, "its lists were forgotten as a stranger's")
        expectEqual(await recorder.asked("X_GetTitleList", since: before), 0)
        try await expect(bench, keeps: .all(of: 1))
        expectEqual(await recorder.asked("X_CreateRecordSchedule"), 1, "the queue did not go to the recorder")
        XCTAssertFalse(model.anotherTookOver)
    }

    /// One that never says which it is, from the first answer on: the queue goes to it, nothing is written
    /// down as its name, and a check that has to wake it goes on.
    func testARecorderThatNeverSaysWhichItIsIsWrittenDownAsNobody() async throws {
        let bench = try aBench()
        bench.keep(mac: Self.firstsMAC)
        let recorder = NamedRecorder.nameless()
        try await bench.cacheAGuide()
        let model = bench.model(recorders: [Bench.host: recorder])
        await recorder.hold()
        await model.start()
        try await queueAReservation(bench, model)
        await recorder.letGo()
        try await untilConnected(model)

        XCTAssertEqual(model.info?.udn, "")
        expectEqual(await recorder.asked("X_CreateRecordSchedule"), 1, "the queue did not go to the recorder")
        let owner = try await kept(bench).owner
        XCTAssertNil(owner, "a recorder with no name of its own was written down as the cache's owner")

        await model.loadTitles()
        let attached = model.timesAttached
        await recorder.goQuiet(for: 1)
        expectTrue(await makeSure(model), model.problem(for: .recorder) ?? "no reason given")
        XCTAssertTrue(model.titlesLoaded, "its lists were forgotten as a stranger's")
        XCTAssertEqual(model.timesAttached, attached + 1)
    }

    /// The same recorder at another address, typed in. Its lists are read again, since an address that has
    /// changed is not gone by; everything on the phone is as it was, and the queue goes to it as before.
    func testTheSameRecorderAtAnotherAddressKeepsWhatThePhoneHoldsOfIt() async throws {
        let bench = try aBench()
        let recorder = NamedRecorder(1)
        let model = try await connected(bench, at: [Bench.host: recorder, Bench.otherHost: recorder])
        try await queueAReservation(bench, model)
        let before = await recorder.asked

        await model.adopt(host: Bench.otherHost)
        try await untilIdle(model)

        XCTAssertTrue(model.connected, "the connect failed: \(model.problem(for: .recorder) ?? "no reason given")")
        XCTAssertEqual(model.info?.host, Bench.otherHost)
        try await expect(bench, keeps: .all(of: 1))
        expectEqual(await recorder.asked("EPG_TRDEPG_FILE.dat", since: before), 0,
                    "a guide already fetched from this recorder was fetched again")
        expectEqual(await recorder.asked("X_CreateRecordSchedule"), 1,
                    "the queue did not go to the recorder it was made for")
        XCTAssertTrue(model.pending.isEmpty)
        XCTAssertNil(model.flushReport?.range(of: "別のレコーダー"), "the strip says another recorder answered")
        XCTAssertFalse(model.anotherTookOver, "the strip says another recorder answered")
    }

    /// Something answers at the address chosen that is not a recorder. Nobody has said who is there, so what
    /// the phone keeps is not touched, and putting the address right brings the recorder back with
    /// everything as it was.
    func testAnAddressAnsweredBySomethingElseLeavesWhatThePhoneKeepsAlone() async throws {
        let bench = try aBench()
        let model = try await connected(bench, at: [Bench.host: NamedRecorder(1), Bench.otherHost: NotARecorder()])

        await model.adopt(host: Bench.otherHost)

        XCTAssertFalse(model.connected, "the app looks connected to the recorder it has left")
        XCTAssertFalse(model.gaveUp, "an answer was taken for silence")
        XCTAssertFalse(model.offline)
        XCTAssertNotNil(model.problem(for: .recorder), "nothing on screen says why the app is not connected")
        XCTAssertTrue(model.reservations.isEmpty, "the last recorder's reservations still mark the guide")
        try await expect(bench, keeps: .all(of: 1), "the cache is still the first recorder's")

        await model.adopt(host: Bench.host)
        XCTAssertTrue(model.connected, "the connect failed: \(model.problem(for: .recorder) ?? "no reason given")")
        XCTAssertFalse(model.reservations.isEmpty)
        try await expect(bench, keeps: .all(of: 1))
    }

    // MARK: - the demo

    /// The demo has a cache of its own, and the real recorder's is as it was when the demo is over: its
    /// owner, its texts, what the defaults keep about its disk. So is the MAC for waking it, which the demo
    /// puts its own in the place of while it lasts, and where that MAC was read.
    func testTheDemoLeavesTheRealRecordersCacheAsItWas() async throws {
        let (bench, recorder, model) = try await atHome(wakeable: true)
        let before = await recorder.asked

        // Out by ending it, and then out by choosing the real recorder from inside it.
        for leaving in ["ending", "choosing"] {
            await model.enterDemo()
            XCTAssertTrue(model.connected,
                          "the demo did not start: \(model.problem(for: .recorder) ?? "no reason given")")
            let demos = try await GuideStore(path: Storage.guidePath(demo: true, in: bench.folder)).owner()
            XCTAssertNil(demos, "the demo's cache was written down as somebody's")
            XCTAssertEqual(model.mac, DemoRecorder.mac, "the demo went on under the real recorder's MAC")
            if leaving == "ending" { await model.leaveDemo() } else { await model.adopt(host: Bench.host) }
            try await untilIdle(model)

            XCTAssertEqual(model.info?.udn, NamedRecorder.udn(1), leaving)
            try await expect(bench, keeps: .all(of: 1), leaving)
            expectEqual(await recorder.asked("EPG_TRDEPG_FILE.dat", since: before), 0,
                        "the guide was fetched again after \(leaving)")
            XCTAssertEqual(model.mac, Self.firstsMAC, "the real recorder's MAC did not come back after \(leaving)")
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), Self.firstsMAC, leaving)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMacHost), Bench.host, leaving)
        }
    }

    /// The demo has no wireless MAC, its invented recorder having none, whether the app was launched in it or it
    /// was entered; and what the phone keeps for waking the real recorder stays as it was through it, though the
    /// MAC field was emptied in the demo and another MAC typed there: the wired MAC, where it was read, and the
    /// wireless one, which the overnight run reads. Leaving the demo, the session wakes the real recorder at both
    /// again.
    func testTheDemoLeavesTheMACsKeptForTheRealRecorderAsTheyWere() async throws {
        let wireless = "f8:4e:17:00:00:0a"
        for way in ["entered", "launched in"] {
            let bench = try aBench()
            bench.keep(mac: Self.firstsMAC)
            bench.defaults.set(wireless, forKey: DefaultsKey.recorderWirelessMac)
            let model: AppModel
            if way == "entered" {
                model = try await connected(bench, at: [Bench.host: NamedRecorder(1)])
                XCTAssertEqual(model.session.macsToWake, [Self.firstsMAC, wireless], "set up wrong")
                await model.enterDemo()
            } else {
                try await bench.cacheAGuide()
                DemoData.turnOn(realHost: Bench.host, realMac: Self.firstsMAC, in: bench.defaults)
                model = bench.model(recorders: [Bench.host: NamedRecorder(1)])
                await model.start()
            }
            try await untilConnected(model, "the demo did not start: \(way)")
            XCTAssertTrue(model.demo, way)
            XCTAssertEqual(model.session.macsToWake, [DemoRecorder.mac], "the demo wakes the real recorder: \(way)")

            let settings = RecorderSettingsState(model: model)
            settings.appeared()
            settings.macMoved()
            settings.typedMac = ""
            XCTAssertNil(model.mac, way)
            settings.typedMac = "F8-4E-17-00-00-0B"
            XCTAssertEqual(model.mac, "f8:4e:17:00:00:0b", way)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), Self.firstsMAC,
                           "what was typed in the demo was kept for the real recorder: \(way)")
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMacHost), Bench.host,
                           "the field emptied in the demo forgot where the real MAC was read: \(way)")
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                           "the field emptied in the demo forgot the real wireless MAC: \(way)")

            await model.leaveDemo()
            try await untilConnected(model, "the real recorder did not come back: \(way)")

            XCTAssertFalse(model.demo, way)
            XCTAssertEqual(model.info?.udn, NamedRecorder.udn(1), way)
            XCTAssertEqual(model.session.macsToWake, [Self.firstsMAC, wireless],
                           "the real recorder is not woken at both its MACs after the demo was \(way)")
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), Self.firstsMAC, way)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMacHost), Bench.host, way)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless, way)
        }
    }

    /// A recorder known by its wireless MAC alone, its wired one never read as one, keeps it through the demo,
    /// launched in or entered: with no wired MAC from before the demo, its end forgets the demo's MAC and leaves the
    /// wireless one, which the session takes up again. It stays as the settings' field, there since the demo,
    /// follows the model's MAC to none.
    func testTheDemoKeepsAWirelessMACKeptAlone() async throws {
        let wireless = "f8:4e:17:00:00:0a"
        for way in ["entered", "launched in"] {
            let bench = try aBench()
            bench.defaults.set(wireless, forKey: DefaultsKey.recorderWirelessMac)
            let model: AppModel
            if way == "entered" {
                model = try await connected(bench, at: [Bench.host: NamedRecorder(1)])
                XCTAssertEqual(model.session.macsToWake, [wireless], "set up wrong")
                await model.enterDemo()
            } else {
                try await bench.cacheAGuide()
                DemoData.turnOn(realHost: Bench.host, realMac: nil, in: bench.defaults)
                model = bench.model(recorders: [Bench.host: NamedRecorder(1)])
                await model.start()
            }
            try await untilConnected(model, "the demo did not start: \(way)")
            let settings = RecorderSettingsState(model: model)
            settings.appeared()
            settings.macMoved()
            XCTAssertEqual(settings.typedMac, DemoRecorder.mac, way)

            await model.leaveDemo()
            try await untilConnected(model, "the real recorder did not come back: \(way)")

            XCTAssertEqual(model.session.macsToWake, [wireless], "the demo's end lost the wireless MAC: \(way)")
            XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderMac), way)
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                           "the demo's end took the wireless MAC from the runs with no screen: \(way)")

            settings.macMoved()
            XCTAssertEqual(settings.typedMac, "", way)
            XCTAssertEqual(model.session.macsToWake, [wireless],
                           "the field following the model to none forgot the wireless MAC: \(way)")
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                           "the field following the model to none took the wireless MAC away: \(way)")
        }
    }

    /// A phone updated while in the demo from a version that wrote the demo's MAC where the real recorder's is
    /// kept: the real wired MAC is only in what the demo was turned on with. Leaving the demo puts the real one back,
    /// in the session and in the defaults, and the wireless MAC comes back beside it.
    func testADemoLeftAfterAnUpdateGivesBackTheRealMACsAndNotTheDemos() async throws {
        let bench = try aBench()
        try await bench.cacheAGuide()
        let wireless = "f8:4e:17:00:00:0a"
        DemoData.turnOn(realHost: Bench.host, realMac: Self.firstsMAC, in: bench.defaults)
        bench.keep(mac: DemoRecorder.mac)
        bench.defaults.set(wireless, forKey: DefaultsKey.recorderWirelessMac)
        let model = bench.model(recorders: [Bench.host: NamedRecorder(1)])
        await model.start()
        try await untilConnected(model, "the demo did not start")
        XCTAssertTrue(model.demo, "set up wrong")

        await model.leaveDemo()
        try await untilConnected(model, "the real recorder did not come back")

        XCTAssertEqual(model.session.macsToWake, [Self.firstsMAC, wireless], "the demo's MAC stood for the real one")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), Self.firstsMAC,
                       "the runs with no screen would wake the demo's MAC")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless)
    }

    /// A recorder chosen from inside the demo: the demo's end brings both the real recorder's MACs back, the
    /// wireless one with the wired one, and the chosen recorder, answering as another, has both go, neither being
    /// its own.
    func testARecorderChosenInTheDemoHasTheMACsFromBeforeGoWhenItIsAnother() async throws {
        let bench = try aBench()
        bench.keep(mac: Self.firstsMAC)
        let wireless = "f8:4e:17:00:00:0a"
        bench.defaults.set(wireless, forKey: DefaultsKey.recorderWirelessMac)
        let second = NamedRecorder(2)
        let model = try await connected(bench, at: [Bench.host: NamedRecorder(1), Bench.otherHost: second])
        await model.enterDemo()
        try await untilConnected(model, "the demo did not start")

        await second.hold()
        let choosing = Task { await model.adopt(host: Bench.otherHost) }
        try await until("the chosen recorder was never asked") { await second.asked("description.xml") > 0 }
        XCTAssertFalse(model.demo)
        XCTAssertEqual(model.session.macsToWake, [Self.firstsMAC, wireless],
                       "the MACs from before the demo did not come back with its end")
        await second.letGo()
        await choosing.value
        try await untilTakenUp(model, 2)

        XCTAssertEqual(model.session.macsToWake, [], "a packet would go on waking the recorder from before the demo")
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderMac))
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac))
    }
}
