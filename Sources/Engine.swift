import SwiftUI
import AppKit
import Combine

enum Phase: String {
    case idle, focus, shortBreak, longBreak
    var title: String {
        switch self {
        case .idle: return "Ready"
        case .focus: return "Focus"
        case .shortBreak: return "Short Break"
        case .longBreak: return "Long Break"
        }
    }
    var isBreak: Bool { self == .shortBreak || self == .longBreak }
}

enum OverlayKind { case eyeRest, breakTime }

struct EyeTip {
    let icon: String
    let title: String
    let detail: String
}

let eyeTips: [EyeTip] = [
    EyeTip(icon: "binoculars", title: "Look far away", detail: "Find something at least 6 m (20 ft) away and let your eyes rest on it."),
    EyeTip(icon: "eye", title: "Blink slowly", detail: "Close your eyes fully, then open them. Repeat 10 times to re-wet your eyes."),
    EyeTip(icon: "hand.raised", title: "Palming", detail: "Rub your hands warm, cup them over your closed eyes and breathe slowly."),
    EyeTip(icon: "arrow.left.and.right", title: "Near and far", detail: "Focus on your thumb, then on something far away. Repeat 10 times."),
    EyeTip(icon: "arrow.clockwise", title: "Eye rolls", detail: "Slowly roll your eyes clockwise, then counter-clockwise."),
    EyeTip(icon: "figure.walk", title: "Move a little", detail: "Stand up, stretch your neck and shoulders, and drink some water."),
    EyeTip(icon: "sun.max", title: "Daylight", detail: "Look out of a window. Natural light and distance relax your eyes."),
]

@MainActor
final class PomodoroEngine: ObservableObject {
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var isRunning = false
    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var total: TimeInterval = 0
    @Published private(set) var cycleCount = 0
    @Published private(set) var activeProjectId: UUID?
    @Published private(set) var eyeRestActive = false
    @Published private(set) var eyeRestRemaining = 0
    @Published private(set) var nextEyeIn: TimeInterval?
    @Published var currentTask = ""
    /// Focus is ready but not started (a break just ended, or sleep paused it).
    /// While true, coming back to the Mac starts focus or brings up a reminder.
    @Published private(set) var awaitingStart = false
    /// This focus follows a break, so it carries on with the same project.
    /// False for a start from scratch (launch, Reset, new day), which asks for the project.
    @Published private(set) var continuing = false
    /// Counts phases that ran out on their own (drives the "done" glow).
    @Published private(set) var finishCount = 0

    let store: Store
    private let overlay = OverlayController()
    private let prompt = PromptPanelController()
    private var endDate: Date?
    private var eyeEnd: Date?
    private var nextEyeAt: TimeInterval?
    private var timer: Timer?
    private var screensAsleep = false
    /// When the screen went off or the Mac went to sleep (start of time away).
    private var sleptAt: Date?
    private var lastNudge: Date?
    private var lastActivityCheck = Date.distantPast
    private var bag = Set<AnyCancellable>()

