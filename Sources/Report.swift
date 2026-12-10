import SwiftUI
import AppKit
import Charts
import UniformTypeIdentifiers

enum ReportRange: String, CaseIterable, Identifiable {
    case today = "Today", week = "This Week", last7 = "Last 7 Days", month = "This Month"
    case last30 = "Last 30 Days", year = "This Year", all = "All Time", custom = "Custom Range"
    var id: String { rawValue }
}

struct ReportData {
    struct ProjectLine: Identifiable { let id: UUID; let name: String; let color: Color; let seconds: Double; let sessions: Int; let pomodoros: Int }
    struct TaskLine: Identifiable { let id = UUID(); let task: String; let project: String; let color: Color; let seconds: Double; let sessions: Int }
    struct Bucket: Identifiable { let id = UUID(); let date: Date; let project: String; let minutes: Double }
    struct SessionLine: Identifiable { let id: UUID; let start: Date; let end: Date; let project: String; let color: Color; let task: String; let seconds: Double }

    let rangeTitle: String
    let projectFilter: String?
    let start: Date
    let end: Date
    let generated = Date()
    let totalSeconds: Double
    let sessionCount: Int
    let pomodoros: Int
    let activeDays: Int
    let dayCount: Int
    let bestDay: (date: Date, seconds: Double)?
    let longestSession: Double
    let eyeRests: Int
    let peakHour: Int?
    let projects: [ProjectLine]
    let tasks: [TaskLine]
    let buckets: [Bucket]
    let unit: Calendar.Component
    let axisStart: Date
    let sessions: [SessionLine]

    var avgPerActiveDay: Double { activeDays > 0 ? totalSeconds / Double(activeDays) : 0 }
    var periodText: String {
        let last = Calendar.current.date(byAdding: .second, value: -1, to: end)!
        let f = Date.FormatStyle().day().month(.abbreviated).year()
        return "\(start.formatted(f)) – \(last.formatted(f))"
    }
    var subtitle: String { "\(rangeTitle) · \(periodText)" + (projectFilter.map { " · \($0)" } ?? "") }
    var peakHourText: String {
        guard let h = peakHour else { return "–" }
        let f = Date.FormatStyle().hour()
        let d0 = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date())!
        let d1 = Calendar.current.date(byAdding: .hour, value: 1, to: d0)!
        return "\(d0.formatted(f))–\(d1.formatted(f))"
    }
    var chartInHours: Bool { (buckets.map(\.minutes).max() ?? 0) > 180 }
    var colorDomain: [String] { projects.map(\.name) }
    var colorRange: [Color] { projects.map(\.color) }
}

