package app.swavo.android

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.database.ContentObserver
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.provider.MediaStore
import app.swavo.core.ClipEntry
import app.swavo.core.ItemStatus
import app.swavo.core.NodeListener
import app.swavo.core.NotificationInput
import app.swavo.core.NotificationKind
import app.swavo.core.PeerRecord
import app.swavo.core.ScreenshotNotice
import app.swavo.core.SwavoNode
import app.swavo.core.TransferRecord
import app.swavo.core.TransferStatus
import java.util.concurrent.Executors

/** Keeps the node alive while the app is not on screen, and watches for new screenshots. */
class SwavoService : Service(), NodeListener {
    private val binder = object : Binder() {
        fun node(): SwavoNode = this@SwavoService.node
    }
    private lateinit var node: SwavoNode
    private var watcher: ScreenshotWatcher? = null
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onCreate() {
        super.onCreate()
        Swavo.channels(this)
        node = Swavo.node(this)
        Hub.service = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(1, Swavo.ongoing(this))
        when (intent?.action) {
            ACTION_REWATCH -> {
                watcher?.stop()
                watcher = null
            }
            ACTION_OFFER -> {
                val id = intent.getStringExtra(EXTRA_ID)
                val key = intent.getStringExtra(EXTRA_KEY)
                val accept = intent.getBooleanExtra(EXTRA_ACCEPT, false)
                if (id != null) {
                    io.execute {
                        node.respondToOffer(id, accept)
                        main.post {
                            if (key != null) AndroidNotifications.cancel(this, key)
                            else getSystemService(NotificationManager::class.java).cancel(id.hashCode())
                        }
                    }
                }
            }
        }
        io.execute {
            if (!node.isRunning()) {
                try {
                    node.start()
                } catch (e: Exception) {
                    main.post { Swavo.alert(this, 4, "swavo couldn't start", e.message ?: "port 47822 may be in use") }
                }
            }
        }
        if (watcher == null) {
            watcher = ScreenshotWatcher(this) { notice ->
                io.execute {
                    val sent = try { node.notifyScreenshot(notice) } catch (_: Exception) { false }
                    if (!sent) {
                        main.post { Swavo.alert(this, 9, "screenshot saved", "${notice.name} is on your phone. pair a pc to send screenshots over.") }
                    }
                }
            }.also { it.start() }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        watcher?.stop()
        watcher = null
        Hub.service = null
        io.execute { if (node.isRunning()) node.stop() }
        io.shutdown()
        super.onDestroy()
    }

    // ---- callbacks from the core (background threads) ----

    override fun onOffer(transfer: TransferRecord) {
        // Privacy: only facts (peer name, count, size, kind) reach the policy — never file names.
        AndroidNotifications.raise(this, NotificationInput(
            kind = NotificationKind.TRANSFER_STARTED, subjectId = transfer.id, peerName = transfer.peerName,
            itemCount = transfer.items.size, bytes = transfer.totalBytes, direction = "in", transferKind = transfer.kind,
        ))
    }

    override fun onTransfer(transfer: TransferRecord) {
        val input = when (transfer.status) {
            TransferStatus.DONE -> NotificationInput(
                kind = NotificationKind.TRANSFER_COMPLETED, subjectId = transfer.id, peerName = transfer.peerName,
                itemCount = transfer.items.size, bytes = transfer.totalBytes, direction = transfer.direction, transferKind = transfer.kind,
            )
            TransferStatus.FAILED -> NotificationInput(
                kind = NotificationKind.TRANSFER_FAILED, subjectId = transfer.id, peerName = transfer.peerName,
                itemCount = transfer.items.size, bytes = transfer.totalBytes, direction = transfer.direction,
                transferKind = transfer.kind, errorReason = transfer.error,
            )
            TransferStatus.ACTIVE -> NotificationInput(
                kind = NotificationKind.TRANSFER_PROGRESS, subjectId = transfer.id, peerName = transfer.peerName,
                itemCount = transfer.items.size, bytes = transfer.totalBytes, direction = transfer.direction,
                transferKind = transfer.kind,
                progress = if (transfer.totalBytes > 0) transfer.transferredBytes.toDouble() / transfer.totalBytes else -1.0,
            )
            else -> null
        }
        if (input != null) AndroidNotifications.raise(this, input)
    }

    override fun onConnection(peer: PeerRecord, connected: Boolean) {
        if (connected) {
            AndroidNotifications.raise(this, NotificationInput(
                kind = NotificationKind.DEVICE_CONNECTED, subjectId = peer.deviceId, peerName = peer.name,
            ))
        }
    }

    override fun onClipboard(entry: ClipEntry, incoming: Boolean) {
        if (incoming) {
            // Only the sender name goes to the notification policy; clipboard text never does.
            AndroidNotifications.raise(this, NotificationInput(
                kind = NotificationKind.CLIPBOARD_SYNCED, subjectId = entry.id, peerName = entry.from,
            ))
        }
    }

    override fun onScreenshot(peerId: String, notice: ScreenshotNotice) {}

    companion object {
        const val ACTION_OFFER = "app.swavo.android.OFFER"
        const val ACTION_REWATCH = "app.swavo.android.REWATCH"
        const val EXTRA_ID = "id"
        const val EXTRA_ACCEPT = "accept"
        const val EXTRA_KEY = "key"

        fun start(ctx: Context) {
            ctx.startForegroundService(Intent(ctx, SwavoService::class.java))
        }

        /** Called after the user grants media permission so the screenshot watcher can register. */
        fun rewatch(ctx: Context) {
            ctx.startService(Intent(ctx, SwavoService::class.java).setAction(ACTION_REWATCH))
        }
    }
}

/** Watches MediaStore for new screenshots while the service runs. Needs media read permission. */
class ScreenshotWatcher(private val ctx: Context, private val onShot: (ScreenshotNotice) -> Unit) {
    private val handler = Handler(Looper.getMainLooper())
    private val prefs = ctx.getSharedPreferences("swavo-shots", Context.MODE_PRIVATE)
    private var observer: ContentObserver? = null
    private var lastSeen = 0L

