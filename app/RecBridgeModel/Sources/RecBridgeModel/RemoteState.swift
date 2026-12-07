import Foundation
import Observation
import RecorderKit

/// A mark a button of the remote shows in place of its label, which the screens draw with images of their own.
public enum RemoteGlyph: String, Sendable {
    case power, up, down, left, right, previous, rewind, play, fastForward, next, replay, pause, stop, skip, mute
}

/// The colour of one of the four colour buttons.
public enum RemoteTint: String, Sendable {
    case blue, red, green, yellow
}

/// One button of the remote as a screen draws it.
public struct RemoteFace: Identifiable, Hashable, Sendable {
    /// The same for both devices where the button is the same -- `up`, `num1`, `power` -- so that a screen turned to
    /// the other device can keep such a button where it was.
    public let id: String
    /// The words on the button; drawn only where there is no glyph.
    public let label: String
    public let glyph: RemoteGlyph?
    public let tint: RemoteTint?
    /// What a screen reader says: the label, or the glyph's name in words.
    public let spoken: String

    init(_ id: String, _ label: String, glyph: RemoteGlyph? = nil, tint: RemoteTint? = nil, spoken: String? = nil) {
        self.id = id
        self.label = label
        self.glyph = glyph
        self.tint = tint
        self.spoken = spoken ?? label
    }
}

/// A group of the remote's buttons, as a screen lays them out.
public enum RemoteBlock: Hashable, Sendable {
    /// Buttons of equal width side by side.
    case row([RemoteFace])
    /// The arrows round the button that confirms.
    case pad(up: RemoteFace, left: RemoteFace, confirm: RemoteFace, right: RemoteFace, down: RemoteFace)
    /// The numbers, `columns` to a line.
    case grid(columns: Int, [RemoteFace])
}

/// The pages the remote's buttons are divided into, the power's button on none of them (`RemoteState.powerFace`).
public enum RemotePage: String, CaseIterable, Sendable {
    case basic, numbers, more

    public var label: String {
        switch self {
        case .basic: "基本"
        case .numbers: "数字と色"
        case .more: "そのほか"
        }
    }
}

/// One opening of the remote, as the reader works it: which device it is turned to, the page of buttons on screen,
/// the presses sent one at a time in the order they were pressed, the question before a recorder in standby is
/// switched on, and what the sheet says. The screen lays out what this offers and hands it the reader's presses;
/// what each press comes to and what is said of it are here, where a test can hold them. What a key does to a device
/// and what is sent for it are the drivers' (`AppModel.press`).
///
/// The buttons are those Sony's own app offers for each device, a device's own only: the recorder has every key of
/// its table (`RecorderRemoteKey.all`), and a television the keys its list gave at its last attach
/// (`AppModel.tvRemoteKeys`). The devices are named in the picker as the screens name them elsewhere
/// (`DeviceSlot.label`), and the question's キャンセル is `SheetWords.cancelLabel`.
@MainActor
@Observable
public final class RemoteState {
    @ObservationIgnored private let model: AppModel
    /// How long after the power key the power is read again: a device takes a moment to say it has changed.
    @ObservationIgnored private let settle: Duration

    /// The page of buttons on screen.
    public var page = RemotePage.basic
    /// The device the reader chose, or the one saved as the remote opened while it was among those offered; nil to
    /// go with the first. What the remote is turned to is `device`.
    private var chosen: DeviceSlot?
    /// The power a device was last known to have, with the device: a read's answer, or what a press came to. Nil
    /// while it is not known. Of the chosen device alone, and so dropped as another is chosen.
    private var known: (device: DeviceSlot, power: DevicePower)?
    /// What the last press came to when it did not go: the device's sentence, the driver's, or the remote's own.
    public private(set) var failure: String?
    /// The recorder's key the question is up for: the recorder said it was in standby, and nothing was sent.
    private var askingFor: RecorderRemoteKey?
    /// Set from 電源を入れる under the question until the recorder's answer comes back, the key going once the
    /// recorder is on: a press meanwhile is dropped, being for a recorder that is not on yet.
    public private(set) var holdsKeys = false
    /// Set from 電源を入れる until the recorder's answer comes back: the sheet waits for the recorder to come on.
    private var waitingForPower = false

