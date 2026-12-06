import RecBridgeModel
import RecorderKit
import SwiftUI

struct GuideScreen: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.guideMode) private var mode = "list"
    /// The time of day the guide should open at instead of now, as `HH:mm`. Nothing in the app writes it;
    /// the store screenshots pass it on the command line. See `GuideStore.minuteOfTheBroadcastDay`.
    @AppStorage(DefaultsKey.guideOpenAt) private var openAt = ""
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The programme open, made here as it is tapped and handed to the sheet or the column (`OpenRow`).
    @State private var row = OpenRow<ProgramSheetState>()
    @State private var welcoming = false
    @State private var arranging = false
    /// What the last press of 番組表を更新 had to say (`AppModel.refreshGuideByHand`), until it is dismissed.
    @State private var failure: String?

    private var grid: Bool { mode == "grid" }

    /// When to ask, after being taken home. The first is as soon as the main actor comes back round, the
    /// rest are there in case the platform's own scroll lands after it.
    private static let homeWaits = [0, 120, 300]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                switch model.guideShows(grid: grid) {
                case .noRecorder:
                    NoRecorderView(icon: "calendar", welcoming: $welcoming)
                case .fetching:
                    ContentUnavailableView {
                        Label(AppModel.fetchingTheGuide.title, systemImage: "calendar")
                    } description: {
                        Text(AppModel.fetchingTheGuide.detail ?? "")
                    } actions: {
                        ProgressView()
                    }
                case .empty:
                    GuideEmptyView(narrowed: narrowed) { arranging = true }
                case .programmes where grid:
                    GuideGridView(channels: model.channels, programs: model.programs, day: model.day,
                                  nowRequests: model.nowRequests,
                                  reservationFor: { model.reservation(for: $0) },
                                  pendingFor: { model.pending(for: $0) }, opened: marked,
                                  besideTheRemote: model.offersRemote) { open($0) }
                    .frame(maxHeight: .infinity)
                case .programmes:
                    list
                }
            }
            // On the guide's side of the column, in its lower right corner, the grid's or the list's.
            .remoteButton()
            // On a regular width a programme opens beside the guide, under the bar, rather than over it.
            .inspectorColumn(row, inColumn: inColumn) { ProgramColumn(sheet: $0, close: row.close) }
            .recorderActivity()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // what the screen is showing: the broadcasting type and the channel on the left, the day in
                // the middle with a step either side. Nothing needs a row of its own.
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("放送", selection: broadcastingChoice) {
                            ForEach(GuideRefresh.offeredTypes(model.counts), id: \.self) { broadcasting in
                                Text(Codes.broadcastingLabel[broadcasting] ?? broadcasting).tag(broadcasting)
                            }
                        }
                        // Above the channels rather than after them, where a type with sixty would leave it
                        // at the foot of a long scroll. In the grid as well, whose columns come in this order.
                        Button { arranging = true } label: {
                            Label(GuideWords.channelsLabel, systemImage: "arrow.up.arrow.down")
                        }
                        if !grid {
                            Picker("局", selection: channelChoice) {
                                Text(GuideWords.allStationsLabel).tag(-1)
                                ForEach(model.channels) { channel in
                                    Text(channel.name).tag(channel.serviceID)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(model.guideHeading(grid: grid)).font(.subheadline.weight(.semibold)).lineLimit(1)
                            // Only a sign that this opens a menu, which VoiceOver says of it anyway.
                            Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.primary)
                    }
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 0) {
                        Button { step(-1) } label: { dayArrow("chevron.left") }
                            .disabled(dayIndex <= 0)
                            .accessibilityLabel(GuideWords.previousDayLabel)
                        Menu {
                            // Where a tap on the guide's tab already showing goes, which few would guess.
                            Button { model.goToNow() } label: { Label(GuideWords.nowLabel, systemImage: "clock") }
                            Divider()
                            Picker("日付", selection: dayChoice) {
                                ForEach(model.days, id: \.self) { day in
                                    Text(Format.day.string(from: day)).tag(day)
                                }
                            }
                        } label: {
                            Text(Format.day.string(from: model.day))
                                .font(.headline)
                                .foregroundStyle(.primary)
                                .frame(minWidth: 92)
                        }
                        Button { step(1) } label: { dayArrow("chevron.right") }
                            .disabled(dayIndex >= model.days.count - 1)
                            .accessibilityLabel(GuideWords.nextDayLabel)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        mode = grid ? "list" : "grid"
                    } label: {
                        Image(systemName: grid ? "tablecells" : "list.bullet")
                    }
                    .accessibilityLabel(AppModel.guideModeLabel(grid: grid))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { failure = await model.refreshGuideByHandFromSource() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(AppModel.refreshGuideLabel)
                    .disabled(!model.canRefreshGuideByHand)
                }
            }
            .sheet(item: row.sheetShown(inColumn: inColumn)) { ProgramSheet(sheet: $0) }
            .onChange(of: model.day) { closeOffTheGuide() }
            .onChange(of: model.broadcasting) { closeOffTheGuide() }
            .sheet(isPresented: $arranging) { ChannelsSheet(broadcasting: model.broadcasting) }
            // Said here, where it was asked for: the line of what went wrong is not shown over a guide.
            .alert(AppModel.refreshFailedTitle,
                   isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button(SheetWords.okLabel, role: .cancel) {}
            } message: {
                Text(failure?.asABody ?? "")
            }
        }
        .welcomesHere($welcoming, model: model)
    }

    /// An arrow beside the day. Its area runs up and down as far towards the 44 points a finger needs as the
    /// bar lets an item be tall. Not across: on a narrow iPhone the arrows all but touch the buttons on the
    /// right. Nor past the arrow, as the strip's buttons do: the bar answers only to taps inside its items.
    private func dayArrow(_ symbol: String) -> some View {
        Image(systemName: symbol).frame(minHeight: 44).contentShape(Rectangle())
    }

    /// Whether a programme opens beside the guide, in the system's inspector, rather than in a sheet over it: on a
    /// regular width, an iPad's. Never on an iPhone, which keeps the sheet it has always had.
    private var inColumn: Bool { sizeClass == .regular }

    /// The programme the guide marks as the one in the column. None in a sheet, which covers the guide.
    private var marked: GuideProgramRow.ID? { inColumn ? row.opened?.program.id : nil }

    /// Opens a programme, in place of the one open unless that one holds it (`OpenRow.open`).
    private func open(_ program: GuideProgramRow) {
        row.open { ProgramSheetState(program: program, model: model) }
    }

    /// Another day or another broadcasting type takes the programme in the column off the guide beside it, and the
    /// column goes too, unless a request of its own is out. A sheet covers the guide and stays.
    private func closeOffTheGuide() {
        if inColumn { row.closeUnlessAsking() }
    }

    private var dayIndex: Int {
        model.days.firstIndex { Calendar.current.isDate($0, inSameDayAs: model.day) } ?? 0
    }

    private func step(_ by: Int) {
        let next = dayIndex + by
        guard model.days.indices.contains(next) else { return }
        model.day = model.days[next]
        reload()
    }

    private var dayChoice: Binding<Date> {
        Binding(get: { model.day }, set: { model.day = $0; reload() })
    }

    private var broadcastingChoice: Binding<String> {
        Binding(get: { model.broadcasting }, set: { model.broadcasting = $0; reload() })
    }

    private var channelChoice: Binding<Int> {
        Binding(get: { model.serviceFilter ?? -1 },
                set: { model.serviceFilter = $0 < 0 ? nil : $0 })
    }

    /// What is on at this minute, or the next thing if nothing is. `shown` is in start order, so the first
    /// programme that has not ended is it.
    private var onAirOrNext: GuideProgramRow? {
        let now = Date()
        return shown.first { $0.end > now }
    }

    /// Whether the list is narrowed to one channel. The grid is not, whatever the list is set to.
    private var narrowed: Bool { !grid && model.serviceFilter != nil }

    /// The day's programmes. Only reached with some to show: the empty states are the body's. A guide in the
    /// cache is shown whatever the recorder is doing, which is what the cache is for: away from home a
    /// programme can still be read and still be reserved, and the reservation waits in the queue.
    private var list: some View {
        // Drawn again each minute, so that the programme on air is marked as it starts and the one before it
        // dimmed as it ends, with nobody touching the list.
        TimelineView(.everyMinute) { timeline in
            ScrollViewReader { scroller in
                List(shown) { program in
                    Button { open(program) } label: {
                        ProgramRowView(program: program, logo: logo(for: program.serviceID),
                                       reservation: model.reservation(for: program),
                                       pending: model.pending(for: program), now: timeline.date)
                            .rowHitArea()
                    }
                    .buttonStyle(.plain)
                    .markedOpen(marked == program.id)
                }
                .listStyle(.plain)
                // Open where the grid opens: at what is on now. A list of a whole broadcast day starts at
                // four in the morning, and at nine at night that is seventeen hours of scrolling before
                // anything worth reading.
                .task(id: openingKey) {
                    await scroll(scroller, after: 120) { opening }
                }
                // The tab bar's own answer to a tap on the tab already showing is the top of the list, and
                // there is no declining it: `UIScrollView.scrollsToTop` is honoured for the status bar but
                // not for a tab, and the scroll view here belongs to SwiftUI, so it cannot be replaced with
                // one that ignores the request. So this waits for that scroll to finish and then goes where
                // the reader wanted, without animating: at eleven at night the distance is most of a day,
                // and a snap reads better than a long slide.
                //
                // Timing is a race this end cannot see the other side of, so it is not run once. The first
                // ask arrives before the platform's scroll and may be overridden by it; the later ones
                // land after it and put things right. On a real iPhone the result reads as one movement.
                .onChange(of: model.nowRequests) {
                    Task {
                        for wait in Self.homeWaits {
                            await scroll(scroller, after: wait) { onAirOrNext }
                        }
                    }
                }
            }
        }
    }

    /// Puts `target` at the top of the list once `wait` milliseconds have gone by -- unless the list has
    /// changed meanwhile, and not while the guide is being read again.
    ///
    /// SwiftUI keeps a scroll it is asked for as a row's place and makes it at its next update. If the rows
    /// are replaced before that, in the same turn of the main queue, the place is one the new list need not
    /// have, and UIKit ends the app (`NSInternalInconsistencyException` from the list's collection view).
    /// Changing the broadcasting type did it: the opening scroll over the programmes still listed came due
    /// together with the new type's programmes. A cancelled wait ends at once, so that is looked for as well.
    /// Nothing is lost by leaving a scroll out: a change of the list starts the opening scroll again.
    private func scroll(_ scroller: ScrollViewProxy, after wait: Int, to target: () -> GuideProgramRow?) async {
        let listed = openingKey
        guard (try? await Task.sleep(for: .milliseconds(wait))) != nil else { return }
        while model.guideReads > 0 {
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
        }
        guard listed == openingKey, let target = target() else { return }
        withAnimation(.none) { scroller.scrollTo(target.id, anchor: .top) }
    }

    private var shown: [GuideProgramRow] { model.filteredPrograms }

    /// Rerun the opening scroll when the day, the broadcasting type or the channel changes -- and when the
    /// programmes themselves arrive, which on a cold start is after the list is already on screen.
    private var openingKey: String {
        "\(model.broadcasting)-\(model.day.timeIntervalSince1970)-\(model.serviceFilter ?? -1)-\(shown.count)"
    }

    /// What to put at the top: what is on now, or, on another day, the first programme of it. A pinned time
    /// wins, which is how the store screenshots land on the evening.
    private var opening: GuideProgramRow? {
        guard let minute = GuideStore.minuteOfTheBroadcastDay(openAt) else { return onAirOrNext }
        let moment = GuideStore.dayRange(containing: model.day).start.addingTimeInterval(minute * 60)
        return shown.first { $0.end > moment } ?? onAirOrNext
    }

    private func logo(for serviceID: Int) -> Data? {
        model.channels.first { $0.serviceID == serviceID }?.logo
    }

    private func reload() {
        Task { await model.reloadFromCache() }
    }
}

