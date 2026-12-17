/**
 * [INPUT]: 依赖 SwiftUI、UIKit 和 WeeklyCalendarDates。
 * [OUTPUT]: 提供 QiShiWeeklyCalendarStrip。
 * [POS]: 按周展示日期并回写选择。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI
import UIKit

/// 使用方持有选择；记录标记变化不改变选择，也不触发回调。
struct QiShiWeeklyCalendarStrip: View {
    @Binding var selection: Date
    var showsTodayButton = true
    var compact = false
    var horizontalInset: CGFloat = 0
    var lowerBound: Date?
    var upperBound: Date?
    var calendar: Calendar = .autoupdatingCurrent
    var now: () -> Date = Date.init
    var hasRecord: (Date) -> Bool = { _ in false }
    var onSelectionChange: (Date) -> Void = { _ in }

    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var today = Date()
    @State private var previousCalendar: Calendar?
    @ScaledMetric(relativeTo: .body) private var rowHeight = WeeklyCalendarStyle.rowHeight
    @ScaledMetric(relativeTo: .body) private var compactRowHeight: CGFloat = 80

    private var dates: WeeklyCalendarDates {
        WeeklyCalendarDates(calendar: calendar, lowerBound: lowerBound, upperBound: upperBound)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: QiShiSpacing.xSmall) {
            if showsTodayButton {
                Button("calendar.today") { choose(dates.clamped(now())) }
                .qiShiTypography(.callout)
                .frame(minWidth: WeeklyCalendarStyle.touchSize, minHeight: WeeklyCalendarStyle.touchSize)
                .accessibilityIdentifier("weekly-calendar-today")
            }
            WeeklyCalendarPager(
                selection: dates.clamped(selection), today: today, dates: dates,
                locale: locale, reduceMotion: reduceMotion, horizontalInset: horizontalInset,
                hasRecord: hasRecord, choose: choose
            )
            .frame(height: compact ? compactRowHeight : rowHeight)
            .accessibilityIdentifier("weekly-calendar-strip")
        }
        .onAppear { refresh() }
        .onChange(of: lowerBound) { _, _ in refresh() }
        .onChange(of: upperBound) { _, _ in refresh() }
        .onChange(of: selection) { _, value in
            let valid = dates.clamped(value)
            if !calendar.isDate(value, inSameDayAs: valid) { choose(valid) }
        }
        .onChange(of: calendar) { _, _ in refresh() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name.NSSystemTimeZoneDidChange)) { _ in refresh() }
        .task {
            while !Task.isCancelled {
                let current = now()
                let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: current))!
                try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSince(current))))
                if !Task.isCancelled { refresh() }
            }
        }
    }

    private func refresh() {
        today = now()
        var value = selection
        if let previousCalendar, previousCalendar.timeZone != calendar.timeZone {
            let components = previousCalendar.dateComponents([.year, .month, .day], from: selection)
            value = calendar.date(from: components) ?? selection
        }
        var snapshot = calendar
        snapshot.timeZone = calendar.timeZone
        previousCalendar = snapshot
        choose(dates.clamped(value))
    }

    private func choose(_ date: Date) {
        guard selection != date else { return }
        let changed = !calendar.isDate(selection, inSameDayAs: date)
        selection = date
        if changed {
            UISelectionFeedbackGenerator().selectionChanged()
            onSelectionChange(date)
        }
    }
}

/// 尺寸与运动参数集中定义，七列在可访问性字号下允许横向扩展。
private enum WeeklyCalendarStyle {
    static let touchSize: CGFloat = 44
    static let rowHeight: CGFloat = 112
    static let dotSize: CGFloat = 4
    static let selectionSize: CGFloat = 40
    static let edgeInset: CGFloat = 24
    static let directionRatio: CGFloat = 1.25
    static let threshold: CGFloat = 0.28
    static let projection: CGFloat = 0.18
    static let duration: TimeInterval = 0.32
    static let damping: CGFloat = 0.95
    static let resistance: CGFloat = 0.28
}

private struct SelectedDateAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }

    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct CalendarWeekPage: View {
    let start: Date
    let selection: Date
    let today: Date
    let dates: WeeklyCalendarDates
    let locale: Locale
    let hasRecord: (Date) -> Bool
    let choose: (Date) -> Void
    let turn: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let cellWidth = geometry.size.width / 7
            HStack(spacing: 0) {
                ForEach((0..<7).map { dates.adding($0, to: start) }, id: \.self) { date in
                    cell(date)
                        .frame(width: cellWidth, height: geometry.size.height)
                }
            }
            .frame(height: geometry.size.height)
            .backgroundPreferenceValue(SelectedDateAnchorKey.self) { anchor in
                GeometryReader { proxy in
                    if let anchor {
                        let rect = proxy[anchor]
                        Circle()
                            .fill(QiShiColor.brandPrimary)
                            .frame(width: WeeklyCalendarStyle.selectionSize, height: WeeklyCalendarStyle.selectionSize)
                            .shadow(color: QiShiColor.shadowPrimary.opacity(0.18), radius: 5, y: 4)
                            .position(x: rect.midX, y: rect.midY)
                            .animation(reduceMotion ? nil : .easeInOut(duration: WeeklyCalendarStyle.duration), value: rect.midX)
                            .accessibilityHidden(true)
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: WeeklyCalendarStyle.duration), value: selection)
        }
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityAction(named: Text("calendar.previousWeek")) { turn(-1) }
        .accessibilityAction(named: Text("calendar.nextWeek")) { turn(1) }
    }

    private var dateStyle: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: dates.calendar)
    }

    private func cell(_ date: Date) -> some View {
        let selected = dates.calendar.isDate(date, inSameDayAs: selection)
        let isToday = dates.calendar.isDate(date, inSameDayAs: today)
        let recorded = hasRecord(date)
        return Button { choose(date) } label: {
            VStack(spacing: QiShiSpacing.xxSmall) {
                Circle().fill(recorded ? QiShiColor.brandPrimary : .clear)
                    .frame(width: WeeklyCalendarStyle.dotSize, height: WeeklyCalendarStyle.dotSize)
                Text(date.formatted(dateStyle.weekday(.narrow)))
                    .qiShiTypography(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(dates.calendar.component(.day, from: date), format: .number.locale(locale).grouping(.never))
                    .qiShiTypography(.body)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: WeeklyCalendarStyle.selectionSize, height: WeeklyCalendarStyle.selectionSize)
                    .foregroundStyle(selected ? QiShiColor.textInverse : QiShiColor.textPrimary)
                    .anchorPreference(key: SelectedDateAnchorKey.self, value: .bounds) {
                        selected ? $0 : nil
                    }
            }
            .padding(.vertical, QiShiSpacing.xSmall)
            .frame(minWidth: WeeklyCalendarStyle.touchSize, maxWidth: .infinity, minHeight: WeeklyCalendarStyle.touchSize)
            .foregroundStyle(QiShiColor.textPrimary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!dates.contains(date))
        .opacity(dates.contains(date) ? 1 : 0.35)
        // 可用状态立即呈现，只有内部选中样式参与动画。
        .animation(nil, value: dates.contains(date))
        .accessibilityLabel(Text(date.formatted(dateStyle.year().month(.wide).day().weekday(.wide))))
        .accessibilityValue(Text(status(today: isToday, recorded: recorded)))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityAction(named: Text("calendar.previousWeek")) { turn(-1) }
        .accessibilityAction(named: Text("calendar.nextWeek")) { turn(1) }
        .accessibilityIdentifier("weekly-calendar-day-\(indexKey(date))")
    }

    private func status(today: Bool, recorded: Bool) -> String {
        [today ? String(localized: "calendar.today", locale: locale) : nil,
         String(localized: recorded ? "calendar.hasRecord" : "calendar.noRecord", locale: locale)]
            .compactMap { $0 }.joined(separator: ", ")
    }

    private func indexKey(_ date: Date) -> String {
        let parts = dates.calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year!)-\(parts.month!)-\(parts.day!)"
    }
}

/// UIKit 只管理拖动与吸附，日期和选择规则仍由共享日历模型提供。
private struct WeeklyCalendarPager: UIViewControllerRepresentable {
    var selection: Date
    var today: Date
    var dates: WeeklyCalendarDates
    var locale: Locale
    var reduceMotion: Bool
    var horizontalInset: CGFloat
    var hasRecord: (Date) -> Bool
    var choose: (Date) -> Void

    func makeUIViewController(context: Context) -> PagerController { PagerController() }
    func updateUIViewController(_ controller: PagerController, context: Context) { controller.update(self, animated: context.transaction.animation != nil) }

    final class PagerController: UIViewController, UIGestureRecognizerDelegate {
        private var input: WeeklyCalendarPager?
        private var pages: [UIHostingController<CalendarWeekPage>] = []
        private let track = UIView()
        private let viewportMask = UIView()
        private var outgoingPage: UIView?
        private var animator: UIViewPropertyAnimator?
        private var origin: CGFloat = 0
        private var pan: UIPanGestureRecognizer!
        private var pageWidth: CGFloat {
            max(1, view.bounds.width - (input?.horizontalInset ?? 0) * 2)
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.clipsToBounds = true
            viewportMask.backgroundColor = .black
            view.mask = viewportMask
            view.addSubview(track)
            pan = UIPanGestureRecognizer(target: self, action: #selector(drag))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            track.bounds = CGRect(x: 0, y: 0, width: pageWidth * 3, height: view.bounds.height)
            track.center = CGPoint(x: view.bounds.width / 2, y: view.bounds.height / 2)
            updateMask(offset: track.transform.tx)
            for (index, page) in pages.enumerated() {
                page.view.frame = CGRect(x: CGFloat(index) * pageWidth, y: 0,
                                         width: pageWidth, height: view.bounds.height)
            }
        }

        func update(_ value: WeeklyCalendarPager, animated: Bool) {
            loadViewIfNeeded()
            let oldWeek = input.map { $0.dates.week($0.selection) }
            let newWeek = value.dates.week(value.selection)
            if let oldWeek, oldWeek != newWeek {
                stopAnimation()
                let snapshot = animated && !value.reduceMotion ? view.snapshotView(afterScreenUpdates: false) : nil
                input = value
                track.transform = .identity
                render()
                view.layoutIfNeeded()
                if let snapshot {
                    // 远距离跳转只滚动一屏，保留离开周的画面，不让胶囊穿过中间日期。
                    snapshot.frame = view.bounds
                    snapshot.isUserInteractionEnabled = false
                    snapshot.accessibilityElementsHidden = true
                    view.addSubview(snapshot)
                    outgoingPage = snapshot
                    let direction: CGFloat = newWeek > oldWeek ? 1 : -1
                    track.transform = CGAffineTransform(translationX: direction * pageWidth, y: 0)
                    updateMask(offset: pageWidth)
                    settle(velocity: 0, outgoingOffset: -direction * view.bounds.width)
                }
            } else {
                let selectionChanged = input.map {
                    !$0.dates.calendar.isDate($0.selection, inSameDayAs: value.selection)
                } ?? false
                input = value
                if selectionChanged && !value.reduceMotion {
                    withAnimation(.easeInOut(duration: WeeklyCalendarStyle.duration)) {
                        render()
                    }
                } else {
                    render()
                }
            }
        }

        private func render() {
            guard let input else { return }
            let start = input.dates.week(input.selection)
            for index in 0..<3 {
                let weekStart = input.dates.adding((index - 1) * 7, to: start)
                let projected = input.dates.adjacentSelection(from: input.selection, direction: index - 1) ?? input.selection
                let page = CalendarWeekPage(start: weekStart, selection: projected, today: input.today,
                                            dates: input.dates, locale: input.locale, hasRecord: input.hasRecord,
                                            choose: { [weak self] date in
                                                guard let self, self.pan.state != .changed else { return }
                                                self.input?.choose(date)
                                            }, turn: { [weak self] in self?.turn($0) })
                if pages.indices.contains(index) {
                    pages[index].rootView = page
                } else {
                    let host = UIHostingController(rootView: page)
                    host.safeAreaRegions = []
                    host.view.backgroundColor = .clear
                    addChild(host)
                    track.addSubview(host.view)
                    host.didMove(toParent: self)
                    pages.append(host)
                }
                pages[index].view.accessibilityElementsHidden = index != 1
                pages[index].view.isUserInteractionEnabled = index == 1
            }
            view.setNeedsLayout()
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let velocity = pan.velocity(in: view)
            let location = pan.location(in: view)
            return abs(velocity.x) > abs(velocity.y) * WeeklyCalendarStyle.directionRatio
                && location.x > WeeklyCalendarStyle.edgeInset
                && location.x < view.bounds.width - WeeklyCalendarStyle.edgeInset
        }

        private func stopAnimation() {
            outgoingPage?.removeFromSuperview()
            outgoingPage = nil
            guard animator != nil else { return }
            if let presentation = track.layer.presentation() {
                let transform = presentation.affineTransform()
                animator?.stopAnimation(true)
                track.transform = transform
            } else { animator?.stopAnimation(true) }
            animator = nil
        }

        private func updateMask(offset: CGFloat) {
            let inset = max(0, (view.bounds.width - pageWidth) / 2 - abs(offset))
            viewportMask.frame = view.bounds.insetBy(dx: inset, dy: 0)
        }

        @objc private func drag() {
            guard let input else { return }
            switch pan.state {
            case .began:
                stopAnimation()
                origin = track.transform.tx
                updateMask(offset: origin)
            case .changed:
                let translation = pan.translation(in: view).x
                var offset = origin + translation
                let direction = offset < 0 ? 1 : -1
                if input.dates.adjacentSelection(from: input.selection, direction: direction) == nil {
                    offset = offset / (1 + abs(offset) / (pageWidth * WeeklyCalendarStyle.resistance))
                }
                track.transform = CGAffineTransform(translationX: max(-pageWidth, min(pageWidth, offset)), y: 0)
                updateMask(offset: offset)
            case .ended:
                let offset = track.transform.tx
                let velocity = pan.velocity(in: view).x
                let projected = offset + velocity * WeeklyCalendarStyle.projection
                let direction = projected < 0 ? 1 : -1
                // 拉回起点附近且速度反向时取消，避免旧惯性提交翻周。
                let reverses = offset * velocity < 0 && abs(offset) < pageWidth * WeeklyCalendarStyle.threshold
                if !reverses && abs(projected) > pageWidth * WeeklyCalendarStyle.threshold {
                    turn(direction, velocity: velocity)
                } else { settle(velocity: velocity) }
            case .cancelled, .failed: settle(velocity: 0)
            default: break
            }
        }

        private func turn(_ direction: Int, velocity: CGFloat = 0) {
            guard var input, let target = input.dates.adjacentSelection(from: input.selection, direction: direction) else {
                settle(velocity: velocity)
                return
            }
            stopAnimation()
            let offset = track.transform.tx
            input.selection = target
            self.input = input
            // 先重置三周内容，再补偿一屏位移；旧胶囊不会跨屏追赶。
            render()
            view.layoutIfNeeded()
            track.transform = CGAffineTransform(translationX: offset + CGFloat(direction) * pageWidth, y: 0)
            input.choose(target)
            settle(velocity: velocity)
        }

        private func settle(velocity: CGFloat, outgoingOffset: CGFloat = 0) {
            guard let input else { return }
            if input.reduceMotion {
                track.transform = .identity
                updateMask(offset: 0)
                return
            }
            let distance = -track.transform.tx
            let speed = abs(distance) > 1 ? velocity / distance : 0
            let timing = UISpringTimingParameters(dampingRatio: WeeklyCalendarStyle.damping,
                                                  initialVelocity: CGVector(dx: speed, dy: 0))
            let animator = UIViewPropertyAnimator(duration: WeeklyCalendarStyle.duration, timingParameters: timing)
            let outgoing = outgoingPage
            animator.addAnimations {
                self.track.transform = .identity
                self.updateMask(offset: 0)
                outgoing?.transform = CGAffineTransform(translationX: outgoingOffset, y: 0)
            }
            animator.addCompletion { _ in outgoing?.removeFromSuperview() }
            self.animator = animator
            animator.startAnimation()
        }
    }
}

#Preview("中文 · 浅色") {
    @Previewable @State var selection = Date()
    QiShiWeeklyCalendarStrip(selection: $selection)
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        .preferredColorScheme(.light)
}

#Preview("English · Dark") {
    @Previewable @State var selection = Date()
    QiShiWeeklyCalendarStrip(selection: $selection)
        .environment(\.locale, Locale(identifier: "en"))
        .preferredColorScheme(.dark)
}
