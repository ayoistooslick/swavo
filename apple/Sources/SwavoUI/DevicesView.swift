import SwiftUI
import UniformTypeIdentifiers
import SwavoCore
#if os(macOS)
import AppKit
#endif

/// Devices tab: first-time onboarding, pairing, nearby devices and paired devices with revoke.
public struct DevicesView: View {
    @EnvironmentObject var app: AppModel
    @State private var pairingTarget: PairingAnnounceInfo?
    @State private var showImporter = false
    @State private var importerPeer: PeerRecord?
    @State private var peerToRevoke: PeerRecord?
    @State private var showManualPair = false

    public init() {}

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader("Devices", "Pair once. SWAVO finds your other devices and reconnects on its own.")

                if app.peers.isEmpty && app.pairing == nil {
                    onboarding
                }
                if let session = app.pairing {
                    pairingCode(session)
                }
                if let msg = app.pairingMessage {
                    StatusBanner(msg, color: app.pairingFailed ? Brand.bad : Brand.ok,
                                 symbol: app.pairingFailed ? "xmark.octagon.fill" : "checkmark.seal.fill") {
                        app.pairingMessage = nil
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        showManualPair = true
                    } label: {
                        Label("Pair manually", systemImage: "link")
                    }
                    .buttonStyle(.bordered)
                    Text("Use a swavo://pair? link when devices cannot discover each other, for example in a container or on a Chromebook.")
                        .font(.caption).foregroundColor(Brand.muted)
                }

