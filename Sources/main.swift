import AppKit
import EventKit
import ServiceManagement
import SwiftUI

// Mcal: today's date in the menu bar; a click opens a month calendar with the events of the selected day.
// Events come from the macOS calendar store, so Google calendars added in System Settings > Internet Accounts
// show up and stay in sync without any login inside the app.

let cal = Calendar.autoupdatingCurrent

func dayStart(_ d: Date) -> Date { cal.startOfDay(for: d) }
func monthStart(_ d: Date) -> Date { cal.date(from: cal.dateComponents([.year, .month], from: d))! }

/// The menu bar picture in the style of Mstats: the month as a small label on top, the day of the month below it.
func barImage(_ date: Date) -> NSImage {
    let label = shortMonthFormat.string(from: date).uppercased().trimmingCharacters(in: .punctuationCharacters)
    let day = "\(cal.component(.day, from: date))"
    let labelAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 7, weight: .medium), .foregroundColor: NSColor.black]
    let dayAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold), .foregroundColor: NSColor.black]
    let labelSize = (label as NSString).size(withAttributes: labelAttrs)
    let daySize = (day as NSString).size(withAttributes: dayAttrs)
    let width = ceil(max(labelSize.width, daySize.width, 16))
    let image = NSImage(size: NSSize(width: width, height: 22), flipped: false) { _ in
        (label as NSString).draw(at: NSPoint(x: (width - labelSize.width) / 2, y: 13), withAttributes: labelAttrs)
        (day as NSString).draw(at: NSPoint(x: (width - daySize.width) / 2, y: -3.5), withAttributes: dayAttrs)
        return true
    }
    image.isTemplate = true
    return image
}

func fmt(_ pattern: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = .autoupdatingCurrent
    f.setLocalizedDateFormatFromTemplate(pattern)
    return f
}
let monthFormat = fmt("MMMM")
let shortMonthFormat = fmt("MMM")
let yearFormat = fmt("y")
let dayTitleFormat = fmt("EEEEdMMMM")
let timeFormat = fmt("jmm")

// MARK: - Data

final class Store: ObservableObject {
    enum Access { case unknown, granted, denied }

    let ek = EKEventStore()
    @Published var access: Access = .unknown
    @Published var month = monthStart(Date())
    @Published var selected = dayStart(Date())
    @Published var today = dayStart(Date())
    @Published private(set) var byDay: [Date: [EKEvent]] = [:]
    @Published private(set) var hasCalendars = true

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: ek, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    func requestAccess() {
        ek.requestFullAccessToEvents { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.access = granted ? .granted : .denied
                self?.reload()
            }
        }
    }

    /// The 42 days of the six-week grid that shows `month`, starting on the locale's first weekday.
    var gridDays: [Date] {
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        let first = cal.date(byAdding: .day, value: -lead, to: month)!
        return (0..<42).map { cal.date(byAdding: .day, value: $0, to: first)! }
    }

    func reload() {
        guard access == .granted else { return }
        hasCalendars = !ek.calendars(for: .event).isEmpty
        let days = gridDays
        let end = cal.date(byAdding: .day, value: 1, to: days.last!)!
        // The selected day can lie outside the grid only briefly, but load it too so the list is never stale.
        let from = min(days.first!, selected), to = max(end, cal.date(byAdding: .day, value: 1, to: selected)!)
        var map: [Date: [EKEvent]] = [:]
        for e in ek.events(matching: ek.predicateForEvents(withStart: from, end: to, calendars: nil)) {
            guard let start = e.startDate else { continue }
            let stop = e.endDate ?? start
            // An event belongs to every day it covers; an end exactly at midnight does not reach the next day.
            var d = dayStart(max(start, from))
            let last = stop > start ? stop.addingTimeInterval(-1) : start
            while d <= last && d < to {
                map[d, default: []].append(e)
                d = cal.date(byAdding: .day, value: 1, to: d)!
            }
        }
        for (k, v) in map {
            let sorted = v.sorted {
                if $0.isAllDay != $1.isAllDay { return $0.isAllDay }
                return $0.startDate == $1.startDate ? $0.title < $1.title : $0.startDate < $1.startDate
            }
            // The same event in two calendars (an invitation in two accounts, say) is listed once:
            // same title, start, end and all-day state. The copy with the longer location stays.
            var unique: [EKEvent] = []
            for e in sorted {
                if let i = unique.firstIndex(where: {
                    $0.title == e.title && $0.startDate == e.startDate && $0.endDate == e.endDate && $0.isAllDay == e.isAllDay
                }) {
                    if (e.location ?? "").count > (unique[i].location ?? "").count { unique[i] = e }
                } else {
                    unique.append(e)
                }
            }
            map[k] = unique
        }
        byDay = map
    }

    func shift(_ months: Int) {
        month = cal.date(byAdding: .month, value: months, to: month)!
        reload()
    }

    func goToday() {
        today = dayStart(Date())
        month = monthStart(today)
        selected = today
        reload()
    }

    func select(_ d: Date) {
        selected = d
        if !cal.isDate(d, equalTo: month, toGranularity: .month) { month = monthStart(d) }
        reload()
    }
}