    /// The presses waiting their turn behind the one being sent, in the order they were pressed.
    @ObservationIgnored private var waiting: [Press] = []
    /// The press being sent, nil while none is: the next press waits behind it. Watched, as what the sheet says
    /// while it waits goes by it (`progress`).
    private var beingSent: Press?
    /// Counts the choices of another device, so that what a press or a read of the device chosen before comes to is
    /// not said of the one chosen since.
    @ObservationIgnored private var turn = 0
    /// Counts what presses have said of the power, so that a read asked before one of them does not write over it.
    @ObservationIgnored private var powerSaid = 0

    /// How many presses may wait behind the one being sent: a press beyond them is dropped, so that a button held
    /// down, or pressed over and over against a device that does not answer, is not sent for long after.
    static let mostWaiting = 10

    /// `settle` is short only in the tests, which have no seconds to wait.
    public init(model: AppModel, settle: Duration = .seconds(3)) {
        self.model = model
        self.settle = settle
        let saved = model.lastRemoteDevice
        chosen = saved.flatMap { model.remoteDevices.contains($0) ? $0 : nil }
    }

    // MARK: - the device

    /// The devices the remote can be turned to, as the model has them now (`AppModel.remoteDevices`).
    public var devices: [DeviceSlot] { model.remoteDevices }

    /// The device the remote is turned to: the one chosen while it is still offered, otherwise the first. Nil with
    /// none, when nothing is offered.
    public var device: DeviceSlot? {
        let devices = devices
        return chosen.flatMap { devices.contains($0) ? $0 : nil } ?? devices.first
    }

    /// The remote turned to another device: the choice is kept for the next opening (`AppModel.lastRemoteDevice`),
    /// what waits is dropped -- it was pressed for the device before -- and so is what the sheet says, the question
    /// among it; and the device's power is read. Choosing the device it is turned to already keeps the choice and
    /// changes nothing else.
    public func choose(_ device: DeviceSlot) {
        guard devices.contains(device) else { return }
        model.lastRemoteDevice = device
        guard device != self.device else { return }
        chosen = device
        turn += 1
        waiting = []
        known = nil
        failure = nil
        askingFor = nil
        Task { await readThePower() }
    }

    /// The remote has opened: the power of the device it is turned to is read, quietly (`AppModel.power(of:)`).
    public func opened() async {
        await readThePower()
    }

    // MARK: - the buttons

    /// The buttons of `page` for the device the remote is turned to: only those it has. The recorder has every one;
    /// a television, the ones whose key its list holds by one of the names the button goes by, tried in order. A row
    /// keeps the buttons it has, and is left out with none; so is the grid of numbers. The pad needs all five of its
    /// buttons, and offers the ones it has as a row otherwise. A television whose list is empty has none.
    public func blocks(on page: RemotePage) -> [RemoteBlock] {
        guard let device else { return [] }
        guard device == .tv else { return RemoteLayout.recorderPage(page).map(\.all) }
        return RemoteLayout.offered(RemoteLayout.televisionPage(page), from: model.tvRemoteKeys)
    }

    /// The power's button, apart from the pages: the recorder's always, a television's while its list holds its
    /// power key.
    public var powerFace: RemoteFace? {
        guard let device else { return nil }
        return key(for: RemoteLayout.power, on: device) == nil ? nil : RemoteLayout.power
    }

    // MARK: - what the sheet says

    /// What is said of the device under its buttons: why a television has none, or that the device is in standby,
    /// each in its own words; nil otherwise. A television's list is empty as well while it has not been attached
    /// since the app started, so what went wrong with it is said where there is something (`AppModel.problem(for:)`):
    /// that its list could not be read would be the wrong thing to say of a television that has not been reached,
    /// and the sheet covers the strip that says so. Only with nothing gone wrong is it that it listed no keys.
    public var note: String? {
        guard let device else { return nil }
        if device == .tv, model.tvRemoteKeys.isEmpty { return model.problem(for: .tv) ?? Self.noKeys }
        guard power == .standby else { return nil }
        return device == .tv ? Self.televisionInStandby : Self.recorderInStandby
    }

