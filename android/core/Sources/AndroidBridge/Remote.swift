import Foundation
import Observation
import RecBridgeModel
import RecorderKit

// The remote, over the model's state of one opening of it (`RemoteState`): the device it is turned to, its pages of
// buttons, the presses sent one at a time, the question before a recorder in standby is switched on, and the one line
// it says. What each press comes to, and what is said of it, are the model's, as on iOS: the screen lays out what the
// window shows and hands it the reader's presses. A window is made as the remote opens and ended as it closes, with a
// state of its own, as the iOS button makes one each time it is pressed. Every word on it is the model's.

/// The remote's round button on each tab's screen: whether there is a device to open it for (`AppModel.offersRemote`),
/// and what it is called, which a screen reader says of it (`RemoteState.title`).
public struct RemoteOffer: Sendable {
    public var offered: Bool
    public var label: String
}

public final class RemoteOfferWindow: Sendable {
    private let shown: Watched<RemoteOffer>

    init(_ model: AppModel) {
        shown = Watched { RemoteOffer(offered: model.offersRemote, label: RemoteState.title) }
    }

    public func read() async -> RemoteOffer { await shown.read() }
    public func observe(_ listener: some ScreenListener) { shown.watch(listener) }
}

/// One button of the remote (`RemoteFace`): its words, drawn only where it has no glyph, and what a screen reader says
/// of it. `glyph` is the mark it shows in place of its words and `tint` the colour of a colour button, each by the
/// model's name for it (`RemoteGlyph`, `RemoteTint`), or empty where it has none.
public struct RemoteKey: Sendable {
    public var id: String
    public var label: String
    public var glyph: String
    public var tint: String
    public var spoken: String
}

/// A group of the page's buttons, as the screen lays it out (`RemoteBlock`): `kind` is `row`, buttons of equal width
/// side by side; `pad`, the arrows round the button that confirms, its five buttons up, left, confirm, right and down
/// in that order; or `grid`, the numbers, `columns` to a line.
public struct RemoteKeys: Sendable {
    public var kind: String
    public var columns: Int64
    public var keys: [RemoteKey]
}

/// The remote, as `RemoteView` lays it out on iOS.
public struct RemoteScreen: Sendable {
    /// The devices it can be turned to, each in the screens' word for it (`DeviceSlot.label`), and the one it is
    /// turned to: a choice only where there are two.
    public var devices: [Labelled]
    public var device: String
    /// The pages, the one on screen, and its buttons, the device's own only.
    public var pages: [Labelled]
    public var page: String
    public var blocks: [RemoteKeys]
    /// The power's button, apart from the pages, where the device has one.
    public var hasPower: Bool
    public var power: RemoteKey
    /// What goes in the one line beside the power's button, each empty while there is none, the first that is not
    /// said: the recorder's line while the remote waits on it, what went wrong with the last press, and what is said
    /// of the device -- in standby, or a television with no buttons.
    public var progress: String
    public var failure: String
    public var note: String
    /// The device is known to be in standby: the buttons other than the power's are drawn fainter, and stay
    /// pressable. `holdsKeys`: none of them, the power's among them, may be pressed, while the recorder is switched on.
    public var subdued: Bool
    public var holdsKeys: Bool
    /// The question before the recorder is switched on, while it is up, in its words and its two buttons'.
    public var asking: Bool
    public var askTitle: String
    public var askMessage: String
    public var confirmLabel: String
    public var cancelLabel: String
}

public final class RemoteWindow: Sendable {
    let remote: RemoteState
    private let shown: Watched<RemoteScreen>
    private let follows = Follows()

    @MainActor
    init(_ remote: RemoteState) {
        self.remote = remote
        shown = Watched { RemoteWindow.screen(remote) }
        // `task { await state.opened() }`: the power of the device it is turned to, read quietly as it opens.
        follows.add(Task { await remote.opened() })
    }

    public func read() async -> RemoteScreen { await shown.read() }

    public func observe(_ listener: some ScreenListener) {
        follows.add(shown.watch(listener))
    }

