package app.swavo.android

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import app.swavo.core.ClipEntry
import app.swavo.core.DeviceInfo
import app.swavo.core.NearbyDevice
import app.swavo.core.NodeListener
import app.swavo.core.PairingSession
import app.swavo.core.PeerRecord
import app.swavo.core.ScreenshotNotice
import app.swavo.core.StateStore
import app.swavo.core.SwavoNode
import app.swavo.core.TransferRecord
import java.io.File

class SwavoApp : Application() {
    override fun onCreate() {
        super.onCreate()
        app = this
    }

    companion object {
        lateinit var app: SwavoApp
    }
}

/** Fans core callbacks out to the activity (when visible) and the service (always). */
object Hub : NodeListener {
    @Volatile var ui: NodeListener? = null
    @Volatile var service: NodeListener? = null

    private inline fun send(block: (NodeListener) -> Unit) {
        ui?.let(block)
        service?.let(block)
    }

    override fun onNearby(devices: List<NearbyDevice>) = send { it.onNearby(devices) }
    override fun onPeersChanged(peers: List<PeerRecord>) = send { it.onPeersChanged(peers) }
    override fun onPairingSession(session: PairingSession?) = send { it.onPairingSession(session) }
    override fun onPairingAnnounce(device: DeviceInfo, address: String, port: Int, sessionId: String) = send { it.onPairingAnnounce(device, address, port, sessionId) }
    override fun onPairingResult(ok: Boolean, peer: PeerRecord?, error: String) = send { it.onPairingResult(ok, peer, error) }
    override fun onPaired(peer: PeerRecord) = send { it.onPaired(peer) }
    override fun onConnection(peer: PeerRecord, connected: Boolean) = send { it.onConnection(peer, connected) }
    override fun onTransfer(transfer: TransferRecord) = send { it.onTransfer(transfer) }
    override fun onOffer(transfer: TransferRecord) = send { it.onOffer(transfer) }
    override fun onClipboard(entry: ClipEntry, incoming: Boolean) = send { it.onClipboard(entry, incoming) }
    override fun onScreenshot(peerId: String, notice: ScreenshotNotice) = send { it.onScreenshot(peerId, notice) }
    override fun onLog(line: String) = send { it.onLog(line) }
}

/** Process-wide node. The service keeps it running; the activity talks to the same instance. */
object Swavo {
    const val CH_ONGOING = "swavo-ongoing"
    const val CH_ALERTS = "swavo-alerts"

    @Volatile private var node: SwavoNode? = null

    fun node(ctx: Context): SwavoNode {
        node?.let { return it }
        synchronized(this) {
            node?.let { return it }
            val app = ctx.applicationContext
            val store = StateStore(File(app.filesDir, "state"))
            val defaultName = (Build.MODEL ?: "").ifBlank { "Android phone" }.trim()
            val n = SwavoNode(store, "android", defaultName, Hub)
            n.gallery = MediaGallery(app)
            n.move = MediaMove(app)
            n.accounts = AndroidAccounts(app)
            n.sourceResolver = { ref -> contentSource(app, ref) }
            node = n
            return n
        }
    }

    fun channels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH_ONGOING, "swavo running", NotificationManager.IMPORTANCE_LOW))
        nm.createNotificationChannel(NotificationChannel(CH_ALERTS, "files & screenshots", NotificationManager.IMPORTANCE_DEFAULT))
        AndroidNotifications.channels(ctx)
    }

    fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(
        ctx, 0, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    fun ongoing(ctx: Context): Notification {
        channels(ctx)
        return Notification.Builder(ctx, CH_ONGOING)
            .setSmallIcon(R.drawable.ic_stat_swavo)
            .setContentTitle("swavo is up")
            .setContentText("waiting for your paired devices")
            .setContentIntent(openApp(ctx))
            .setOngoing(true)
            .build()
    }

    fun alert(ctx: Context, id: Int, title: String, text: String, build: (Notification.Builder) -> Unit = {}) {
        channels(ctx)
        val b = Notification.Builder(ctx, CH_ALERTS)
            .setSmallIcon(R.drawable.ic_stat_swavo)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openApp(ctx))
            .setAutoCancel(true)
        build(b)
        ctx.getSystemService(NotificationManager::class.java).notify(id, b.build())
    }
}
