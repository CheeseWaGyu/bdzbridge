import Foundation
import Observation
import XCTest
@testable import RecorderKit

/// What the app knows of a device and of its link to it, and the handful of things that can happen to that.
/// The screens read it; nothing sets a field of it. It changes by what happened -- the device described
/// itself, it went silent, the attempt ended -- and each of those is tried here.
@MainActor
final class SessionStateTests: XCTestCase {
    private func description(udn: String = "uuid:00000000-0000-0000-0000-000000000000",
                             host: String = Stub.host) -> RecorderDescription {
        RecorderDescription(host: host, port: 64220, friendlyName: "サンプルレコーダー", product: "BDZ",
                            model: "BDZ-SAMPLE", udn: udn,
                            epgCapable: true, location: "http://\(host):64220/description.xml", via: "manual")
    }

    /// A second device: Sony's OUI and the rest zeroed, as everywhere in this repository, with a last digit
    /// of its own.
    private static let anotherUDN = "uuid:00000000-0000-0000-0000-f84e17000001"

    /// A session that has attached once, as after a connect.
    private func attached(mac: String? = nil) -> SessionState {
        let session = SessionState(mac: mac)
        session.tried(on: "home")
        session.described(description())
        session.learned(firmware: "1.0")
        session.learned(storage: (free: 100, total: 200))
        session.answered()
        session.attached()
        return session
    }

    /// Connected is decided by the description alone, and from the moment it arrives: the rest is read
    /// after, and is only shown. What the device would not say is put down as not known, over what an earlier
    /// attach read.
    func testADeviceThatDescribesItselfIsConnectedBeforeTheRestIsRead() {
        let session = SessionState()
        session.described(description())
        XCTAssertTrue(session.connected)
        XCTAssertFalse(session.unreachable, "nothing has gone unanswered")
        XCTAssertEqual(session.firmware, "")
        XCTAssertNil(session.storage)
        XCTAssertEqual(session.timesAttached, 0, "not counted until the attach is through")

        session.learned(firmware: "1.0")
        session.learned(storage: (free: 100, total: 200))
        session.answered()
        session.attached()
        XCTAssertEqual(session.firmware, "1.0")
        XCTAssertEqual(session.storage?.free, 100)
        XCTAssertEqual(session.timesAttached, 1)

        // The next attach, at which it would say neither.
        session.learned(firmware: "")
        session.learned(storage: nil)
        XCTAssertEqual(session.firmware, "")
        XCTAssertNil(session.storage)
    }

    /// After silence, the description makes it connected at once and the mark of having been unreachable
    /// stands until the rest has been read. A screen that loads on `connected` alone finds nothing to ask in
    /// between, which is why the screens key on connected and not offline together.
    func testADescriptionAfterSilenceIsConnectedAndStillUnreachableUntilItHasAnswered() {
        let session = attached()
        session.lost()
        session.described(description())
        XCTAssertTrue(session.connected)
        XCTAssertTrue(session.unreachable)
        session.answered()
        XCTAssertFalse(session.unreachable)
    }

    /// Silence anywhere leaves the session where a connect that got no answer leaves it.
    func testLosingTheDeviceLeavesItUnreachableUnknownAndGivenUp() {
        let session = attached()
        session.noted(network: "away")
        session.lost()
        XCTAssertTrue(session.unreachable)
        XCTAssertFalse(session.connected, "a description read earlier says nothing of a device that is not answering")
        XCTAssertTrue(session.gaveUp)
        XCTAssertEqual(session.link.triedOn, "home", "where it was tried is left as it was")
        XCTAssertEqual(session.link.tries, 1, "losing it is not a try")
        XCTAssertTrue(session.link.sawAnotherNetwork, "that the phone was elsewhere is what sets the looks going again")
    }

    /// The check before an operation that met silence: not yet given up, since waking comes next, and tried
    /// on the network it was asked on.
    func testSilenceOnACheckIsNotYetGivingUp() {
        let session = attached()
        session.wentSilent(on: "away")
        XCTAssertTrue(session.unreachable)
        XCTAssertFalse(session.connected)
        XCTAssertFalse(session.gaveUp)
        XCTAssertEqual(session.link.triedOn, "away")
        XCTAssertEqual(session.link.tries, 2)
    }

