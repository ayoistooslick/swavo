package app.swavo.android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import app.swavo.core.NotificationInput
import app.swavo.core.NotificationKind
import app.swavo.core.NotificationPolicy
import app.swavo.core.NotificationPrefs
import app.swavo.core.NotificationPriority
import app.swavo.core.SwavoNotification

/**
 * Android notification delivery. Text, actions and dedupe come from the shared policy in :core;
 * this object only hands the result to Android's NotificationManager (real system notifications
 * with channels, groups and actions). SWAVO never draws a fake system notification and never puts
 * clipboard text or file names in one.
 */
object AndroidNotifications {
    private const val PREFS = "swavo-notifications"
    const val CH_ONGOING = "swavo-ongoing"
    const val CH_DEVICES = "swavo-devices"
    const val CH_TRANSFERS = "swavo-transfers"
    const val CH_CLIPBOARD = "swavo-clipboard"
    const val CH_ERRORS = "swavo-errors"
    private const val TEST_KEY = "test-notification"
    private val lastByKey = HashMap<String, Long>()

    fun prefs(ctx: Context): NotificationPrefs =
        NotificationPrefs.load(ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString("json", null))

    fun save(ctx: Context, p: NotificationPrefs) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("json", p.toJson().toString()).apply()
    }

    fun channels(ctx: Context) {
        val nm = ctx.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CH_ONGOING, "SWAVO running", NotificationManager.IMPORTANCE_LOW))
        nm.createNotificationChannel(NotificationChannel(CH_DEVICES, "Devices", NotificationManager.IMPORTANCE_DEFAULT))
        nm.createNotificationChannel(NotificationChannel(CH_TRANSFERS, "Transfers", NotificationManager.IMPORTANCE_DEFAULT))
        nm.createNotificationChannel(NotificationChannel(CH_CLIPBOARD, "Clipboard", NotificationManager.IMPORTANCE_LOW))
        nm.createNotificationChannel(NotificationChannel(CH_ERRORS, "Connection problems", NotificationManager.IMPORTANCE_DEFAULT))
    }

    private fun channelFor(kind: NotificationKind): String = when (kind) {
        NotificationKind.CLIPBOARD_SYNCED -> CH_CLIPBOARD
        NotificationKind.CONNECTION_ERROR -> CH_ERRORS
        NotificationKind.TRANSFER_STARTED, NotificationKind.TRANSFER_PROGRESS,
        NotificationKind.TRANSFER_COMPLETED, NotificationKind.TRANSFER_FAILED -> CH_TRANSFERS
        else -> CH_DEVICES
    }

    /** Applies preferences, dedupe and progress coalescing, then posts one system notification. */
    fun raise(ctx: Context, input: NotificationInput): SwavoNotification? {
        val p = prefs(ctx)
        val now = System.currentTimeMillis()
        val n = NotificationPolicy.build(input, p, now) ?: return null
        synchronized(lastByKey) {
            val last = lastByKey[n.key]
            if (last != null && now - last < maxOf(n.dedupeMs, NotificationPolicy.PROGRESS_INTERVAL_MS)) return null
            lastByKey[n.key] = now
        }
        try {
            channels(ctx)
            val b = Notification.Builder(ctx, channelFor(n.kind))
                .setSmallIcon(R.drawable.ic_stat_swavo)
                .setContentTitle(n.title)
                .setContentText(n.body)
                .setStyle(Notification.BigTextStyle().bigText(n.body))
                .setAutoCancel(true)
                .setContentIntent(openIntent(ctx, n.deepLink, n.key.hashCode()))
                .setGroup("swavo-" + n.group)
            if (n.isProgress) b.setProgress(100, (n.progress * 100).toInt(), false)
            if (n.priority == NotificationPriority.HIGH) b.setCategory(Notification.CATEGORY_EVENT)
            if (n.silent || !p.sound) b.setSound(null)
            for (a in n.actions) {
                if (a.id == "open") continue
                val pi = when (a.id) {
                    "accept", "decline" -> offerIntent(ctx, n.key, a.id == "accept")
                    else -> openIntent(ctx, n.deepLink, (n.key + a.id).hashCode())
                }
                b.addAction(Notification.Action.Builder(null, a.title, pi).build())
            }
            ctx.getSystemService(NotificationManager::class.java).notify(n.key, n.key.hashCode(), b.build())
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS was denied; the in-app feed still shows the event.
        } catch (_: Exception) {
        }
        return n
    }

    fun cancel(ctx: Context, key: String) {
        try {
            ctx.getSystemService(NotificationManager::class.java).cancel(key, key.hashCode())
        } catch (_: Exception) {
        }
    }

    fun showTest(ctx: Context) {
        try {
            channels(ctx)
            val b = Notification.Builder(ctx, CH_DEVICES)
                .setSmallIcon(R.drawable.ic_stat_swavo)
                .setContentTitle("Notifications are on")
                .setContentText("SWAVO will tell you when a device connects or a transfer lands.")
                .setAutoCancel(true)
                .setContentIntent(openIntent(ctx, "settings", 9001))
            ctx.getSystemService(NotificationManager::class.java).notify(TEST_KEY, 9001, b.build())
        } catch (_: Exception) {
        }
    }

    private fun openIntent(ctx: Context, section: String, req: Int): PendingIntent {
        val i = Intent(ctx, MainActivity::class.java)
            .setAction(Intent.ACTION_VIEW)
            .setData(Uri.parse("swavo://open/" + section))
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        return PendingIntent.getActivity(ctx, req, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }

    private fun offerIntent(ctx: Context, key: String, accept: Boolean): PendingIntent {
        var id = key
        if (id.startsWith("transfer-")) id = id.removePrefix("transfer-")
        if (id.endsWith("-offer")) id = id.removeSuffix("-offer")
        val i = Intent(ctx, SwavoService::class.java)
            .setAction(SwavoService.ACTION_OFFER)
            .putExtra(SwavoService.EXTRA_ID, id)
            .putExtra(SwavoService.EXTRA_KEY, key)
            .putExtra(SwavoService.EXTRA_ACCEPT, accept)
        return PendingIntent.getService(ctx, (key + accept).hashCode(), i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
}