@MainActor
func buildReport(store: Store, range: ReportRange, customStart: Date, customEnd: Date, projectId: UUID?) -> ReportData {
    let cal = Calendar.current
    let now = Date()
    let today = cal.startOfDay(for: now)
    let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
    var start = today, end = tomorrow
    switch range {
    case .today: break
    case .week: let i = cal.dateInterval(of: .weekOfYear, for: now)!; start = i.start; end = i.end
    case .last7: start = cal.date(byAdding: .day, value: -6, to: today)!
    case .month: let i = cal.dateInterval(of: .month, for: now)!; start = i.start; end = i.end
    case .last30: start = cal.date(byAdding: .day, value: -29, to: today)!
    case .year: let i = cal.dateInterval(of: .year, for: now)!; start = i.start; end = i.end
    case .all: start = cal.startOfDay(for: store.sessions.map(\.date).min() ?? today)
    case .custom:
        start = cal.startOfDay(for: min(customStart, customEnd))
        end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: max(customStart, customEnd)))!
    }

    let list = store.sessions.filter {
        $0.date >= start && $0.date < end && (projectId == nil || $0.projectId == projectId) && store.project($0.projectId) != nil
    }
    let full = Double(store.settings.focusMinutes * 60) * 0.9
    let total = list.reduce(0) { $0 + $1.seconds }

    var perDay: [Date: Double] = [:]
    var hours: [Int: Double] = [:]
    for s in list {
        perDay[cal.startOfDay(for: s.date), default: 0] += s.seconds
        hours[cal.component(.hour, from: s.date.addingTimeInterval(-s.seconds)), default: 0] += s.seconds
    }
    let best = perDay.max { $0.value < $1.value }.map { (date: $0.key, seconds: $0.value) }
    let dayCount = max(1, cal.dateComponents([.day], from: start, to: min(end, tomorrow)).day ?? 1)

    let projects: [ReportData.ProjectLine] = Dictionary(grouping: list, by: \.projectId).compactMap { pid, ss in
        guard let p = store.project(pid) else { return nil }
        return .init(id: pid, name: p.name, color: p.color, seconds: ss.reduce(0) { $0 + $1.seconds },
                     sessions: ss.count, pomodoros: ss.filter { $0.seconds >= full }.count)
    }.sorted { $0.seconds > $1.seconds }

    let tasks: [ReportData.TaskLine] = Dictionary(grouping: list.filter { $0.task != nil },
                                                  by: { "\($0.projectId)|\($0.task!.lowercased())" })
        .compactMap { _, ss in
            guard let f = ss.first, let p = store.project(f.projectId) else { return nil }
            return .init(task: f.task!, project: p.name, color: p.color, seconds: ss.reduce(0) { $0 + $1.seconds }, sessions: ss.count)
        }.sorted { $0.seconds > $1.seconds }

    let span = cal.dateComponents([.day], from: start, to: end).day ?? 1
    let unit: Calendar.Component = span <= 45 ? .day : (span <= 210 ? .weekOfYear : .month)
    var b: [String: (Date, String, Double)] = [:]
    for s in list {
        guard let p = store.project(s.projectId) else { continue }
        let d = cal.dateInterval(of: unit, for: s.date)!.start
        let k = "\(d.timeIntervalSince1970)|\(p.id)"
        b[k, default: (d, p.name, 0)].2 += s.seconds / 60
    }
    let buckets = b.values.map { ReportData.Bucket(date: $0.0, project: $0.1, minutes: $0.2) }.sorted { $0.date < $1.date }

    let sessions: [ReportData.SessionLine] = list.sorted { $0.date > $1.date }.compactMap { s in
        guard let p = store.project(s.projectId) else { return nil }
        return .init(id: s.id, start: s.date.addingTimeInterval(-s.seconds), end: s.date, project: p.name,
                     color: p.color, task: s.task ?? "", seconds: s.seconds)
    }

    return ReportData(
        rangeTitle: range.rawValue,
        projectFilter: store.project(projectId)?.name,
        start: start, end: end,
        totalSeconds: total,
        sessionCount: list.count,
        pomodoros: list.filter { $0.seconds >= full }.count,
        activeDays: perDay.count,
        dayCount: dayCount,
        bestDay: best,
        longestSession: list.map(\.seconds).max() ?? 0,
        eyeRests: store.eyeRests.filter { $0 >= start && $0 < end }.count,
        peakHour: hours.max { $0.value < $1.value }?.key,
        projects: projects, tasks: tasks, buckets: buckets, unit: unit,
        axisStart: cal.dateInterval(of: unit, for: start)!.start,
        sessions: sessions)
}

// MARK: - Report building blocks (shared by the app and the PDF)

private func rf(_ pdf: Bool, _ w: Font.Weight = .regular) -> Font { .system(size: pdf ? 8.5 : 12.5, weight: w) }

struct ReportCard<Content: View>: View {
    let title: String
    let pdf: Bool
    let content: Content
    init(_ title: String, pdf: Bool, @ViewBuilder content: () -> Content) {
        self.title = title; self.pdf = pdf; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: pdf ? 8 : 12) {
            Text(title).font(pdf ? .system(size: 11, weight: .semibold) : .headline)
            content
        }
        .padding(pdf ? 12 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: pdf ? 8 : 12).fill(pdf ? Color.white : Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: pdf ? 8 : 12).stroke(Color.primary.opacity(pdf ? 0.12 : 0.06)))
    }
}

struct ReportHeading: View {
    let d: ReportData
    let pdf: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Focus Report").font(.system(size: pdf ? 22 : 28, weight: .bold, design: .rounded))
            Text(d.subtitle).font(pdf ? .system(size: 10) : .callout).foregroundStyle(.secondary)
        }
    }
}