    func testAnAttachThatMetSilenceForgetsTheDescription() {
        let session = attached()
        session.noted(network: "away")
        session.attachFailed(.silent)
        XCTAssertTrue(session.unreachable)
        XCTAssertFalse(session.connected)
        XCTAssertFalse(session.gaveUp, "waking comes next: giving up is for when the connect has finished trying")
        XCTAssertEqual(session.link.tries, 1)
        XCTAssertTrue(session.link.sawAnotherNetwork)
    }

    /// Busy, or an answer in a shape of its own: it answered all the same.
    func testAnAttachThatWasAnsweredAnyOtherWayKeepsTheDescriptionToo() {
        for failure in [DeviceFailure.busy, .unexpected("HTTP 500")] {
            let session = attached()
            session.attachFailed(failure)
            XCTAssertFalse(session.unreachable, "\(failure)")
            XCTAssertTrue(session.connected, "\(failure)")
        }
    }

    /// Something answered, so the device is there: what was known of it stands.
    func testAnAttachThatWasRefusedKeepsTheDescription() {
        let session = attached()
        session.lost()
        session.described(description())
        session.attachFailed(.refused(reason: "402"))
        XCTAssertFalse(session.unreachable)
        XCTAssertTrue(session.connected)
    }

    /// Nor is a device there if the address is not an address: the last one's description must not stand.
    func testAnAddressThatIsNotOneForgetsTheDescription() {
        let session = attached()
        session.attachFailed(.badAddress)
        XCTAssertFalse(session.unreachable)
        XCTAssertFalse(session.connected)
    }

    func testAFailureThatIsNoDevicesIsNotSilence() {
        let session = attached()
        session.attachFailed(nil)
        XCTAssertFalse(session.unreachable)
        XCTAssertTrue(session.connected)

        // Nor does it leave an earlier silence standing: the attach got far enough to fail some other way.
        let lost = attached()
        lost.lost()
        lost.attachFailed(nil)
        XCTAssertFalse(lost.unreachable)
        XCTAssertTrue(lost.gaveUp, "only a connect that has finished trying takes that back")
    }

    /// Only silence is given up on (`LinkRules.givesUp`).
    func testAConnectThatEndsUnreachedGivesUpOnlyOnSilence() {
        let silent = SessionState()
        silent.attachFailed(.silent)
        silent.finishedTrying(reached: false)
        XCTAssertTrue(silent.gaveUp)

        let refused = SessionState()
        refused.attachFailed(.busy)
        refused.finishedTrying(reached: false)
        XCTAssertFalse(refused.gaveUp)

        let reached = attached()
        reached.lost()
        reached.answered()
        reached.finishedTrying(reached: true)
        XCTAssertFalse(reached.gaveUp, "a connect that reached it is no longer given up")

        // Given up before, and this time it answered, if only to refuse: it is there, and not given up on.
        let back = attached()
        back.lost()
        back.attachFailed(.busy)
        back.finishedTrying(reached: false)
        XCTAssertFalse(back.gaveUp)
    }

    /// Waiting for the local network permission is given up until it comes, and says so apart from a failure.
    func testWaitingForThePermissionIsGivenUpAndBlocked() {
        let session = SessionState()
        session.waitingForPermission()
        XCTAssertTrue(session.connectBlocked)
        XCTAssertTrue(session.gaveUp)

        session.permissionCleared()
        XCTAssertFalse(session.connectBlocked)
        XCTAssertTrue(session.gaveUp, "only a connect that reaches it takes that back")
    }

    /// Another device is chosen, or the demo entered or left: what the last one said is forgotten. The MAC
    /// and where the app last tried are the caller's to change, and the count goes on.
    func testForgettingTheDeviceKeepsTheMacTheLinkAndTheCount() {
        let session = attached(mac: "f8:4e:17:00:00:01")
        session.lost()
        session.waitingForPermission()
        // Described again, as it is part way through a reconnect: the description is one of the things to go.
        session.described(description())
        // And it had asked to be powered on, which the next device has not.
        session.powerNeeded(true)
        session.forgotTheDevice()
        XCTAssertFalse(session.needsPower, "the next device is offered a power button for what the last one said")
        XCTAssertFalse(session.connected)
        XCTAssertEqual(session.firmware, "")
        XCTAssertNil(session.storage)
        XCTAssertFalse(session.unreachable)
        XCTAssertFalse(session.gaveUp)
        XCTAssertFalse(session.connectBlocked)
        XCTAssertEqual(session.mac, "f8:4e:17:00:00:01")
        XCTAssertEqual(session.link.triedOn, "home")
        XCTAssertEqual(session.timesAttached, 1)

        // The count goes on, which is how a screen tells the answer to the new choice from what was up before.
        session.described(description())
        session.answered()
        session.attached()
        XCTAssertEqual(session.timesAttached, 2)
    }

