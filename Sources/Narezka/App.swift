import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let env = ProcessInfo.processInfo.environment
        // Checks put the window on the MacBook's own display and do not take the focus.
        if env["NAREZKA_TEST_DISPLAY"] == "built-in" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                let screen = NSScreen.screens.first { $0.localizedName.lowercased().contains("built") } ?? NSScreen.screens.last
                if let screen, let w = NSApp.windows.first {
                    w.setFrame(screen.visibleFrame.insetBy(dx: 20, dy: 20), display: true)
                    w.orderFrontRegardless()
                }
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        if let file = env["NAREZKA_OPEN"] {
            MainActor.assumeIsolated {
                let marks = env["NAREZKA_MARKS"].map { $0.split(separator: ",").compactMap { Double($0) } }
                Store.shared.open(URL(fileURLWithPath: file), at: marks?.first,
                                  marks: marks.flatMap { $0.count == 2 ? ($0[0], $0[1]) : nil })
            }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated {
                let responder = event.window?.firstResponder
                // Typing in a field: keys are letters there. Esc leaves the field.
                if responder is NSText {
                    if event.keyCode == 53 { event.window?.makeFirstResponder(nil); return nil }
                    return event
                }
                return Store.shared.handleKey(event) ? nil : event
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let u = urls.first { MainActor.assumeIsolated { Store.shared.open(u) } }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Store.shared.savePosition() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct NarezkaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = Store.shared

    var body: some Scene {
        WindowGroup("Нарезка") {
            ContentView(store: store)
                .frame(minWidth: 1000, minHeight: 680)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Открыть запись…") { store.chooseFile() }.keyboardShortcut("o")
                Button("Открыть папку с записями…") { store.chooseBrowseFolder() }.keyboardShortcut("o", modifiers: [.command, .shift])
            }
        }
    }
}
