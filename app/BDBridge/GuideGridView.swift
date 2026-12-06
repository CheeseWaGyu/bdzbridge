import RecBridgeModel
import RecorderKit
import SwiftUI

/// Time down, channels across, for one broadcast day, as in the web app's grid: an hour ruler down the left,
/// the channel names across the top, a red line at the current time, and a time axis that pinches. Both rulers
/// are drawn over the scrolling content and moved by its offset, which is how they stay put on iOS 17.
struct GuideGridView: View {
    private let day: GuideGridDay
    /// The channels' logos, decoded, by service id.
    private let logos: [Int: UIImage]
    /// Counts the times the reader has asked to be taken back to now. Watched rather than acted on, so the
    /// grid can answer a second ask.
    let nowRequests: Int
    let reservationFor: (GuideProgramRow) -> Reservation?
    /// A reservation waiting on this phone for the recorder, marked beside the ones the recorder holds.
    let pendingFor: (GuideProgramRow) -> PendingReservation?
    /// The programme open in the column beside the grid, ringed so that the eye finds it again. Nil with none
    /// open, and under a sheet, which covers the grid.
    let opened: GuideProgramRow.ID?
    /// Whether the remote's button is in the corner the zoom buttons sit in (`remoteButton`), which moves them to
    /// its left.
    let besideTheRemote: Bool
    let onSelect: (GuideProgramRow) -> Void

    @AppStorage(DefaultsKey.gridPointsPerMinute) private var pointsPerMinute = GuideGridScale.standard
    /// The time of day to open at instead of now, as `HH:mm`. Nothing in the app writes it; it is passed on
    /// the command line (`-guideOpenAt 19:00`) so that the store screenshots land on the evening whatever
    /// time of day they are taken. See app/scripts/screenshots.
    @AppStorage(DefaultsKey.guideOpenAt) private var openAt = ""
    @State private var offset = CGPoint.zero
    @State private var viewport = CGSize.zero
    @State private var pinchStart: Double?
    /// The quarter-hour mark the next scale change has to leave where it is, and where on screen that is.
    @State private var hold: Hold?

    private struct Hold: Equatable {
        var minute: Double
        /// Fraction of the viewport the mark sits at.
        var unit: Double
    }

    /// The columns, the start of the day and the logos are worked out here, once each time the guide screen
    /// makes the grid, rather than in the body. That runs on every frame of a scroll, since the rulers follow
    /// the offset, and making the columns there came to about 9 ms on CS, longer than a frame lasts at 120 Hz.
    init(channels: [Channel], programs: [GuideProgramRow], day: Date, nowRequests: Int,
         reservationFor: @escaping (GuideProgramRow) -> Reservation?,
         pendingFor: @escaping (GuideProgramRow) -> PendingReservation?,
         opened: GuideProgramRow.ID?, besideTheRemote: Bool = false,
         onSelect: @escaping (GuideProgramRow) -> Void) {
        let gridDay = GuideGridDay(channels: channels, programs: programs, day: day)
        self.day = gridDay
        var logos: [Int: UIImage] = [:]
        for entry in gridDay.columns {
            guard let logo = entry.channel.logo, let image = UIImage(data: logo) else { continue }
            logos[entry.channel.serviceID] = image
        }
        self.logos = logos
        self.nowRequests = nowRequests
        self.reservationFor = reservationFor
        self.pendingFor = pendingFor
        self.opened = opened
        self.besideTheRemote = besideTheRemote
        self.onSelect = onSelect
    }

    private static let column = 132.0
    private static let gutter = 30.0
    private let header = 54.0
    private let space = "guide-grid"

    private var columns: [GuideGridDay.Column] { day.columns }
    private var contentWidth: Double { Self.gutter + Double(columns.count) * Self.column }
    private var contentHeight: Double { header + GuideGridDay.minutes * pointsPerMinute }