    /// The recorder's line while the sheet waits on the recorder for what takes it seconds, as the screens that speak
    /// of the recorder while they wait read it (`AppModel.recorderBusy`): from 電源を入れる until the recorder has
    /// answered; while a press of the power's button is out to it, which switches a recorder in standby on, saying
    /// how long that has taken; and while a press is out to it with the recorder no longer connected -- the check
    /// before the press met silence -- the press waiting for the link to be made again, the recorder woken first
    /// where it has to be. A press made while the recorder is not connected is not sent, and comes back at once. A
    /// press out to a connected recorder says nothing while it is out, whatever else the app is doing with the
    /// recorder: that line is the app's other work, which the strip says and the sheet has none of. Only while the
    /// remote is turned to the recorder; nil otherwise, and nil for a television, which is never woken.
    public var progress: String? {
        guard device == .recorder else { return nil }
        let waitedOn = beingSent.map { $0.device == .recorder && ($0.isPower || !model.connected) } ?? false
        guard waitingForPower || waitedOn else { return nil }
        return model.recorderBusy
    }

    /// Whether the device is known to be in standby, for the screens to draw the buttons other than the power's
    /// fainter. They stay pressable: a press says what it comes to.
    public var subdued: Bool { power == .standby }

    /// The power the device the remote is turned to is known to have, nil while it is not.
    private var power: DevicePower? {
        guard let known, known.device == device else { return nil }
        return known.power
    }

    // MARK: - the question

    /// Whether the question before the recorder is switched on is up.
    public var isAsking: Bool { askingFor != nil }

    /// 電源を入れる, under the question: the keys are held, and the recorder is switched on and then pressed the key
    /// the question was for (`AppModel.switchOnAndPress`). Taken, the recorder is on; still in standby by the end of
    /// the wait, the sheet says it did not come on; anything else is said as the driver says it.
    public func confirmSwitchOn() {
        guard let key = askingFor else { return }
        askingFor = nil
        holdsKeys = true
        waitingForPower = true
        let turn = self.turn
        Task {
            let came = await model.switchOnAndPress(key)
            holdsKeys = false
            waitingForPower = false
            guard turn == self.turn else { return }
            switch came {
            case .pressed, .switchedOn:
                failure = nil
                say(.on, of: .recorder)
            case .inStandby:
                failure = Self.didNotComeOn
            case .notListed:
                failure = Self.notListed
            case .notDone(let why):
                failure = why
            }
        }
    }

    /// The question has been closed without 電源を入れる: nothing is sent.
    public func askClosed() {
        askingFor = nil
    }

    // MARK: - the presses

    /// A button pressed, for the device the remote is turned to now, which it goes to whatever is chosen after.
    /// Presses go one at a time, in the order pressed: up to `mostWaiting` wait behind the one being sent, and a
    /// press beyond them is dropped. So is a press while the keys are held or the question is up, and one of a
    /// button the device does not have. So is a press of the power's button for a device a press of it is being
    /// sent to or waits for: on a recorder in standby the first switches it on and waits seconds for it, and a
    /// second, waiting behind it, would go out once the recorder is on and switch it off again.
    ///
    /// What a press comes to, said of the device only while it is still the one chosen:
    /// - pressed: what went wrong before goes. A key other than the power's says the device is on. After the power's
    ///   the power is not known, and is read once more `settle` later, unless a press has said it by then.
    /// - in standby: what waits is dropped. A recorder is in standby, and the question goes up for the key, which
    ///   takes down what went wrong before; a television is in standby, which the note says.
    /// - switched on: the recorder is on.
    /// - not listed: the television has no such key, which is said; what waits goes on.
    /// - not done: what waits is dropped, and why is said.
    public func press(_ face: RemoteFace) {
        guard !holdsKeys, !isAsking, let device, let key = key(for: face, on: device) else { return }
        let press = Press(key: key, isPower: face.id == RemoteLayout.power.id, turn: turn)
        if press.isPower, ([beingSent].compactMap { $0 } + waiting).contains(where: {
            $0.isPower && $0.device == press.device
        }) { return }
        guard beingSent == nil else {
            if waiting.count < Self.mostWaiting { waiting.append(press) }
            return
        }
        beingSent = press
        Task { await sendInTurn() }
    }