struct MetricTile: View {
    let icon: String, title: String, value: String, sub: String?
    let pdf: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: pdf ? 3 : 5) {
            Label(title, systemImage: icon).font(pdf ? .system(size: 8) : .caption).foregroundStyle(.secondary)
            Text(value).font(.system(size: pdf ? 15 : 22, weight: .semibold, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(sub ?? " ").font(pdf ? .system(size: 7.5) : .caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(pdf ? 9 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: pdf ? 7 : 10).fill(Color.primary.opacity(pdf ? 0.035 : 0.05)))
    }
}

struct SummaryGrid: View {
    let d: ReportData
    let pdf: Bool
    var body: some View {
        let f = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated)
        let sp: CGFloat = pdf ? 8 : 12
        VStack(spacing: sp) {
            HStack(spacing: sp) {
                MetricTile(icon: "clock", title: "Total focus", value: fmtDuration(d.totalSeconds), sub: "\(d.sessionCount) sessions", pdf: pdf)
                MetricTile(icon: "checkmark.circle", title: "Pomodoros", value: "\(d.pomodoros)", sub: "full-length sessions", pdf: pdf)
                MetricTile(icon: "calendar", title: "Active days", value: "\(d.activeDays) / \(d.dayCount)", sub: "days with focus", pdf: pdf)
                MetricTile(icon: "chart.line.uptrend.xyaxis", title: "Daily average", value: fmtDuration(d.avgPerActiveDay), sub: "per active day", pdf: pdf)
            }
            HStack(spacing: sp) {
                MetricTile(icon: "trophy", title: "Best day", value: d.bestDay.map { fmtDuration($0.seconds) } ?? "–",
                           sub: d.bestDay?.date.formatted(f), pdf: pdf)
                MetricTile(icon: "timer", title: "Longest session", value: fmtDuration(d.longestSession), sub: nil, pdf: pdf)
                MetricTile(icon: "sunrise", title: "Peak hour", value: d.peakHourText, sub: "most focus starts", pdf: pdf)
                MetricTile(icon: "eye", title: "Eye rests", value: "\(d.eyeRests)", sub: "20-20-20 breaks done", pdf: pdf)
            }
        }
    }
}

struct TrendChart: View {
    let d: ReportData
    let pdf: Bool
    var body: some View {
        let hrs = d.chartInHours
        Chart(d.buckets) { b in
            BarMark(x: .value("Date", b.date, unit: d.unit),
                    y: .value(hrs ? "Hours" : "Minutes", hrs ? b.minutes / 60 : b.minutes))
                .foregroundStyle(by: .value("Project", b.project))
                .cornerRadius(3)
        }
        .chartForegroundStyleScale(domain: d.colorDomain, range: d.colorRange)
        .chartXScale(domain: d.axisStart...d.end)
        .chartYAxisLabel(hrs ? "hours" : "minutes")
        .chartLegend(position: .bottom, alignment: .leading)
        .font(pdf ? .system(size: 7.5) : .caption)
    }
}

// Table rows

struct ShareBar: View {
    let share: Double, color: Color, width: CGFloat
    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color.primary.opacity(0.1)).frame(width: width, height: 5)
            Capsule().fill(color).frame(width: max(3, width * share), height: 5)
        }
    }
}

struct ProjectHeaderRow: View {
    let pdf: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text("Project").frame(maxWidth: .infinity, alignment: .leading)
            Text("Share").frame(width: pdf ? 120 : 170, alignment: .leading)
            Text("Time").frame(width: pdf ? 56 : 74, alignment: .trailing)
            Text("Sessions").frame(width: pdf ? 48 : 64, alignment: .trailing)
            Text("Pomodoros").frame(width: pdf ? 56 : 76, alignment: .trailing)
        }
        .font(rf(pdf, .semibold)).foregroundStyle(.secondary)
        .padding(.vertical, pdf ? 3 : 4).padding(.horizontal, 6)
    }
}

struct ProjectLineRow: View {
    let l: ReportData.ProjectLine
    let total: Double
    let pdf: Bool
    var body: some View {
        let share = total > 0 ? l.seconds / total : 0
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(l.color).frame(width: pdf ? 6 : 8, height: pdf ? 6 : 8)
                Text(l.name).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ShareBar(share: share, color: l.color, width: pdf ? 80 : 120)
                Text("\(Int((share * 100).rounded()))%").foregroundStyle(.secondary)
            }
            .frame(width: pdf ? 120 : 170, alignment: .leading)
            Text(fmtDuration(l.seconds)).frame(width: pdf ? 56 : 74, alignment: .trailing)
            Text("\(l.sessions)").frame(width: pdf ? 48 : 64, alignment: .trailing)
            Text("\(l.pomodoros)").frame(width: pdf ? 56 : 76, alignment: .trailing)
        }
        .font(rf(pdf)).monospacedDigit()
        .padding(.vertical, pdf ? 3 : 5).padding(.horizontal, 6)
    }
}

