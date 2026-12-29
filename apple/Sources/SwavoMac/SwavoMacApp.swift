import SwiftUI
import AppKit
import SwavoCore
import SwavoUI

/// SWAVO for macOS: a native SwiftUI app with a main window, a menu bar extra, drag and drop,
/// clipboard sync, desktop screenshot announcements and notifications. It runs the same Swift
/// SwavoCore as the Linux CLI node, so it talks the SWAVO v1 protocol to Android, Windows,
/// iPhone and iPad.
@main
struct SwavoMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) var delegate
    @StateObject private var model: AppModel

    init() {
        let env = ProcessInfo.processInfo.environment
        let dir: URL
        if let custom = env["SWAVO_HOME"], !custom.isEmpty {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            dir = base.appendingPathComponent("SWAVO", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = StateStore(dir)
        let hostName = Host.current().localizedName ?? "Mac"
        let node = SwavoNode(
            store: store,
            platform: "macos",
            defaultName: hostName.isEmpty ? "Mac" : hostName,
            gallery: FsGallery(SwavoMacApp.picturesDir()),
            move: MacMoveProvider(),
            accounts: nil,
            tls: defaultTlsProvider()
        )
        // First run: put received files in ~/Downloads/SWAVO, like the other desktop clients.
        if node.settings.destDir.isEmpty {
            let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
            node.updateSettings { $0.destDir = downloads.appendingPathComponent("SWAVO").path }
        }
        let m = AppModel(node: node)
        _model = StateObject(wrappedValue: m)
        MacRuntime.shared.boot(model: m)
    }

    static func picturesDir() -> URL {
        let url = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    var body: some Scene {
        WindowGroup("SWAVO", id: "main") {
            RootView()
                .environmentObject(model)
                .onOpenURL { url in
                    _ = model.handleIncomingURL(url)
                }
        }
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("SWAVO") {
                Button("Start pairing mode") { model.startPairing() }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("Refresh nearby devices") { model.refreshNearby() }
                Divider()
                Button("Open received files in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.destDir])
                }
                Button("Open screenshots folder in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.screenshotDir])
                }
            }
        }
        MenuBarExtra("SWAVO", systemImage: "arrow.triangle.2.circlepath.circle.fill") {
            MenuBarContent()
                .environmentObject(model)
        }
        .menuBarExtraStyle(.menu)
        Settings {
            SettingsView()
                .environmentObject(model)
                .frame(width: 620, height: 560)
        }
    }
}

/// Contents of the menu bar extra: quick status and actions without opening the window.
struct MenuBarContent: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(app.running ? "SWAVO is online" : "SWAVO is offline")
        Text("\(app.peers.count) paired · \(app.connected.count) connected")
        Divider()
        Button("Open SWAVO") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        if app.pairing == nil {
            Button("Start pairing mode") { app.startPairing() }
        } else {
            Button("Cancel pairing") { app.cancelPairing() }
        }
        Button("Refresh nearby devices") { app.refreshNearby() }
        Divider()
        if app.connected.isEmpty {
            Text("No device connected")
        } else {
            ForEach(app.peers.filter { app.connected.contains($0.deviceId) }, id: \.deviceId) { p in
                Text("Connected: \(p.name)")
            }
        }
        switch app.settings.clipboardEnabled {
        case true: Text("Clipboard sync: on")
        case false: Text("Clipboard sync: off")
        }
        Divider()
        Button("Open received files in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([app.destDir])
        }
        Button("Quit SWAVO") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