    /// One press, as it waits its turn: the key, for the device it was pressed for, and the choice it was pressed
    /// under.
    private struct Press {
        let key: Key
        let isPower: Bool
        let turn: Int

        var device: DeviceSlot {
            if case .television = key { return .tv }
            return .recorder
        }
    }

    /// A key of one device or the other.
    private enum Key {
        case recorder(RecorderRemoteKey)
        case television(TVRemoteKey)
    }

    /// The key `face` presses on `device`: the recorder's of its table, a television's by the first of the button's
    /// names its list holds. Nil for a button the device does not have.
    private func key(for face: RemoteFace, on device: DeviceSlot) -> Key? {
        guard device == .tv else { return RemoteLayout.recorderKeys[face.id].map(Key.recorder) }
        let listed = model.tvRemoteKeys
        for name in RemoteLayout.televisionNames[face.id] ?? [] {
            if let key = listed.first(where: { $0.name == name }) { return .television(key) }
        }
        return nil
    }

    /// Sends the press being sent, and then whatever waits, one at a time, until nothing does.
    private func sendInTurn() async {
        while let press = beingSent {
            let came: Pressed
            switch press.key {
            case .recorder(let key): came = await model.press(key)
            case .television(let key): came = await model.press(key)
            }
            take(came, of: press)
            beingSent = waiting.isEmpty ? nil : waiting.removeFirst()
        }
    }

    /// What a press came to, said of the device it went to while that is still the one chosen.
    private func take(_ came: Pressed, of press: Press) {
        guard press.turn == turn else { return }
        switch came {
        case .pressed:
            failure = nil
            if press.isPower {
                say(nil, of: press.device)
                readThePowerAgain()
            } else {
                say(.on, of: press.device)
            }
        case .inStandby:
            waiting = []
            say(.standby, of: press.device)
            if case .recorder(let key) = press.key {
                failure = nil
                askingFor = key
            }
        case .switchedOn:
            failure = nil
            say(.on, of: press.device)
        case .notListed:
            failure = Self.notListed
        case .notDone(let why):
            waiting = []
            failure = why
        }
    }

    // MARK: - the power

    /// What a press says of the power of the device it went to.
    private func say(_ power: DevicePower?, of device: DeviceSlot) {
        known = power.map { (device: device, power: $0) }
        powerSaid += 1
    }

    /// Reads the power of the device the remote is turned to, and keeps what it says, unless another device has been
    /// chosen or a press has said what the power is meanwhile.
    private func readThePower() async {
        guard let device else { return }
        let turn = self.turn, said = powerSaid
        let read = await model.power(of: device)
        guard turn == self.turn, said == powerSaid, device == self.device else { return }
        known = read.map { (device: device, power: $0) }
    }

    /// Reads the power once more, `settle` from now, if the same device is still chosen and no press has said what
    /// its power is by then: after the power key, which leaves it not known.
    private func readThePowerAgain() {
        let turn = self.turn, said = powerSaid
        Task {
            try? await Task.sleep(for: settle)
            guard turn == self.turn, said == powerSaid else { return }
            await readThePower()
        }
    }

    // MARK: - the remote's words

    /// The remote's title, which is also the label of the button that opens it.
    public static let title = "リモコン"

    /// What the note says of a device in standby: a television, which only its power key reaches there, and the
    /// recorder, which a key asks to switch on.
    public static let televisionInStandby = "テレビは待機中です。電源を入れると、ほかのボタンが使えます。"
    public static let recorderInStandby = "レコーダーは待機中です。ボタンを押すと、電源を入れるかを尋ねます。"