struct TaskHeaderRow: View {
    let pdf: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text("Task").frame(maxWidth: .infinity, alignment: .leading)
            Text("Project").frame(width: pdf ? 120 : 160, alignment: .leading)
            Text("Time").frame(width: pdf ? 56 : 74, alignment: .trailing)
            Text("Sessions").frame(width: pdf ? 48 : 64, alignment: .trailing)
        }
        .font(rf(pdf, .semibold)).foregroundStyle(.secondary)
        .padding(.vertical, pdf ? 3 : 4).padding(.horizontal, 6)
    }
}

struct TaskLineRow: View {
    let l: ReportData.TaskLine
    let pdf: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text(l.task).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Circle().fill(l.color).frame(width: pdf ? 6 : 8, height: pdf ? 6 : 8)
                Text(l.project).lineLimit(1)
            }
            .frame(width: pdf ? 120 : 160, alignment: .leading)
            Text(fmtDuration(l.seconds)).frame(width: pdf ? 56 : 74, alignment: .trailing)
            Text("\(l.sessions)").frame(width: pdf ? 48 : 64, alignment: .trailing)
        }
        .font(rf(pdf)).monospacedDigit()
        .padding(.vertical, pdf ? 3 : 5).padding(.horizontal, 6)
    }
}

struct SessionHeaderRow: View {
    let pdf: Bool
    var body: some View {
        HStack(spacing: 8) {
            Text("Date").frame(width: pdf ? 78 : 100, alignment: .leading)
            Text("Time").frame(width: pdf ? 104 : 130, alignment: .leading)
            Text("Project").frame(width: pdf ? 104 : 150, alignment: .leading)
            Text("Task").frame(maxWidth: .infinity, alignment: .leading)
            Text("Duration").frame(width: pdf ? 50 : 70, alignment: .trailing)
        }
        .font(rf(pdf, .semibold)).foregroundStyle(.secondary)
        .padding(.vertical, pdf ? 3 : 4).padding(.horizontal, 6)
    }
}

struct SessionLineRow: View {
    let l: ReportData.SessionLine
    let pdf: Bool
    var body: some View {
        let tf = Date.FormatStyle().hour().minute()
        HStack(spacing: 8) {
            Text(l.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                .frame(width: pdf ? 78 : 100, alignment: .leading)
            Text("\(l.start.formatted(tf))–\(l.end.formatted(tf))").foregroundStyle(.secondary)
                .lineLimit(1).fixedSize()
                .frame(width: pdf ? 104 : 130, alignment: .leading)
            HStack(spacing: 6) {
                Circle().fill(l.color).frame(width: pdf ? 6 : 8, height: pdf ? 6 : 8)
                Text(l.project).lineLimit(1)
            }
            .frame(width: pdf ? 104 : 150, alignment: .leading)
            Text(l.task.isEmpty ? "—" : l.task).lineLimit(1)
                .foregroundStyle(l.task.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(fmtDuration(l.seconds)).frame(width: pdf ? 50 : 70, alignment: .trailing)
        }
        .font(rf(pdf)).monospacedDigit()
        .padding(.vertical, pdf ? 3 : 5).padding(.horizontal, 6)
    }
}

/// Zebra striping for table rows.
struct Striped: ViewModifier {
    let index: Int
    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: 4).fill(index % 2 == 1 ? Color.primary.opacity(0.035) : Color.clear))
    }
}

// MARK: - Reports tab

