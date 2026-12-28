import SwiftUI
import AppKit

// Plain ObservableObjects instead of @State: the Command Line Tools ship without the SwiftUI macro plugin.

final class UIState: ObservableObject {
    enum Tab: String, CaseIterable { case timer = "Timer", reports = "Reports" }
    @Published var tab: Tab = .timer
    @Published var showNew = false
    @Published var editing: Project?
    @Published var deleting: Project?
    // Reports
    @Published var range: ReportRange = .last7
    @Published var customStart = Calendar.current.date(byAdding: .day, value: -13, to: Date())!
    @Published var customEnd = Date()
    @Published var reportProject: UUID?
}

final class EditorModel: ObservableObject {
    @Published var name: String
    @Published var colorHex: String
    init(name: String, colorHex: String) { self.name = name; self.colorHex = colorHex }
}

// MARK: - Main window

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: PomodoroEngine
    @EnvironmentObject var ui: UIState

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 230, ideal: 250, max: 320)
        } detail: {
            Group {
                switch ui.tab {
                case .timer: TimerView()
                case .reports: ReportsView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $ui.tab) {
                        ForEach(UIState.Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 200)
                }
                ToolbarItem(placement: .primaryAction) {
                    SettingsLink { Label("Settings", systemImage: "gearshape") }
                }
            }
        }
        .sheet(isPresented: $ui.showNew) {
            ProjectEditor(title: "New Project", name: "", colorHex: palette.randomElement()!) { n, c in
                store.addProject(name: n, colorHex: c)
            }
        }
        .sheet(item: $ui.editing) { p in
            ProjectEditor(title: "Edit Project", name: p.name, colorHex: p.colorHex) { n, c in
                store.updateProject(p.id, name: n, colorHex: c)
            }
        }
        .confirmationDialog("Delete this project?",
                            isPresented: Binding(get: { ui.deleting != nil }, set: { if !$0 { ui.deleting = nil } }),
                            presenting: ui.deleting) { p in
            Button("Delete “\(p.name)”", role: .destructive) {
                if engine.activeProjectId == p.id { engine.reset() }
                store.deleteProject(p.id)
            }
        } message: { _ in
            Text("Its focus history will also be removed.")
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: PomodoroEngine
    @EnvironmentObject var ui: UIState

    var body: some View {
        List(selection: $store.selectedProjectId) {
            Section("Projects") {
                ForEach(store.projects) { p in
                    ProjectRow(project: p)
                        .tag(p.id)
                        .contextMenu {
                            Button("Edit…") { ui.editing = p }
                            Button("Delete…", role: .destructive) { ui.deleting = p }
                        }
                }
            }
        }
        .safeAreaInset(edge: .top) {
            TodayCard().padding(.horizontal, 10).padding(.top, 6)
        }
        .safeAreaInset(edge: .bottom) {
            Button { ui.showNew = true } label: {
                Label("New Project", systemImage: "plus.circle.fill")
                    .font(.callout.weight(.medium))
            }
            .buttonStyle(.borderless)
            .help("New Project (⌘N)")
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct TodayCard: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let done = store.pomodorosToday
        let goal = max(1, store.settings.dailyGoal)
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(Color.teal.opacity(0.18), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: min(1, Double(done) / Double(goal)))
                    .stroke(LinearGradient(colors: [.teal, .blue], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(done)").font(.system(.title3, design: .rounded).weight(.semibold))
            }
            .frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text("Today").font(.headline)
                Text(done >= goal ? "Goal reached 🎉" : "\(done) of \(goal) pomodoros")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Label(fmtDuration(store.allTodaySeconds), systemImage: "clock")
                    Label("\(store.eyeRestsToday)", systemImage: "eye")
                        .help("Eye rests completed today")
                }
                .font(.caption).foregroundStyle(.secondary)
                .labelStyle(TightLabel())
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.05)))
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}

