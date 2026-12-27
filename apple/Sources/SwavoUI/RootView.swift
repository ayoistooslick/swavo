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
        case .transfers: return "arrow.up.arrow.down.circle"
        case .gallery: return "photo.on.rectangle"
        case .move: return "arrow.left.arrow.right.square"
        case .clipboard: return "doc.on.clipboard"
        case .settings: return "gearshape"
        }
    }
}

/// Shared root layout. Sidebar on macOS (inside the main window), tabs on iPhone and iPad.
public struct RootView: View {
    @EnvironmentObject var app: AppModel
    #if os(macOS)
    @State private var selection: AppSection? = .devices
    #endif

    public init() {}

    @ViewBuilder private var errorStrip: some View {
        if let err = app.lastError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(Brand.warn)
                Text(err).font(.caption).lineLimit(2)
                Spacer()
                Button("Dismiss") { app.lastError = nil }.font(.caption)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Brand.warn.opacity(0.14))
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
    }

    public var body: some View {
        #if os(macOS)
        NavigationSplitView {
            List(AppSection.allCases, selection: $selection) { s in
                Label(s.title, systemImage: s.symbol).tag(s)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 250)
        } detail: {
            page(selection ?? .devices)
        }
        .frame(minWidth: 900, minHeight: 600)
        #else
        TabView {
            ForEach(AppSection.allCases) { s in
                NavigationStack {
                    page(s).navigationTitle(s.title)
                }
                .tabItem { Label(s.title, systemImage: s.symbol) }
            }
        }
        #endif
    }
}