    /// What the note says of a television that listed no keys at its last attach, which has no buttons.
    public static let noKeys = "このテレビからは、ボタンの一覧を読めませんでした。"

    /// The question before the recorder is switched on for a key, and its button that does it.
    public static let askTitle = "レコーダーの電源を入れますか？"
    public static let askMessage = "電源が入ってから、押したボタンを送ります。"
    public static let confirmLabel = "電源を入れる"

    /// Said when the recorder had not said it was on by the end of the wait after 電源を入れる.
    public static let didNotComeOn = "レコーダーの電源が入りませんでした。"

    /// Said when the television's list holds no key of the button pressed, and nothing was sent (`Pressed.notListed`).
    public static let notListed = "このテレビには、そのボタンがありません。"
}

/// Each state is one opening of the remote, so the object itself is what tells one from another: what a screen that
/// presents a state keys the presentation by.
extension RemoteState: Identifiable {}

/// The remote's buttons, page by page for each device, each with what it presses: the recorder's names in the
/// order and the places of Sony's own app's buttons, and the television's by the names its list gives them. A button
/// that is the same on both devices is one face, with one id.
enum RemoteLayout {
    /// One button and what it presses: a key of the recorder's, or the names a television's list may give the key,
    /// tried in order.
    struct Button<Key> {
        let face: RemoteFace
        let key: Key
    }

    /// A block as laid out for one device. The pad's buttons are up, left, confirm, right and down, in that order.
    enum Laid<Key> {
        case row([Button<Key>])
        case pad([Button<Key>])
        case grid(columns: Int, [Button<Key>])

        /// Every button of it, as it is laid out.
        var all: RemoteBlock {
            switch self {
            case .row(let buttons): .row(buttons.map(\.face))
            case .pad(let buttons): RemoteLayout.pad(buttons.map(\.face))
            case .grid(let columns, let buttons): .grid(columns: columns, buttons.map(\.face))
            }
        }

        var buttons: [Button<Key>] {
            switch self {
            case .row(let buttons), .pad(let buttons), .grid(_, let buttons): buttons
            }
        }
    }

    /// The pad of five faces, in the order `Laid.pad` keeps them.
    private static func pad(_ faces: [RemoteFace]) -> RemoteBlock {
        .pad(up: faces[0], left: faces[1], confirm: faces[2], right: faces[3], down: faces[4])
    }

    /// The blocks of `laid` that a television whose list is `listed` has, as `RemoteState.blocks(on:)` says them.
    static func offered(_ laid: [Laid<[String]>], from listed: [TVRemoteKey]) -> [RemoteBlock] {
        let names = Set(listed.map(\.name))
        func has(_ button: Button<[String]>) -> Bool { button.key.contains(where: names.contains) }
        return laid.compactMap { block -> RemoteBlock? in
            let kept = block.buttons.filter(has).map(\.face)
            guard !kept.isEmpty else { return nil }
            switch block {
            case .row: return .row(kept)
            case .pad(let buttons): return kept.count == buttons.count ? pad(kept) : .row(kept)
            case .grid(let columns, _): return .grid(columns: columns, kept)
            }
        }
    }

    // MARK: - the faces