struct ProjectRow: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: PomodoroEngine
    let project: Project
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(project.color).frame(width: 10, height: 10)
            Text(project.name).lineLimit(1)
            Spacer()
            if engine.phase == .focus && engine.activeProjectId == project.id {
                Image(systemName: engine.isRunning ? "timer" : "pause.circle")
                    .foregroundStyle(project.color)
                    .help(engine.isRunning ? "Focusing now" : "Paused")
            }
            let today = store.focusSeconds(project.id, todayOnly: true)
            if today >= 60 {
                Text(fmtDuration(today)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Timer

struct TimerView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: PomodoroEngine
    @EnvironmentObject var ui: UIState

    private var project: Project? { store.project(store.selectedProjectId) }
    private var accent: Color {
        engine.phase.isBreak ? Color(hex: "#0FB9B1") : (project?.color ?? .accentColor)
    }

    var body: some View {
        if store.projects.isEmpty {
            ContentUnavailableView {
                Label("No projects yet", systemImage: "folder.badge.plus")
            } description: {
                Text("Create a project to start your first focus session.")
            } actions: {
                Button("New Project") { ui.showNew = true }.buttonStyle(.borderedProminent)
            }
        } else {
            main
        }
    }

    private var main: some View {
        ZStack {
            RadialGradient(colors: [accent.opacity(0.16), .clear], center: .center, startRadius: 60, endRadius: 520)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.8), value: engine.phase)

            VStack(spacing: 20) {
                PhasePills(current: engine.phase, accent: accent, locked: engine.isRunning) { engine.switchTo($0) }
                header
                TextField("What are you working on?", text: $engine.currentTask)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 8).padding(.horizontal, 16)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .frame(maxWidth: 380)
                ring
                cycleDots
                controls
                HStack(spacing: 10) {
                    eyeChip
                    offScreenChip
                }
            }
            .padding(.horizontal, 32).padding(.vertical, 20)
            // Stage change: colours fade and the ring winds back instead of jumping.
            .animation(.easeInOut(duration: 0.6), value: engine.phase)
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Menu {
                ForEach(store.projects) { p in
                    Button { store.selectedProjectId = p.id } label: {
                        if p.id == store.selectedProjectId { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                    }
                }
                Divider()
                Button("New Project…") { ui.showNew = true }
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(project?.color ?? .gray).frame(width: 11, height: 11)
                    Text(project?.name ?? "Choose a project").font(.title2.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Switch project")

            Text("\(fmtDuration(store.focusSeconds(project?.id, todayOnly: true))) today · \(store.pomodoroCount(project?.id, todayOnly: true)) pomodoros")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var ring: some View {
        let p = max(0.002, engine.progress)
        return ZStack {
            Pulse(color: accent, lineWidth: 18, grow: 0.06, duration: 1.2, trigger: engine.finishCount)
            Circle().stroke(accent.opacity(0.12), lineWidth: 18)
            Circle()
                .trim(from: 0, to: p)
                .stroke(AngularGradient(colors: [accent.opacity(0.5), accent], center: .center,
                                        startAngle: .degrees(0), endAngle: .degrees(360 * p)),
                        style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: accent.opacity(0.45), radius: 10)
            // Bright tip at the leading end of the progress arc.
            Circle()
                .fill(.white)
                .frame(width: 8, height: 8)
                .shadow(color: accent, radius: 4)
                .offset(y: -145)
                .rotationEffect(.degrees(360 * p))
                .opacity(engine.isRunning ? 0.9 : 0)
                .animation(.easeInOut(duration: 0.3), value: engine.isRunning)
            VStack(spacing: 4) {
                Text(engine.phase == .idle ? "Focus" : engine.phase.title)
                    .font(.subheadline.weight(.semibold)).tracking(2).textCase(.uppercase)
                    .foregroundStyle(accent)
                Text(fmtClock(engine.displayRemaining))
                    .font(.system(size: 76, weight: .light, design: .rounded))
                    .monospacedDigit()
                Group {
                    if let end = engine.endsAt {
                        Text("Ends at \(end.formatted(date: .omitted, time: .shortened))")
                    } else if !engine.isFresh {
                        Text("Paused")
                    } else {
                        Text("\(Int(engine.displayRemaining / 60)) min session")
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(width: 290, height: 290)
        .background {
            if engine.isRunning {
                RingMotion(kind: engine.phase.isBreak ? .breathe : .orbit, color: accent)
                    .id(engine.phase.isBreak)
                    .frame(width: 330, height: 330)
            }
        }
    }

    private var cycleDots: some View {
        let every = max(1, store.settings.longBreakEvery)
        return HStack(spacing: 8) {
            ForEach(0..<every, id: \.self) { i in
                Capsule()
                    .fill(i < min(engine.cycleCount, every) ? accent : accent.opacity(0.18))
                    .frame(width: 22, height: 6)
            }
        }
        .help("Pomodoros in this cycle. A long break comes after \(every).")
    }

    private var controls: some View {
        HStack(spacing: 28) {
            Button { engine.reset() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(CircleIconStyle())
                .disabled(engine.phase == .idle)
                .help("Reset (⌘R)")
            Button { engine.toggle() } label: {
                Image(systemName: engine.isRunning ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 80, height: 80)
                    .background(Circle().fill(accent.gradient))
                    .background(Pulse(color: accent, lineWidth: 2, grow: 0.45, duration: 0.6, trigger: engine.isRunning))
                    .shadow(color: accent.opacity(0.5), radius: 12, y: 4)
            }
            .buttonStyle(PressStyle())
            .disabled(store.selectedProjectId == nil && engine.phase == .idle)
            .help(engine.isRunning ? "Pause (⌘↩)" : "Start (⌘↩)")
            Button { engine.skip() } label: { Image(systemName: "forward.end.fill") }
                .buttonStyle(CircleIconStyle())
                .disabled(!engine.canSkip)
                .help("Skip to next phase (⇧⌘S)")
        }
    }

    /// Off-screen mode: focus keeps running while the screen is off (reading, calls, paper work).
    private var offScreenChip: some View {
        let on = store.settings.offScreen
        return Button { store.settings.offScreen.toggle() } label: {
            Label("Off-screen", systemImage: on ? "display.trianglebadge.exclamationmark" : "display")
                .font(.callout.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? accent : .secondary)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(Capsule().fill(on ? accent.opacity(0.16) : Color.primary.opacity(0.05)))
                .overlay(Capsule().stroke(on ? accent.opacity(0.5) : .clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(on ? "Off-screen mode is on: focus keeps running when the screen is off"
                 : "Turn on to keep focus running when the screen is off")
    }

    private var eyeChip: some View {
        let on = store.settings.eyeRuleEnabled
        let text: String
        if engine.phase.isBreak {
            text = "Look away from the screen and rest your eyes"
        } else if !on {
            text = "Eye rest reminders are off"
        } else if let n = engine.nextEyeIn, engine.isRunning {
            text = "Eye rest in \(fmtClock(n))"
        } else {
            text = "20-20-20 eye rest every \(store.settings.eyeIntervalMinutes) min"
        }
        return Label(text, systemImage: on ? "eye" : "eye.slash")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
    }
}

/// One soft ring that flashes and fades outward when `trigger` changes; invisible otherwise.
struct Pulse<T: Equatable>: View {
    let color: Color
    let lineWidth: CGFloat
    let grow: CGFloat
    let duration: Double
    let trigger: T
    var body: some View {
        Circle()
            .stroke(color, lineWidth: lineWidth)
            .phaseAnimator([0, 1, 2], trigger: trigger) { ring, step in
                ring.opacity(step == 1 ? 0.7 : 0).scaleEffect(step == 2 ? 1 + grow : 1)
            } animation: { step in
                switch step {
                case 1: return .linear(duration: 0.05)
                case 2: return .easeOut(duration: duration)
                default: return .linear(duration: 0)
                }
            }
            .allowsHitTesting(false)
    }
}

/// Endless ring animations, run by Core Animation at 30 fps. The system's render
/// server moves the layers, so the app itself does no work per frame.
struct RingMotion: NSViewRepresentable {
    enum Kind {
        /// Thin line circling the ring while it runs: one turn every 8 s.
        case orbit
        /// Soft ring that grows and shrinks during a break: 4 s in, 4 s out.
        case breathe
        /// Filled glow on the break screen: 4 s in, 4 s out, in step with "Breathe in / out".
        case glow
    }
    let kind: Kind
    let color: Color

    func makeNSView(context: Context) -> RingMotionView { RingMotionView(kind: kind) }
    func updateNSView(_ v: RingMotionView, context: Context) { v.color = NSColor(color) }
}

final class RingMotionView: NSView {
    private let kind: RingMotion.Kind
    private let ring = CALayer()
    private var parts: [CAShapeLayer] = []
    private let fill = CAGradientLayer()
    var color: NSColor = .clear { didSet { if color != oldValue { paint() } } }

    init(kind: RingMotion.Kind) {
        self.kind = kind
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(ring)
        if kind == .glow {
            fill.type = .radial
            fill.startPoint = CGPoint(x: 0.5, y: 0.5)
            fill.endPoint = CGPoint(x: 1, y: 1)
            ring.addSublayer(fill)
            return
        }
        // The orbit's tail fades out over a row of short arcs.
        parts = (0..<(kind == .orbit ? 16 : 1)).map { _ in CAShapeLayer() }
        for p in parts {
            p.fillColor = nil
            p.lineWidth = kind == .orbit ? 1.5 : 3
            ring.addSublayer(p)
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard window != nil, bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.bounds = CGRect(origin: .zero, size: bounds.size)
        ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
        fill.frame = ring.bounds
        fill.cornerRadius = bounds.width / 2
        fill.masksToBounds = true
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let r = min(bounds.width, bounds.height) / 2 - 2
        // Clockwise on screen, whichever way up the layer is.
        let dir: CGFloat = (layer?.contentsAreFlipped() ?? false) ? 1 : -1
        let step = 2 * CGFloat.pi * (kind == .orbit ? 0.12 : 1) / CGFloat(max(1, parts.count))
        for (i, p) in parts.enumerated() {
            p.frame = ring.bounds
            let path = CGMutablePath()
            path.addArc(center: c, radius: r, startAngle: dir * step * CGFloat(i),
                        endAngle: dir * step * CGFloat(i + 1), clockwise: dir < 0)
            p.path = path
        }
        CATransaction.commit()
        ring.removeAllAnimations()
        ring.add(motion(dir), forKey: "motion")
    }

    private func motion(_ dir: CGFloat) -> CAAnimation {
        let a: CABasicAnimation
        switch kind {
        case .orbit:
            a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0
            a.toValue = dir * 2 * CGFloat.pi
            a.duration = 8
        case .breathe, .glow:
            a = CABasicAnimation(keyPath: "transform.scale")
            a.fromValue = kind == .glow ? 0.62 : 0.95
            a.toValue = 1
            a.duration = 4
            a.autoreverses = true
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // Same clock as the text: each 8 s cycle starts with 4 s in.
            a.timeOffset = Date().timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 8)
        }
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        return a
    }

    private func paint() {
        fill.colors = [color.withAlphaComponent(0.22).cgColor, color.withAlphaComponent(0.02).cgColor]
        for (i, p) in parts.enumerated() {
            let alpha = kind == .orbit ? 0.7 * CGFloat(i + 1) / CGFloat(parts.count) : 0.45
            p.strokeColor = color.withAlphaComponent(alpha).cgColor
        }
    }
}

struct PhasePills: View {
    let current: Phase
    let accent: Color
    /// While the timer runs the tabs only show the stage; pause to switch.
    let locked: Bool
    let select: (Phase) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach([Phase.focus, .shortBreak, .longBreak], id: \.self) { p in
                let on = current == p || (current == .idle && p == .focus)
                Button { if !locked { select(p) } } label: {
                    Text(p.title)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Capsule().fill(on ? accent.opacity(0.18) : Color.clear))
                        .foregroundStyle(on ? accent : .secondary)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(on ? "Current stage" : locked ? "Pause the timer to switch stage" : "Switch to \(p.title.lowercased()) (doesn't start it)")
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(enabled ? 1 : 0.4)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct CircleIconStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 48, height: 48)
            .background(Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.16 : 0.08)))
            .contentShape(Circle())
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .opacity(enabled ? 1 : 0.35)
    }
}

// MARK: - Project editor

struct ProjectEditor: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @StateObject private var m: EditorModel
    let onSave: (String, String) -> Void

    init(title: String, name: String, colorHex: String, onSave: @escaping (String, String) -> Void) {
        self.title = title
        self.onSave = onSave
        _m = StateObject(wrappedValue: EditorModel(name: name, colorHex: colorHex))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            TextField("Project name", text: $m.name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
            HStack(spacing: 10) {
                ForEach(palette, id: \.self) { hex in
                    Circle().fill(Color(hex: hex))
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(Color.primary, lineWidth: hex == m.colorHex ? 2.5 : 0).padding(-3))
                        .onTapGesture { m.colorHex = hex }
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(m.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }

    private func save() {
        let n = m.name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return }
        onSave(n, m.colorHex)
        dismiss()
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Form {
            Section("Pomodoro") {
                Stepper("Focus: \(store.settings.focusMinutes) min", value: $store.settings.focusMinutes, in: 1...120)
                Stepper("Short break: \(store.settings.shortBreakMinutes) min", value: $store.settings.shortBreakMinutes, in: 1...30)
                Stepper("Long break: \(store.settings.longBreakMinutes) min", value: $store.settings.longBreakMinutes, in: 1...60)
                Stepper("Long break after \(store.settings.longBreakEvery) pomodoros", value: $store.settings.longBreakEvery, in: 2...8)
                Stepper("Daily goal: \(store.settings.dailyGoal) pomodoros", value: $store.settings.dailyGoal, in: 1...24)
            }
            Section("Eye care") {
                Toggle("20-20-20 eye rest during focus", isOn: $store.settings.eyeRuleEnabled)
                Stepper("Every \(store.settings.eyeIntervalMinutes) min", value: $store.settings.eyeIntervalMinutes, in: 5...60, step: 5)
                    .disabled(!store.settings.eyeRuleEnabled)
                Stepper("Rest for \(store.settings.eyeRestSeconds) s", value: $store.settings.eyeRestSeconds, in: 10...120, step: 5)
                    .disabled(!store.settings.eyeRuleEnabled)
                Toggle("Full-screen break with eye exercises", isOn: $store.settings.fullScreenBreaks)
            }
            Section("Behaviour") {
                Toggle("Start breaks automatically", isOn: $store.settings.autoStartBreak)
                Toggle("Start next focus automatically", isOn: $store.settings.autoStartFocus)
                Picker("When I'm back at the Mac and focus isn't running", selection: $store.settings.onReturn) {
                    ForEach(ReturnAction.allCases) { Text($0.label).tag($0) }
                }
                Text("After a break, after sleep paused focus, or when the timer isn't started and you come back after 2+ min away. “Remind me” shows the Ready screen again every 3 min while you're using the Mac. After a break, focus continues with the same project.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Off-screen mode: keep focus running when the screen is off", isOn: $store.settings.offScreen)
                Toggle("Play sounds", isOn: $store.settings.playSounds)
            }
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 680)
    }
}

// MARK: - Menu bar

struct MenuContent: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: PomodoroEngine
    @EnvironmentObject var ui: UIState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(engine.phase == .idle ? "Ready to focus" : "\(engine.phase.title): \(fmtClock(engine.remaining))")
        if !engine.currentTask.isEmpty, engine.phase == .focus { Text("“\(engine.currentTask)”") }
        Text("Today: \(store.pomodorosToday) pomodoros · \(fmtDuration(store.allTodaySeconds))")
        Divider()
        Button(engine.isRunning ? "Pause" : (engine.isFresh ? "Start" : "Resume")) { engine.toggle() }
            .disabled(store.selectedProjectId == nil && engine.phase == .idle)
        Button("Skip") { engine.skip() }.disabled(!engine.canSkip)
        Toggle("Off-screen Mode", isOn: $store.settings.offScreen)
        Button("Reset") { engine.reset() }.disabled(engine.phase == .idle)
        Divider()
        Picker("Project", selection: $store.selectedProjectId) {
            ForEach(store.projects) { p in Text(p.name).tag(Optional(p.id)) }
        }
        Divider()
        Button("Open EyePomo") { open(.timer) }
        Button("Reports…") { open(.reports) }
        SettingsLink { Text("Settings…") }
        Divider()
        Button("Quit EyePomo") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private func open(_ tab: UIState.Tab) {
        ui.tab = tab
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }
}

// MARK: - Rest overlay

struct BlurView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .fullScreenUI
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct RestOverlayView: View {
    @ObservedObject var engine: PomodoroEngine
    let kind: OverlayKind

    private var tipIndex: Int {
        if kind == .eyeRest { return 0 }
        return Int((engine.total - engine.remaining) / 20) % eyeTips.count
    }
    private var fraction: Double {
        if kind == .eyeRest {
            return Double(engine.eyeRestRemaining) / Double(max(1, engine.settings.eyeRestSeconds))
        }
        return engine.total > 0 ? engine.remaining / engine.total : 0
    }

    var body: some View {
        let tip = eyeTips[tipIndex]
        ZStack {
            BlurView()
            LinearGradient(colors: [Color(hex: "#0B3D3A").opacity(0.82), Color(hex: "#0A1A2F").opacity(0.92)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 30) {
                Text(kind == .eyeRest ? "20-20-20 Eye Rest" : engine.phase.title)
                    .font(.headline).tracking(4).textCase(.uppercase).opacity(0.7)

                ZStack {
                    RingMotion(kind: .glow, color: .white)
                    Circle().stroke(Color.white.opacity(0.12), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        // Steps are big only in the short eye rest; a break moves too little to need smoothing.
                        .animation(kind == .eyeRest ? .linear(duration: 0.3) : nil, value: fraction)
                    VStack(spacing: 6) {
                        Text(kind == .eyeRest ? "\(engine.eyeRestRemaining)" : fmtClock(engine.remaining))
                            .font(.system(size: 72, weight: .ultraLight, design: .rounded))
                            .monospacedDigit()
                        TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: 4)) { ctx in
                            let t = ctx.date.timeIntervalSinceReferenceDate + 0.05
                            Text(t.truncatingRemainder(dividingBy: 8) < 4 ? "Breathe in" : "Breathe out")
                                .font(.callout).opacity(0.65)
                        }
                    }
                }
                .frame(width: 300, height: 300)

                VStack(spacing: 10) {
                    Image(systemName: tip.icon).font(.system(size: 30, weight: .light))
                    Text(tip.title).font(.system(size: 30, weight: .semibold, design: .rounded))
                    Text(tip.detail).font(.title3).multilineTextAlignment(.center).opacity(0.8)
                        .frame(maxWidth: 560)
                }
                .id(tipIndex)
                .transition(.opacity)
                .animation(.easeInOut(duration: 0.6), value: tipIndex)

                if kind == .breakTime {
                    HStack(spacing: 6) {
                        ForEach(0..<eyeTips.count, id: \.self) { i in
                            Circle().fill(Color.white.opacity(i == tipIndex ? 0.9 : 0.25)).frame(width: 6, height: 6)
                        }
                    }
                }

                HStack(spacing: 14) {
                    if kind == .breakTime {
                        Button("+1 min") { engine.extendBreak(60) }
                        Button("Skip break") { engine.skip() }.keyboardShortcut(.cancelAction)
                    } else {
                        Button("Skip") { engine.skipEyeRest() }.keyboardShortcut(.cancelAction)
                    }
                }
                .controlSize(.large)
                .buttonStyle(.bordered)
                .tint(.white)
                Text("Press Esc to skip").font(.caption).opacity(0.45)
            }
            .foregroundStyle(.white)
            .padding(40)
        }
        .ignoresSafeArea()
    }
}

// MARK: - "Which project?" popup when starting from scratch

struct ProjectPromptView: View {
    @ObservedObject var engine: PomodoroEngine
    @ObservedObject var store: Store
    let started: Bool

    private var current: Project? { store.project(store.selectedProjectId) }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 4) {
                Text(started ? "Focus started" : "Which project is this for?")
                    .font(.title2.weight(.semibold))
                Text(started ? "Logging to \(current?.name ?? "no project"). Wrong one? Pick the right project."
                             : "\(engine.settings.focusMinutes) min focus. Press its number or click it.")
                    .font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(store.projects.enumerated()), id: \.element.id) { i, p in
                        row(p, number: i + 1)
                    }
                }
            }
            .frame(maxHeight: 340)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(started ? "Close" : "Cancel") { engine.cancelProjectPrompt() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if let c = current {
                    Button(started ? "Keep \(c.name)" : "Start \(c.name)") { engine.confirmProject(c.id) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)
        }
        .padding(.horizontal, 22).padding(.top, 26).padding(.bottom, 18)
        .frame(width: 380)
    }

    private func row(_ p: Project, number: Int) -> some View {
        let on = p.id == store.selectedProjectId
        let button = Button { engine.confirmProject(p.id) } label: {
            HStack(spacing: 10) {
                Circle().fill(p.color).frame(width: 11, height: 11)
                Text(p.name).font(.body.weight(on ? .semibold : .regular))
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(p.color) }
                if number <= 9 { Text("\(number)").font(.caption.monospacedDigit()).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 8).fill(on ? p.color.opacity(0.18) : Color.primary.opacity(0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        return Group {
            if number <= 9 {
                button.keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [])
            } else {
                button
            }
        }
    }
}

// MARK: - "Ready to work?" screen shown when a break ends

struct ReadyOverlayView: View {
    @ObservedObject var engine: PomodoroEngine

    @ObservedObject var store: Store
    /// A fresh focus counts toward the selected project; a paused one keeps its own.
    private var projectName: String? {
        store.project(engine.isFresh ? store.selectedProjectId : engine.activeProjectId)?.name
    }

    var body: some View {
        ZStack {
            BlurView()
            LinearGradient(colors: [Color(hex: "#3A2A0B").opacity(0.80), Color(hex: "#0A1A2F").opacity(0.92)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 28) {
                Text(engine.continuing ? "Break's over" : "Welcome back")
                    .font(.headline).tracking(4).textCase(.uppercase).opacity(0.7)
                Image(systemName: "sunrise.fill")
                    .font(.system(size: 64, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                Text(engine.continuing || !engine.isFresh ? "Ready to get back to work?" : "Ready to focus?")
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                VStack(spacing: 6) {
                    if engine.isFresh && store.projects.count > 1 {
                        Menu {
                            ForEach(store.projects) { p in
                                Button { store.selectedProjectId = p.id } label: {
                                    if p.id == store.selectedProjectId { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(projectName ?? "Choose a project").font(.title3.weight(.medium))
                                Image(systemName: "chevron.down").font(.caption.weight(.bold)).opacity(0.7)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.12)))
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .help("The project this focus session counts toward")
                    } else if let name = projectName {
                        Text(name).font(.title3.weight(.medium))
                    }
                    if !engine.currentTask.isEmpty {
                        Text(engine.currentTask).font(.title3).opacity(0.8)
                    }
                    Text(engine.isFresh ? "Next: \(engine.settings.focusMinutes) min focus"
                                        : "\(fmtClock(engine.remaining)) of focus left").font(.callout).opacity(0.6)
                }
                HStack(spacing: 14) {
                    Button(engine.isFresh ? "Start focus" : "Resume focus") { engine.start() }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                    if engine.isFresh {
                        Button("\(engine.settings.shortBreakMinutes) more min") { engine.moreBreak() }
                            .buttonStyle(.bordered)
                    }
                    Button("Not now") { engine.dismissReady() }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.bordered)
                }
                .controlSize(.large)
                .tint(.white)
                Text("Press Return to start · Esc to close").font(.caption).opacity(0.45)
            }
            .foregroundStyle(.white)
            .padding(40)
        }
        .ignoresSafeArea()
    }
}
