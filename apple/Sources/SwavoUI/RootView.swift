import SwiftUI
import SwavoCore

public enum AppSection: String, CaseIterable, Identifiable {
    case devices, transfers, gallery, move, clipboard, settings
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .devices: return "Devices"
        case .transfers: return "Transfers"
        case .gallery: return "Gallery"
        case .move: return "SWAVO MOVE"
        case .clipboard: return "Clipboard"
        case .settings: return "Settings"
        }
    }
    public var symbol: String {
        switch self {
        case .devices: return "rectangle.connected.to.line.below"
        case .transfers: return "arrow.up.arrow.down"
        case .gallery: return "photo.on.rectangle"
        case .move: return "arrow.left.arrow.right.square"
        case .clipboard: return "doc.on.clipboard"
        case .settings: return "gearshape"
        }
    }
    var detail: String {
        switch self {
        case .devices: return "Pair and connect your devices"
        case .transfers: return "Everything that has moved"
        case .gallery: return "Browse photos and screenshots"
        case .move: return "Bring your things with you"
        case .clipboard: return "Text shared between devices"
        case .settings: return "Name, folders and network"
        }
    }

    /// Maps a notification deep link or swavo://open/... section to a page.
    public static func forLink(_ link: String) -> AppSection {
        switch link.lowercased() {
        case "move": return .move
        case "transfers", "send", "clipboard", "pairing", "offers": return .transfers
        case "gallery": return .gallery
        case "settings", "you", "notifications": return .settings
        default: return .devices
        }
    }
}

/// Shared root layout. Floating glass sidebar on macOS, tabs on iPhone and iPad.
public struct RootView: View {
    @EnvironmentObject var app: AppModel
    #if os(macOS)
    @State private var selection: AppSection? = .devices
    #else
    @State private var tab: AppSection = .devices
    #endif

    public init() {}

    @ViewBuilder private var errorStrip: some View {
        if let err = app.lastError {
            StatusBanner(err, color: Brand.warn, symbol: "exclamationmark.triangle.fill") {
                app.lastError = nil
            }
            .padding(.horizontal, Brand.pagePad)
            .padding(.top, 10)
        }
    }

    @ViewBuilder private func page(_ s: AppSection) -> some View {
        VStack(spacing: 0) {
            errorStrip
            switch s {
            case .devices: DevicesView()
            case .transfers: TransfersView()
            case .gallery: GalleryView()
            case .move: MoveView()
            case .clipboard: ClipboardView()
            case .settings: SettingsView()
            }
        }
        .background(Brand.ambientGradient.ignoresSafeArea())
    }

    private func open(_ link: String) {
        #if os(macOS)
        selection = AppSection.forLink(link)
        #else
        tab = AppSection.forLink(link)
        #endif
    }

    @ViewBuilder private var manualPairSheet: some View {
        if let req = app.manualPairRequest {
            ManualPairSheet(prefill: req.uri) { link in
                app.joinPairing(address: link.host, port: link.port, sessionId: link.sessionId, code: link.code)
                app.manualPairRequest = nil
            }
        }
    }

    public var body: some View {
        #if os(macOS)
        NavigationSplitView {
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    BrandWordmark()
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 12)

                List(AppSection.allCases, selection: $selection) { s in
                    Label(s.title, systemImage: s.symbol)
                        .font(.system(size: 13.5, weight: .medium))
                        .tag(s)
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)

                Divider().overlay(Brand.glassStroke.opacity(0.4))
                HStack(spacing: 8) {
                    Circle()
                        .fill(app.running ? Brand.ok : Brand.muted)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.node.identity.name)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Brand.text)
                            .lineLimit(1)
                        Text(app.connected.isEmpty ? "No device connected" : "\(app.connected.count) connected")
                            .font(.caption2)
                            .foregroundColor(Brand.muted)
                    }
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .background(Brand.ambientGradient)
            .navigationSplitViewColumnWidth(min: 200, ideal: 216, max: 260)
        } detail: {
            page(selection ?? .devices)
        }
        .tint(Brand.accent)
        .frame(minWidth: 940, minHeight: 620)
        .sheet(item: $app.manualPairRequest) { req in
            ManualPairSheet(prefill: req.uri) { link in
                app.joinPairing(address: link.host, port: link.port, sessionId: link.sessionId, code: link.code)
            }
        }
        .onChange(of: app.requestedSection) { value in
            if let v = value {
                open(v)
                app.requestedSection = nil
            }
        }
        #else
        TabView(selection: $tab) {
            ForEach(AppSection.allCases) { s in
                NavigationStack {
                    page(s)
                        .navigationTitle(s.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarBackground(.visible, for: .navigationBar)
                }
                .tabItem { Label(s.title == "SWAVO MOVE" ? "Move" : s.title, systemImage: s.symbol) }
                .tag(s)
            }
        }
        .tint(Brand.accent)
        .sheet(item: $app.manualPairRequest) { req in
            ManualPairSheet(prefill: req.uri) { link in
                app.joinPairing(address: link.host, port: link.port, sessionId: link.sessionId, code: link.code)
            }
        }
        .onChange(of: app.requestedSection) { value in
            if let v = value {
                open(v)
                app.requestedSection = nil
            }
        }
        #endif
    }
}