    static let power = RemoteFace("power", "電源", glyph: .power)
    static let guide = RemoteFace("guide", "番組表")
    static let home = RemoteFace("home", "ホーム")
    static let options = RemoteFace("options", "オプション")
    static let input = RemoteFace("input", "入力切換")
    static let up = RemoteFace("up", "上", glyph: .up)
    static let left = RemoteFace("left", "左", glyph: .left)
    static let confirm = RemoteFace("confirm", "決定")
    static let right = RemoteFace("right", "右", glyph: .right)
    static let down = RemoteFace("down", "下", glyph: .down)
    static let back = RemoteFace("back", "戻る")
    static let description = RemoteFace("description", "番組説明")
    static let actionMenu = RemoteFace("actionMenu", "視聴中メニュー")
    static let display = RemoteFace("display", "画面表示")
    static let previous = RemoteFace("previous", "前", glyph: .previous)
    static let rewind = RemoteFace("rewind", "早戻し", glyph: .rewind)
    static let play = RemoteFace("play", "再生", glyph: .play)
    static let fastForward = RemoteFace("fastForward", "早送り", glyph: .fastForward)
    static let next = RemoteFace("next", "次", glyph: .next)
    static let replay = RemoteFace("replay", "少し戻る", glyph: .replay)
    static let pause = RemoteFace("pause", "一時停止", glyph: .pause)
    static let stop = RemoteFace("stop", "停止", glyph: .stop)
    static let skip = RemoteFace("skip", "少し送る", glyph: .skip)
    static let terrestrial = RemoteFace("terrestrial", "地デジ")
    static let bs = RemoteFace("bs", "BS")
    static let cs = RemoteFace("cs", "CS")
    static let fourK = RemoteFace("fourK", "4K")
    static let television = RemoteFace("tv", "テレビ")
    static let bscs = RemoteFace("bscs", "BS/CS")
    static let recordings = RemoteFace("recordings", "録画リスト")
    /// The number buttons, 1 to 12.
    static let numbers = (1...12).map { RemoteFace("num\($0)", "\($0)") }
    static let tenKey = RemoteFace("tenKey", "10キー")
    static let channelDown = RemoteFace("channelDown", "チャンネル −", spoken: "チャンネルを戻す")
    static let channelUp = RemoteFace("channelUp", "チャンネル ＋", spoken: "チャンネルを進める")
    static let blue = RemoteFace("blue", "青", tint: .blue)
    static let red = RemoteFace("red", "赤", tint: .red)
    static let green = RemoteFace("green", "緑", tint: .green)
    static let yellow = RemoteFace("yellow", "黄", tint: .yellow)
    static let data = RemoteFace("data", "d データ")
    static let audio = RemoteFace("audio", "音声切換")
    static let subtitles = RemoteFace("subtitles", "字幕")
    static let record = RemoteFace("record", "録画")
    static let chapter = RemoteFace("chapter", "チャプター書込み")
    static let delete = RemoteFace("delete", "削除")
    static let popUpMenu = RemoteFace("popUpMenu", "ポップアップ/メニュー")
    static let tray = RemoteFace("tray", "トレイ開閉")
    static let volumeDown = RemoteFace("volumeDown", "音量 −", spoken: "音量を下げる")
    static let mute = RemoteFace("mute", "消音", glyph: .mute)
    static let volumeUp = RemoteFace("volumeUp", "音量 ＋", spoken: "音量を上げる")
    static let satellite = RemoteFace("satellite", "スカパー！")
    static let link = RemoteFace("link", "ブラビアリンク")
    static let help = RemoteFace("help", "ヘルプ")

    /// How many numbers the grid has to a line.
    private static let columns = 3

    // MARK: - the recorder's

    private typealias R = Button<RecorderRemoteKey>

