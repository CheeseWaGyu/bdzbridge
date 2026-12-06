import Foundation

/// One key of a recorder's remote, by the name `X_InputRemoteKey` is sent with (`RecorderClient.sendKey`). The
/// names are the ones Sony's own app (Video & TV SideView) was seen to send to a BDZ-FBT4100 on 2026-12-06, every
/// button of its recorder remote pressed once with the recorder on, and each was answered as taken. They are not
/// a published list: the recorder's description gives the argument no vocabulary, and a name not among these has
/// not been sent to a recorder, so only these are offered (`all`).
public struct RecorderRemoteKey: Sendable, Hashable {
    /// The name as the recorder is sent it, such as `HOME` or `10KEY_1`.
    public let name: String

    init(_ name: String) {
        self.name = name
    }

    public static let home = RecorderRemoteKey("HOME")
    /// The programme guide (番組表).
    public static let guide = RecorderRemoteKey("PROGRAM_LIST")
    /// The description of the programme on screen (番組説明).
    public static let programmeDescription = RecorderRemoteKey("TITLE_INFO")
    /// What the recorder shows of what is on screen (画面表示).
    public static let display = RecorderRemoteKey("DISPLAY")
    public static let up = RecorderRemoteKey("UP")
    public static let down = RecorderRemoteKey("DOWN")
    public static let left = RecorderRemoteKey("LEFT")
    public static let right = RecorderRemoteKey("RIGHT")
    /// The key in the middle of the arrows (決定).
    public static let confirm = RecorderRemoteKey("EXEC")
    public static let back = RecorderRemoteKey("BACK")
    /// The options for what is on screen (オプション).
    public static let options = RecorderRemoteKey("TOOL")
    public static let channelUp = RecorderRemoteKey("CH_UP")
    public static let channelDown = RecorderRemoteKey("CH_DOWN")
    /// The d button, for a broadcast's data.
    public static let data = RecorderRemoteKey("D")
    /// The key Sony's app labels 削除.
    public static let delete = RecorderRemoteKey("CLEAR")
    /// Terrestrial broadcasts (地デジ).
    public static let terrestrial = RecorderRemoteKey("DTRR")
    public static let bs = RecorderRemoteKey("BS")
    public static let cs = RecorderRemoteKey("CS")
    /// BS and CS in 4K.
    public static let fourK = RecorderRemoteKey("BSCS4K")
    /// A channel typed as three digits.
    public static let threeDigitChannel = RecorderRemoteKey("BS_10KEY")
    public static let blue = RecorderRemoteKey("BLUE")
    public static let red = RecorderRemoteKey("RED")
    public static let green = RecorderRemoteKey("GREEN")
    public static let yellow = RecorderRemoteKey("YELLOW")
    public static let previous = RecorderRemoteKey("PREV")
    public static let next = RecorderRemoteKey("NEXT")
    /// A few seconds back (少し戻る).
    public static let replay = RecorderRemoteKey("REPLAY")
    /// A few seconds on (少し送る).
    public static let skip = RecorderRemoteKey("SKIP")
    public static let rewind = RecorderRemoteKey("FR")
    public static let play = RecorderRemoteKey("PLAY")
    public static let fastForward = RecorderRemoteKey("FF")
    public static let record = RecorderRemoteKey("REC")
    public static let pause = RecorderRemoteKey("PAUSE")
    public static let stop = RecorderRemoteKey("PLAY_STOP")
    /// Writes a chapter mark into the recording playing (チャプター書込み).
    public static let markChapter = RecorderRemoteKey("MARK")
    public static let audio = RecorderRemoteKey("AUDIO_SELECT")
    public static let subtitles = RecorderRemoteKey("CAPTION_SELECT")
    /// A disc's pop-up menu, or its menu (ポップアップ/メニュー).
    public static let popUpMenu = RecorderRemoteKey("DVD_MENU")
    /// Opens or closes the disc tray.
    public static let tray = RecorderRemoteKey("OPEN_CLOSE")
    /// The recorder's input (入力切換).
    public static let input = RecorderRemoteKey("INPUT_SELECT")
    /// The power key. Sony's app sends it to switch a recorder that is on off, and switches one in standby on
    /// with `X_PowerControl` instead, as the driver does (`RecorderDriver.press`).
    public static let power = RecorderRemoteKey("POWER")

    /// The number keys, 1 to 12, as their buttons are numbered: `10KEY_1` to `10KEY_9`, then `10KEY_0` for the
    /// tenth, which is the name the recorder was sent for it, and `10KEY_11` and `10KEY_12`.
    public static let numbers = (1...12).map { RecorderRemoteKey("10KEY_\($0 == 10 ? 0 : $0)") }

