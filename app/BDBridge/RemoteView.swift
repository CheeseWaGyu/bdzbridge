import RecBridgeModel
import RecorderKit
import SwiftUI

extension View {
    /// The remote's round button at the lower right of a tab's screen, while there is a device to open it for
    /// (`AppModel.offersRemote`). Put on the screen's own content inside the tab's navigation stack, where the column
    /// beside a list is hung (`inspectorColumn`): on an iPad the button is then at the lower right of the list and to
    /// the left of an open column, never over it; on an iPhone, above the tab bar. Not on the pages pushed from a
    /// screen, which take its place in the stack.
    func remoteButton() -> some View {
        modifier(RemoteButtonPlace())
    }

    /// A bar at the foot of a screen's content and inside it -- the duplicates' delete, the note under the
    /// recordings -- which the remote's button stands above rather than over. A bar put round the content from
    /// outside lifts it by itself, being part of the safe area the button is placed in.
    func liftsTheRemoteButton() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: RemoteButtonLift.self, value: proxy.size.height)
            }
        }
    }
}

/// How high a bar inside a screen's content stands at its foot (`liftsTheRemoteButton`): the tallest, where there is
/// more than one.
private struct RemoteButtonLift: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct RemoteButtonPlace: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var lift: CGFloat = 0

    func body(content: Content) -> some View {
        let offered = model.offersRemote
        return content
            // So that the last row of a list can be scrolled clear of the button. With no button, the system's own
            // margin, which is not nothing: a form's is 20 points. The one modifier either way, and not one put on
            // or taken off: content made again as the button came would lose its place, as a form scrolled down to
            // サンプルデータで試す went back to its top when that was pressed.
            .contentMargins(.bottom, offered ? RemoteButton.clearance : nil, for: .scrollContent)
            .onPreferenceChange(RemoteButtonLift.self) { lift = $0 }
            .overlay {
                if offered {
                    RemoteButton()
                        .padding(.trailing, RemoteButton.margin)
                        .padding(.bottom, RemoteButton.margin + lift)
                        .animation(.default, value: lift)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        // Left down behind the keyboard rather than riding up on it: what is typed for is above the
                        // keyboard, and the button would cover the end of it. The frame reaches down to where the
                        // content ends without a keyboard, so the button stays where it was.
                        .ignoresSafeArea(.keyboard, edges: .bottom)
                }
            }
    }
}

/// The round button that opens the remote. Each keeps the remote it opened, one opening of it (`RemoteState`), made
/// as it is pressed and let go of as it closes. On a compact width, every iPhone's, the system shows the remote in a
/// sheet; on a regular width, an iPad's, in a popover from the button, which leaves the screen and an open column
/// beside its list as they are under it. The popover stands to the button's leading side, over the list, its arrow on
/// its own trailing edge: left to the system, it stood above the button, centred on it, and covered half of the
/// column; with the arrow on its leading edge it stood to the button's trailing side, over the column, and off the
/// screen with none. The system takes the edge from iPadOS 18.1 on, and goes its own way before.
struct RemoteButton: View {
    @Environment(AppModel.self) private var model
    @State private var remote: RemoteState?

    /// The button's diameter, larger than the grid's zoom buttons beside it: it is the screen's one action that
    /// floats over it.
    static let size: CGFloat = 56
    /// How far it stands from the content's trailing and bottom edges.
    static let margin: CGFloat = 16
    /// How much room a list leaves at its end for the button: the button, its margin and a gap above it.
    static let clearance: CGFloat = size + margin + 8
    /// How large the remote is in a popover, where the system makes it no taller than the window allows: about a
    /// phone's screen, so that its rows are laid out as they are in the sheet.
    private static let popoverWidth: CGFloat = 380
    private static let popoverHeight: CGFloat = 680

    var body: some View {
        Button {
            remote = RemoteState(model: model)
        } label: {
            Image(systemName: "av.remote")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.tint)
                .frame(width: Self.size, height: Self.size)
                .floatingCircle()
        }
        .buttonStyle(PressedLook())
        .accessibilityLabel(RemoteState.title)
        .accessibilityIdentifier("remote-button")
        .popover(item: $remote, arrowEdge: .trailing) { state in
            RemoteView(state: state)
                .frame(idealWidth: Self.popoverWidth, idealHeight: Self.popoverHeight)
                .presentationDetents([.large])
                // Opaque: from iPadOS 26 a popover is glass, and the column and the list showed through between the
                // buttons. The sheet on an iPhone is drawn this way already.
                .presentationBackground(Color(.systemBackground))
        }
    }
}