/// What the guide says when there is nothing to show for the day, in the list and in the grid alike. It says
/// why, since most of the reasons are not put right by a refresh: every channel hidden, the list narrowed to a
/// channel with nothing that day, a recorder with no guide to give. Not for a recorder that cannot be reached,
/// nor for a guide on its way, which the screen says before this.
struct GuideEmptyView: View {
    @Environment(AppModel.self) private var model
    /// The list narrowed to one channel. The grid shows every channel, whatever the list is set to.
    var narrowed = false
    /// Opens the channel settings, for a guide with every channel hidden. The sheet belongs to the screen: the
    /// first channel turned back on takes this view away, and a sheet hung on it would close with it.
    var arrange: (() -> Void)? = nil

    @ViewBuilder
    var body: some View {
        let empty = model.guideEmpty(narrowed: narrowed)
        let says = model.says(empty)
        switch empty {
        case .everyChannelHidden:
            ContentUnavailableView {
                Label(says.title, systemImage: "eye.slash")
            } description: {
                Text(says.detail ?? "")
            } actions: {
                if let arrange {
                    Button(GuideWords.channelsLabel, action: arrange)
                }
            }
        case .narrowedToNothing:
            ContentUnavailableView {
                Label(says.title, systemImage: "calendar")
            } actions: {
                Button(GuideWords.showAllStationsLabel) { model.serviceFilter = nil }
            }
        default:
            ContentUnavailableView(says.title, systemImage: "calendar", description: Text(says.detail ?? ""))
        }
    }