    /// The number key `button`, from 1 to 12 as the buttons are numbered (`numbers`); nil for any other.
    public static func number(_ button: Int) -> RecorderRemoteKey? {
        (1...12).contains(button) ? numbers[button - 1] : nil
    }

    /// Every key, in the order the buttons of Sony's app were pressed: the 53 names it was seen to send.
    public static let all: [RecorderRemoteKey] = [
        home, guide, programmeDescription, display, up, down, left, right, confirm, back, options,
        channelUp, channelDown, data, delete, terrestrial, bs, cs, fourK, threeDigitChannel,
    ] + numbers + [
        blue, red, green, yellow, previous, next, replay, skip, rewind, play, fastForward, record, pause, stop,
        markChapter, audio, subtitles, popUpMenu, tray, input, power,
    ]
}

/// The keys of the recorder's remote, pressed as Sony's own app presses them: the power is known before a key
/// goes, and a recorder that is not on is sent no key and is not switched on by one. Switching a recorder on can
/// light the television wired to it, so that is done for the power key alone, or once the reader has said yes
/// (`switchOnAndPress`). The power is also read quietly, for the remote's screen to say before anything is
/// pressed (`power`).
extension RecorderDriver {
    /// Presses `key` on the recorder. What it came to, for the screen to say.
    ///
    /// Turned away at the door as a play is (`play`), the result saying that the app is not connected, nothing
    /// sent and no line put up. Then the power, read as the driver reads it (`X_GetPlayStatus`), unless the
    /// recorder was heard to be on within `powerKnownFor` (`heardOn`), so that keys pressed in a row are not each
    /// preceded by a read. That read is a step of something that acts on the recorder (`asked`), and its silence
    /// is a read's, nothing having been sent yet.
    ///
    /// A recorder that is not on is sent nothing and switched on by nothing, and the result says it is in standby
    /// (`Pressed.inStandby`), for the screen to ask the reader as Sony's app asks, and to call `switchOnAndPress`
    /// on a yes. So too a key answered 880, which is how a recorder says it is in standby. A key taken says the
    /// recorder is on.
    ///
    /// The power key is the exception. A recorder that is on is sent it, which switches it off, after which it is
    /// not known to be on. One that is not on -- by the read, or by an 880 to the key -- is switched on as a play
    /// switches it on (`turnOn`: `X_PowerControl`, then the wait, under the power's line) and sent no key, and the
    /// result says it was switched on (`Pressed.switchedOn`); the offer to switch it on goes, as `powerOn` takes it.
    ///
    /// Whatever is sent goes as `DeviceLink.run` makes an operation (`asked`): to the recorder in play as it was
    /// asked for, not after a check that heard something else than the recorder saying which it is, and silence
    /// on the key or the power said in the playback's sentence (`instructionMayHaveArrived`), since where to look
    /// is the television's screen, and not sent again. Anything else is said in the recorder's words, on the line
    /// and in the result.
    public func press(_ key: RecorderRemoteKey) async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        guard link.client is RecorderClient, !link.session.unreachable, canBeAsked(on: link) else {
            return .notDone(whyNotConnected)
        }
        let began = link.generation
        if !isHeardOn(link) {
            let power = await asked(nil, .aWrite(sending: nil), on: link, since: began) { _, client in
                try await client.playStatus()["powerstatus"]
            }
            guard case .went(let status) = power else { return notPressed(power, on: link) }
            guard status == Self.powerOnStatus else {
                heardOnAt = nil
                return key == .power ? await switchOn(then: nil, on: link, since: began) : .inStandby
            }
            heardOn(link, since: began)
        }
        let sent = await asked(nil, .aWrite(sending: Self.instructionMayHaveArrived), on: link,
                               since: began) { _, client -> Bool in
            // Whatever comes of the power key, the recorder is not known to be on after it.
            if key == .power { self.heardOnAt = nil }
            do {
                try await client.sendKey(key)
            } catch let error as any DeviceError where error.failure == .needsPower {
                self.heardOnAt = nil
                return false
            }
            if key != .power { self.heardOn(link, since: began) }
            return true
        }
        guard case .went(let took) = sent else { return notPressed(sent, on: link) }
        if took { return .pressed }
        return key == .power ? await switchOn(then: nil, on: link, since: began) : .inStandby
    }

    /// Switches the recorder on and then presses `key`, for the screen to call once the reader has said yes to
    /// switching it on, as Sony's own app sends a key it asked about: `X_PowerControl` with `on` and the wait for
    /// the recorder to say it is on, as a play waits (`turnOn`), under the power's line, which says the seconds
    /// waited; then the key, once the recorder has said it is on, and only then. The offer to switch it on goes,
    /// as `powerOn` takes it.
    ///
    /// What it came to: the key taken; the power key, which is not sent once the recorder has come on, since it
    /// would switch it off again, answered as the recorder switched on (`Pressed.switchedOn`); and a recorder that
    /// has not said it is on by the end of the wait, or answers the key 880, in standby still, with no key sent.
    /// Turned away at the door, and sent, as `press` is.
    public func switchOnAndPress(_ key: RecorderRemoteKey) async -> Pressed {
        guard let link else { return .notDone(Self.notConnected) }
        guard link.client is RecorderClient, !link.session.unreachable, canBeAsked(on: link) else {
            return .notDone(whyNotConnected)
        }
        return await switchOn(then: key, on: link, since: link.generation)
    }

    /// The recorder's power, read quietly, for a screen to show before anything is pressed: on where
    /// `X_GetPlayStatus` says `PowerOn` in `powerstatus`, in standby where it says anything else there.
    ///
    /// Quiet, since the reader asked for nothing: no line goes up, the line of what went wrong is neither written
    /// nor cleared, and nothing is said of a failure, which leaves the link as it was, silence included. So it is
    /// no operation as `DeviceLink.run` makes one: the recorder is not made sure of first, which could wake it and
    /// write the line, and is asked on the client in hand. Nil for anything but a clear answer: no link; a
    /// recorder that nothing may be sent to now, by a key's door (`press`) and, with no check made here, by what
    /// the last check heard (`DeviceLink.mayBeSent`); silence; a refusal; an answer that says nothing of the
    /// power; and an answer that came once the recorder it was asked of had been let go of.
    ///
    /// What it says is what a key pressed after it goes by: on, the recorder is heard to be on (`heardOn`), and a
    /// key within `powerKnownFor` goes with no read of its own first; in standby, it is not known to be on.
    public func power() async -> DevicePower? {
        guard let link, let client = link.client as? RecorderClient, !link.offline, link.mayBeSent else {
            return nil
        }
        let began = link.generation
        guard let status = try? await client.playStatus()["powerstatus"], !status.isEmpty,
              !link.letGo(since: began) else { return nil }
        guard status == Self.powerOnStatus else {
            heardOnAt = nil
            return .standby
        }
        heardOn(link, since: began)
        return .on
    }

    /// Switches the recorder on (`turnOn`) under the power's line, and then sends `key`, if there is one and it is
    /// not the power key, once the recorder has said it is on: what `press` does for a recorder that is not on,
    /// with no key, and what `switchOnAndPress` does.
    private func switchOn(then key: RecorderRemoteKey?, on link: DeviceLink, since began: Int) async -> Pressed {
        let came = await asked(Self.turningOnLine, .aWrite(sending: Self.instructionMayHaveArrived), on: link,
                               since: began) { line, client -> Pressed in
            let on = try await self.turnOn(client, link, since: began, line: line)
            if !link.letGo(since: began) { link.session.powerNeeded(false) }
            guard let key, key != .power else { return .switchedOn }
            guard on else { return .inStandby }
            try self.mayGoOn(link, since: began)
            do {
                try await client.sendKey(key)
            } catch let error as any DeviceError where error.failure == .needsPower {
                self.heardOnAt = nil
                return .inStandby
            }
            self.heardOn(link, since: began)
            return .pressed
        }
        guard case .went(let pressed) = came else { return notPressed(came, on: link) }
        return pressed
    }

    /// What a step asked through `asked` that did not go through comes to: not done, saying why, as a write's
    /// result says it (`altered`). Only ever handed a step that did not go through.
    private func notPressed<T>(_ came: Asked<T>, on link: DeviceLink) -> Pressed {
        switch altered(came, on: link) {
        case .notDone(let why): .notDone(why)
        case .done: .pressed
        }
    }

    /// The recorder is heard to be on now: a status that said so, or a key or a playback request it took. Not for
    /// an answer that came once the recorder it was asked of was let go of since `began`.
    func heardOn(_ link: DeviceLink, since began: Int) {
        guard !link.letGo(since: began) else { return }
        heardOnAt = (Date(), began)
    }

    /// Whether the recorder in play was heard to be on within `powerKnownFor`.
    private func isHeardOn(_ link: DeviceLink) -> Bool {
        guard let heard = heardOnAt, heard.generation == link.generation else { return false }
        return Date().timeIntervalSince(heard.at) < powerKnownFor
    }
}