    /// Another device was chosen, and what answers at its address does not describe itself: busy with somebody
    /// else, or not that kind of device at all. "What is known of it stands" is then nothing, because the last
    /// device was forgotten when this one was chosen. Left standing, its description had the app look connected
    /// to a device it was no longer set to, with every request going to the new address.
    func testADeviceForgottenIsNotBroughtBackByAnAttachThatWasAnsweredSomeOtherWay() {
        let answers: [DeviceFailure?] = [.busy, .unexpected("not a recorder"), .refused(reason: "402"), nil]
        for failure in answers {
            let session = attached(mac: "f8:4e:17:00:00:01")
            session.forgotTheDevice()
            session.tried(on: "home")
            session.attachFailed(failure)
            session.finishedTrying(reached: false)
            let what = String(describing: failure)
            XCTAssertFalse(session.connected, what)
            XCTAssertEqual(session.firmware, "", what)
            XCTAssertNil(session.storage, what)
            XCTAssertFalse(session.unreachable, what)
            XCTAssertFalse(session.gaveUp, "it answered, so it is there and not given up on: \(what)")
            XCTAssertEqual(session.mac, "f8:4e:17:00:00:01", what)
            XCTAssertEqual(session.timesAttached, 1, what)
        }

        // Silence at the new address is given up on, as anywhere, and the last device is no more known for it.
        let silent = attached()
        silent.forgotTheDevice()
        silent.tried(on: "home")
        silent.attachFailed(.silent)
        silent.finishedTrying(reached: false)
        XCTAssertFalse(silent.connected)
        XCTAssertTrue(silent.unreachable)
        XCTAssertTrue(silent.gaveUp)
    }

    // MARK: - who answered

    /// The address is only where to knock: the device is known by what it says it is. The first to describe
    /// itself is nobody's successor, and the same one answering again -- wherever -- keeps what it said.
    func testTheSameDeviceIsKnownAgainAtAnyAddressAndKeepsWhatItSaid() {
        let session = SessionState()
        XCTAssertNil(session.device)
        XCTAssertEqual(session.described(description()), .first)
        XCTAssertEqual(session.device, "uuid:00000000-0000-0000-0000-000000000000")
        session.learned(firmware: "1.0")
        session.learned(storage: (free: 100, total: 200))
        session.powerNeeded(true)

        XCTAssertEqual(session.recognises(description(host: "192.0.2.11")), .same)
        XCTAssertEqual(session.described(description(host: "192.0.2.11")), .same)
        XCTAssertEqual(session.info?.host, "192.0.2.11", "the description is the one just given")
        XCTAssertEqual(session.firmware, "1.0")
        XCTAssertEqual(session.storage?.free, 100)
        XCTAssertTrue(session.needsPower)
    }

    /// Another device answering -- at another address or at the same one -- is not the one the firmware, the
    /// free space and the wish for power were read from: they go before its description is put down, and the
    /// caller is told, since the lists it holds are the other one's as well.
    func testAnotherDeviceAnsweringForgetsWhatTheLastOneSaidOfItself() {
        let session = attached()
        session.powerNeeded(true)

        XCTAssertEqual(session.recognises(description(udn: Self.anotherUDN)), .another)
        XCTAssertEqual(session.firmware, "1.0", "asking who it is changes nothing")
        XCTAssertEqual(session.described(description(udn: Self.anotherUDN)), .another)
        XCTAssertTrue(session.connected)
        XCTAssertEqual(session.info?.udn, Self.anotherUDN)
        XCTAssertEqual(session.device, Self.anotherUDN)
        XCTAssertEqual(session.firmware, "", "the free space shown over the next device was the last one's")
        XCTAssertNil(session.storage)
        XCTAssertFalse(session.needsPower)
        XCTAssertEqual(session.timesAttached, 1, "the count goes on")

        XCTAssertEqual(session.described(description(udn: Self.anotherUDN)), .same, "it is the one known now")
    }

