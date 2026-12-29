import SwiftUI
import UniformTypeIdentifiers
import SwavoCore

/// Settings tab: device name, transfer behaviour, folders, ports and sharing.
public struct SettingsView: View {
    @EnvironmentObject var app: AppModel
    @State private var name = ""
    @State private var autoAccept = false
    @State private var shotAuto = false
    @State private var clipboardOn = false
    @State private var clipHistoryOn = true
    @State private var listenPort = ""
    @State private var discoveryPort = ""
    @State private var destDir = ""
    @State private var shotDir = ""
    @State private var shareAccounts = false
    @State private var note = ""
    @State private var pickDest = false
    @State private var pickShot = false

    public init() {}

    public var body: some View {
        Form {
            Section {
                PageHeader("Settings", "Name, folders, ports and sharing. Changes apply when you save.")
                    .padding(.vertical, 4)
            }
            Section("This device") {
                TextField("Device name", text: $name)
                LabeledContent("Device ID") {
                    Text(app.node.identity.deviceId).font(.caption).monospaced().textSelection(.enabled)
                }
                LabeledContent("Platform") { Text(app.node.platform) }
                LabeledContent("Certificate SHA-256") {
                    Text(app.node.identity.fingerprint).font(.caption2).monospaced().textSelection(.enabled)
                }
                LabeledContent("Version") { Text("SWAVO \(VERSION_NAME)") }
            }
            Section("Transfers") {
                Toggle("Auto-accept incoming files", isOn: $autoAccept)
                Toggle("Auto-accept screenshots", isOn: $shotAuto)
                TextField("Received files folder", text: $destDir)
                Button("Choose received folder…") { pickDest = true }
                TextField("Screenshots folder", text: $shotDir)
                Button("Choose screenshots folder…") { pickShot = true }
            }
            Section("Clipboard") {
                Toggle("Clipboard sync", isOn: $clipboardOn)
                Toggle("Keep clipboard history", isOn: $clipHistoryOn)
            }
            Section("Network") {
                TextField("Listen port", text: $listenPort)
                TextField("Discovery port (UDP)", text: $discoveryPort)
                Text("Default ports are 47822 (links) and 47821 (discovery). Port changes take effect after the node restarts.")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section("Notifications") {
                Toggle("Device connects", isOn: notifBinding(\.devices))
                Toggle("Pairing requests", isOn: notifBinding(\.pairingRequests))
                Toggle("Transfer finished or failed", isOn: notifBinding(\.transfers))
                Toggle("Transfer progress (quiet)", isOn: notifBinding(\.transferProgress))
                Toggle("Clipboard synced (no text shown)", isOn: notifBinding(\.clipboard))
                Toggle("Connection errors", isOn: notifBinding(\.errors))
                Toggle("Show sizes and item counts", isOn: notifBinding(\.showDetails))
                Toggle("Play a sound", isOn: notifBinding(\.sound))
                Button("Send a test notification") {
                    app.showTestNotification()
                }
                Text("SWAVO uses the system notification centre. Titles never include clipboard text or file names. Actions such as Take it work from the notification.")
                    .font(.caption).foregroundColor(Brand.muted)
            }
            Section("Sharing") {
                Toggle("Share Google account names (SWAVO MOVE)", isOn: $shareAccounts)
                Text("Off by default. When on, paired devices can ask this device for the Google account names it is signed in with (Android only).")
                    .font(.caption).foregroundColor(.secondary)
            }
            Section {
                HStack(spacing: 10) {
                    Button("Save") { save() }
                        .buttonStyle(.borderedProminent)
                        .tint(Brand.accent)
                    Button("Save and restart node") {
                        save(restart: true)
                    }
                    .buttonStyle(.bordered)
                    if !note.isEmpty {
                        Text(note).font(.caption).foregroundColor(Brand.ok)
                    }
                }
                Text("Saved changes update the running node. Port changes always restart it.")
                    .font(.caption).foregroundColor(Brand.muted)
            }
        }
        .formStyle(.grouped)
        .tint(Brand.accent)
        .onAppear { load() }
        .onChange(of: app.rev) { _ in load() }
        .fileImporter(isPresented: $pickDest, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result { destDir = url.path }
        }
        .fileImporter(isPresented: $pickShot, allowedContentTypes: [.folder]) { result in
            if case let .success(url) = result { shotDir = url.path }
        }
    }

    private func notifBinding(_ keyPath: ReferenceWritableKeyPath<NotificationPrefs, Bool>) -> Binding<Bool> {
        Binding(
            get: { app.notificationPrefs[keyPath: keyPath] },
            set: { v in app.updateNotificationPrefs { $0[keyPath: keyPath] = v } }
        )
    }

    private func load() {
        let s = app.settings
        name = s.deviceName
        autoAccept = s.autoAcceptFiles
        shotAuto = s.screenshotAutoAccept
        clipboardOn = s.clipboardEnabled
        clipHistoryOn = s.clipboardHistoryEnabled
        listenPort = String(s.listenPort)
        discoveryPort = String(s.discoveryPort)
        destDir = s.destDir
        shotDir = s.screenshotDir
        shareAccounts = s.shareGoogleAccounts
    }

    private func save(restart: Bool = false) {
        let oldListen = app.settings.listenPort
        let oldDiscovery = app.settings.discoveryPort
        let newListen = Int(listenPort.trimmingCharacters(in: .whitespaces)) ?? oldListen
        let newDiscovery = Int(discoveryPort.trimmingCharacters(in: .whitespaces)) ?? oldDiscovery
        app.updateSettings { s in
            s.deviceName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            s.autoAcceptFiles = autoAccept
            s.screenshotAutoAccept = shotAuto
            s.clipboardEnabled = clipboardOn
            s.clipboardHistoryEnabled = clipHistoryOn
            s.listenPort = newListen
            s.discoveryPort = newDiscovery
            s.destDir = destDir.trimmingCharacters(in: .whitespacesAndNewlines)
            s.screenshotDir = shotDir.trimmingCharacters(in: .whitespacesAndNewlines)
            s.shareGoogleAccounts = shareAccounts
        }
        note = "Saved"
        if restart || newListen != oldListen || newDiscovery != oldDiscovery {
            app.restart()
            note = "Saved. Restarting node…"
        }
    }
}
