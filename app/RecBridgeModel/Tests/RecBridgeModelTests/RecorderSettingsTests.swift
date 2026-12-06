import Foundation
import RecorderKit
import XCTest
@testable import RecBridgeModel

/// The recorder's part of the settings as the reader works it (`RecorderSettingsState`): the address and MAC fields
/// starting at what is saved and following the model, what an address typed offers and says, and the presses. The
/// connect itself is the model's, held elsewhere.
@MainActor
final class RecorderSettingsTests: XCTestCase {
    /// The recorder's wireless MAC, handed over at an attach, is kept for the next launch and the runs with no
    /// screen, beside the MAC the field shows and not in it; one reported as none leaves it, another reported takes
    /// its place, and forgetting the MAC forgets both (issue #185).
    func testTheWirelessMACIsKeptBesideTheOneShownAndGoesWithIt() async throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let model = bench.model(recorders: [:])
        let wireless = "f8:4e:17:00:00:0a"

        model.recorderHost.keepWirelessMAC("F8-4E-17-00-00-0A")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless)
        XCTAssertEqual(model.recorder.session.macsToWake, [WhichRecorderTests.firstsMAC, wireless])
        XCTAssertEqual(model.mac, WhichRecorderTests.firstsMAC, "the MAC shown is the wired one")
        XCTAssertEqual(bench.model(recorders: [:]).recorder.session.wirelessMac, wireless,
                       "the next launch did not read the wireless MAC")

        model.recorderHost.keepWirelessMAC("")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                       "an answer of none took the MAC kept")
        XCTAssertEqual(model.recorder.session.wirelessMac, wireless, "an answer of none took the MAC kept")

        model.recorderHost.keepWirelessMAC("f8:4e:17:00:00:0b")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), "f8:4e:17:00:00:0b")
        model.forgetMac()
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), "forgetting the MAC kept the other")
        XCTAssertEqual(model.recorder.session.macsToWake, [])
    }

    /// The fields start at what is saved. A MAC typed is kept as it is typed, a half-typed one is not, and an emptied
    /// field forgets it; the field follows the model's MAC, but for a half-typed MAC with none saved, which already
    /// agrees with none.
    func testTheFieldsStartAtWhatIsSavedAndTheMACIsKeptAsItIsTyped() async throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let model = bench.model(recorders: [:])
        let saved = try XCTUnwrap(model.mac, "the MAC kept was not read")
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        settings.macMoved()
        XCTAssertEqual(settings.typedHost, Bench.host)
        XCTAssertEqual(settings.typedMac, saved)

        let typed = "F8-4E-17-00-00-02"
        settings.typedMac = typed
        XCTAssertEqual(model.mac, WakeOnLan.normalise(typed), "the MAC typed was not kept")
        settings.typedMac = "02:00"
        XCTAssertEqual(model.mac, WakeOnLan.normalise(typed), "a half-typed MAC replaced the one before it")
        settings.typedMac = ""
        XCTAssertNil(model.mac, "the emptied field did not forget the MAC")

        model.recorderHost.remember(mac: WhichRecorderTests.firstsMAC)
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, saved, "the field did not follow the MAC the model kept")
        model.forgetMac()
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "", "the field kept a MAC the model forgot")
        settings.typedMac = "02:00"
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "02:00", "a half-typed MAC was taken away with no MAC saved")

        // An address field that is not empty is not put back as the screen appears again.
        settings.typedHost = Bench.otherHost
        settings.appeared()
        XCTAssertEqual(settings.typedHost, Bench.otherHost)
    }

    /// A MAC typed in place of the one kept is another recorder's for all the app can tell, and the wireless MAC
    /// read beside the one kept goes, from the session and from what the runs with no screen read. The same MAC
    /// typed again, however it is written, and a half-typed one, which is not kept, forget nothing.
    func testTypingAnotherMACForgetsTheWirelessOneReadBesideTheLast() async throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        let wireless = "f8:4e:17:00:00:0a"
        bench.defaults.set(wireless, forKey: DefaultsKey.recorderWirelessMac)
        let model = bench.model(recorders: [:])
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        settings.macMoved()
        XCTAssertEqual(model.session.wirelessMac, wireless, "set up wrong")

        for same in ["F8-4E-17-00-00-01", "02:00"] {
            settings.typedMac = same
            XCTAssertEqual(model.mac, WhichRecorderTests.firstsMAC, same)
            XCTAssertEqual(model.session.wirelessMac, wireless, "forgotten for \(same)")
            XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                           "forgotten for \(same)")
        }

        settings.typedMac = "F8-4E-17-00-00-02"
        XCTAssertEqual(model.mac, "f8:4e:17:00:00:02")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), "f8:4e:17:00:00:02")
        XCTAssertNil(model.session.wirelessMac, "a packet would go on to the last recorder's wireless MAC")
        XCTAssertNil(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac),
                     "the runs with no screen would go on waking the last recorder's wireless MAC")
        XCTAssertEqual(model.session.macsToWake, ["f8:4e:17:00:00:02"])
    }

    /// A recorder known by its wireless MAC alone, its wired one never read as one, keeps it when the reader types
    /// the wired one, from the label say: with no wired MAC kept, the wireless one is this recorder's, another's
    /// having gone as that one was recognised.
    func testTypingTheWiredMACWithNoneKeptKeepsTheWirelessOne() async throws {
        let bench = try aBench()
        let wireless = "f8:4e:17:00:00:0a"
        bench.defaults.set(wireless, forKey: DefaultsKey.recorderWirelessMac)
        let model = bench.model(recorders: [:])
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        settings.macMoved()
        XCTAssertNil(model.mac, "set up wrong")

        settings.typedMac = "F8-4E-17-00-00-01"

        XCTAssertEqual(model.session.macsToWake, [WhichRecorderTests.firstsMAC, wireless],
                       "the wireless MAC went as the wired one was typed")
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderMac), WhichRecorderTests.firstsMAC)
        XCTAssertEqual(bench.defaults.string(forKey: DefaultsKey.recorderWirelessMac), wireless,
                       "the runs with no screen lost the wireless MAC as the wired one was typed")
    }

    /// The field following the model's MAC is not the reader typing: the model's MAC gone to none, or moved to
    /// another, by itself -- as the demo's end or an attach moves it -- leaves what the defaults keep for waking the
    /// recorder as it was. Typed, none would forget every MAC kept, and another would be written down.
    func testTheFieldFollowingTheModelChangesNothingKept() async throws {
        let bench = try aBench()
        bench.keep(mac: WhichRecorderTests.firstsMAC)
        bench.defaults.set("f8:4e:17:00:00:0a", forKey: DefaultsKey.recorderWirelessMac)
        let model = bench.model(recorders: [:])
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        settings.macMoved()
        let kept = Self.macsKept(in: bench)

        model.session.forgetMac()
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "", "the field did not follow the model to none")
        XCTAssertEqual(Self.macsKept(in: bench), kept, "following the model to none forgot what is kept")

        model.session.remember(mac: "f8:4e:17:00:00:02")
        settings.macMoved()
        XCTAssertEqual(settings.typedMac, "f8:4e:17:00:00:02", "the field did not follow the model's MAC")
        XCTAssertEqual(Self.macsKept(in: bench), kept, "following the model to another MAC wrote it down")
    }

    /// What the defaults keep for waking the recorder: the wired MAC, where it was read, and the wireless MAC.
    private static func macsKept(in bench: Bench) -> [String?] {
        [DefaultsKey.recorderMac, DefaultsKey.recorderMacHost, DefaultsKey.recorderWirelessMac]
            .map { bench.defaults.string(forKey: $0) }
    }

    /// With the saved address in the field and nothing connected, 再接続 is offered; an address typed offers
    /// このアドレスに接続 in its place, said back with a port it will not use, and held for an address no URL can be
    /// built on.
    func testAnAddressTypedOffersTheConnectAndTheSavedOneTheReconnect() async throws {
        let bench = try aBench()
        let model = bench.model(recorders: [:])
        await model.start()
        try await untilGivenUp(model)
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        XCTAssertFalse(settings.offersConnect)
        XCTAssertTrue(settings.offersReconnect)
        XCTAssertFalse(settings.holdsReconnect)
        XCTAssertEqual(settings.standing, model.session.standing())
        XCTAssertNil(settings.tidied.note)

        settings.typedHost = "\(Bench.otherHost):64220"
        XCTAssertTrue(settings.offersConnect)
        XCTAssertFalse(settings.offersReconnect)
        XCTAssertFalse(settings.holdsConnect)
        XCTAssertEqual(settings.tidied.note?.text, "ポート番号は不要です。「:64220」は使わずに \(Bench.otherHost) に接続します。")
        XCTAssertEqual(settings.tidied.note?.warning, false)

        settings.typedHost = "192.0.2.10/guide"
        XCTAssertTrue(settings.offersConnect)
        XCTAssertTrue(settings.holdsConnect, "an address no URL can be built on could be connected to")
        XCTAssertEqual(settings.tidied.note?.text,
                       "アドレスの形式が正しくありません。192.168.1.10 のような IP アドレスを入力してください。")
        XCTAssertEqual(settings.tidied.note?.warning, true)

        // An address saved untidy, as an older version saved one typed with its port: the field shows it as saved,
        // and this offers the connect that saves it tidied, where 再接続 would only try it again.
        let older = try aBench().model(recorders: [:], saved: "\(Bench.host):64220")
        let untidy = RecorderSettingsState(model: older)
        untidy.appeared()
        XCTAssertEqual(untidy.typedHost, "\(Bench.host):64220")
        XCTAssertTrue(untidy.offersConnect, "an address saved untidy was offered only 再接続")

        // With no address saved there is nothing to say of the link, nor to connect to again.
        let first = try aBench().modelWithNoRecorder()
        let none = RecorderSettingsState(model: first)
        none.appeared()
        XCTAssertNil(none.standing)
        XCTAssertFalse(none.offersConnect)
        XCTAssertFalse(none.offersReconnect)
    }

    /// このアドレスに接続 saves the address tidied, which the field then shows, and connects to it; a recorder the search
    /// found, tapped, does the same; and the field follows the address when the model moves it.
    func testTheConnectSavesTheAddressTidiedAndTheFieldShowsIt() async throws {
        let bench = try aBench()
        let model = bench.model(recorders: [Bench.host: NamedRecorder(1), Bench.otherHost: NamedRecorder(2)])
        await model.start()
        try await untilConnected(model)
        let settings = RecorderSettingsState(model: model)
        settings.appeared()
        XCTAssertFalse(settings.offersConnect)
        XCTAssertFalse(settings.offersReconnect, "再接続 was offered for the recorder connected to")

        settings.typedHost = " \(Bench.otherHost):64220 "
        await settings.connect()
        XCTAssertEqual(settings.typedHost, Bench.otherHost, "the field did not show the address saved")
        XCTAssertEqual(model.host, Bench.otherHost)
        try await untilConnected(model, "the address typed was never connected to")
        XCTAssertFalse(settings.offersConnect)

        await settings.choose(Bench.host)
        XCTAssertEqual(settings.typedHost, Bench.host)
        XCTAssertEqual(model.host, Bench.host)

        settings.typedHost = Bench.otherHost
        settings.hostMoved()
        XCTAssertEqual(settings.typedHost, model.host, "the field kept an address the model had moved from")
    }
}
