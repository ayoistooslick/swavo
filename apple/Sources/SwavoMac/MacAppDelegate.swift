import AppKit
import SwavoUI

/// App delegate: keeps SWAVO alive in the menu bar after the window is closed and starts/stops
/// the node with the app lifecycle.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MacRuntime.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        MacRuntime.shared.shutdown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // The menu bar extra keeps SWAVO available for receiving files and clipboard sync.
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let w = sender.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
                w.makeKeyAndOrderFront(nil)
            }
        }
        return true
    }
}