    init(store: Store) {
        self.store = store
        // Switching project during a focus session moves that session to the new project.
        store.$selectedProjectId
            .sink { [weak self] id in
                guard let self, self.phase == .focus else { return }
                self.activeProjectId = id
            }
            .store(in: &bag)
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        let ws = NSWorkspace.shared.notificationCenter
        Publishers.Merge(ws.publisher(for: NSWorkspace.willSleepNotification),
                         ws.publisher(for: NSWorkspace.screensDidSleepNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.handleSleep() }
            .store(in: &bag)
        Publishers.Merge(ws.publisher(for: NSWorkspace.didWakeNotification),
                         ws.publisher(for: NSWorkspace.screensDidWakeNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.handleWake() }
            .store(in: &bag)
    }

    // MARK: Sleep / wake

    /// Screen off or Mac asleep.
    /// - Breaks keep running: time away is break time.
    /// - Focus pauses (time away isn't focus time), unless off-screen mode is on.
    private func handleSleep() {
        if !screensAsleep { sleptAt = Date() }
        screensAsleep = true
        endEyeRest(sound: false)
        armIdleTimer()
        guard phase == .focus, isRunning, !settings.offScreen else { return }
        pause()
        awaitingStart = true
        lastNudge = nil
    }

    private func handleWake() {
        let now = Date()
        checkNewDay(now)
        checkBreakTakenAway(now)
        screensAsleep = false
    }

    /// Away at least as long as a short break: that was the break, however much
    /// focus was left. Log the focus done and get a full new one ready, instead of
    /// running the leftover minutes and sending you on another break.
    /// Away as long as a long break also starts a new cycle.
    private func checkBreakTakenAway(_ now: Date) {
        // Off-screen mode: time away is focus, not rest.
        guard screensAsleep, let s = sleptAt, !settings.offScreen else { return }
        let away = now.timeIntervalSince(s)
        if away >= duration(.shortBreak), phase == .focus, !isRunning, !isFresh {
            let waiting = awaitingStart   // false if you paused it yourself
            let counted = focusElapsed >= total * 0.5
            logFocus(at: s)
            // A long break that was due but not fully taken comes after the next focus.
            if counted { cycleCount = min(cycleCount + 1, max(1, settings.longBreakEvery) - 1) }
            prepare(.focus)
            continuing = true
            awaitingStart = waiting
            lastNudge = nil
        }
        if away >= duration(.longBreak) { cycleCount = 0 }
    }

    private func breakAfter(cycle: Int) -> Phase {
        cycle % max(1, settings.longBreakEvery) == 0 ? .longBreak : .shortBreak
    }

    /// Away for 1+ hour into a new day: the timer starts fresh (no leftover
    /// time, cycle count back to zero). Focus done before leaving is still logged.
    private func checkNewDay(_ now: Date) {
        guard screensAsleep, let s = sleptAt, now.timeIntervalSince(s) >= 3600,
              !Calendar.current.isDate(s, inSameDayAs: now),
              phase != .idle || cycleCount > 0 else { return }
        if phase == .focus { logFocus(at: s) }
        phase = .idle   // so reset() doesn't log the focus again
        reset()
    }

    var settings: AppSettings { store.settings }
    var displayRemaining: TimeInterval { phase == .idle ? Double(settings.focusMinutes * 60) : remaining }
    var progress: Double { total > 0 ? 1 - remaining / total : 0 }
    var endsAt: Date? { isRunning ? endDate : nil }
    var isFresh: Bool { phase == .idle || (!isRunning && remaining >= total) }
    /// Skipping a focus that hasn't started would count it as done and jump to another break.
    var canSkip: Bool { phase != .idle && !(phase == .focus && isFresh) }
    private var focusElapsed: TimeInterval {
        total - (isRunning ? max(0, (endDate ?? Date()).timeIntervalSinceNow) : remaining)
    }

    private func duration(_ p: Phase) -> TimeInterval {
        switch p {
        case .idle, .focus: return Double(settings.focusMinutes * 60)
        case .shortBreak: return Double(settings.shortBreakMinutes * 60)
        case .longBreak: return Double(settings.longBreakMinutes * 60)
        }
    }

    private func prepare(_ p: Phase) {
        overlay.hide()
        prompt.hide()
        phase = p
        total = duration(p)
        remaining = total
        isRunning = false
        endDate = nil
        nextEyeIn = nil
        awaitingStart = false
        continuing = false
        if p == .focus {
            activeProjectId = store.selectedProjectId
            nextEyeAt = Double(settings.eyeIntervalMinutes * 60)
        }
    }

    // MARK: Controls

    /// `from`: when the phase really began. A phase that ran out while you were away
    /// starts the next one from that moment, so time away counts toward it.
    func start(from: Date? = nil) {
        if phase == .idle { prepare(.focus) }
        if phase == .focus && isFresh { activeProjectId = store.selectedProjectId }
        guard !isRunning else { return }
        awaitingStart = false
        if phase == .focus { overlay.hide() }   // closes the "ready to work?" screen
        let end = (from ?? Date()).addingTimeInterval(remaining)
        endDate = end
        isRunning = true
        // A break that already ended while you were away goes straight to "ready".
        if phase.isBreak && settings.fullScreenBreaks && end > Date() { showOverlay(.breakTime) }
    }

    func pause() {
        guard isRunning, let e = endDate else { return }
        remaining = max(0, e.timeIntervalSinceNow)
        endDate = nil
        isRunning = false
        if phase.isBreak { overlay.hide() }
    }

    func toggle() { isRunning ? pause() : requestStart() }

    /// A focus from scratch: the only time the project popup is shown.
    private var needsProject: Bool { phase == .idle || (phase == .focus && isFresh && !continuing) }

    /// Start or resume. Starting from scratch first asks which project it's for;
    /// after a break or a pause it carries on with the same project.
    func requestStart() {
        guard !isRunning else { return }
        if needsProject { askProject(started: false) } else { start() }
    }

    /// `started`: focus already started on its own; the popup only lets you fix the project.
    private func askProject(started: Bool) {
        guard !store.projects.isEmpty else { if !started { start() }; return }
        prompt.show { ProjectPromptView(engine: self, store: self.store, started: started) }
    }

    /// Project popup: use this project (switching mid-focus moves the session to it).
    func confirmProject(_ id: UUID) {
        prompt.hide()
        store.selectedProjectId = id
        if !isRunning { start() }
    }

    func cancelProjectPrompt() { prompt.hide() }

    /// Phase tabs: switch to a phase without starting it. Focus done so far is kept.
    func switchTo(_ p: Phase) {
        guard p != .idle, p != phase else { return }
        if phase == .focus { logFocus() }
        endEyeRest(sound: false)
        prepare(p)
    }

    func reset() {
        if phase == .focus { logFocus() }
        endEyeRest(sound: false)
        overlay.hide()
        prompt.hide()
        phase = .idle
        isRunning = false
        endDate = nil
        remaining = 0
        total = 0
        cycleCount = 0
        awaitingStart = false
        continuing = false
        activeProjectId = nil
        nextEyeAt = nil
        nextEyeIn = nil
    }

    func skip() {
        guard canSkip else { return }
        finish(natural: false, endedAt: Date())
    }

    func extendBreak(_ seconds: TimeInterval) {
        guard phase.isBreak else { return }
        total += seconds
        if let e = endDate { endDate = e.addingTimeInterval(seconds) } else { remaining += seconds }
    }

    func skipEyeRest() { endEyeRest(sound: false) }

    /// "Ready to work?" screen: take a few more minutes of break.
    func moreBreak() {
        guard phase == .focus, isFresh else { return }
        prepare(.shortBreak)
        start()
    }

    /// "Ready to work?" screen: close it and leave focus waiting to be started.
    /// Reminds again a few minutes later if focus still hasn't started.
    func dismissReady() {
        overlay.hide()
        lastNudge = Date()
    }

    private func showReady() {
        overlay.show { ReadyOverlayView(engine: self, store: store) }
    }

    // MARK: Tick

    private func tick() {
        let now = Date()
        // Before anything that ran out overnight gets finished and logged as today.
        checkNewDay(now)
        if eyeRestActive, let e = eyeEnd {
            let left = max(0, Int(e.timeIntervalSince(now).rounded(.up)))
            if left != eyeRestRemaining { eyeRestRemaining = left }
            if now >= e { endEyeRest(sound: true) }
        }
        checkReturn(now)
        guard isRunning, let end = endDate else { return }
        // Publish only when a shown second changes: every publish redraws the app.
        let left = max(0, end.timeIntervalSince(now))
        if left <= 0 || left.rounded(.up) != remaining.rounded(.up) { remaining = left }

        if phase == .focus, settings.eyeRuleEnabled, let n = nextEyeAt {
            let elapsed = total - left
            let eye = n < total - 60 ? n - elapsed : nil
            if eye?.rounded(.up) != nextEyeIn?.rounded(.up) { nextEyeIn = eye }
            if elapsed >= n {
                // Missed while the screen was off (off-screen mode): no catch-up rest.
                let missed = elapsed - n > 30
                if !missed && !screensAsleep && left > 60 && !eyeRestActive { startEyeRest() }
                nextEyeAt = (missed ? elapsed : n) + Double(max(1, settings.eyeIntervalMinutes) * 60)
            }
        } else if nextEyeIn != nil {
            nextEyeIn = nil
        }

        if left <= 0 { finish(natural: true, endedAt: end) }
    }

    private func finish(natural: Bool, endedAt: Date) {
        endEyeRest(sound: false)
        // Ran out while the Mac was asleep: only chime for what's happening now.
        let stale = Date().timeIntervalSince(endedAt) > 5
        if natural && !stale { finishCount += 1 }
        switch phase {
        case .focus:
            // Only a real pomodoro (finished, or at least half done) counts toward the long break.
            let counted = natural || focusElapsed >= total * 0.5
            logFocus()
            if counted { cycleCount += 1 }
            if natural && !stale { play("Glass") }
            let next: Phase = counted ? breakAfter(cycle: cycleCount) : .shortBreak
            prepare(next)
            // Time away after focus ended is break time.
            if settings.autoStartBreak { start(from: endedAt) }
        case .shortBreak, .longBreak:
            if natural && !stale { play("Hero") }
            if phase == .longBreak { cycleCount = 0 }
            prepare(.focus)
            continuing = true
            // Only off-screen mode counts time away as focus.
            if settings.autoStartFocus {
                start(from: settings.offScreen ? endedAt : nil)
                return
            }
            awaitingStart = true
            lastNudge = Date()
            // "Start focus" on return starts it at the first touch; no screen in between.
            if settings.onReturn == .start { return }
            if natural { showReady() } else { NSApp.activate(ignoringOtherApps: true) }
        case .idle:
            break
        }
    }

    // MARK: Back at the Mac

    /// Seconds since the last keyboard / mouse / trackpad input.
    private var userIdleSeconds: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Away from the Mac this long with the timer not started counts as stepping away.
    private let awayThreshold: Double = 120

    /// Timer not started (fresh launch or after Reset) and the user stepped away:
    /// get focus ready so coming back starts it or brings up the "ready" screen.
    private func armIdleTimer() {
        guard phase == .idle, settings.onReturn != .off, store.selectedProjectId != nil else { return }
        prepare(.focus)
        awaitingStart = true
        lastNudge = nil
    }

    /// While focus is waiting to be started and the user is active with the screen
    /// on, start it or show the "ready" screen again (at most every 3 min).
    private func checkReturn(_ now: Date) {
        guard !screensAsleep, settings.onReturn != .off,
              now.timeIntervalSince(lastActivityCheck) >= 1 else { return }
        lastActivityCheck = now
        let idle = userIdleSeconds
        if phase == .idle && idle >= awayThreshold { armIdleTimer(); return }
        guard awaitingStart, phase == .focus, !isRunning, idle < 3, !prompt.isShowing else { return }
        switch settings.onReturn {
        case .start:
            let ask = needsProject
            // The end-of-break chime may have just played; don't chime twice.
            if lastNudge.map({ now.timeIntervalSince($0) > 5 }) ?? true { play("Glass") }
            start()
            if ask { askProject(started: true) }
        case .remind:
            if overlay.isShowing { return }
            if let l = lastNudge, now.timeIntervalSince(l) < 180 { return }
            lastNudge = now
            play("Hero")
            showReady()
        case .off:
            break
        }
    }

    private func logFocus(at date: Date = Date()) {
        let elapsed = focusElapsed
        if elapsed >= 60, let pid = activeProjectId, store.project(pid) != nil {
            store.logSession(projectId: pid, seconds: elapsed, task: currentTask, at: date)
        }
    }

    // MARK: Eye rest (20-20-20)

    private func startEyeRest() {
        eyeRestActive = true
        eyeEnd = Date().addingTimeInterval(Double(settings.eyeRestSeconds))
        eyeRestRemaining = settings.eyeRestSeconds
        play("Tink")
        showOverlay(.eyeRest)
    }

    private func endEyeRest(sound: Bool) {
        guard eyeRestActive else { return }
        eyeRestActive = false
        eyeEnd = nil
        overlay.hide()
        if sound {
            play("Pop")
            store.logEyeRest()
        }
    }

    private func showOverlay(_ kind: OverlayKind) {
        overlay.show { RestOverlayView(engine: self, kind: kind) }
    }

    private func play(_ name: String) {
        guard settings.playSounds else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}

// MARK: - Project popup window

@MainActor
final class PromptPanelController {
    private var panel: NSPanel?
    var isShowing: Bool { panel != nil }

    func show<V: View>(_ make: () -> V) {
        hide()
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                        styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        p.isReleasedWhenClosed = false
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { p.standardWindowButton(b)?.isHidden = true }
        let host = NSHostingView(rootView: make())
        p.contentView = host
        p.setContentSize(host.fittingSize)
        p.center()
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
        panel = p
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }
}

// MARK: - Full-screen overlay windows

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class OverlayController {
    private var windows: [NSWindow] = []

    func show<V: View>(_ make: () -> V) {
        hide()
        for screen in NSScreen.screens {
            let w = OverlayWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.setFrame(screen.frame, display: true)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.contentView = NSHostingView(rootView: make())
            w.alphaValue = 0
            w.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.4
                w.animator().alphaValue = 1
            }
            windows.append(w)
        }
        windows.first?.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    var isShowing: Bool { !windows.isEmpty }

    func hide() {
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
    }
}
