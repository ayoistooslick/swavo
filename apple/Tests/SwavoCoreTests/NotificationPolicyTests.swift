import XCTest
@testable import SwavoCore

final class NotificationPolicyTests: XCTestCase {
    func testPreferencesGateEveryKind() {
        let off = NotificationPrefs()
        off.devices = false; off.clipboard = false; off.errors = false; off.transfers = false; off.pairingRequests = false
        for kind in NotificationKind.allCases {
            XCTAssertNil(NotificationPolicy.build(NotificationInput(kind: kind), prefs: off, nowMs: 1000), "\(kind)")
        }
        let prefs = NotificationPrefs()
        XCTAssertNotNil(NotificationPolicy.build(NotificationInput(kind: .deviceConnected), prefs: prefs, nowMs: 1000))
        XCTAssertNil(NotificationPolicy.build(NotificationInput(kind: .transferProgress, progress: 0.5), prefs: prefs, nowMs: 1000))
        prefs.transferProgress = true
        XCTAssertNotNil(NotificationPolicy.build(NotificationInput(kind: .transferProgress, progress: 0.5), prefs: prefs, nowMs: 1000))
    }

    func testClipboardTextAndFileNamesNeverAppear() {
        let prefs = NotificationPrefs()
        let offer = NotificationPolicy.build(NotificationInput(kind: .transferStarted, peerName: "Phone", itemCount: 2), prefs: prefs, nowMs: 1000)!
        XCTAssertEqual(offer.title, "Incoming files")
        XCTAssertTrue(offer.body.contains("Phone"))
        XCTAssertFalse(offer.body.contains("/"))
        XCTAssertFalse(offer.body.contains(".jpg"))
        XCTAssertEqual(offer.priority, .high)
        XCTAssertEqual(offer.deepLink, "transfers")
        XCTAssertTrue(offer.actions.contains { $0.id == "accept" })
        XCTAssertTrue(offer.actions.contains { $0.id == "decline" })

        let clip = NotificationPolicy.build(NotificationInput(kind: .clipboardSynced, peerName: "Phone"), prefs: prefs, nowMs: 1000)!
        XCTAssertEqual(clip.title, "Clipboard synced")
        XCTAssertEqual(clip.body, "Text from Phone is on your clipboard.")
        XCTAssertEqual(clip.deepLink, "clipboard")
    }

    func testPrioritiesAndGroups() {
        let prefs = NotificationPrefs()
        prefs.transferProgress = true
        let err = NotificationPolicy.build(NotificationInput(kind: .connectionError), prefs: prefs, nowMs: 1)!
        XCTAssertEqual(err.group, "errors"); XCTAssertEqual(err.priority, .high); XCTAssertEqual(err.deepLink, "devices")
        let pair = NotificationPolicy.build(NotificationInput(kind: .pairingRequest), prefs: prefs, nowMs: 1)!
        XCTAssertEqual(pair.deepLink, "pairing"); XCTAssertEqual(pair.priority, .high)
        let disc = NotificationPolicy.build(NotificationInput(kind: .deviceDiscovered), prefs: prefs, nowMs: 1)!
        XCTAssertEqual(disc.priority, .low); XCTAssertTrue(disc.silent)
        let progress = NotificationPolicy.build(NotificationInput(kind: .transferProgress, subjectId: "t1", progress: 0.42, direction: "out"), prefs: prefs, nowMs: 1)!
        XCTAssertTrue(progress.isProgress); XCTAssertEqual(progress.key, "transfer-t1-progress")
        XCTAssertTrue(progress.body.contains("42%"))
        let done = NotificationPolicy.build(NotificationInput(kind: .transferCompleted, subjectId: "t1", transferKind: "screenshot"), prefs: prefs, nowMs: 1)!
        XCTAssertTrue(done.body.contains("screenshots folder"))
        XCTAssertEqual(done.key, "transfer-t1-done")
        let failed = NotificationPolicy.build(NotificationInput(kind: .transferFailed, errorReason: "cancelled"), prefs: prefs, nowMs: 1)!
        XCTAssertTrue(failed.body.contains("retry")); XCTAssertEqual(failed.priority, .high)
    }

    func testPrefsRoundTrip() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("swavo-prefs-\(UUID().uuidString)/notifications.json")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let p = NotificationPrefs()
        p.transferProgress = true; p.sound = false; p.devices = false
        p.save(to: url)
        let loaded = NotificationPrefs.load(from: url)
        XCTAssertTrue(loaded.transferProgress); XCTAssertFalse(loaded.sound); XCTAssertFalse(loaded.devices)
        XCTAssertTrue(loaded.transfers)
        XCTAssertTrue(NotificationPrefs.load(from: URL(fileURLWithPath: "/nonexistent/x.json")).devices)
    }

    func testPairingLink() {
        let link = PairingLink(host: "192.168.1.20", port: "47822", sessionId: "3f1c2a4b-5d6e-4f70", code: "123456")
        XCTAssertNotNil(link)
        XCTAssertEqual(PairingLink.parse(link!.uri), link)
        let v6 = PairingLink(host: "fe80::1", port: "47822", sessionId: "session-1234", code: "000042")
        XCTAssertEqual(PairingLink.parse(v6!.uri), v6)
        XCTAssertNil(PairingLink.parse("https://pair?h=x&p=1&s=12345678&c=123456"))
        XCTAssertNil(PairingLink(host: "", port: "47822", sessionId: "12345678", code: "123456"))
        XCTAssertNil(PairingLink(host: "host", port: "99999", sessionId: "12345678", code: "123456"))
        XCTAssertNil(PairingLink(host: "host", port: "47822", sessionId: "short", code: "123456"))
        XCTAssertNil(PairingLink(host: "host", port: "47822", sessionId: "12345678", code: "12345x"))
    }
}
