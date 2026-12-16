import SwiftUI
import AppKit

let palette = ["#FF6B6B", "#F7B731", "#20BF6B", "#2D98DA", "#8854D0", "#EB3B5A", "#0FB9B1", "#FA8231"]

struct Project: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var colorHex: String
    var color: Color { Color(hex: colorHex) }
}

struct FocusSession: Identifiable, Codable {
    var id = UUID()
    var projectId: UUID
    var date: Date
    var seconds: Double
    var task: String?
}

/// What to do when you're back at the Mac and focus is waiting to be started
/// (after a break, or after sleep paused a focus session).
enum ReturnAction: String, Codable, CaseIterable, Identifiable {
    case off, remind, start
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: return "Do nothing"
        case .remind: return "Remind me"
        case .start: return "Start focus"
        }
    }
}

struct AppSettings: Codable, Equatable {
    var focusMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15
    var longBreakEvery = 4
    var eyeRuleEnabled = true
    var eyeIntervalMinutes = 20
    var eyeRestSeconds = 20
    var fullScreenBreaks = true
    var autoStartBreak = true
    var autoStartFocus = false
    var playSounds = true
    var autoStartOnWake = false
    var dailyGoal = 8
    var onReturn: ReturnAction = .remind
    /// Off-screen mode: focus keeps running while the screen is off or the Mac sleeps.
    var offScreen = false

    init() {}
    // Tolerant decoding so new settings never wipe saved data.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        focusMinutes = (try? c.decode(Int.self, forKey: .focusMinutes)) ?? d.focusMinutes
        shortBreakMinutes = (try? c.decode(Int.self, forKey: .shortBreakMinutes)) ?? d.shortBreakMinutes
        longBreakMinutes = (try? c.decode(Int.self, forKey: .longBreakMinutes)) ?? d.longBreakMinutes
        longBreakEvery = (try? c.decode(Int.self, forKey: .longBreakEvery)) ?? d.longBreakEvery
        eyeRuleEnabled = (try? c.decode(Bool.self, forKey: .eyeRuleEnabled)) ?? d.eyeRuleEnabled
        eyeIntervalMinutes = (try? c.decode(Int.self, forKey: .eyeIntervalMinutes)) ?? d.eyeIntervalMinutes
        eyeRestSeconds = (try? c.decode(Int.self, forKey: .eyeRestSeconds)) ?? d.eyeRestSeconds
        fullScreenBreaks = (try? c.decode(Bool.self, forKey: .fullScreenBreaks)) ?? d.fullScreenBreaks
        autoStartBreak = (try? c.decode(Bool.self, forKey: .autoStartBreak)) ?? d.autoStartBreak
        autoStartFocus = (try? c.decode(Bool.self, forKey: .autoStartFocus)) ?? d.autoStartFocus
        playSounds = (try? c.decode(Bool.self, forKey: .playSounds)) ?? d.playSounds
        autoStartOnWake = (try? c.decode(Bool.self, forKey: .autoStartOnWake)) ?? d.autoStartOnWake
        dailyGoal = (try? c.decode(Int.self, forKey: .dailyGoal)) ?? d.dailyGoal
        onReturn = (try? c.decode(ReturnAction.self, forKey: .onReturn)) ?? (autoStartOnWake ? .start : d.onReturn)
        offScreen = (try? c.decode(Bool.self, forKey: .offScreen)) ?? d.offScreen
    }
}

@MainActor
final class Store: ObservableObject {
    @Published var projects: [Project] = [] { didSet { save() } }
    @Published var sessions: [FocusSession] = [] { didSet { save() } }
    @Published var settings = AppSettings() { didSet { save() } }
    @Published var selectedProjectId: UUID? { didSet { save() } }
    @Published var eyeRests: [Date] = [] { didSet { save() } }

    private struct Snapshot: Codable {
        var projects: [Project]
        var sessions: [FocusSession]
        var settings: AppSettings
        var selectedProjectId: UUID?
        var eyeRests: [Date]?
    }

    private var loading = true
    private let url: URL