    /// How often the device was let go of moves only when the device in play stops being the one it was:
    /// another describes itself where it was, or names itself, or the caller lets go of it. The first to
    /// describe itself takes nobody's place, and the same device again -- at any address, as a description or
    /// an identity -- its silence, an attach it turned away and something that answered and was not taken up
    /// leave the count where it was: what was asked of the device before any of them is still about it.
    func testTheCountOfDevicesLetGoOfMovesOnlyWhenTheDeviceIsNoLongerTheOneItWas() {
        let session = SessionState()
        session.described(description())
        XCTAssertEqual(session.timesLetGo, 0, "the first device to describe itself took another's place")

        session.described(description())
        session.described(description(host: "192.0.2.11"))
        session.wentSilent(on: "home")
        session.attachFailed(.silent)
        session.lost()
        session.described(description())
        session.attachFailed(.busy)
        session.attachFailed(.refused(reason: "402"))
        session.strangerAnswered()
        XCTAssertEqual(session.timesLetGo, 0, "moved while the device stayed the one it was")

        session.described(description(udn: Self.anotherUDN))
        XCTAssertEqual(session.timesLetGo, 1, "another describing itself did not move it")
        session.described(description(udn: Self.anotherUDN))
        XCTAssertEqual(session.timesLetGo, 1, "the newcomer answering again moved it")

        session.forgotTheDevice()
        XCTAssertEqual(session.timesLetGo, 2, "letting go of the device did not move it")
        session.described(description())
        XCTAssertEqual(session.timesLetGo, 2, "the first after a let-go took another's place")

        let named = SessionState(device: "f8:4e:17:00:00:02")
        named.identified(as: "F8:4E:17:00:00:02")
        named.identified(as: "")
        named.strangerAnswered()
        XCTAssertEqual(named.timesLetGo, 0, "moved while the device stayed the one it was")
        named.identified(as: "f8:4e:17:00:00:03")
        XCTAssertEqual(named.timesLetGo, 1, "another naming itself did not move it")
    }

    /// The disk in a recorder's USB slot is that recorder's, as its free space is: it stands through the same
    /// recorder answering again and through silence, and goes with another device's answer, whichever way that
    /// device says who it is, and with the device forgotten. So does waiting for the slot to answer it.
    func testTheUSBDiskGoesWhereTheFreeSpaceGoes() {
        let disk = RecorderDisk(destination: RecorderDisk.usbID, name: "録画用ディスク", mounted: true,
                                freeMB: 1_000, totalMB: 2_000, registered: "2026-01-02T03:04:05+0900")
        let forgetting: [(String, (SessionState) -> Void)] = [
            ("another recorder", { $0.described(self.description(udn: Self.anotherUDN)) }),
            ("another identity", { $0.identified(as: "f8:4e:17:00:00:02") }),
            ("forgotten", { $0.forgotTheDevice() }),
        ]
        for (what, forget) in forgetting {
            let session = attached()
            session.learned(usbDisk: disk)
            session.described(description(host: "192.0.2.11"))
            session.wentSilent(on: "home")
            XCTAssertEqual(session.usbDisk, disk, "the same recorder, then silence: \(what)")
            XCTAssertTrue(session.usbDiskUnanswered, "a disk kept with no answer was not waited for: \(what)")
            forget(session)
            XCTAssertNil(session.usbDisk, what)
            XCTAssertFalse(session.usbDiskUnanswered, "a disk let go of was still waited for: \(what)")
        }
    }

    /// The slot's answer -- a disk, or none -- ends the wait for it, which the recorder answering with a disk
    /// known begins, and so does a connect begun with a disk known.
    func testTheSlotsAnswerEndsTheWaitTheRecordersAnswerBegins() {
        let disk = RecorderDisk(destination: RecorderDisk.usbID, name: "録画用ディスク", mounted: true,
                                freeMB: 1_000, totalMB: 2_000, registered: "2026-01-02T03:04:05+0900")
        for answer in [disk, nil] {
            let session = attached()
            session.slotAnswered(disk)
            XCTAssertFalse(session.usbDiskUnanswered)
            session.answeredWithAUSBDiskKnown()
            XCTAssertTrue(session.usbDiskUnanswered)
            session.slotAnswered(answer)
            XCTAssertEqual(session.usbDisk, answer)
            XCTAssertFalse(session.usbDiskUnanswered, "the slot answered \(answer?.name ?? "none")")
            session.beginConnecting()
            XCTAssertEqual(session.usbDiskUnanswered, answer != nil, "a connect began after \(answer?.name ?? "none")")
        }
    }

