import SwiftUI
import UniformTypeIdentifiers
import SwavoCore
#if os(macOS)
import AppKit
#endif

/// Devices tab: this device, pairing, nearby devices and paired devices with revoke.
public struct DevicesView: View {
    @EnvironmentObject var app: AppModel
    @State private var pairingTarget: PairingAnnounceInfo?
    @State private var showImporter = false
    @State private var importerPeer: PeerRecord?
    @State private var peerToRevoke: PeerRecord?

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let session = app.pairing {
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Pairing mode is on", systemImage: "lock.shield").font(.headline)
                            Text("On the other device open SWAVO › Devices › this device and enter this code:")
                                .font(.callout).foregroundColor(.secondary)
                            Text(session.code)
                                .font(.system(size: 40, weight: .bold, design: .monospaced))
                                .tracking(8)
                                .foregroundColor(Brand.accent)
                            Text("The code is valid for two minutes.").font(.caption).foregroundColor(.secondary)
                            Button("Cancel pairing") { app.cancelPairing() }
                        }
                    }
                }
                if let msg = app.pairingMessage {
                    HStack(spacing: 8) {
                        Image(systemName: app.pairingFailed ? "xmark.octagon.fill" : "checkmark.seal.fill")
                        Text(msg).font(.callout)
                        Spacer()
                        Button("Dismiss") { app.pairingMessage = nil }
                    }
                    .padding(10)
                    .background((app.pairingFailed ? Brand.bad : Brand.ok).opacity(0.12))
                    .cornerRadius(10)
                }

                thisDevice
                nearbySection
                pairedSection
            }
            .padding(16)
        }
        .sheet(item: $pairingTarget) { info in
            PairingCodeSheet(info: info) { code in
                app.joinPairing(address: info.address, port: info.port, sessionId: info.sessionId, code: code)
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let peer = importerPeer else { return }
            if case let .success(urls) = result {
                let scoped = urls.map { url -> URL in
                    _ = url.startAccessingSecurityScopedResource()
                    return url
                }
                _ = app.send(urls: scoped, to: peer.deviceId)
            }
            importerPeer = nil
        }
        .confirmationDialog(
            "Revoke \(peerToRevoke?.name ?? "device")?",
            isPresented: Binding(get: { peerToRevoke != nil }, set: { if !$0 { peerToRevoke = nil } }),
            titleVisibility: .visible
        ) {
            Button("Revoke access", role: .destructive) {
                if let p = peerToRevoke { app.revoke(p) }
                peerToRevoke = nil
            }
            Button("Cancel", role: .cancel) { peerToRevoke = nil }
        } message: {
            Text("The device is removed and its link key is deleted on this device. It must pair again to reconnect.")
        }
    }

    // ------------------------------------------------------------------ sections

    private var thisDevice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("THIS DEVICE").font(.caption.weight(.bold)).foregroundColor(.secondary)
            Card {
                HStack(spacing: 12) {
                    Image(systemName: platformSymbol(app.node.platform))
                        .font(.title2).foregroundColor(Brand.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.node.identity.name).font(.headline)
                        Text("\(app.node.identity.deviceId.prefix(12))… · port \(app.node.settings.listenPort)")
                            .font(.caption).foregroundColor(.secondary).monospaced()
                        Text("Fingerprint \(app.node.identity.fingerprint.prefix(16))…")
                            .font(.caption2).foregroundColor(.secondary).monospaced()
                    }
                    Spacer()
                    Pill(app.running ? "Online" : "Offline", app.running ? Brand.ok : Brand.bad)
                }
            }
        }
    }

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("NEARBY").font(.caption.weight(.bold)).foregroundColor(.secondary)
                Spacer()
                Button {
                    app.refreshNearby()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .font(.caption)
            }
            if app.nearby.isEmpty {
                EmptyHint("dot.radiowaves.left.and.right", "No devices found",
                          "Open SWAVO on another device on the same Wi-Fi network. Devices announce themselves on UDP 47821.")
            } else {
                ForEach(app.nearby, id: \.key) { dev in
                    Card {
                        HStack(spacing: 10) {
                            Image(systemName: platformSymbol(dev.device.platform))
                                .font(.title3).foregroundColor(Brand.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dev.device.name).font(.headline)
                                Text("\(dev.device.platform) · \(dev.address)")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                            Spacer()
                            if dev.paired {
                                Pill("Paired", Brand.ok)
                            }
                            if let session = dev.pairingSession, !session.isEmpty, !dev.paired {
                                Button("Pair…") {
                                    pairingTarget = PairingAnnounceInfo(
                                        device: dev.device, address: dev.address, port: dev.port, sessionId: session
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                            } else if !dev.paired {
                                Text("Start pairing there").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    private var pairedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PAIRED DEVICES").font(.caption.weight(.bold)).foregroundColor(.secondary)
            if app.peers.isEmpty {
                EmptyHint("link", "No paired devices",
                          "Start pairing above, or enter the code shown on another device in pairing mode. The pairing code is checked with ECDH P-256 + HKDF and both devices store a link key.")
            } else {
                ForEach(app.peers, id: \.deviceId) { peer in
                    Card {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Image(systemName: platformSymbol(peer.platform))
                                    .font(.title3).foregroundColor(Brand.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(peer.name).font(.headline)
                                    Text("\(peer.platform) · \(peer.lastAddress ?? "no address yet")")
                                        .font(.caption).foregroundColor(.secondary)
                                    Text("Cert SHA-256 \(peer.fingerprint.prefix(16))…")
                                        .font(.caption2).foregroundColor(.secondary).monospaced()
                                }
                                Spacer()
                                Pill(app.connected.contains(peer.deviceId) ? "Connected" : "Offline",
                                     app.connected.contains(peer.deviceId) ? Brand.ok : Color.secondary)
                            }
                            HStack(spacing: 8) {
                                if !app.connected.contains(peer.deviceId) {
                                    Button("Connect") { app.connect(peer) }
                                }
                                Button("Send files…") {
                                    importerPeer = peer
                                    showImporter = true
                                }
                                .disabled(!app.connected.contains(peer.deviceId))
                                #if os(macOS)
                                Button("Reveal received folder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([app.destDir])
                                }
                                #endif
                                Spacer()
                                Button(role: .destructive) {
                                    peerToRevoke = peer
                                } label: {
                                    Label("Revoke", systemImage: "trash")
                                }
                            }
                            .font(.callout)
                        }
                    }
                }
            }
        }
    }
}

extension NearbyDevice {
    var key: String { "\(device.deviceId)-\(address)-\(port)" }
}
