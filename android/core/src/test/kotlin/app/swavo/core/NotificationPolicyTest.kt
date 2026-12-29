package app.swavo.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class NotificationPolicyTest {
    private val prefs = NotificationPrefs()

    @Test fun offerCarriesActionsAndNoFileNames() {
        val n = NotificationPolicy.build(
            NotificationInput(NotificationKind.TRANSFER_STARTED, subjectId = "t-1", peerName = "Pixel 9 Pro", itemCount = 2, bytes = 2_000_000, direction = "in"),
            prefs, 1_000,
        )
        assertNotNull(n)
        n!!
        assertEquals("transfer-t-1-offer", n.key)
        assertEquals(listOf("accept", "decline"), n.actions.map { it.id })
        assertEquals("transfers", n.deepLink)
        assertFalse(n.body.contains(".jpg"))
        assertTrue(n.body.contains("Pixel 9 Pro"))
        assertTrue(n.body.contains("2 items"))
    }

    @Test fun prefsFilterKinds() {
        val p = NotificationPrefs().apply { clipboard = false; transferProgress = false }
        assertNull(NotificationPolicy.build(NotificationInput(NotificationKind.CLIPBOARD_SYNCED, "c1", "Studio Mac"), p, 1))
        assertNull(NotificationPolicy.build(NotificationInput(NotificationKind.TRANSFER_PROGRESS, "t1", "Pixel", progress = 0.4), p, 1))
        assertNotNull(NotificationPolicy.build(NotificationInput(NotificationKind.TRANSFER_COMPLETED, "t1", "Pixel"), p, 1))
    }

    @Test fun clipboardNeverIncludesText() {
        // The input does not even have a field for clipboard text; only the sender name goes in.
        val n = NotificationPolicy.build(NotificationInput(NotificationKind.CLIPBOARD_SYNCED, "c9", "Studio Mac"), prefs, 5)!!
        assertEquals("Clipboard synced", n.title)
        assertEquals("Text from Studio Mac is on your clipboard.", n.body)
        assertTrue(n.silent)
    }

    @Test fun progressAndCompletionShareTransferGroup() {
        val withProgress = NotificationPrefs().apply { transferProgress = true }
        val p = NotificationPolicy.build(NotificationInput(NotificationKind.TRANSFER_PROGRESS, "t7", "Pixel", progress = 0.42, itemCount = 3, bytes = 3_000_000), withProgress, 10)!!
        val d = NotificationPolicy.build(NotificationInput(NotificationKind.TRANSFER_COMPLETED, "t7", "Pixel", itemCount = 3, bytes = 3_000_000), withProgress, 20)!!
        assertEquals("transfer-t7-progress", p.key)
        assertEquals("transfer-t7-done", d.key)
        assertEquals("transfers", p.group)
        assertEquals("transfers", d.group)
        assertTrue(p.isProgress)
        assertTrue(p.body.startsWith("42%"))
        assertEquals("Transfer complete", d.title)
    }

    @Test fun failedTransferExplainsAndOffersOpen() {
        val n = NotificationPolicy.build(
            NotificationInput(NotificationKind.TRANSFER_FAILED, "t3", "Studio Mac", direction = "in", errorReason = "the device went offline\nbefore the last file finished"),
            prefs, 1,
        )!!
        assertEquals(NotificationPriority.HIGH, n.priority)
        assertTrue(n.body.startsWith("From Studio Mac: the device went offline before"))
        assertEquals("retry", n.actions.first().id)
    }

    @Test fun peerNamesAreSanitised() {
        val n = NotificationPolicy.build(
            NotificationInput(NotificationKind.DEVICE_CONNECTED, "dev-1", "Bad\u0007Name\nwith lines and a very very very very very very very very very very very very long tail"),
            prefs, 1,
        )!!
        assertFalse(n.title.contains("\n"))
        assertFalse(n.title.contains("\u0007"))
        assertTrue(n.title.length < 120)
    }

    @Test fun prefsRoundTripThroughJson() {
        val p = NotificationPrefs().apply { devices = false; sound = false; transferProgress = true; showDetails = false }
        val file: File = Files.createTempDirectory("swavo-notif").resolve("notifications.json").toFile()
        p.save(file)
        val back = NotificationPrefs.load(file)
        assertFalse(back.devices)
        assertFalse(back.sound)
        assertTrue(back.transferProgress)
        assertFalse(back.showDetails)
    }

    @Test fun pairingLinkRoundTrip() {
        val link = PairingLink.create("192.168.1.24", "47822", "session-abcdef12", "123 456")!!
        val uri = link.toUri()
        assertEquals("swavo://pair?h=192.168.1.24&p=47822&s=session-abcdef12&c=123456", uri)
        assertEquals(link, PairingLink.parse(uri))
        assertEquals(link, PairingLink.parse("  $uri  "))
    }

    @Test fun pairingLinkRejectsBadInput() {
        assertNull(PairingLink.parse("https://example.com/pair?h=1.2.3.4&p=1&s=session-123&c=123456"))
        assertNull(PairingLink.parse("swavo://pair?h=1.2.3.4&p=70000&s=session-123&c=123456"))
        assertNull(PairingLink.parse("swavo://pair?h=1.2.3.4&p=47822&s=short&c=123456"))
        assertNull(PairingLink.parse("swavo://pair?h=1.2.3.4&p=47822&s=session-123&c=12345"))
        assertNull(PairingLink.parse("not a link"))
        assertNull(PairingLink.create("bad host", "47822", "session-123", "123456"))
    }
}
