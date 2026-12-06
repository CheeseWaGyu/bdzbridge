import Foundation
import Observation

/// What the app knows of a device and of its link to it, for the screens to read.
///
/// Nothing sets a field of it: it changes by what happened. A device described itself, it went silent, an
/// attempt ended, the permission was missing -- each is one call, which puts every field it bears on where that
/// event leaves it, so that no event is half put down. The order of the calls is still the caller's, and some
/// pairs of fields disagree for a while by design: a device that has described itself is connected at once and
/// stays marked unreachable from before until `answered()`, once the rest has been read, and having given up
/// stands through the next connect until `finishedTrying`.
///
/// The client, the tasks under way and what is said on screen are the caller's, so this can be tried without a
/// device. A class bound to the main actor, the one type in the package that is: the screens read it field by
/// field as they draw (`@Observable`), and a screen is told of the field it reads and not of the rest.
@MainActor
@Observable
public final class SessionState {
    /// What the device said of itself the last time it was asked, while it is answering. Nil once it has
    /// stopped: nothing answered, so the app is not connected, whatever a description read earlier says.
    public private(set) var info: RecorderDescription?
    /// Set while a device that says who it is by an identity alone -- a television, by the MAC it wakes on,
    /// having no recorder's description to give -- is answering (`identified(as:)`). It stands for such a
    /// device where `info` stands for a recorder, and goes wherever `info` goes.
    public private(set) var named = false
    /// Empty, and `storage` nil, when the device would not say. Both are only shown.
    public private(set) var firmware = ""
    public private(set) var storage: (free: Int, total: Int)?
    /// The disk in a recorder's USB slot as last known: the last registered disk the slot answered with
    /// (`RecorderDriver.usbDisk`), which one answer of none does not take away until the slot has been read again
    /// (`RecorderDriver.learnTheSlot`); nil when none is known. Only shown, as `storage` is, and it goes where
    /// `storage` goes.
    public private(set) var usbDisk: RecorderDisk?
    /// Set while the USB disk known has not been answered by the slot since the recorder last answered: from the
    /// start of a connect with a disk known, whose recorder may be coming up from sleep while it is asked; from an
    /// attach that finds the recorder answering with a disk known -- in the session, or kept with the cache --
    /// before anything waiting is sent; and from an answer of none that keeps the disk, until the slot answers a
    /// disk or none (`slotAnswered`), or the disk is let go of. Right after a waking the slot answers none with the
    /// disk in it, so while this is set nothing that names the slot is sent on the strength of the disk
    /// (`RecorderDriver.settleTheSlot`, which waits for the slot then and only then). It goes where `usbDisk` goes.
    public private(set) var usbDiskUnanswered = false
    /// Set when the last ask got no answer at all, which is the only case worth sending a magic packet for.
    public private(set) var unreachable = false
    /// Set once the device has been given every chance and did not answer, or while the local network
    /// permission is what is in the way (`waitingForPermission`). Nothing is asked of it again until the
    /// network under the phone changes or the reader asks.
    public private(set) var gaveUp = false
    /// Set while the app is only waiting for the device to come back from a magic packet, or looking for it
    /// at another address after that.
    public private(set) var waking = false
    /// Set while a recorder's USB slot is waited for before something that names it is sent
    /// (`RecorderDriver.settleTheSlot`), some seconds at most, or as long as a connect or a check it waits for
    /// takes: a sheet says so, as it says a waking.
    public var settlingTheSlot: Bool { slotSettlings > 0 }
    private var slotSettlings = 0
    /// The slot, when the last request that could name a disk of the recorder's -- a reservation, a change, a
    /// condition, a clash check -- was not sent because the slot answered no disk it could record to while it was
    /// waited for (`slotHadNoDisk`); nil once the next such request begins (`requestNamingADiskBegan`). A sheet goes
    /// back to the internal disk on it. It is the last request's and not the device's: nothing else changes it,
    /// another device answering and the device forgotten among them.
    public private(set) var diskNotHad: String?
    public private(set) var connecting = false
    /// Set while the local network permission is why the device cannot be reached, and the app is waiting
    /// for it rather than for the device.
    public private(set) var connectBlocked = false
    /// Set when the device answered that it is in standby, so that the screen can offer to turn it on.
    public private(set) var needsPower = false
    /// Bumped each time an attach goes through. A count rather than a flag, so that a screen where a device
    /// has just been chosen can tell the answer to that choice from a connection that was already up.
    public private(set) var timesAttached = 0
    /// The MAC a magic packet is sent to. Read from the device itself while it answers, or typed by the
    /// reader for one that has never been reached (`remember(mac:)`), and kept. A recorder's is its wired MAC,
    /// which its UDN ends with, and which tells it from any other (`RecorderDescription.hasMAC`).
    public private(set) var mac: String?
    /// A recorder's wireless MAC, which a packet is sent to as well (`macsToWake`). A recorder says both and not
    /// which of them it is on the network by, and one on Wi-Fi wakes only to this one (issue #185). Read from the
    /// recorder alone (`remember(wirelessMac:)`), never typed, and never used to tell one recorder from another.
    /// An answer of none leaves it; it goes when the caller says it is no longer this recorder's
    /// (`forgetWirelessMac`, `forgetMac`), and stays when the wired one alone goes (`forgetWiredMac`).
    public private(set) var wirelessMac: String?
    /// Where the device was last tried, and whether the phone has been elsewhere since (`LinkState`).
    public private(set) var link = LinkState()
    /// Which device this is all about: the UDN of the last one that described itself. The firmware, the free
    /// space and the wish for power above are its own, and so are the lists the caller holds, so it stands
    /// through silence, until another device describes itself (`described`) or the caller lets go of it
    /// (`forgotTheDevice`). Nil before any has, and for a device that gives no UDN.
    public private(set) var device: String?
    /// Bumped each time the device this is all about stops being the one it was: the caller lets go of it
    /// (`forgotTheDevice`), or another describes itself, or names itself, in its place (`described`,
    /// `identified`, answering `.another`). Not when the same device answers again, at whatever address, nor
    /// when it goes silent, an attach fails, or something answers that is not taken up (`strangerAnswered`).
    /// What was asked of the device before this moved is not about the one in play: compared for equality
    /// with a count noted earlier (`DeviceLink.letGo(since:)`), never counted, since one newcomer can move it
    /// twice.
    public private(set) var timesLetGo = 0
    /// The clients the link has made, and which of them are retired: each that was made before the device was
    /// let go of is, in the same turn as `timesLetGo` moves -- every one when the device is forgotten, every one
    /// made before the client that heard another describe or name itself in its place. A client made for the
    /// same device anew, at whatever address, retires none.
    let clients = LinkClients()