struct ReportsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ui: UIState

    var body: some View {
        let d = buildReport(store: store, range: ui.range, customStart: ui.customStart, customEnd: ui.customEnd, projectId: ui.reportProject)
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Period", selection: $ui.range) {
                    ForEach(ReportRange.allCases) { r in
                        Text(r.rawValue).tag(r)
                        if r == .all { Divider() }
                    }
                }
                .fixedSize()
                if ui.range == .custom {
                    DatePicker("From", selection: $ui.customStart, displayedComponents: .date).fixedSize()
                    DatePicker("To", selection: $ui.customEnd, displayedComponents: .date).fixedSize()
                }
                Picker("Project", selection: $ui.reportProject) {
                    Text("All projects").tag(UUID?.none)
                    Divider()
                    ForEach(store.projects) { p in Text(p.name).tag(Optional(p.id)) }
                }
                .fixedSize()
                Spacer()
                Button { ReportExporter.exportCSV(d) } label: { Label("CSV", systemImage: "tablecells") }
                    .disabled(d.sessionCount == 0)
                    .help("Export sessions as a spreadsheet (CSV)")
                Button { ReportExporter.exportPDF(d) } label: { Label("Export PDF", systemImage: "arrow.down.doc") }
                    .buttonStyle(.borderedProminent)
                    .disabled(d.sessionCount == 0)
                    .keyboardShortcut("e")
                    .help("Export this report as a PDF (⌘E)")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ReportHeading(d: d, pdf: false)
                    if d.sessionCount == 0 {
                        ContentUnavailableView("No focus sessions in this period", systemImage: "chart.bar.xaxis",
                                               description: Text("Finish a focus session (at least 1 minute) and it will show up here."))
                            .frame(minHeight: 320)
                    } else {
                        SummaryGrid(d: d, pdf: false)
                        ReportCard("Focus over time", pdf: false) { TrendChart(d: d, pdf: false).frame(height: 230) }
                        ReportCard("Projects", pdf: false) {
                            VStack(spacing: 0) {
                                ProjectHeaderRow(pdf: false)
                                ForEach(Array(d.projects.enumerated()), id: \.element.id) { i, l in
                                    ProjectLineRow(l: l, total: d.totalSeconds, pdf: false).modifier(Striped(index: i))
                                }
                            }
                        }
                        if !d.tasks.isEmpty {
                            ReportCard("Tasks", pdf: false) {
                                VStack(spacing: 0) {
                                    TaskHeaderRow(pdf: false)
                                    ForEach(Array(d.tasks.prefix(50).enumerated()), id: \.element.id) { i, l in
                                        TaskLineRow(l: l, pdf: false).modifier(Striped(index: i))
                                    }
                                }
                            }
                        }
                        ReportCard("Sessions (\(d.sessionCount))", pdf: false) {
                            VStack(spacing: 0) {
                                SessionHeaderRow(pdf: false)
                                ForEach(Array(d.sessions.prefix(300).enumerated()), id: \.element.id) { i, l in
                                    SessionLineRow(l: l, pdf: false).modifier(Striped(index: i))
                                }
                                if d.sessionCount > 300 {
                                    Text("Showing the latest 300. The PDF and CSV include all \(d.sessionCount).")
                                        .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
                                }
                            }
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Export

@MainActor
enum ReportExporter {
    static let pageSize = CGSize(width: 595, height: 842) // A4 in points

    private static func fileName(_ d: ReportData, ext: String) -> String {
        let day = Date().formatted(.iso8601.year().month().day())
        return "EyePomo Report - \(d.rangeTitle) - \(day).\(ext)"
    }

    static func exportPDF(_ d: ReportData) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = fileName(d, ext: "pdf")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try writePDF(d, to: url)
            NSWorkspace.shared.open(url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    static func exportCSV(_ d: ReportData) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = fileName(d, ext: "csv")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let df = Date.FormatStyle().year().month(.twoDigits).day(.twoDigits)
        let tf = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        var out = "Date,Start,End,Project,Task,Minutes\n"
        for s in d.sessions.reversed() {
            out += [s.start.formatted(df), s.start.formatted(tf), s.end.formatted(tf), q(s.project), q(s.task),
                    String(format: "%.1f", s.seconds / 60)].joined(separator: ",") + "\n"
        }
        do { try out.write(to: url, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).runModal() }
    }

    // PDF pagination: page 1 is the overview; the rest are table rows.
    private enum Row {
        case header(String, kind: Int)   // kind 0 projects, 1 tasks, 2 sessions
        case project(ReportData.ProjectLine, Int)
        case task(ReportData.TaskLine, Int)
        case session(ReportData.SessionLine, Int)
        var cost: Int { if case .header = self { return 3 } else { return 1 } }
    }

    static func writePDF(_ d: ReportData, to url: URL) throws {
        let firstProjects = 8
        var rows: [Row] = []
        if d.projects.count > firstProjects {
            rows.append(.header("Projects (continued)", kind: 0))
            for (i, p) in d.projects.dropFirst(firstProjects).enumerated() { rows.append(.project(p, i)) }
        }
        if !d.tasks.isEmpty {
            rows.append(.header("Tasks", kind: 1))
            for (i, t) in d.tasks.enumerated() { rows.append(.task(t, i)) }
        }
        rows.append(.header("Session log (\(d.sessionCount))", kind: 2))
        for (i, s) in d.sessions.enumerated() { rows.append(.session(s, i)) }

        let capacity = 44
        var chunks: [[Row]] = []
        var cur: [Row] = [], used = 0
        for r in rows {
            let need = r.cost + (r.cost > 1 ? 3 : 0) // keep a header together with a few rows
            if used + need > capacity && !cur.isEmpty { chunks.append(cur); cur = []; used = 0 }
            cur.append(r); used += r.cost
        }
        if !cur.isEmpty { chunks.append(cur) }

        var pages: [AnyView] = []
        pages.append(AnyView(
            VStack(alignment: .leading, spacing: 14) {
                ReportHeading(d: d, pdf: true)
                SummaryGrid(d: d, pdf: true)
                ReportCard("Focus over time", pdf: true) { TrendChart(d: d, pdf: true).frame(height: 190) }
                ReportCard("Projects", pdf: true) {
                    VStack(spacing: 0) {
                        ProjectHeaderRow(pdf: true)
                        ForEach(Array(d.projects.prefix(firstProjects).enumerated()), id: \.element.id) { i, l in
                            ProjectLineRow(l: l, total: d.totalSeconds, pdf: true).modifier(Striped(index: i))
                        }
                        if d.projects.count > firstProjects {
                            Text("+ \(d.projects.count - firstProjects) more on the next page")
                                .font(.system(size: 8)).foregroundStyle(.secondary).padding(.top, 4)
                        }
                    }
                }
            }
        ))
        for chunk in chunks {
            pages.append(AnyView(
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(chunk.enumerated()), id: \.offset) { _, r in
                        switch r {
                        case let .header(title, kind):
                            VStack(alignment: .leading, spacing: 4) {
                                Text(title).font(.system(size: 11, weight: .semibold)).padding(.top, 10)
                                switch kind {
                                case 0: ProjectHeaderRow(pdf: true)
                                case 1: TaskHeaderRow(pdf: true)
                                default: SessionHeaderRow(pdf: true)
                                }
                                Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 0.5)
                            }
                        case let .project(l, i): ProjectLineRow(l: l, total: d.totalSeconds, pdf: true).modifier(Striped(index: i))
                        case let .task(l, i): TaskLineRow(l: l, pdf: true).modifier(Striped(index: i))
                        case let .session(l, i): SessionLineRow(l: l, pdf: true).modifier(Striped(index: i))
                        }
                    }
                }
            ))
        }

        var box = CGRect(origin: .zero, size: pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, [kCGPDFContextTitle as String: "EyePomo Focus Report"] as CFDictionary) else {
            throw CocoaError(.fileWriteUnknown)
        }
        for (i, content) in pages.enumerated() {
            let page = PDFPage(d: d, number: i + 1, count: pages.count, content: content)
                .environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: page)
            renderer.proposedSize = ProposedViewSize(pageSize)
            renderer.render { _, draw in
                ctx.beginPDFPage(nil)
                draw(ctx)
                ctx.endPDFPage()
            }
        }
        ctx.closePDF()
    }
}

private struct PDFPage: View {
    let d: ReportData
    let number: Int
    let count: Int
    let content: AnyView
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("EyePomo · Focus Report").fontWeight(.semibold)
                Spacer()
                Text(d.subtitle)
            }
            .font(.system(size: 7.5)).foregroundStyle(.secondary)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5).padding(.vertical, 8)
            content
            Spacer(minLength: 0)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5).padding(.bottom, 6)
            HStack {
                Text("Generated \(d.generated.formatted(date: .abbreviated, time: .shortened))")
                Spacer()
                Text("Page \(number) of \(count)")
            }
            .font(.system(size: 7.5)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 36).padding(.vertical, 30)
        .frame(width: ReportExporter.pageSize.width, height: ReportExporter.pageSize.height, alignment: .top)
        .background(Color.white)
        .foregroundStyle(Color.black)
    }
}