extension View {
    /// The look of a round button floating over a screen -- the remote's, and the grid's zoom buttons beside it: the
    /// material, an edge that keeps it apart from a material behind it, and a soft shadow that lifts it off a list
    /// in light and in dark.
    func floatingCircle() -> some View {
        background(.regularMaterial, in: Circle())
            .overlay { Circle().strokeBorder(Color(.separator).opacity(0.5), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.16), radius: 6, y: 2)
    }
}

/// The remote, laid out from its state alone (`RemoteState`): the device it is turned to and the power's button,
/// one line of what it has to say, the page's buttons, and the pages. What each press comes to and what is said of
/// it are the state's; this hands it the presses.
struct RemoteView: View {
    let state: RemoteState
    /// Counts the presses, for the light tap each gives the hand.
    @State private var presses = 0
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The power's button's diameter, which is also how tall the row it stands in is at least.
    private static let powerSize: CGFloat = 52

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                devicePicker
                powerRow
                ScrollView {
                    blocks
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                }
            }
            // At the foot, within the thumb's reach, as a bar the buttons scroll under.
            .safeAreaInset(edge: .bottom, spacing: 0) { pagePicker }
            // No strip, which a recording's sheet has for its wait while the recorder is turned on to play. The strip
            // says whatever the app is doing -- the guide being read, what the queue came to, the television's disk
            // -- and came and went above the keys, moving them under the finger; while the recorder was switched on
            // it said what the remote's own line said. The remote speaks in that line alone, which says the
            // recorder's line while the remote waits on it (`RemoteState.progress`).
            .navigationTitle(RemoteState.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SheetCloseButton() }
            .sensoryFeedback(.impact(weight: .light), trigger: presses)
            .alert(RemoteState.askTitle, isPresented: asking) {
                Button(RemoteState.confirmLabel) { state.confirmSwitchOn() }
                Button(SheetWords.cancelLabel, role: .cancel) { state.askClosed() }
            } message: {
                Text(RemoteState.askMessage)
            }
            .task { await state.opened() }
        }
    }

    /// The question, up while the state asks it. SwiftUI takes the alert down before it runs the button pressed, and
    /// 電源を入れる needs the question still up as it runs, so the close is seen to a moment later; by then either
    /// button has answered it, and what is left is an alert closed some other way, which is a no.
    private var asking: Binding<Bool> {
        Binding(get: { state.isAsking }, set: { shown in
            guard !shown else { return }
            Task { @MainActor in state.askClosed() }
        })
    }

    // MARK: - the device, its power and what is said

    /// The device the remote is turned to, in a row of its own across the sheet, where there is more than one.
    @ViewBuilder
    private var devicePicker: some View {
        if state.devices.count > 1 {
            Picker(selection: Binding(get: { state.device ?? .recorder }, set: { state.choose($0) })) {
                ForEach(state.devices, id: \.self) { device in
                    Text(device.label).tag(device)
                }
            } label: {
                EmptyView()
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("remote-device")
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
    }

    /// What the remote says beside the power's button, which is set apart from the keys by its place at the end of
    /// the row. The row is as tall as the button whether anything is said or not, and two lines fit beside it, so the
    /// keys under it stay where they are as the line comes and goes. At the accessibility text sizes the words beside
    /// the button would be a few characters wide: the line goes under the row there, across the sheet, and the keys
    /// move with it.
    private var powerRow: some View {
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize { line }
                Spacer(minLength: 0)
                if let power = state.powerFace {
                    Button { press(power) } label: {
                        Image(systemName: (power.glyph ?? .power).symbol)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(.red)
                            .frame(width: Self.powerSize, height: Self.powerSize)
                            .background(Color.red.opacity(0.14), in: Circle())
                    }
                    .buttonStyle(PressedLook())
                    .disabled(state.holdsKeys)
                    .accessibilityLabel(power.spoken)
                    .accessibilityIdentifier("remote-power")
                }
            }
            .frame(maxWidth: .infinity, minHeight: Self.powerSize)
            if typeSize.isAccessibilitySize {
                line.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    /// One line: the recorder's line while the remote waits on it, what went wrong with the last press, or what is
    /// said of the device -- in standby, or a television with no buttons. Nothing while there is nothing to say.
    @ViewBuilder
    private var line: some View {
        Group {
            if let progress = state.progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(progress).accessibilityIdentifier("remote-line")
                }
            } else if let failure = state.failure {
                // In red, as what went wrong is said on the screens.
                Text(failure.asABody).foregroundStyle(.red).accessibilityIdentifier("remote-line")
            } else if let note = state.note {
                Text(note.asABody).foregroundStyle(.secondary).accessibilityIdentifier("remote-line")
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - the buttons

    @ViewBuilder
    private var blocks: some View {
        VStack(spacing: 10) {
            ForEach(Array(state.blocks(on: state.page).enumerated()), id: \.offset) { _, block in
                switch block {
                case .row(let faces):
                    row(faces)
                case .pad(let up, let left, let confirm, let right, let down):
                    // The arrows round the confirm, in a square of three by three.
                    VStack(spacing: 8) {
                        row([nil, up, nil])
                        row([left, confirm, right])
                        row([nil, down, nil])
                    }
                    .padding(.vertical, 4)
                case .grid(let columns, let faces):
                    VStack(spacing: 8) {
                        ForEach(Array(stride(from: 0, to: faces.count, by: max(1, columns))), id: \.self) { start in
                            let line = faces[start..<min(start + columns, faces.count)].map { Optional($0) }
                            row(line + Array(repeating: nil, count: columns - line.count))
                        }
                    }
                }
            }
        }
    }

    /// Buttons of equal width side by side, each as tall as the tallest, whose words took more lines; a nil keeps a
    /// button's place empty.
    private func row(_ faces: [RemoteFace?]) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(faces.enumerated()), id: \.offset) { _, face in
                if let face {
                    key(face)
                } else {
                    Color.clear.frame(maxWidth: .infinity, minHeight: 1)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func key(_ face: RemoteFace) -> some View {
        Button { press(face) } label: {
            KeyFace(face: face, roomy: typeSize.isAccessibilitySize)
        }
        .buttonStyle(KeyStyle(tint: face.tint))
        // Fainter while the device is in standby, and pressable all the same: a press says what it comes to.
        .opacity(state.subdued ? 0.45 : 1)
        .disabled(state.holdsKeys)
        .accessibilityLabel(face.spoken)
        .accessibilityIdentifier("remote-key-" + face.id)
    }

    private func press(_ face: RemoteFace) {
        presses += 1
        state.press(face)
    }

    // MARK: - the pages

    private var pagePicker: some View {
        @Bindable var state = state
        return Picker(selection: $state.page) {
            ForEach(RemotePage.allCases, id: \.self) { page in
                Text(page.label).tag(page)
            }
        } label: {
            EmptyView()
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("remote-page")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }
}

/// What a button shows: its glyph where it has one, its words otherwise. A colour button keeps its words on its
/// colour, so that the colour is never the only sign of which it is.
private struct KeyFace: View {
    let face: RemoteFace
    /// At the accessibility text sizes the words may take more lines rather than be cut.
    let roomy: Bool

    var body: some View {
        Group {
            if let glyph = face.glyph {
                Image(systemName: glyph.symbol).font(.title3.weight(.semibold))
            } else {
                Text(face.label)
                    .font(.subheadline.weight(face.tint == nil ? .medium : .semibold))
                    .multilineTextAlignment(.center)
                    // Smaller a little before a second line, and never cut to nothing.
                    .lineLimit(roomy ? 4 : 2)
                    .minimumScaleFactor(0.75)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
    }
}

/// A button of the remote: as wide as its share of the row, at least 48 points high, rounded, on the system's
/// secondary fill or in its colour, darker and a little smaller while it is held down.
private struct KeyStyle: ButtonStyle {
    let tint: RemoteTint?

    func makeBody(configuration: Configuration) -> some View {
        KeyBody(configuration: configuration, tint: tint)
    }

    private struct KeyBody: View {
        let configuration: Configuration
        let tint: RemoteTint?
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, minHeight: 48, maxHeight: .infinity)
                .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .scaleEffect(configuration.isPressed ? 0.95 : 1)
                .opacity(isEnabled ? 1 : 0.4)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }

        private var fill: Color {
            guard let tint else { return Color(configuration.isPressed ? .systemFill : .secondarySystemFill) }
            return tint.color.opacity(configuration.isPressed ? 0.7 : 1)
        }

        /// The words on a colour: white on the darker two, black on the lighter two, each the one that reads.
        private var ink: Color {
            switch tint {
            case .blue?, .red?: .white
            case .green?, .yellow?: .black
            case nil: .primary
            }
        }
    }
}

/// A round button's look while it is held down, and held back.
private struct PressedLook: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressedBody(configuration: configuration)
    }

    private struct PressedBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? 0.92 : 1)
                .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

private extension RemoteGlyph {
    /// The system's symbol for the mark.
    var symbol: String {
        switch self {
        case .power: "power"
        case .up: "chevron.up"
        case .down: "chevron.down"
        case .left: "chevron.left"
        case .right: "chevron.right"
        case .previous: "backward.end.fill"
        case .rewind: "backward.fill"
        case .play: "play.fill"
        case .fastForward: "forward.fill"
        case .next: "forward.end.fill"
        case .replay: "gobackward"
        case .pause: "pause.fill"
        case .stop: "stop.fill"
        case .skip: "goforward"
        case .mute: "speaker.slash.fill"
        }
    }
}

private extension RemoteTint {
    var color: Color {
        switch self {
        case .blue: .blue
        case .red: .red
        case .green: .green
        case .yellow: .yellow
        }
    }
}
