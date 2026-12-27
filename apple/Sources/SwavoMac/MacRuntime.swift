import AppKit
import SwavoCore
import SwavoUI

/// macOS-side glue: clipboard watching, desktop screenshot announcements, notifications and
/// incoming clipboard handling. One instance per process.
final class MacRuntime {
    static let shared = MacRuntime()
    private(set) var model: AppModel?
    private var clipboardTimer: Timer?
    private var lastChangeCount = NSPasteboard.general.changeCount
    private var watcher: DesktopScreenshotWatcher?
    private var notifier: MacNotifier?
    private var booted = false

    private init() {}

    func boot(model: AppModel) {
        self.model = model
        if booted { return }
        booted = true
        let notifier = MacNotifier()
        self.notifier = notifier

        model.onReadClipboard = {
            NSPasteboard.general.string(forType: .string)
        }
        model.onCopyText = { [weak self] text in
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(text, forType: .string)
            self?.lastChangeCount = pb.changeCount
        }
        model.onClipboardIncoming = { [weak self] entry in
            // Write to the macOS clipboard so the user can paste it straight away. Updating
            // lastChangeCount stops the watcher from echoing it back to the peer.
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(entry.text, forType: .string)
            self?.lastChangeCount = pb.changeCount
            notifier.post("Clipboard received", "\(entry.from): \(entry.text.prefix(90))")
        }
        model.onOfferIncoming = { rec in
            notifier.post("Incoming files", "\(rec.peerName) wants to send \(rec.items.count) item(s). Open SWAVO to accept.")
        }
        model.onTransferFinished = { rec in
            if rec.status == TransferStatus.DONE {
                notifier.post("Transfer complete", "\(rec.direction == "out" ? "Sent to" : "Received from") \(rec.peerName)")
            } else if rec.status == TransferStatus.FAILED {
                notifier.post("Transfer failed", "\(rec.peerName): \(rec.error)")
            }
        }
        model.onScreenshotIncoming = { _, notice in
            notifier.post("Screenshot announced", "\(notice.name) is ready to request in Gallery")
        }
        model.onPaired = { peer in
            notifier.post("Paired", "SWAVO is now paired with \(peer.name)")
        }
    }

    func start() {
        guard let model = model, !model.running else { return }
        model.start()
        startClipboardWatch()
        let w = DesktopScreenshotWatcher { [weak model] notice in
            _ = model?.notifyScreenshot(notice)
        }
        watcher = w
        w.start()
    }

    func shutdown() {
        clipboardTimer?.invalidate()
        clipboardTimer = nil
        watcher?.stop()
        watcher = nil
        model?.stop()
    }

    /// macOS lets apps read the general pasteboard at any time, so SWAVO polls NSPasteboard's
    /// changeCount and sends new text when clipboard sync is on. The core filters secrets and
    /// only sends to paired, connected devices.
    private func startClipboardWatch() {
        clipboardTimer?.invalidate()
        let t = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in
            guard let self = self, let model = self.model else { return }
            guard model.settings.clipboardEnabled else {
                self.lastChangeCount = NSPasteboard.general.changeCount
                return
            }
            let pb = NSPasteboard.general
            if pb.changeCount == self.lastChangeCount { return }
            self.lastChangeCount = pb.changeCount
            if let text = pb.string(forType: .string), !text.isEmpty {
                _ = model.sendClipboard(text)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        clipboardTimer = t
    }
}