    /// A broadcasting type's name at the start of a sentence (`Codes.broadcastingInSentence`).
    static func inSentence(_ broadcasting: String) -> String { Codes.broadcastingInSentence(broadcasting) }
}

struct ProgramRowView: View {
    let program: GuideProgramRow
    let logo: Data?
    let reservation: Reservation?
    /// A reservation for it waiting on this phone for the recorder. Marked as well, since it is as much the
    /// reader's reservation as one the recorder holds; red when the recorder refused it.
    let pending: PendingReservation?
    /// In the search results, for a programme found only in its details: the words found and a little on
    /// either side, since neither the title nor the description says why it is there.
    var snippet: Search.Snippet? = nil
    /// The time the marks are worked out for. The guide's list passes the minute it was last drawn at.
    var now = Date()
    /// In the search's results, the day is said with the time: what is found is of every day of the guide, and a
    /// programme on every day or every week comes back as rows that say the same. The guide's list is of one day, which
    /// its bar says, so it leaves it out.
    var dated = false

    /// The time column, as wide as the time needs at the reader's text size.
    @ScaledMetric(relativeTo: .callout) private var timeWidth = 52.0
    /// The same with the day above the time, as wide as the widest day, 12/31(水), needs at the reader's text size:
    /// measured at 50.3 points up to the default size, and 74 at the largest short of the accessibility sizes (52.3
    /// and 77 with Bold Text). The small print's metric grows faster than the day does, so the larger sizes have room
    /// to spare.
    @ScaledMetric(relativeTo: .caption2) private var datedWidth = 54.0
    @ScaledMetric(relativeTo: .caption2) private var logoHeight = 12.0
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Marked as in the grid: a day's list opens at what is on now, and this says which row that is.
    private var onAir: Bool { program.isOnAir(at: now) }
    /// Dimmed, as in the grid, so that the eye goes past what can no longer be watched or reserved.
    private var ended: Bool { program.hasEnded(at: now) }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // At the accessibility sizes a time column wide enough for the time leaves the title a few
                // characters a line, so the time goes above it instead.
                VStack(alignment: .leading, spacing: 3) {
                    (Text((dated ? Format.dateTime : Format.time).string(from: program.start))
                        .font(.callout.monospacedDigit())
                        + Text.rowGap
                        + Text(Format.duration(program.durationSec)).foregroundStyle(.secondary))
                        .font(.caption2)
                    details
                }
            } else {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .trailing, spacing: 2) {
                        if dated {
                            Text(Format.day.string(from: program.start))
                                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Text(Format.time.string(from: program.start)).font(.callout.monospacedDigit())
                        Text(Format.duration(program.durationSec)).font(.caption2).foregroundStyle(.secondary)
                    }
                    // One width down the list, so that the titles line up whatever the day.
                    .frame(width: dated ? max(timeWidth, datedWidth) : timeWidth, alignment: .trailing)
                    details
                }
            }
        }
        .rowLinesInFull()
        .padding(.vertical, 2)
        .opacity(ended ? 0.5 : 1)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(program.title).font(.subheadline.weight(onAir ? .semibold : .regular)).lineLimit(2)
            meta.font(.caption2).foregroundStyle(.secondary)
            if !program.summary.isEmpty {
                Text(program.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            if let snippet {
                Text(Self.detail(snippet)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
    }

    /// The channel and the marks as one text, which wraps as a line does: views side by side each get a narrow
    /// column at a large text size. The genre is as grey as the rest, being the only place the list says it.
    private var meta: Text {
        var line = Text(program.serviceName)
        if onAir {
            line = line + Text.rowGap + Text(GuideWords.onAirLabel).fontWeight(.semibold).foregroundStyle(.tint)
        }
        if let mark = GuideMark(reservation: reservation, pending: pending) {
            line = line + Text.rowGap + Text(mark.word)
                .foregroundStyle(mark.isRed ? Color.red : Color.legibleOrange)
        }
        if let genre = program.genre?.label {
            line = line + Text.rowGap + Text(genre)
        }
        guard let logo = InlineLogo.text(logo, height: logoHeight) else { return line }
        return logo + Text.rowGap + line
    }

    /// 詳細, as the programme's sheet heads the same text, and the words found set in the colour of the title.
    private static func detail(_ snippet: Search.Snippet) -> AttributedString {
        var found = AttributedString(snippet.match)
        found.foregroundColor = .primary
        found.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(GuideWords.detailsPrefix + snippet.before) + found + AttributedString(snippet.after)
    }
}