                thisDevice
                nearbySection
                pairedSection
            }
            .padding(.horizontal, Brand.pagePad)
            .padding(.vertical, 18)
        }
        .sheet(item: $pairingTarget) { info in
            PairingCodeSheet(info: info) { code in
                app.joinPairing(address: info.address, port: info.port, sessionId: info.sessionId, code: code)
            }
        }
        .sheet(isPresented: $showManualPair) {
            ManualPairSheet { link in
                app.joinPairing(address: link.host, port: link.port, sessionId: link.sessionId, code: link.code)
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

    // ------------------------------------------------------------------ onboarding + pairing

    private var onboarding: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    BrandSymbol(size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Bring your devices together").font(.title3.bold()).foregroundColor(Brand.text)
                        Text("No account. No cloud. Everything stays on your Wi-Fi.")
                            .font(.callout).foregroundColor(Brand.muted)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    step(1, "Install SWAVO on both devices and open it on the same Wi-Fi.")
                    step(2, "Tap “Show pairing code” here. A six-digit code appears.")
                    step(3, "Type the code on the other device. Both say paired.")
                }
                HStack(spacing: 10) {
                    Button {
                        app.startPairing()
                    } label: {
                        Label("Show pairing code", systemImage: "lock.shield")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.accent)
                    if let dev = app.nearby.first(where: { !$0.paired && !($0.pairingSession ?? "").isEmpty }) {
                        Button {
                            pairingTarget = PairingAnnounceInfo(
                                device: dev.device, address: dev.address, port: dev.port,
                                sessionId: dev.pairingSession ?? ""
                            )
                        } label: {
                            Label("I have a code from \(dev.device.name)", systemImage: "number")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)")
                .font(.caption.weight(.bold))
                .foregroundColor(Brand.accentText)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Brand.accentSoft))
            Text(text).font(.callout).foregroundColor(Brand.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func pairingCode(_ session: PairingSession) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill").foregroundColor(Brand.accentText)
                    Text("Pairing mode is on").font(.headline).foregroundColor(Brand.text)
                    Spacer()
                    Pill("2 min", Brand.warn)
                }
                Text("Open SWAVO on the other device, choose this device under Nearby, and type this code.")
                    .font(.callout).foregroundColor(Brand.muted)
                let spaced = session.code.count == 6
                    ? "\(session.code.prefix(3)) \(session.code.suffix(3))" : session.code
                Text(spaced)
                    .font(.system(size: 44, weight: .bold, design: .monospaced))
                    .tracking(6)
                    .foregroundColor(Brand.text)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: Brand.radiusSmall).fill(Brand.raised))
                    .overlay(RoundedRectangle(cornerRadius: Brand.radiusSmall).stroke(Brand.line, lineWidth: 1))
                    .textSelection(.enabled)
                HStack {
                    Text("Single use. It stops working after two minutes.")
                        .font(.caption).foregroundColor(Brand.muted)
                    Spacer()
                    Button("Cancel pairing") { app.cancelPairing() }
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    // ------------------------------------------------------------------ sections

    private var thisDevice: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("This device")
            Card {
                HStack(spacing: 12) {
                    Image(systemName: platformSymbol(app.node.platform))
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(Brand.accentText)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Brand.accentSoft))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.node.identity.name).font(.headline).foregroundColor(Brand.text)
                        Text("\(app.node.identity.deviceId.prefix(12))… · port \(app.node.settings.listenPort)")
                            .font(.caption).foregroundColor(Brand.muted).monospaced()
                        Text("Fingerprint \(app.node.identity.fingerprint.prefix(16))…")
                            .font(.caption2).foregroundColor(Brand.muted).monospaced()
                    }
                    Spacer(minLength: 8)
                    Pill(app.running ? "Online" : "Offline", app.running ? Brand.ok : Brand.bad)
                }
            }
        }
    }

    private var nearbySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("Nearby")
                Spacer()
                Button {
                    app.refreshNearby()
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundColor(Brand.muted)
            }
            if app.nearby.isEmpty {
                Card {
                    EmptyHint("dot.radiowaves.left.and.right", "No devices found yet",
                              "Open SWAVO on another device on the same Wi-Fi. Devices announce themselves on UDP 47821 — give it a few seconds.")
                }
            } else {
                ForEach(app.nearby, id: \.key) { dev in
                    Card {
                        HStack(spacing: 12) {
                            Image(systemName: platformSymbol(dev.device.platform))
                                .font(.system(size: 16, weight: .medium)).foregroundColor(Brand.accentText)
                                .frame(width: 36, height: 36)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.accentSoft))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dev.device.name).font(.headline).foregroundColor(Brand.text)
                                Text("\(dev.device.platform) · \(dev.address)")
                                    .font(.caption).foregroundColor(Brand.muted)
                            }
                            Spacer(minLength: 8)
                            if dev.paired {
                                Pill("Paired", Brand.ok)
                            } else if let session = dev.pairingSession, !session.isEmpty {
                                Button("Pair…") {
                                    pairingTarget = PairingAnnounceInfo(
                                        device: dev.device, address: dev.address, port: dev.port, sessionId: session
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Brand.accent)
                            } else {
                                Text("Start pairing there").font(.caption).foregroundColor(Brand.muted)
                            }
                        }
                    }
                }
            }
        }
    }

    private var pairedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel("Paired devices")
            if app.peers.isEmpty {
                Card {
                    EmptyHint("link", "No paired devices",
                              "Pair with another device above. After pairing, both devices keep a key and reconnect by themselves.")
                }
            } else {
                ForEach(app.peers, id: \.deviceId) { peer in
                    let online = app.connected.contains(peer.deviceId)
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 12) {
                                Image(systemName: platformSymbol(peer.platform))
                                    .font(.system(size: 16, weight: .medium)).foregroundColor(Brand.accentText)
                                    .frame(width: 36, height: 36)
                                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Brand.accentSoft))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(peer.name).font(.headline).foregroundColor(Brand.text)
                                    Text("\(peer.platform) · \(peer.lastAddress ?? "no address yet")")
                                        .font(.caption).foregroundColor(Brand.muted)
                                    Text("Cert SHA-256 \(peer.fingerprint.prefix(16))…")
                                        .font(.caption2).foregroundColor(Brand.muted).monospaced()
                                }
                                Spacer(minLength: 8)
                                Pill(online ? "Connected" : "Offline", online ? Brand.ok : Brand.muted)
                            }
                            HStack(spacing: 8) {
                                if !online {
                                    Button("Connect") { app.connect(peer) }
                                        .buttonStyle(.borderedProminent)
                                        .tint(Brand.accent)
                                } else {
                                    Button {
                                        importerPeer = peer
                                        showImporter = true
                                    } label: {
                                        Label("Send files…", systemImage: "arrow.up.doc")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Brand.accent)
                                }
                                #if os(macOS)
                                Button("Reveal received folder") {
                                    NSWorkspace.shared.activateFileViewerSelecting([app.destDir])
                                }
                                .buttonStyle(.bordered)
                                #endif
                                Spacer(minLength: 8)
                                Button(role: .destructive) {
                                    peerToRevoke = peer
                                } label: {
                                    Label("Revoke", systemImage: "trash")
                                }
                                .buttonStyle(.borderless)
                                .foregroundColor(Brand.bad)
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
