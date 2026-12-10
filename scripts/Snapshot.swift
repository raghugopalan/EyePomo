// Dev tool: renders the app's screens + a sample PDF with demo data (never touches real data).
import SwiftUI
import AppKit

@main
struct Snapshot {
    static func main() {
        let out = CommandLine.arguments[1]
        setenv("EYEPOMO_DATA_DIR", out + "/data", 1)
        try? FileManager.default.removeItem(atPath: out + "/data")
        MainActor.assumeIsolated { run(out) }
    }

    @MainActor static func run(_ out: String) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let store = Store()
        store.settings.fullScreenBreaks = false
        let projects = [("Website Redesign", "#2D98DA"), ("Mobile App", "#8854D0"), ("Thesis", "#20BF6B"), ("Reading", "#F7B731")]
        store.projects = projects.map { Project(name: $0.0, colorHex: $0.1) }
        store.selectedProjectId = store.projects[0].id
        let tasks = ["Landing page copy", "Fix login bug", "Write chapter 2", "Design review", nil, "Chapter 4"]
        let cal = Calendar.current
        var sessions: [FocusSession] = []
        for dayBack in 0..<14 {
            let day = cal.date(byAdding: .day, value: -dayBack, to: Date())!
            for k in 0..<Int.random(in: 0...6) {
                let p = store.projects.randomElement()!
                let end = cal.date(bySettingHour: 9 + k, minute: Int.random(in: 0...50), second: 0, of: day)!
                if end > Date() { continue }
                sessions.append(FocusSession(projectId: p.id, date: end, seconds: Bool.random() ? 1500 : Double.random(in: 400...1500), task: tasks.randomElement()!))
            }
        }
        store.sessions = sessions
        store.eyeRests = (0..<5).map { Date().addingTimeInterval(Double(-$0 * 3000)) }

        let engine = PomodoroEngine(store: store)
        let ui = UIState()

        func shot<V: View>(_ v: V, _ size: CGSize, _ name: String, dark: Bool = false) {
            let host = NSHostingView(rootView: v.environmentObject(store).environmentObject(engine).environmentObject(ui))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            w.contentView = host
            w.setFrameOrigin(NSPoint(x: -6000, y: -6000))
            w.orderFrontRegardless()
            RunLoop.main.run(until: Date().addingTimeInterval(1.2))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
            w.orderOut(nil)
        }

        engine.currentTask = "Landing page copy"
        engine.start()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        shot(ContentView(), CGSize(width: 1000, height: 720), "1-timer")
        shot(ContentView(), CGSize(width: 1000, height: 720), "2-timer-dark", dark: true)
        ui.tab = .reports
        ui.range = .last30
        shot(ContentView(), CGSize(width: 1100, height: 1500), "3-reports")
        engine.skip()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        shot(RestOverlayView(engine: engine, kind: .breakTime).background(Color.black), CGSize(width: 1200, height: 800), "4-break")

        let d = buildReport(store: store, range: .last30, customStart: Date(), customEnd: Date(), projectId: nil)
        try! ReportExporter.writePDF(d, to: URL(fileURLWithPath: "\(out)/report.pdf"))
        print("ok")
    }
}