    var body: some View {
        if columns.isEmpty {
            // The guide screen says why before it makes a grid with no programmes. This is for programmes
            // with none of their channels shown, and says the same as the list would.
            GuideEmptyView()
        } else {
            // A GeometryReader, because the rulers are as wide as the whole grid and must not report that
            // width upwards: everything around them would be stretched to it.
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    scroller
                    hourRuler(height: proxy.size.height)
                    channelRuler(width: proxy.size.width)
                    corner
                    zoomButtons
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
                .clipped()
                .onAppear { viewport = proxy.size }
                .onChange(of: proxy.size) { viewport = $1 }
            }
        }
    }

    // MARK: - the scrolling part

    private var scroller: some View {
        ScrollViewReader { scroller in
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    offsetReader
                    hourLines
                    anchors
                    ForEach(Array(columns.enumerated()), id: \.element.channel.serviceID) { index, entry in
                        if visibleColumns.contains(index) {
                            blocks(entry.programs, atColumn: index)
                        }
                    }
                    if let nowMinute = day.nowMinute(at: Date()) {
                        Rectangle()
                            .fill(.red)
                            .frame(width: contentWidth, height: 2)
                            .offset(y: header + nowMinute * pointsPerMinute)
                    }
                }
                .frame(width: contentWidth, height: contentHeight, alignment: .topLeading)
            }
            // A grid narrower than the screen stays against the hour ruler. iPadOS 26.5 centred it, which left
            // the channels apart from their times and moved them by half of whatever the programme's column took
            // as it opened.
            .keptAtTheRuler()
            .coordinateSpace(.named(space))
            .simultaneousGesture(
                MagnifyGesture(minimumScaleDelta: 0.02)
                    .onChanged { value in
                        let start = pinchStart ?? pointsPerMinute
                        if pinchStart == nil {
                            pinchStart = start
                            // `startAnchor` is where the fingers went down as a fraction of this view, so
                            // it is the one measurement that does not depend on how far the grid is scrolled
                            hold = holdingTime(atScreenY: value.startAnchor.y * viewport.height, scale: start)
                        }
                        pointsPerMinute = GuideGridScale.clamped(start * value.magnification)
                    }
                    .onEnded { _ in pinchStart = nil }
            )
            // After the scale changes, and not inside the gesture: the scroll view has to have been laid
            // out again for `scrollTo` to land on the right place.
            .onChange(of: pointsPerMinute) {
                guard let hold else { return }
                scroller.scrollTo(anchorName(forMinute: hold.minute),
                                  anchor: UnitPoint(x: 0, y: hold.unit))
            }
            // The wait is for the content to be laid out, since there is nothing to scroll to before that.
            .task(id: dayKey) {
                try? await Task.sleep(for: .milliseconds(120))
                show(minute: openingMinute, with: scroller)
            }
            // A day that is already today does not change, so the task above does not run again. The wait
            // is for the tab bar's own scroll to the top, which cannot be declined (see GuideScreen).
            .onChange(of: nowRequests) {
                Task {
                    for wait in [0, 120, 300] {
                        try? await Task.sleep(for: .milliseconds(wait))
                        show(minute: day.nowMinute(at: Date()) ?? 0, with: scroller)
                    }
                }
            }
        }
    }

    /// Where the grid opens: the current time, or the top of the day when another day is showing.
    private var openingMinute: Double {
        day.openingMinute(pinned: openAt, now: Date())
    }

    /// Puts a minute of the day at the top of the screen, aiming high enough that the quarter hour before
    /// it clears the channel names drawn over the top.
    private func show(minute: Double, with scroller: ScrollViewProxy) {
        let wanted = max(0, minute - GuideGridDay.leadIn - header / pointsPerMinute)
        withAnimation(.none) {
            scroller.scrollTo(anchorName(forMinute: wanted), anchor: .topLeading)
        }
    }

    /// Where the content sits inside the scroll view. The rulers are moved by this, which is what keeps them
    /// lined up with the part of the grid on screen.
    private var offsetReader: some View {
        GeometryReader { proxy in
            Color.clear
                .onChange(of: proxy.frame(in: .named(space)).origin, initial: true) { _, origin in
                    offset = origin
                }
        }
        .frame(width: 1, height: 1)
    }

    /// Invisible marks every quarter of an hour, so the view can be scrolled to a time. They are stacked
    /// rather than offset because `scrollTo` looks at where a view is laid out, and an offset moves only
    /// what is drawn.
    private var anchors: some View {
        VStack(spacing: 0) {
            Color.clear.frame(width: 1, height: header)
            ForEach(0..<Int(GuideGridDay.minutes / 15), id: \.self) { step in
                Color.clear
                    .frame(width: 1, height: 15 * pointsPerMinute)
                    // The mark is a point tall and sits at the top of its quarter hour. `scrollTo(anchor:)`
                    // lines up the same fraction of the target as of the viewport, so a target as tall as a
                    // quarter hour would itself move when the scale changed.
                    .overlay(alignment: .top) {
                        Color.clear.frame(width: 1, height: 1).id(anchorName(forMinute: Double(step) * 15))
                    }
            }
        }
    }

    private var hourLines: some View {
        ForEach(0..<24, id: \.self) { hour in
            Rectangle()
                .fill(Color(.separator).opacity(0.5))
                .frame(width: contentWidth, height: 0.5)
                .offset(y: header + Double(hour) * 60 * pointsPerMinute)
        }
    }

    private func blocks(_ programs: [GuideProgramRow], atColumn index: Int) -> some View {
        ForEach(programs.filter { visibleMinutes.overlaps(day.span(of: $0)) }) { program in
            ProgramBlock(program: program, height: height(of: program), width: Self.column - 2,
                         labelOffset: labelOffset(for: program), reservation: reservationFor(program),
                         pending: pendingFor(program), ringed: program.id == opened, onSelect: onSelect)
                .offset(x: Self.gutter + Double(index) * Self.column + 1, y: header + top(of: program))
        }
    }

    // MARK: - the rulers, drawn over the content and moved with it

    private func hourRuler(height: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<24, id: \.self) { index in
                Text("\(GuideGridDay.hourLabel(index))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: Self.gutter, alignment: .center)
                    .offset(y: header + Double(index) * 60 * pointsPerMinute + 2)
            }
        }
        .offset(y: offset.y)
        .frame(width: Self.gutter, height: height, alignment: .topLeading)
        .background(Color(.systemBackground))
        .overlay(alignment: .trailing) { Rectangle().fill(Color(.separator)).frame(width: 0.5) }
        .clipped()
    }

    private func channelRuler(width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(columns, id: \.channel.serviceID) { entry in
                    VStack(spacing: 2) {
                        if let image = logos[entry.channel.serviceID] {
                            Image(uiImage: image).resizable().scaledToFit().frame(width: 36, height: 18)
                        }
                        Text(entry.channel.name).font(.system(size: 10)).lineLimit(1)
                    }
                    .frame(width: Self.column, height: header)
                    .overlay(alignment: .leading) { Rectangle().fill(Color(.separator)).frame(width: 0.5) }
                }
            }
            .offset(x: Self.gutter + offset.x)
        }
        .frame(width: width, height: header, alignment: .topLeading)
        .background(Color(.secondarySystemBackground))
        .overlay(alignment: .bottom) { Rectangle().fill(Color(.separator)).frame(height: 0.5) }
        .clipped()
    }

    private var corner: some View {
        Color(.secondarySystemBackground)
            .frame(width: Self.gutter, height: header)
    }

    /// The zoom buttons' diameter, and the gap between the two.
    private static let zoomSize = 36.0
    private static let zoomGap = 8.0

    /// In the lower right corner. While the remote's button is there they stand to its left, centred on its height,
    /// as far from it as from each other: the remote's button is in the same place on every screen.
    private var zoomButtons: some View {
        HStack(spacing: Self.zoomGap) {
            zoomButton("minus", factor: 1 / GuideGridScale.step, enabled: GuideGridScale.canShrink(pointsPerMinute))
            zoomButton("plus", factor: GuideGridScale.step, enabled: GuideGridScale.canGrow(pointsPerMinute))
        }
        .padding(.trailing, besideTheRemote ? RemoteButton.margin + RemoteButton.size + Self.zoomGap : 12)
        .padding(.bottom, besideTheRemote ? RemoteButton.margin + (RemoteButton.size - Self.zoomSize) / 2 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    private func zoomButton(_ symbol: String, factor: Double, enabled: Bool) -> some View {
        Button {
            hold = holdingTime(atScreenY: viewport.height / 2, scale: pointsPerMinute)
            pointsPerMinute = GuideGridScale.clamped(pointsPerMinute * factor)
        } label: {
            // Drawn at 36 and tapped at 44, which is where the two areas meet in the gap between them.
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: Self.zoomSize, height: Self.zoomSize)
                .floatingCircle()
                .hitArea(growingBy: 4)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        // A plus and a minus with nothing else to go on are read out as "plus" and "minus", which says
        // nothing about what they do to the guide.
        .accessibilityLabel(factor > 1 ? GuideGridScale.growLabel : GuideGridScale.shrinkLabel)
    }

    // MARK: - geometry

    private var dayKey: String { day.key }

    /// What to hold still while the scale changes: the quarter-hour mark nearest a point on screen, and the
    /// fraction of the viewport it is at right now. Without this the grid simply grows downwards from the
    /// start of the day and whatever was under the fingers slides away.
    private func holdingTime(atScreenY screenY: Double, scale: Double) -> Hold? {
        guard viewport.height > 0 else { return nil }
        let minute = (screenY - offset.y - header) / scale
        let quarter = min(max(0, (minute / 15).rounded() * 15), GuideGridDay.minutes - 15)
        let markY = header + quarter * scale + offset.y
        return Hold(minute: quarter, unit: min(max(0, markY / viewport.height), 1))
    }

    private func anchorName(forMinute minute: Double) -> String {
        "minute-\(Int((minute / 15).rounded(.down)) * 15)"
    }

    private func top(of program: GuideProgramRow) -> Double {
        day.top(of: program) * pointsPerMinute
    }

    private func height(of program: GuideProgramRow) -> Double {
        max(10, day.shown(of: program) * pointsPerMinute - 2)
    }

    /// Keeps a long programme's title in view while its block scrolls past, the way the web grid does.
    private func labelOffset(for program: GuideProgramRow) -> Double {
        let hidden = max(0, -offset.y - top(of: program))
        return min(hidden, max(0, height(of: program) - 34))
    }

    private var visibleMinutes: ClosedRange<Double> {
        let top = (-offset.y - header) / pointsPerMinute
        let visible = max(viewport.height, 1) / pointsPerMinute
        return (top - 60)...(top + visible + 60)
    }

    private var visibleColumns: Range<Int> {
        Self.visibleColumns(offsetX: offset.x, viewportWidth: viewport.width, count: columns.count)
    }

    /// The columns on screen and one or two either side, for the content's horizontal offset in the scroll view.
    static func visibleColumns(offsetX: Double, viewportWidth: Double, count: Int) -> Range<Int> {
        // Held to the count because the offset can outlive the columns it was measured against: with fewer
        // of them -- another guide, another broadcasting type, channels hidden -- the body runs once with the
        // old offset before the reader reports the new one.
        let first = min(count, max(0, Int((-offsetX - gutter) / column) - 1))
        let shown = Int(max(viewportWidth, 1) / column) + 3
        return first..<min(count, first + shown)
    }
}

private extension View {
    /// Content narrower than a scroll view at its top leading corner rather than wherever the system puts it. The
    /// anchor that says so is iOS 18's; on iOS 17 there is none to set.
    @ViewBuilder
    func keptAtTheRuler() -> some View {
        if #available(iOS 18, *) {
            defaultScrollAnchor(.topLeading, for: .alignment)
        } else {
            self
        }
    }
}

