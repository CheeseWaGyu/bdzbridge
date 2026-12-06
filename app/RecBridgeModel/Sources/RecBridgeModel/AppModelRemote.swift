import Foundation
import RecorderKit

/// The remote: which devices one can be opened for, the keys of each pressed, their power read, and the device the
/// reader last turned it to. What a key does to a device, and what is sent for it, are the drivers'
/// (`RecorderRemote.swift`, `TVRemote.swift`); each press is handed to the host of the device it is for, as
/// playback is. One opening of the remote, as the reader works it, is `RemoteState`.
extension AppModel {
    /// The devices a remote can be opened for, the recorder first: the recorder once one is set up -- an address
    /// saved, or the demo's -- by the rule the tutorial and the empty screens go by (`welcomes`, `noRecorderSays`),
    /// and the television once one is added. Whether either answers now is not asked: a remote opened for one that
    /// does not answer says so when a key is pressed.
    public var remoteDevices: [DeviceSlot] {
        var devices: [DeviceSlot] = []
        if !host.isEmpty { devices.append(.recorder) }
        if tv != nil { devices.append(.tv) }
        return devices
    }

    /// Whether the screens offer the remote's button: there is a device to open it for.
    public var offersRemote: Bool { !remoteDevices.isEmpty }

    /// A key of the recorder's remote (`RecorderHost.press`).
    public func press(_ key: RecorderRemoteKey) async -> Pressed {
        await recorderHost.press(key)
    }

    /// The recorder switched on and then `key` pressed, once the reader has said yes to switching it on
    /// (`RecorderHost.switchOnAndPress`).
    public func switchOnAndPress(_ key: RecorderRemoteKey) async -> Pressed {
        await recorderHost.switchOnAndPress(key)
    }

    /// A key of the television's remote (`TVHost.press`), handed to the host of the television in play: with none,
    /// nothing is sent, and the result says that the app is not connected.
    public func press(_ key: TVRemoteKey) async -> Pressed {
        await tvHost?.press(key) ?? .notDone(DeviceSlot.tv.notConnected)
    }

    /// The keys of the television's remote, as its last attach read them (`TVFacts.remoteKeys`): what a remote can
    /// offer of it. None with no television, and none for one that would not list them.
    public var tvRemoteKeys: [TVRemoteKey] { tvDriver?.facts.remoteKeys ?? [] }

    /// A device's power, read quietly (`RecorderDriver.power`, `TVDriver.power`): nil where there was no clear
    /// answer, and for a device that is not there.
    public func power(of device: DeviceSlot) async -> DevicePower? {
        device == .tv ? await tvHost?.power() : await recorderHost.power()
    }

    /// The device the reader last turned the remote to, which a remote opens on while it is still among
    /// `remoteDevices`; nil for none. Kept on the phone (`DefaultsKey.remoteDevice`), and in the demo in memory
    /// alone (`demoRemoteDevice`), the saved one neither read nor written there, as the demo's television's address
    /// stands in for the real one's (`savedTVHost`).
    var lastRemoteDevice: DeviceSlot? {
        get {
            guard !demo else { return demoRemoteDevice }
            return defaults.string(forKey: DefaultsKey.remoteDevice).map(DeviceSlot.init(rawValue:))
        }
        set {
            if demo {
                demoRemoteDevice = newValue
            } else {
                defaults.set(newValue?.rawValue, forKey: DefaultsKey.remoteDevice)
            }
        }
    }
}