// MARK: - Views

extension EKEvent {
    var color: Color { Color(nsColor: NSColor(cgColor: calendar.cgColor) ?? .controlAccentColor) }
}

struct HoverButton: View {
    let symbol: String
    let action: () -> Void
    private let hover = State(initialValue: false)

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hover.wrappedValue ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.wrappedValue = $0 }
    }
}

struct DayCell: View {
    let day: Date
    let inMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let colors: [Color]
    let action: () -> Void
    private let hover = State(initialValue: false)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text("\(cal.component(.day, from: day))")
                    .font(.system(size: 12.5, weight: isToday || isSelected ? .semibold : .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isToday ? AnyShapeStyle(.white) : inMonth ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                    .frame(width: 28, height: 28)
                    .background {
                        if isToday {
                            Circle().fill(Color.accentColor)
                        } else if isSelected {
                            Circle().fill(Color.accentColor.opacity(0.18))
                        } else if hover.wrappedValue {
                            Circle().fill(Color.primary.opacity(0.07))
                        }
                    }
                HStack(spacing: 2.5) {
                    ForEach(Array(colors.prefix(3).enumerated()), id: \.offset) { _, c in
                        Circle().fill(c).frame(width: 4, height: 4)
                    }
                }
                .frame(height: 4)
                .opacity(inMonth ? 1 : 0.4)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.wrappedValue = $0 }
    }
}

struct EventRow: View {
    let event: EKEvent
    let day: Date

    var timeText: (String, String?) {
        if event.isAllDay { return ("all-day", nil) }
        let startsToday = cal.isDate(event.startDate, inSameDayAs: day)
        let endsToday = cal.isDate(event.endDate, inSameDayAs: day)
        let start = startsToday ? timeFormat.string(from: event.startDate) : "…"
        let end = endsToday ? timeFormat.string(from: event.endDate) : "…"
        return (start, end)
    }

    var body: some View {
        let now = Date()
        let past = event.endDate < now
        let live = event.startDate <= now && now < event.endDate && !event.isAllDay
        let (top, bottom) = timeText
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .trailing, spacing: 1) {
                Text(top).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                if let bottom { Text(bottom).font(.system(size: 11)).foregroundStyle(.tertiary) }
            }
            .monospacedDigit()
            .frame(width: 44, alignment: .trailing)
            RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.title?.isEmpty == false ? event.title! : "Untitled")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                if let loc = event.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
                    Text(loc.components(separatedBy: .newlines).first ?? loc)
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 8).fill(event.color.opacity(live ? 0.16 : 0.07)))
        .opacity(past ? 0.5 : 1)
    }
}