    init() {
        let dir = ProcessInfo.processInfo.environment["EYEPOMO_DATA_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("EyePomo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("data.json")

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let s = try? dec.decode(Snapshot.self, from: data) {
            projects = s.projects
            sessions = s.sessions
            settings = s.settings
            selectedProjectId = s.selectedProjectId
            eyeRests = s.eyeRests ?? []
        }
        if projects.isEmpty {
            projects = [Project(name: "General", colorHex: palette[3])]
        }
        if selectedProjectId == nil || project(selectedProjectId) == nil {
            selectedProjectId = projects.first?.id
        }
        loading = false
        save()
    }

    func save() {
        guard !loading else { return }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        let s = Snapshot(projects: projects, sessions: sessions, settings: settings, selectedProjectId: selectedProjectId, eyeRests: eyeRests)
        if let data = try? enc.encode(s) { try? data.write(to: url, options: .atomic) }
    }

    func project(_ id: UUID?) -> Project? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    func addProject(name: String, colorHex: String) {
        let p = Project(name: name, colorHex: colorHex)
        projects.append(p)
        selectedProjectId = p.id
    }

    func updateProject(_ id: UUID, name: String, colorHex: String) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].name = name
        projects[i].colorHex = colorHex
    }

    func deleteProject(_ id: UUID) {
        projects.removeAll { $0.id == id }
        sessions.removeAll { $0.projectId == id }
        if selectedProjectId == id { selectedProjectId = projects.first?.id }
    }

    func logSession(projectId: UUID, seconds: Double, task: String?, at date: Date = Date()) {
        let t = task?.trimmingCharacters(in: .whitespacesAndNewlines)
        sessions.append(FocusSession(projectId: projectId, date: date, seconds: seconds, task: (t?.isEmpty ?? true) ? nil : t))
    }

    func logEyeRest() { eyeRests.append(Date()) }

    var eyeRestsToday: Int { eyeRests.filter { $0 >= startOfToday }.count }

    var pomodorosToday: Int {
        let full = Double(settings.focusMinutes * 60) * 0.9
        return sessions.filter { $0.date >= startOfToday && $0.seconds >= full }.count
    }

    var weekStart: Date { Calendar.current.date(byAdding: .day, value: -6, to: startOfToday)! }

    var weekSeconds: Double { sessions.filter { $0.date >= weekStart }.reduce(0) { $0 + $1.seconds } }

    struct DayRow: Identifiable {
        let id = UUID()
        let day: Date
        let project: String
        let minutes: Double
    }

    /// Minutes per day per project for the last 7 days.
    var weekRows: [DayRow] {
        let cal = Calendar.current
        var bucket: [String: Double] = [:]
        var keys: [String: (Date, String)] = [:]
        for s in sessions where s.date >= weekStart {
            guard let p = project(s.projectId) else { continue }
            let day = cal.startOfDay(for: s.date)
            let k = "\(day.timeIntervalSince1970)|\(p.id)"
            bucket[k, default: 0] += s.seconds / 60
            keys[k] = (day, p.name)
        }
        return keys.map { k, v in DayRow(day: v.0, project: v.1, minutes: bucket[k] ?? 0) }
            .sorted { $0.day < $1.day }
    }

    private var startOfToday: Date { Calendar.current.startOfDay(for: Date()) }

    func focusSeconds(_ pid: UUID?, todayOnly: Bool) -> Double {
        sessions.filter { ($0.projectId == pid) && (!todayOnly || $0.date >= startOfToday) }
            .reduce(0) { $0 + $1.seconds }
    }

    func pomodoroCount(_ pid: UUID?, todayOnly: Bool) -> Int {
        let full = Double(settings.focusMinutes * 60) * 0.9
        return sessions.filter { $0.projectId == pid && (!todayOnly || $0.date >= startOfToday) && $0.seconds >= full }.count
    }

    var allTodaySeconds: Double {
        sessions.filter { $0.date >= startOfToday }.reduce(0) { $0 + $1.seconds }
    }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

func fmtClock(_ t: TimeInterval) -> String {
    let s = max(0, Int(t.rounded(.up)))
    return String(format: "%02d:%02d", s / 60, s % 60)
}

func fmtDuration(_ t: Double) -> String {
    let m = Int(t / 60)
    if m < 60 { return "\(m)m" }
    return "\(m / 60)h \(m % 60)m"
}