    /// A disk the slot answered no disk for, waited for before a request that names it, is put down for the
    /// sheets, and the next request that can name a disk forgets it, whichever disk that one names.
    func testTheNextRequestThatCanNameADiskForgetsTheDiskNotHad() {
        let session = attached()
        XCTAssertNil(session.diskNotHad)
        session.slotHadNoDisk(for: RecorderDisk.usbID)
        XCTAssertEqual(session.diskNotHad, RecorderDisk.usbID)
        session.requestNamingADiskBegan()
        XCTAssertNil(session.diskNotHad, "the next request left the disk not to be had")
        session.requestNamingADiskBegan()
        XCTAssertNil(session.diskNotHad)
    }

    /// The disk not had is the last request's, not the device's: what happens to the device leaves it as it was
    /// -- the same recorder answering again or another, silence, the slot answering, the device forgotten -- and
    /// only the next request takes it away.
    func testADiskNotHadStandsThroughWhatHappensToTheDevice() {
        let disk = RecorderDisk(destination: RecorderDisk.usbID, name: "録画用ディスク", mounted: true,
                                freeMB: 1_000, totalMB: 2_000, registered: "2026-01-02T03:04:05+0900")
        let events: [(String, (SessionState) -> Void)] = [
            ("the same recorder", { $0.described(self.description(host: "192.0.2.11")) }),
            ("another recorder", { $0.described(self.description(udn: Self.anotherUDN)) }),
            ("another identity", { $0.identified(as: "f8:4e:17:00:00:02") }),
            ("silence", { $0.lost() }),
            ("the slot answering a disk", { $0.slotAnswered(disk) }),
            ("the slot answering none", { $0.slotAnswered(nil) }),
            ("forgotten", { $0.forgotTheDevice() }),
        ]
        for (what, event) in events {
            let session = attached()
            session.slotHadNoDisk(for: RecorderDisk.usbID)
            event(session)
            XCTAssertEqual(session.diskNotHad, RecorderDisk.usbID, "\(what) took the disk not had away")
            session.requestNamingADiskBegan()
            XCTAssertNil(session.diskNotHad, what)
        }
    }

    /// A UDN is a UUID, which reads the same in either case: a device that spells its own another way is the
    /// one known. Which device it is stays written as it was first given, for a caller that compares it.
    func testADeviceIsTheSameHoweverItsUDNIsCased() {
        let session = attached()
        let shouting = description(udn: "UUID:00000000-0000-0000-0000-000000000000")
        XCTAssertEqual(session.recognises(shouting), .same)
        XCTAssertEqual(session.described(shouting), .same)
        XCTAssertEqual(session.device, "uuid:00000000-0000-0000-0000-000000000000")
        XCTAssertEqual(session.firmware, "1.0")
    }

    /// A device that has stopped answering is still the one the lists were read from: whoever answers next is
    /// measured against it, however long the silence.
    func testTheDeviceIsKnownThroughSilence() {
        let silent = attached()
        silent.lost()
        XCTAssertFalse(silent.connected)
        XCTAssertEqual(silent.described(description()), .same)

        let replaced = attached()
        replaced.attachFailed(.silent)
        XCTAssertEqual(replaced.described(description(udn: Self.anotherUDN)), .another)

        // The check before an operation meeting silence, which is what a waking starts from.
        let dozing = attached()
        dozing.wentSilent(on: "home")
        XCTAssertFalse(dozing.connected)
        XCTAssertEqual(dozing.recognises(description(udn: Self.anotherUDN)), .another)
        XCTAssertEqual(dozing.described(description()), .same)
    }

    /// A name that is empty is no name: nobody is known by it, and whoever answers is the first.
    func testAnEmptyNameOnRecordIsNobodys() {
        XCTAssertEqual(description().recognised(as: nil), .first)
        XCTAssertEqual(description().recognised(as: ""), .first)
        XCTAssertEqual(description(udn: "").recognised(as: ""), .first)
    }

    /// Once the caller has let go of the device -- another address chosen, the demo entered or left -- nobody
    /// is known, and the next to answer is the first.
    func testForgettingTheDeviceForgetsWhichItWas() {
        let session = attached()
        session.forgotTheDevice()
        XCTAssertNil(session.device)
        XCTAssertEqual(session.recognises(description(udn: Self.anotherUDN)), .first)
        XCTAssertEqual(session.described(description(udn: Self.anotherUDN)), .first)
    }