private struct ProgramBlock: View {
    let program: GuideProgramRow
    let height: Double
    let width: Double
    let labelOffset: Double
    let reservation: Reservation?
    let pending: PendingReservation?
    /// The block of the programme open in the column beside the grid.
    let ringed: Bool
    let onSelect: (GuideProgramRow) -> Void

    private var ended: Bool { program.hasEnded(at: Date()) }
    private var onAir: Bool { program.isOnAir(at: Date()) }

    /// How much of the programme has gone. Shading that part is what marks the one on air: it meets the red
    /// line at the current time exactly, and says how far in you are.
    private var elapsed: Double { program.elapsed(at: Date()) }

    var body: some View {
        Button { onSelect(program) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(Format.time.string(from: program.start))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    + reservationMark
                    + Text(verbatim: " ")
                    + Text(program.title).font(.system(size: 11, weight: onAir ? .semibold : .regular))
            }
            // For the spaces, which have no font of their own and would take the body size, 17 points: the line
            // count below reckons on 14 points a line.
            .font(.system(size: 11))
            .multilineTextAlignment(.leading)
            .lineLimit(Int(max(1, (height - labelOffset - 4) / 14)))
            .padding(.horizontal, 4)
            .padding(.top, 2)
            .offset(y: labelOffset)
            .frame(width: width, height: height, alignment: .topLeading)
            // The whole block, not the words in it: a frame draws nothing, and a tap lands on a plain button
            // only where its label draws, so a short title in a long block would leave most of it dead.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // With the channel, which is at the top of the column, where VoiceOver reaches it once and not again.
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(ringed ? .isSelected : [])
        .background(alignment: .top) {
            if onAir {
                genreColor.opacity(0.16).frame(height: height * elapsed)
            }
        }
        .background(background)
        .overlay(alignment: .leading) { Rectangle().fill(genreColor).frame(width: onAir ? 4 : 3) }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .opacity(ended ? 0.5 : 1)
        // At full strength over a block that has ended as well: it says which programme is open, not what it is.
        .overlay {
            if ringed {
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
    }

    /// Reservations are marked in the text, because the block is too small for anything else. One waiting on
    /// this phone is marked too, red when the recorder refused it: it is still the reader's reservation.
    private var reservationMark: Text {
        guard let mark else { return Text("") }
        return Text(verbatim: " ") + Text(mark.word)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(mark.isRed ? Color.red : Color.legibleOrange)
    }

    private var mark: GuideMark? { GuideMark(reservation: reservation, pending: pending) }

    /// What VoiceOver reads for the block: the channel, when and for how long, the title, and the marks.
    private var spoken: String { program.spoken(mark: mark, at: Date()) }

    /// Tinted for a reservation, and more faintly for one that has not reached the recorder yet.
    private var background: Color {
        if reservation != nil { return Color.orange.opacity(0.14) }
        if pending != nil { return Color.orange.opacity(0.07) }
        return Color(.secondarySystemGroupedBackground)
    }

    /// ARIB level-1 genre to an accent colour, the same mapping the web app uses.
    private var genreColor: Color {
        guard let accent = GuideGenre.accent(level1: program.genre?.level1) else { return Color(.separator) }
        return Color(red: accent.red, green: accent.green, blue: accent.blue)
    }
}