struct CalendarView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch store.access {
            case .granted: content
            case .denied: denied
            case .unknown: ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(monthFormat.string(from: store.month)).font(.system(size: 17, weight: .bold))
            Text(yearFormat.string(from: store.month)).font(.system(size: 17, weight: .regular)).foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 2) {
                HoverButton(symbol: "chevron.left") { store.shift(-1) }
                HoverButton(symbol: "circle.fill") { store.goToday() }
                    .scaleEffect(0.6)
                    .help("Today")
                HoverButton(symbol: "chevron.right") { store.shift(1) }
            }
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
        }
    }

    var weekdayRow: some View {
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let ordered = (0..<7).map { symbols[(cal.firstWeekday - 1 + $0) % 7] }
        return HStack(spacing: 0) {
            ForEach(Array(ordered.enumerated()), id: \.offset) { _, s in
                Text(s.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    var grid: some View {
        let days = store.gridDays
        return VStack(spacing: 2) {
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(days[(row * 7)..<(row * 7 + 7)], id: \.self) { d in
                        DayCell(day: d,
                                inMonth: cal.isDate(d, equalTo: store.month, toGranularity: .month),
                                isToday: d == store.today,
                                isSelected: d == store.selected,
                                colors: uniqueColors(store.byDay[d] ?? [])) { store.select(d) }
                    }
                }
            }
        }
    }

    func uniqueColors(_ events: [EKEvent]) -> [Color] {
        var seen = Set<String>(), out: [Color] = []
        for e in events where seen.insert(e.calendar.calendarIdentifier).inserted { out.append(e.color) }
        return out
    }

    var dayHeader: some View {
        HStack(spacing: 6) {
            Text(dayTitleFormat.string(from: store.selected))
                .font(.system(size: 12, weight: .semibold))
            if store.selected == store.today {
                Text("TODAY")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.15)))
            }
            Spacer()
        }
    }

    @ViewBuilder var eventList: some View {
        let events = store.byDay[store.selected] ?? []
        if events.isEmpty {
            Text(store.hasCalendars ? "No events" : "No calendars. Add Google in System Settings › Internet Accounts.")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
        } else {
            let rows = VStack(spacing: 4) {
                ForEach(events, id: \.calendarItemIdentifier) { EventRow(event: $0, day: store.selected) }
            }
            if events.count > 5 {
                ScrollView(.vertical, showsIndicators: false) { rows }.frame(height: 270)
            } else {
                rows
            }
        }
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 12)
            weekdayRow.padding(.bottom, 6)
            grid
            Divider().padding(.vertical, 12).opacity(0.6)
            dayHeader.padding(.bottom, 8)
            eventList
        }
    }

    var denied: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Calendar access needed").font(.system(size: 13, weight: .semibold))
            Text("Allow Mcal under Privacy & Security › Calendars.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Button("Open Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            }
            .controlSize(.small)
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover = NSPopover()
    var midnight: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        let host = NSHostingController(rootView: CalendarView(store: store))
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host
        popover.behavior = .transient
        popover.animates = true

        if let button = item.button {
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateTitle()
        NotificationCenter.default.addObserver(self, selector: #selector(dayChanged), name: .NSCalendarDayChanged, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(dayChanged), name: NSWorkspace.didWakeNotification, object: nil)
        store.requestAccess()
        // Registered once on first launch; after that the "Launch at login" menu item decides.
        if !UserDefaults.standard.bool(forKey: "loginItemSet") {
            UserDefaults.standard.set(true, forKey: "loginItemSet")
            if SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        }
    }

    func updateTitle() {
        item.button?.image = barImage(Date())
    }

    @objc func dayChanged() {
        DispatchQueue.main.async {
            self.updateTitle()
            if !self.popover.isShown { self.store.goToday() }
        }
    }

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        if service.status == .enabled { try? service.unregister() } else { try? service.register() }
    }

    @objc func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            let login = menu.addItem(withTitle: "Launch at login", action: #selector(toggleLogin), keyEquivalent: "")
            login.target = self
            login.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(withTitle: "Quit Mcal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
            return
        }
        if popover.isShown {
            popover.performClose(nil)
        } else if let button = item.button {
            store.goToday()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            NSApp.activate()
        }
    }
}

// `Mcal --bar file.png` saves the menu bar picture, magnified, on white; used to check a build.
if let i = CommandLine.arguments.firstIndex(of: "--bar"), i + 1 < CommandLine.arguments.count {
    let image = barImage(Date())
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 6), pixelsHigh: Int(image.size.height * 6),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = image.size
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.white.setFill()
    NSRect(origin: .zero, size: image.size).fill()
    image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.current = nil
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

// `Mcal --shot file.png [light|dark] [YYYY-MM-DD]` renders the calendar panel to a picture; used to check a build.
if let i = CommandLine.arguments.firstIndex(of: "--shot"), i + 1 < CommandLine.arguments.count {
    let path = CommandLine.arguments[i + 1]
    let dark = CommandLine.arguments.contains("dark")
    let store = Store()
    let sem = DispatchSemaphore(value: 0)
    store.ek.requestFullAccessToEvents { granted, _ in
        DispatchQueue.main.async {
            store.access = granted ? .granted : .denied
            let iso = DateFormatter()
            iso.dateFormat = "yyyy-MM-dd"
            if let d = CommandLine.arguments.compactMap({ iso.date(from: $0) }).first { store.select(dayStart(d)) }
            store.reload()
            sem.signal()
        }
    }
    while sem.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    print("access: \(store.access), calendars: \(store.ek.calendars(for: .event).map { "\($0.source.title)/\($0.title)" })")
    print("events today: \((store.byDay[store.today] ?? []).count), days with events in grid: \(store.byDay.count)")
    let view = CalendarView(store: store)
        .background(dark ? Color(white: 0.16) : Color(white: 0.97))
        .environment(\.colorScheme, dark ? .dark : .light)
    MainActor.assumeIsolated {
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            print("wrote \(path)")
        }
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