    /// A device that gives no UDN cannot be told from any other. It is taken for the one known: read the other
    /// way, everything would be forgotten each time it answered.
    func testADeviceThatDoesNotSayWhichItIsIsTakenForTheOneKnown() {
        let nameless = SessionState()
        XCTAssertEqual(nameless.described(description(udn: "")), .first)
        XCTAssertNil(nameless.device, "nothing to know it by")
        XCTAssertEqual(nameless.described(description(udn: "")), .first)

        let session = attached()
        XCTAssertEqual(session.described(description(udn: "")), .same)
        XCTAssertEqual(session.device, "uuid:00000000-0000-0000-0000-000000000000", "the one known stays known")
    }

    /// Anything that is not a MAC is ignored rather than kept, so a half-typed one never replaces a good one.
    /// A MAC saved earlier is kept as it was saved.
    func testOnlyAMacIsRemembered() {
        let session = SessionState()
        XCTAssertFalse(session.remember(mac: "not a mac"))
        XCTAssertNil(session.mac)
        XCTAssertTrue(session.remember(mac: "F8-4E-17-00-00-01"))
        XCTAssertEqual(session.mac, WakeOnLan.normalise("F8-4E-17-00-00-01"))
        XCTAssertTrue(session.canWake)
        XCTAssertFalse(session.remember(mac: "f8:4e"))
        XCTAssertNotNil(session.mac, "a half-typed address replaced a good one")
        session.forgetMac()
        XCTAssertNil(session.mac)
        XCTAssertFalse(session.canWake)

        XCTAssertEqual(SessionState(mac: "F8-4E-17-00-00-00").mac, "F8-4E-17-00-00-00", "kept as it was saved")
    }

    /// A recorder's wireless MAC is kept beside the other, and none for an empty one, the all-zero one or anything
    /// that is not a MAC, which leaves one kept as it was: a recorder can answer none for a while. Another one
    /// reported takes its place. The packet goes to both, the other first and the same one once; either is enough
    /// to wake by. Forgetting either MAC alone leaves the other, and forgetting the MAC forgets both.
    func testTheWirelessMACIsKeptBesideTheOther() {
        let session = SessionState(mac: "f8:4e:17:00:00:01")
        let nones = ["", "00:00:00:00:00:00", "FF:FF:FF:FF:FF:FF", "not a mac"]
        for none in nones {
            XCTAssertFalse(session.remember(wirelessMac: none), none)
            XCTAssertNil(session.wirelessMac, none)
        }
        XCTAssertEqual(session.macsToWake, ["f8:4e:17:00:00:01"])

        XCTAssertTrue(session.remember(wirelessMac: "F8-4E-17-00-00-02"))
        XCTAssertEqual(session.macsToWake, ["f8:4e:17:00:00:01", "f8:4e:17:00:00:02"])
        for none in nones {
            XCTAssertFalse(session.remember(wirelessMac: none), "a recorder that now reports none: \(none)")
            XCTAssertEqual(session.wirelessMac, "f8:4e:17:00:00:02", "an answer of none took the one kept: \(none)")
        }
        XCTAssertTrue(session.remember(wirelessMac: "f8:4e:17:00:00:03"))
        XCTAssertEqual(session.macsToWake, ["f8:4e:17:00:00:01", "f8:4e:17:00:00:03"], "another was not kept")

        session.forgetWirelessMac()
        XCTAssertEqual(session.macsToWake, ["f8:4e:17:00:00:01"])

        XCTAssertTrue(session.remember(wirelessMac: "f8:4e:17:00:00:02"))
        session.forgetWiredMac()
        XCTAssertEqual(session.macsToWake, ["f8:4e:17:00:00:02"], "the wireless MAC went with the wired one alone")
        XCTAssertTrue(session.canWake)

        XCTAssertTrue(session.remember(mac: "f8:4e:17:00:00:01"))
        session.forgetMac()
        XCTAssertNil(session.mac)
        XCTAssertNil(session.wirelessMac)
        XCTAssertFalse(session.canWake)

        let same = SessionState(mac: "f8:4e:17:00:00:01", wirelessMac: "f8:4e:17:00:00:01")
        XCTAssertEqual(same.macsToWake, ["f8:4e:17:00:00:01"])
        XCTAssertTrue(SessionState(wirelessMac: "f8:4e:17:00:00:02").canWake)
    }