    /// `mac` is what was saved, as it was saved. `device` is which device was saved, for one that has nothing
    /// else to be known by from one launch to the next -- a television, by its MAC; a recorder is known by its
    /// cache's owner -- so that another at its address is another from the first answer.
    public init(mac: String? = nil, wirelessMac: String? = nil, device: String? = nil) {
        self.mac = mac
        self.wirelessMac = wirelessMac
        self.device = device
    }

    public var connected: Bool { info != nil || named }
    /// True once a MAC is known, which is what a magic packet needs.
    public var canWake: Bool { !macsToWake.isEmpty }

    /// Every MAC a magic packet goes to, the one kept first.
    public var macsToWake: [String] {
        [mac, wirelessMac].compactMap { $0 }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Whether the phone, now on `network`, is on a network the last try was not made on, or has been since.
    public func networkChanged(now network: String) -> Bool { link.changed(now: network) }

    // MARK: - an attempt

    /// A connect begins. A disk known is waited for from here: what is sent while the recorder is being asked
    /// whether it answers goes to a recorder that may be waking, before its attach has read the slot.
    public func beginConnecting() {
        connecting = true
        if usbDisk != nil { usbDiskUnanswered = true }
    }
    public func endConnecting() { connecting = false }

    /// A try is being made, on this network.
    public func tried(on network: String) { link.tried(on: network) }

    /// A look at the network, which remembers it when it is not the one last tried on.
    public func noted(network: String) { link.noted(network: network) }

    /// A connect has made its attempts. Only silence is given up on (`LinkRules.givesUp`), and one that
    /// reached the device, or was refused by it, is no longer given up. An attempt that ended waiting for the
    /// permission does not come here: the caller returns first, and stays given up.
    public func finishedTrying(reached: Bool) {
        gaveUp = LinkRules.givesUp(reached: reached, silent: unreachable)
    }

    // MARK: - an attach, a step at a time

    /// Who `description` is to this session, with nothing changed: for an answer that is not an attach, such
    /// as the check before an operation, and for a device a scan has heard from before it is chosen.
    public func recognises(_ description: RecorderDescription) -> Recognition {
        description.recognised(as: device)
    }

    /// The device said who it is. That alone decides that the app is connected; the rest is read after, and
    /// having been unreachable stands until `answered()`. Who it is is measured against the device known
    /// before, by its UDN and not by its address (`Recognition`): when it is another one, what the last one
    /// said of itself goes before this one's description is put down, and the caller is told, since the lists
    /// it holds are the other one's as well.
    ///
    /// `client` is the one that heard it, the attach's: another device retires every client the link made before
    /// that one (`clients`), and with none handed in, every client.
    @discardableResult
    public func described(_ description: RecorderDescription, heardBy client: (any LinkClient)? = nil)
        -> Recognition {
        let who = recognises(description)
        if who == .another {
            letGo(keeping: client)
            firmware = ""
            storage = nil
            usbDisk = nil
            usbDiskUnanswered = false
            needsPower = false
        }
        info = description
        // Written as it was first given: the same device spelling its UDN another way is still that one, to
        // a caller that keeps `device` to compare later.
        if who != .same, !description.udn.isEmpty { device = description.udn }
        return who
    }
    /// Who a device that gives an identity rather than a description is, measured as `recognises` measures a
    /// recorder: against `device` (`recognition(of:knownAs:)`).
    public func recognises(identity: String) -> Recognition {
        Self.recognition(of: identity, knownAs: device)
    }

    /// Who a device that gives `identity` is, against the device known as `device`: the first with none known,
    /// and an empty identity is taken for the one known. Case does not matter. The one rule for a connect and
    /// for a run with no screen, which has no session to ask.
    public nonisolated static func recognition(of identity: String, knownAs device: String?) -> Recognition {
        guard let device, !device.isEmpty else { return .first }
        return identity.isEmpty || identity.caseInsensitiveCompare(device) == .orderedSame ? .same : .another
    }

    /// `described`, for such a device: it said who it is, and the app is connected. Another one forgets what
    /// the last said of itself, as `described` does, and retires the clients as `described` does.
    @discardableResult
    public func identified(as identity: String, heardBy client: (any LinkClient)? = nil) -> Recognition {
        let who = recognises(identity: identity)
        if who == .another {
            letGo(keeping: client)
            firmware = ""
            storage = nil
            usbDisk = nil
            usbDiskUnanswered = false
            needsPower = false
        }
        named = true
        if who != .same, !identity.isEmpty { device = identity }
        return who
    }

    /// Something answered at the address that is not the device the app knows, and nothing of it is taken up:
    /// not connected, and not unreachable either, since something answered.
    public func strangerAnswered() {
        info = nil
        named = false
    }

    public func learned(firmware: String) { self.firmware = firmware }
    /// The free space, shown against the disk's own size where an attach read one (`internalSize`).
    public func learned(storage: (free: Int, total: Int)?) {
        self.storage = storage.map { ($0.free, internalSize ?? $0.total) }
    }

    /// The internal disk's own size, read once an attach (`RecorderDriver.internalSize`), nil where it gave none:
    /// each read of the free space after it is shown against this.
    public private(set) var internalSize: Int?
    public func learned(internalSize: Int?) { self.internalSize = internalSize }
    /// A USB disk known that the slot has not answered: one kept through an answer of none, which is then waited
    /// for (`usbDiskUnanswered`), or none, the one known let go of with no answer behind it -- the cache made over
    /// to another recorder.
    public func learned(usbDisk: RecorderDisk?) {
        self.usbDisk = usbDisk
        usbDiskUnanswered = usbDisk != nil
    }
    /// The slot answered: `disk`, the USB disk known from now, or none, which lets the one known go. Either way
    /// there is nothing left to wait for.
    public func slotAnswered(_ disk: RecorderDisk?) {
        usbDisk = disk
        usbDiskUnanswered = false
    }
    /// It answered everything asked of it so far.
    public func answered() { unreachable = false }
    /// It answered with a USB disk known that the slot has not answered since: the disk is waited for from here
    /// (`usbDiskUnanswered`). Told in the same turn as `answered()`, so that nothing is sent between the two.
    public func answeredWithAUSBDiskKnown() { usbDiskUnanswered = true }
    /// The attach is through.
    public func attached() { timesAttached += 1 }

    /// An attach failed, with `failure` when a device's error says which kind and nil when it does not. Silence
    /// leaves the device unreachable and no longer described. An address that is not one leaves it undescribed
    /// too, or the app would look connected to a device it is no longer set to. Anything else answered, so the
    /// device is there and what is known of it stands -- which is nothing when another has just been chosen:
    /// the caller forgets the last one at the choice (`forgotTheDevice`).
    public func attachFailed(_ failure: DeviceFailure?) {
        unreachable = failure == .silent
        if failure == .silent || failure == .badAddress {
            info = nil
            named = false
        }
    }

    // MARK: - silence

    /// The check before an operation met silence, on the network it was asked on. Where a connect's first
    /// probe leaves things too, and what waking starts from: not given up yet.
    public func wentSilent(on network: String) {
        unreachable = true
        info = nil
        named = false
        link.tried(on: network)
    }

    /// A request met silence and nothing brought the device back: not connected, and given up until the network
    /// changes or the reader asks. Where it was tried is left as it was, where the attempt began: a Wi-Fi that
    /// went and came back while the request was out must not be put down as tried.
    public func lost() {
        unreachable = true
        info = nil
        named = false
        gaveUp = true
    }

    // MARK: - the local network permission

    /// Silence because the system stopped the app asking. The app waits for the permission instead, and is
    /// given up until it comes.
    public func waitingForPermission() {
        connectBlocked = true
        gaveUp = true
    }

    /// The permission is not what is in the way: allowed, or not asked about.
    public func permissionCleared() { connectBlocked = false }

    // MARK: - the rest

    public func beginWaking() { waking = true }
    public func endWaking() { waking = false }
    public func beganSettlingTheSlot() { slotSettlings += 1 }
    public func endedSettlingTheSlot() { slotSettlings = max(0, slotSettlings - 1) }
    /// The slot was waited for before a request that names `disk`, and answered no disk it could record to: the
    /// request is not sent, and `disk` cannot be had now (`diskNotHad`).
    public func slotHadNoDisk(for disk: String) { diskNotHad = disk }
    /// A request that can name a disk begins, whichever disk it names: what the last one found not to be had is
    /// forgotten.
    public func requestNamingADiskBegan() { diskNotHad = nil }
    public func powerNeeded(_ needed: Bool) { needsPower = needed }

    /// Keeps a MAC for waking the device. Anything that is not one is ignored rather than kept, so a
    /// half-typed address never replaces a good one. Returns whether it was kept. Kept here only: writing it
    /// down for the next launch is the caller's.
    @discardableResult
    public func remember(mac text: String) -> Bool {
        guard let normalised = WakeOnLan.normalise(text) else { return false }
        mac = normalised
        return true
    }

    /// Keeps the wireless MAC a recorder reported, in the place of the one kept. An answer of none -- an empty one
    /// or none at all, as from a recorder with no Wi-Fi, the all-zero or all-ones one, which is nobody's, or
    /// anything that is not a MAC -- is ignored rather than kept, as a half-typed MAC is (`remember(mac:)`): a
    /// recorder can answer none for a while. The one kept is taken for the recorder's own: the caller forgets one
    /// read beside another recorder's when it recognises another (`forgetWirelessMac`), which it can only where the
    /// device or the cache it knows says who the last one was -- a recorder first heard over a cache of no owner
    /// cannot be told from the last, and a wireless MAC kept then stays until another is reported. Returns whether
    /// it was kept. Kept here only: writing it down for the next launch is the caller's.
    @discardableResult
    public func remember(wirelessMac text: String) -> Bool {
        guard let normalised = WakeOnLan.normalise(text),
              !["000000000000", "ffffffffffff"].compactMap(WakeOnLan.normalise).contains(normalised) else {
            return false
        }
        wirelessMac = normalised
        return true
    }

    /// Forgets the MACs: the wireless one goes with the one it was read beside.
    public func forgetMac() {
        mac = nil
        wirelessMac = nil
    }

    /// Forgets the wireless MAC alone: it was read beside a wired one that is no longer the one kept, or from a
    /// recorder that is no longer the one in play, or the session is the demo's, whose invented recorder has
    /// none.
    public func forgetWirelessMac() {
        wirelessMac = nil
    }

    /// Forgets the wired MAC alone, and leaves the wireless one, which a recorder known by it alone is still woken
    /// at: for a caller with no wired MAC for the recorder in play and its wireless one still, as the demo ends with
    /// none kept from before it.
    public func forgetWiredMac() {
        mac = nil
    }

    /// Another device is in play, or may be: the reader has pointed the app at another address, or the demo
    /// was entered or left. What the last one said of itself is forgotten -- that it wanted powering on among
    /// it -- and so is having given up on it, and which device it was: the next to describe itself is the
    /// first. The MAC and where the app last tried are the caller's to change. The device has been let go of
    /// (`timesLetGo`).
    public func forgotTheDevice() {
        letGo(keeping: nil)
        device = nil
        info = nil
        named = false
        firmware = ""
        storage = nil
        usbDisk = nil
        usbDiskUnanswered = false
        unreachable = false
        gaveUp = false
        connectBlocked = false
        needsPower = false
    }

    /// The device this is all about is let go of: the count moves, and in the same turn the clients made for it
    /// are retired -- those made before `client`, the one that heard who is in its place, or every one.
    private func letGo(keeping client: (any LinkClient)?) {
        timesLetGo += 1
        if let number = ((client as? RecorderClient)?.place ?? (client as? ScalarClient)?.place)?.number {
            clients.retire(before: number)
        } else {
            clients.retireAll()
        }
    }
}

public extension SessionState {
    /// How the link stands, in the words the settings use for either device: a television that wants to be
    /// registered again says that first (`needsPairing`).
    func standing(needsPairing: Bool = false) -> String {
        if needsPairing { return "登録が必要です" }
        if connecting { return "接続しています…" }
        if connected { return "接続済み" }
        return gaveUp ? "応答がありません" : "接続していません"
    }
}
