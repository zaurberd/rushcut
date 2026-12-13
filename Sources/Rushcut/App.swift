import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: Any?
    private var clickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        let env = ProcessInfo.processInfo.environment
        if let place = env["RUSHCUT_TEST_DISPLAY"] {
            // Checks: the window goes to the MacBook's own display (or off every screen with
            // "offscreen"), at a set size, and never takes the focus.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let w = NSApp.windows.first else { return }
                let size = env["RUSHCUT_TEST_SIZE"].map { $0.split(separator: "x").compactMap { Double($0) } } ?? []
                let builtIn = NSScreen.screens.first { $0.localizedName.lowercased().contains("built") }
                var frame = (builtIn ?? NSScreen.screens[0]).visibleFrame.insetBy(dx: 20, dy: 20)
                if size.count == 2 { frame.size = CGSize(width: size[0], height: size[1]) }
                if place == "offscreen" || builtIn == nil { frame.origin = CGPoint(x: -20000, y: -20000) }
                w.setFrame(frame, display: true)
                w.orderFrontRegardless()
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        if let file = env["RUSHCUT_OPEN"] {
            MainActor.assumeIsolated {
                let marks = env["RUSHCUT_MARKS"].map { $0.split(separator: ",").compactMap { Double($0) } }
                Store.shared.open(URL(fileURLWithPath: file), at: marks?.first,
                                  marks: marks.flatMap { $0.count == 2 ? ($0[0], $0[1]) : nil })
                if let tab = env["RUSHCUT_TAB"].flatMap(Int.init) { Store.shared.tab = tab }
                if let note = env["RUSHCUT_NOTE"] { Store.shared.note = note }
                if env["RUSHCUT_CUT"] != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { Store.shared.cut() } }
                }
            }
        }
        // A click anywhere outside the note field takes the cursor out of it, so the keys drive the player.
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            nonisolated(unsafe) let event = event
            MainActor.assumeIsolated {
                guard let window = event.window, let editor = window.firstResponder as? NSTextView,
                      let field = editor.delegate as? NSView else { return }
                let hit = window.contentView?.hitTest(window.contentView!.convert(event.locationInWindow, from: nil))
                if let hit, hit === field || hit === editor || hit.isDescendant(of: field) { return }
                window.makeFirstResponder(nil)
            }
            return event
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            nonisolated(unsafe) let event = event
            let swallow = MainActor.assumeIsolated { () -> Bool in
                // Typing in a field: keys are letters there. Esc leaves the field.
                if event.window?.firstResponder is NSText {
                    if event.keyCode == 53 { event.window?.makeFirstResponder(nil); return true }
                    // Tab in the note: take the grey name.
                    if event.keyCode == 48, event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
                       let editor = event.window?.firstResponder as? NSTextView, editor.string == Store.shared.note,
                       let hint = Store.shared.suggestion(for: editor.string) {
                        editor.insertText(hint, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
                        return true
                    }
                    return false
                }
                return Store.shared.handleKey(event)
            }
            return swallow ? nil : event
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let u = urls.first { MainActor.assumeIsolated { Store.shared.open(u) } }
    }

    func applicationWillTerminate(_ notification: Notification) { Running.stopAll() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct RushcutApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = Store.shared

    var body: some Scene {
        WindowGroup("Rushcut") {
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