    /// A waking that is over, and a wish for power that has been met, are shown no more. Nothing else reads these
    /// two going down; the flags going up, and the connect's either way, are read where they are used.
    func testTheFlagsSayWhatIsUnderWay() {
        let session = SessionState()
        session.beginWaking()
        session.endWaking()
        XCTAssertFalse(session.waking)
        session.powerNeeded(true)
        session.powerNeeded(false)
        XCTAssertFalse(session.needsPower)
    }

    /// The screens are redrawn by this: a reader is told when the field it read changes, and not when another
    /// does. Without it every test here would still pass and no screen would follow the recorder.
    func testAReaderIsToldOfTheFieldItReadAndNotOfTheRest() {
        final class Told: @unchecked Sendable { var times = 0 }
        let session = attached()
        let gaveUp = Told(), connected = Told()
        withObservationTracking { _ = session.gaveUp } onChange: { gaveUp.times += 1 }
        withObservationTracking { _ = session.connected } onChange: { connected.times += 1 }

        session.noted(network: "away")
        session.tried(on: "away")
        session.beginWaking()
        XCTAssertEqual(gaveUp.times, 0, "told of a field it did not read")
        XCTAssertEqual(connected.times, 0, "told of a field it did not read")

        session.lost()
        XCTAssertEqual(gaveUp.times, 1)
        XCTAssertEqual(connected.times, 1)
    }

    // MARK: - a device that gives an identity rather than a description

    /// A television says who it is by the MAC it wakes on. That makes it connected as a description makes a
    /// recorder, and every event that ends a recorder's description ends it the same way.
    func testAnIdentityConnectsAndGoesWhereADescriptionGoes() {
        let session = SessionState()
        XCTAssertFalse(session.connected)
        XCTAssertEqual(session.identified(as: "f8:4e:17:00:00:02"), .first)
        XCTAssertTrue(session.connected)
        XCTAssertNil(session.info, "an identity made up a recorder's description")

        session.attachFailed(.needsPairing)
        XCTAssertTrue(session.connected, "a device that answered with a refusal stopped counting as connected")
        session.attachFailed(.silent)
        XCTAssertFalse(session.connected)

        session.identified(as: "f8:4e:17:00:00:02")
        session.wentSilent(on: "home")
        XCTAssertFalse(session.connected)

        session.identified(as: "f8:4e:17:00:00:02")
        session.lost()
        XCTAssertFalse(session.connected)

        session.identified(as: "f8:4e:17:00:00:02")
        session.attachFailed(.badAddress)
        XCTAssertFalse(session.connected)

        session.identified(as: "f8:4e:17:00:00:02")
        session.forgotTheDevice()
        XCTAssertFalse(session.connected)
        XCTAssertNil(session.device)
    }

    /// Measured as a UDN is: case does not matter, an empty identity is the one known, and another one takes away
    /// what the last said of itself. One saved at the last launch is known before anything has answered.
    func testAnIdentityIsRecognisedAsAUDNIs() {
        let session = SessionState()
        session.identified(as: "f8:4e:17:00:00:02")
        session.learned(storage: (free: 1, total: 2))
        XCTAssertEqual(session.recognises(identity: "F8:4E:17:00:00:02"), .same)
        XCTAssertEqual(session.recognises(identity: ""), .same)
        XCTAssertEqual(session.identified(as: "f8:4e:17:00:00:03"), .another)
        XCTAssertNil(session.storage)
        XCTAssertEqual(session.device, "f8:4e:17:00:00:03")

        let launched = SessionState(device: "f8:4e:17:00:00:02")
        XCTAssertFalse(launched.connected)
        XCTAssertEqual(launched.recognises(identity: "f8:4e:17:00:00:03"), .another)
        XCTAssertEqual(launched.recognises(identity: "f8:4e:17:00:00:02"), .same)
    }

    /// Something else answering at the address is not connected, and not silence either.
    func testAStrangerIsNeitherConnectedNorUnreachable() {
        let session = SessionState()
        session.identified(as: "f8:4e:17:00:00:02")
        session.strangerAnswered()
        XCTAssertFalse(session.connected)
        XCTAssertFalse(session.unreachable)
        XCTAssertEqual(session.device, "f8:4e:17:00:00:02", "the device known was forgotten for a stranger")
    }
}