    fun start() {
        val ok = if (Build.VERSION.SDK_INT >= 33) {
            ctx.checkSelfPermission(android.Manifest.permission.READ_MEDIA_IMAGES) == android.content.pm.PackageManager.PERMISSION_GRANTED
        } else {
            ctx.checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) == android.content.pm.PackageManager.PERMISSION_GRANTED
        }
        if (!ok) return
        lastSeen = maxOf(prefs.getLong("lastSeen", 0L), System.currentTimeMillis() - 1000L)
        prefs.edit().putLong("lastSeen", lastSeen).apply()
        val o = object : ContentObserver(handler) {
            override fun onChange(selfChange: Boolean, uri: Uri?) {
                check()
            }
        }
        observer = o
        try {
            ctx.contentResolver.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, o)
        } catch (_: Exception) {
            observer = null
        }
    }

    fun stop() {
        observer?.let { try { ctx.contentResolver.unregisterContentObserver(it) } catch (_: Exception) {} }
        observer = null
    }

    private fun check() {
        try {
            val cols = arrayOf(
                MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME,
                MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_ADDED, MediaStore.MediaColumns.DATE_MODIFIED,
            )
            ctx.contentResolver.query(
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cols,
                "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?", arrayOf("Screenshot%"),
                "${MediaStore.MediaColumns.DATE_ADDED} DESC",
            )?.use { c ->
                if (c.moveToFirst()) {
                    val id = c.getLong(0)
                    val name = c.getString(1) ?: "Screenshot.png"
                    val size = c.getLong(2)
                    val added = c.getLong(3) * 1000L
                    val modified = c.getLong(4) * 1000L
                    if (added > lastSeen) {
                        lastSeen = added
                        prefs.edit().putLong("lastSeen", added).apply()
                        val uri = android.content.ContentUris.withAppendedId(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, id)
                        onShot(ScreenshotNotice(uri.toString(), name, size, modified))
                    }
                }
            }
        } catch (_: Exception) {
        }
    }
}