    /// The recorder's buttons on `page`.
    static func recorderPage(_ page: RemotePage) -> [Laid<RecorderRemoteKey>] {
        switch page {
        case .basic:
            [.row([R(face: guide, key: .guide), R(face: home, key: .home), R(face: options, key: .options)]),
             .pad([R(face: up, key: .up), R(face: left, key: .left), R(face: confirm, key: .confirm),
                   R(face: right, key: .right), R(face: down, key: .down)]),
             .row([R(face: back, key: .back), R(face: description, key: .programmeDescription)]),
             .row([R(face: previous, key: .previous), R(face: rewind, key: .rewind), R(face: play, key: .play),
                   R(face: fastForward, key: .fastForward), R(face: next, key: .next)]),
             .row([R(face: replay, key: .replay), R(face: pause, key: .pause), R(face: stop, key: .stop),
                   R(face: skip, key: .skip)]),
             .row([R(face: terrestrial, key: .terrestrial), R(face: bs, key: .bs), R(face: cs, key: .cs),
                   R(face: fourK, key: .fourK)])]
        case .numbers:
            [.grid(columns: columns, zip(numbers, RecorderRemoteKey.numbers).map { R(face: $0, key: $1) }),
             .row([R(face: tenKey, key: .threeDigitChannel)]),
             .row([R(face: channelDown, key: .channelDown), R(face: channelUp, key: .channelUp)]),
             .row([R(face: blue, key: .blue), R(face: red, key: .red), R(face: green, key: .green),
                   R(face: yellow, key: .yellow)]),
             .row([R(face: data, key: .data)])]
        case .more:
            [.row([R(face: display, key: .display), R(face: audio, key: .audio), R(face: subtitles, key: .subtitles)]),
             .row([R(face: record, key: .record), R(face: chapter, key: .markChapter), R(face: delete, key: .delete)]),
             .row([R(face: popUpMenu, key: .popUpMenu), R(face: tray, key: .tray), R(face: input, key: .input)])]
        }
    }

    /// The recorder's key for each button, by the button's id: every page's, and the power's.
    static let recorderKeys: [String: RecorderRemoteKey] = {
        let buttons = RemotePage.allCases.flatMap { recorderPage($0).flatMap(\.buttons) }
        return Dictionary(([R(face: power, key: .power)] + buttons).map { ($0.face.id, $0.key) },
                          uniquingKeysWith: { first, _ in first })
    }()

    // MARK: - the television's

    private typealias T = Button<[String]>

    /// A television's button that goes by one name.
    private static func named(_ face: RemoteFace, _ name: String) -> T { T(face: face, key: [name]) }

    /// A television's buttons on `page`, each with the names its list may give the key, tried in order.
    static func televisionPage(_ page: RemotePage) -> [Laid<[String]>] {
        switch page {
        case .basic:
            [.row([named(guide, "EPG"), named(home, "Home"), named(input, "TvInput")]),
             .pad([named(up, "Up"), named(left, "Left"), named(confirm, "Confirm"), named(right, "Right"),
                   named(down, "Down")]),
             .row([named(back, "Return"), named(actionMenu, "ActionMenu"), named(display, "Display")]),
             .row([named(volumeDown, "VolumeDown"), named(mute, "Mute"), named(volumeUp, "VolumeUp")]),
             .row([named(channelDown, "ChannelDown"), named(channelUp, "ChannelUp")]),
             .row([named(television, "Tv"), named(terrestrial, "Digital"), named(bscs, "BSCS"),
                   named(recordings, "OneTouchView")])]
        case .numbers:
            [.grid(columns: columns, (1...9).map { named(numbers[$0 - 1], "Num\($0)") }
                + [named(numbers[9], "Num0"), named(numbers[10], "Num11"),
                   T(face: numbers[11], key: ["Num12", "Enter"])]),
             .row([named(tenKey, "TenKey")]),
             .row([named(blue, "Blue"), named(red, "Red"), named(green, "Green"), named(yellow, "Yellow")]),
             .row([named(data, "Ddata")])]
        case .more:
            [.row([named(previous, "Prev"), named(rewind, "Rewind"), named(play, "Play"),
                   named(fastForward, "Forward"), named(next, "Next")]),
             .row([named(pause, "Pause"), named(stop, "Stop"), named(record, "Rec")]),
             .row([named(audio, "MediaAudioTrack"), named(subtitles, "SubTitle")]),
             .row([named(satellite, "TvSatellite"), named(link, "SyncMenu"), named(help, "Help")])]
        }
    }

    /// The names a television's list may give each button's key, by the button's id: every page's, and the power's.
    static let televisionNames: [String: [String]] = {
        let buttons = RemotePage.allCases.flatMap { televisionPage($0).flatMap(\.buttons) }
        return Dictionary(([named(power, TVDriver.powerKey)] + buttons).map { ($0.face.id, $0.key) },
                          uniquingKeysWith: { first, _ in first })
    }()
}
