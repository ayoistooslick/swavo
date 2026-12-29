import SwiftUI
import SwavoCore
import SwavoUI

/// SWAVO for iPhone and iPad: SwiftUI app running the same SwavoCore (protocol, crypto,
/// transfers, MOVE, gallery, clipboard) as the macOS, Windows and Android clients. The photo
/// library is exposed through PhotoKit with the system permission prompt; incoming and outgoing
/// files live in the app's Documents folder and are visible in the Files app.
@main
struct SwavoIOSApp: App {
    @StateObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let env = ProcessInfo.processInfo.environment
        let dir: URL
        if let custom = env["SWAVO_HOME"], !custom.isEmpty {
            dir = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = base.appendingPathComponent("SWAVO", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = StateStore(dir)
        let device = UIDevice.current
        let isPad = device.userInterfaceIdiom == .pad
        let platform = isPad ? "ipados" : "ios"
        let fallbackName = isPad ? "iPad" : "iPhone"
        let deviceName = device.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let node = SwavoNode(
            store: store,
            platform: platform,
            defaultName: deviceName.isEmpty ? fallbackName : deviceName,
            gallery: PhotosGallery(),
            move: PhotosMove(),
            accounts: nil,
            tls: defaultTlsProvider()
        )
        // The app is not sandboxed into a fixed received folder: keep files in Documents/SWAVO.
        let m = AppModel(node: node)
        _model = StateObject(wrappedValue: m)
        IOSRuntime.shared.boot(model: m)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .task {
                    IOSRuntime.shared.startIfNeeded(model: model)
                }
                .onOpenURL { url in
                    if model.handleIncomingURL(url) { return }
                    IOSRuntime.shared.handleOpen(url, model: model)
                }
                .onChange(of: scenePhase) { phase in
                    IOSRuntime.shared.scenePhaseChanged(phase, model: model)
                }
        }
    }
}