    /// The remote has closed: nothing more is followed for it. A press already handed to it goes on, as on iOS.
    public func closed() async {
        follows.end()
    }

    /// The device to turn it to, `recorder` or `tv`, one of those it offers.
    public func choose(_ code: String) async {
        await MainActor.run { remote.choose(DeviceSlot(rawValue: code)) }
    }

    /// The page to show, one of `RemotePage`'s.
    public func turnTo(_ code: String) async {
        await MainActor.run { if let page = RemotePage(rawValue: code) { remote.page = page } }
    }

    /// A button pressed, by its id, handed to the state as it is: whether it goes, and what it comes to, are the
    /// state's. A button on another page than the one the state is on now is found there, being the one the screen
    /// showed as it was pressed; one the device does not have does nothing.
    public func press(_ id: String) async {
        await MainActor.run { if let face = Self.face(id, of: remote) { remote.press(face) } }
    }

    /// 電源を入れる, under the question.
    public func confirmSwitchOn() async {
        await MainActor.run { remote.confirmSwitchOn() }
    }

    /// The question closed without 電源を入れる: its キャンセル, or put away. After 電源を入れる it finds nothing up, and
    /// does nothing.
    public func askClosed() async {
        await MainActor.run { remote.askClosed() }
    }

    /// The button with `id` of the device the remote is turned to: the power's, or one on any of its pages.
    @MainActor
    static func face(_ id: String, of remote: RemoteState) -> RemoteFace? {
        if let power = remote.powerFace, power.id == id { return power }
        return RemotePage.allCases.flatMap { remote.blocks(on: $0) }.flatMap(faces(of:)).first { $0.id == id }
    }

    @MainActor
    private static func screen(_ remote: RemoteState) -> RemoteScreen {
        let power = remote.powerFace
        return RemoteScreen(
            devices: remote.devices.map { Labelled(code: $0.rawValue, label: $0.label) },
            device: remote.device?.rawValue ?? "",
            pages: RemotePage.allCases.map { Labelled(code: $0.rawValue, label: $0.label) },
            page: remote.page.rawValue,
            blocks: remote.blocks(on: remote.page).map(RemoteKeys.init),
            hasPower: power != nil,
            power: power.map(RemoteKey.init) ?? RemoteKey(id: "", label: "", glyph: "", tint: "", spoken: ""),
            // As the iOS line says them: the recorder's line as it is, what went wrong and the note as a body.
            progress: remote.progress ?? "", failure: remote.failure?.asABody ?? "", note: remote.note?.asABody ?? "",
            subdued: remote.subdued, holdsKeys: remote.holdsKeys,
            asking: remote.isAsking, askTitle: RemoteState.askTitle, askMessage: RemoteState.askMessage,
            confirmLabel: RemoteState.confirmLabel, cancelLabel: SheetWords.cancelLabel)
    }
}

extension RemoteKey {
    init(_ face: RemoteFace) {
        self.init(id: face.id, label: face.label, glyph: face.glyph?.rawValue ?? "", tint: face.tint?.rawValue ?? "",
                  spoken: face.spoken)
    }
}

extension RemoteKeys {
    init(_ block: RemoteBlock) {
        switch block {
        case .row(let faces):
            self.init(kind: "row", columns: Int64(faces.count), keys: faces.map(RemoteKey.init))
        case .pad:
            self.init(kind: "pad", columns: 3, keys: faces(of: block).map(RemoteKey.init))
        case .grid(let columns, let faces):
            self.init(kind: "grid", columns: Int64(columns), keys: faces.map(RemoteKey.init))
        }
    }
}

/// Every button of `block`, the pad's in the order `RemoteKeys` keeps them. A function rather than an extension of the
/// model's type, which swift-java would try to bring to Java and cannot.
func faces(of block: RemoteBlock) -> [RemoteFace] {
    switch block {
    case .row(let faces), .grid(_, let faces): faces
    case .pad(let up, let left, let confirm, let right, let down): [up, left, confirm, right, down]
    }
}
