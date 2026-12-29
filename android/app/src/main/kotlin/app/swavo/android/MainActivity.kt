package app.swavo.android

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import app.swavo.core.GoogleAccount
import app.swavo.core.ItemStatus
import app.swavo.core.MoveCategory
import app.swavo.core.NearbyDevice
import app.swavo.core.NodeListener
import app.swavo.core.NotificationKind
import app.swavo.core.NotificationPrefs
import app.swavo.core.PairingLink
import app.swavo.core.PairingSession
import app.swavo.core.PeerRecord
import app.swavo.core.SwavoNode
import app.swavo.core.TransferRecord
import app.swavo.core.TransferSource
import app.swavo.core.TransferStatus
import app.swavo.core.VERSION_NAME
import java.util.concurrent.Executors

class MainActivity : Activity(), NodeListener {
    private lateinit var node: SwavoNode
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()

    private lateinit var content: FrameLayout
    private lateinit var statusLabel: TextView
    private val tabs = LinkedHashMap<String, TextView>()
    private var tab = "home"

    private var nearby: List<NearbyDevice> = emptyList()
    private var pairing: PairingSession? = null
    private var moveCats: List<MoveCategory>? = null
    private var pcAccounts: List<GoogleAccount> = emptyList()
    private var pcAccountsFrom: String? = null
    private var clipDraft = ""
    private var clipboard: ClipboardManager? = null
    private var clipListening = false
    private var suppressClip = false
    private var lastLocalClip: String? = null
    private var pendingShareAccounts = false
    private var active = false

    private val clipListener = ClipboardManager.OnPrimaryClipChangedListener {
        if (suppressClip) {
            suppressClip = false
            return@OnPrimaryClipChangedListener
        }
        val text = primaryClipText()
        if (!text.isNullOrEmpty() && text != lastLocalClip && node.settings.clipboardEnabled) {
            lastLocalClip = text
            io.execute { node.sendClipboard(text) }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        adoptTheme()
        node = Swavo.node(this)
        clipboard = getSystemService(ClipboardManager::class.java)
        setContentView(buildRoot())
        SwavoService.start(this)
        askPermissions()
        handleShare(intent)
        handleDeepLink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShare(intent)
        handleDeepLink(intent)
    }

    override fun onStart() {
        super.onStart()
        active = true
        Hub.ui = this
        render()
    }

    override fun onResume() {
        super.onResume()
        startClipListening()
        render()
    }

    override fun onPause() {
        stopClipListening()
        super.onPause()
    }

    override fun onStop() {
        active = false
        if (Hub.ui === this) Hub.ui = null
        super.onStop()
    }

    override fun onDestroy() {
        io.shutdown()
        super.onDestroy()
    }

    // ------------------------------------------------------------------ layout

    private fun buildRoot(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = ambient()
            fitsSystemWindows = true
            setPadding(0, dp(10), 0, 0)
        }
        val header = hrow().apply { setPadding(dp(20), dp(6), dp(20), dp(6)) }
        header.addView(ImageView(this).apply {
            setImageResource(if (darkMode) R.drawable.swavo_wordmark_dark else R.drawable.swavo_wordmark)
            adjustViewBounds = true
            layoutParams = LinearLayout.LayoutParams(dp(128), dp(40))
        })
        header.addView(gapH())
        statusLabel = label("…", 11.5f, MUTED, bold = true).apply {
            gravity = Gravity.CENTER
            setPadding(dp(10), dp(5), dp(10), dp(5))
            background = pill(GLASS_STRONG, 999, GLASS_STROKE)
        }
        header.addView(statusLabel)
        root.addView(header)

        val tabRow = hrow().apply {
            setPadding(dp(8), dp(6), dp(8), dp(6))
            background = pill(GLASS, 28, GLASS_STROKE)
        }
        val names = listOf("home" to "Home", "move" to "Move", "send" to "Send", "you" to "You")
        for ((id, text) in names) {
            val t = label(text, 13.5f, MUTED, bold = true).apply {
                gravity = Gravity.CENTER
                setPadding(dp(6), dp(9), dp(6), dp(9))
                setOnClickListener { select(id) }
            }
            t.layoutParams = LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginStart = dp(3); marginEnd = dp(3)
            }
            tabs[id] = t
            tabRow.addView(t)
        }
        styleTabs("home")
        root.addView(tabRow, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
            setMargins(dp(16), dp(8), dp(16), dp(4))
        })

        content = FrameLayout(this)
        root.addView(content, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0).apply { weight = 1f })
        return root
    }

    private fun styleTabs(selected: String) {
        for ((k, v) in tabs) {
            v.setTextColor(if (k == selected) PAPER else MUTED)
            v.background = if (k == selected) pill(INK, 999) else null
        }
    }

    private fun select(id: String) {
        tab = id
        styleTabs(id)
        if (id == "move") loadMoveCategories()
        if (id == "send" || id == "you") loadPcAccounts()
        render()
    }

    private fun render() {
        if (!active) return
        statusLabel.text = when {
            node.peers.isEmpty() -> "Not paired yet"
            node.peers.any { node.isConnected(it.deviceId) } -> "Connected"
            else -> "Offline"
        }
        val scroll = ScrollView(this).apply { isFillViewport = true; setBackgroundColor(0) }
        // On tablets and Chromebooks the content sits in a readable centred column.
        val wide = resources.configuration.screenWidthDp >= 840
        val side = if (wide) dp(24) else dp(20)
        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(side, dp(10), side, dp(28))
        }
        if (wide) {
            col.layoutParams = FrameLayout.LayoutParams(dp(760), LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                gravity = Gravity.CENTER_HORIZONTAL
            }
        }
        when (tab) {
            "home" -> renderHome(col)
            "move" -> renderMove(col)
            "send" -> renderSend(col)
            else -> renderYou(col)
        }
        scroll.addView(col)
        content.removeAllViews()
        content.addView(scroll)
    }

    private fun refresh() = main.post { render() }

    private fun firstConnected(): PeerRecord? = node.peers.firstOrNull { node.isConnected(it.deviceId) }

    private fun section(text: String): TextView = label(text.uppercase(), 11.5f, MUTED, bold = true).apply {
        setPadding(0, dp(8), 0, dp(8))
        letterSpacing = 0.08f
    }

    // ------------------------------------------------------------------ home

    private fun renderHome(c: LinearLayout) {
        val peers = node.peers.toList()
        if (peers.isEmpty()) {
            c.addView(headline("Your phone, on your PC."))
            c.addView(lead("Pair once on your Wi-Fi. SWAVO finds the other device and reconnects on its own. No account, no cloud."))
            c.addView(gapV(14))
            val hero = card()
            hero.addView(label("Bring your devices together", 16f, INK, bold = true))
            hero.addView(gapV(10))
            hero.addView(stepRow(1, "Open SWAVO on both devices on the same Wi-Fi network."))
            hero.addView(gapV(8))
            hero.addView(stepRow(2, "Show a pairing code here. A six-digit code appears."))
            hero.addView(gapV(8))
            hero.addView(stepRow(3, "Type the code on the other device. Both say paired."))
            c.addView(hero)
            c.addView(gapV(4))
        }
        val session = pairing
        val pairCard = card()
        if (session != null && !session.expired()) {
            pairCard.addView(label("PAIRING MODE IS ON", 11.5f, MUTED, bold = true).apply { letterSpacing = 0.08f })
            pairCard.addView(gapV(6))
            pairCard.addView(label(session.code.chunked(3).joinToString(" "), 42f, INK, bold = true, mono = true))
            pairCard.addView(label("Single use. It stops working after two minutes.", 13f, MUTED))
            pairCard.addView(gapV(12))
            pairCard.addView(btn("Cancel pairing") { io.execute { node.cancelPairing() } })
        } else {
            pairCard.addView(label("Pair another device", 16f, INK, bold = true))
            pairCard.addView(gapV(6))
            pairCard.addView(label("Show a code here and type it on the other device.", 13.5f, MUTED))
            pairCard.addView(gapV(12))
            pairCard.addView(btn("Show pairing code", true) {
                io.execute { runCatching { node.startPairing() } }
            })
        }
        pairCard.addView(gapV(10))
        pairCard.addView(btn("Pair manually") { promptManualPair() })
        c.addView(pairCard)

        val joinable = nearby.filter { !it.paired && it.pairingSession != null }
        if (peers.isEmpty() || joinable.isNotEmpty() || nearby.isNotEmpty()) {
            c.addView(section("Nearby"))
            if (nearby.isEmpty()) {
                c.addView(emptyState("No devices found yet", "Open SWAVO on another device on the same Wi-Fi. Devices announce themselves on UDP 47821 — give it a few seconds."))
            }
            for (d in nearby) {
                val row = card()
                val h = hrow()
                val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
                col.addView(label(d.device.name, 16f, INK, bold = true))
                col.addView(label("${d.device.platform} · ${d.address}" + (if (d.paired) " · paired" else ""), 12.5f, MUTED))
                h.addView(col, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
                if (d.pairingSession != null && !d.paired) {
                    h.addView(btn("join") { promptJoin(d) })
                }
                row.addView(h)
                c.addView(row)
            }
        }

        if (peers.isNotEmpty()) {
            c.addView(section("Paired devices"))
            for (p in peers) {
                val connected = node.isConnected(p.deviceId)
                val card = card()
                val h = hrow()
                val dot = View(this).apply { background = pill(if (connected) OK else PAPER, 999, if (connected) 0 else HAIR) }
                h.addView(dot, LinearLayout.LayoutParams(dp(10), dp(10)).apply { marginEnd = dp(10) })
                val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
                col.addView(label(p.name, 16.5f, INK, bold = true))
                col.addView(label(if (connected) "Connected · ${p.platform}" else "Offline — reconnects when it can · seen ${agoLabel(p.lastSeen)}", 12.5f, MUTED))
                h.addView(col, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
                card.addView(h)
                card.addView(gapV(8))
                card.addView(label("key ${p.fingerprint.take(20)}…", 11.5f, MUTED, mono = true))
                card.addView(gapV(12))
                val row = hrow()
                if (!connected) {
                    row.addView(btn("Connect") { io.execute { node.connectPeer(p.deviceId) } })
                    row.addView(gapH())
                }
                row.addView(btn("Revoke access") {
                    io.execute {
                        node.revokePeer(p.deviceId)
                        refresh()
                    }
                })
                card.addView(row)
                c.addView(card)
            }
        }
    }

    private fun promptJoin(d: NearbyDevice) {
        val sessionId = d.pairingSession ?: return
        val input = input("6-digit code", numeric = true, mono = true).apply {
            setPadding(dp(14), dp(12), dp(14), dp(12))
        }
        AlertDialog.Builder(this)
            .setTitle("code on ${d.device.name}")
            .setView(LinearLayout(this).apply {
                setPadding(dp(20), dp(8), dp(20), 0)
                addView(input)
            })
            .setPositiveButton("join") { _, _ ->
                val code = input.text.toString().trim()
                io.execute {
                    val peer = node.joinPairing(d.address, d.port, sessionId, code)
                    if (peer == null) {
                        main.post { toast("that code didn't match.") }
                    } else {
                        main.post { toast("paired with ${peer.name}.") }
                    }
                    refresh()
                }
            }
            .setNegativeButton("never mind", null)
            .show()
    }

    // ------------------------------------------------------------------ move

    private fun loadMoveCategories() {
        io.execute {
            val cats = runCatching { node.move?.categories() ?: emptyList() }.getOrDefault(emptyList())
            moveCats = cats
            refresh()
        }
    }

    private fun renderMove(c: LinearLayout) {
        c.addView(headline("SWAVO MOVE"))
        c.addView(gapV(8))
        c.addView(lead("What is on this phone, ready to come with you. Your other device picks from this list — nothing leaves until you choose it there."))
        c.addView(gapV(16))
        val peer = firstConnected()
        if (peer == null) {
            val note = card()
            note.addView(label("No device connected", 15.5f, INK, bold = true))
            note.addView(gapV(4))
            note.addView(label("open swavo on your pc and connect, then the move screen on the pc wakes up with these lists.", 13.5f, MUTED))
            c.addView(note)
        } else {
            c.addView(label("${peer.name} is connected and can see this list now.", 13.5f, ACCENT_TEXT, bold = true))
            c.addView(gapV(12))
        }
        val cats = moveCats
        if (cats == null) {
            c.addView(label("counting things…", 14f, MUTED))
            return
        }
        for (cat in cats) {
            val row = card()
            val h = hrow()
            val col = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            col.addView(label(cat.title, 16f, INK, bold = true))
            col.addView(label(if (cat.count == 0) "nothing here yet" else "${cat.count} ${if (cat.count == 1) "file" else "files"} · ${bytesLabel(cat.bytes)}", 13f, MUTED))
            h.addView(col, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
            row.addView(h)
            c.addView(row)
        }
        c.addView(gapV(6))
        c.addView(btn("recount") { loadMoveCategories() })
        c.addView(gapV(10))
        c.addView(label("tip: photos, videos and contacts need their permissions granted before they show up here.", 12.5f, MUTED))
    }

    // ------------------------------------------------------------------ send

    private fun renderSend(c: LinearLayout) {
        c.addView(headline("send"))
        c.addView(gapV(8))
        val peer = firstConnected()
        if (peer == null) {
            val note = card()
            note.addView(label("No device connected", 15.5f, INK, bold = true))
            note.addView(gapV(4))
            note.addView(label("pair a pc on the home tab, or wait for it to come back. then everything here starts working.", 13.5f, MUTED))
            c.addView(note)
        } else {
            c.addView(label("Sending to ${peer.name}.", 13.5f, ACCENT_TEXT, bold = true))
        }
        c.addView(gapV(12))

        val files = card()
        files.addView(label("what's coming with you?", 16f, INK, bold = true))
        files.addView(gapV(4))
        files.addView(label("pick anything the phone can read. it streams straight over, even big ones.", 13f, MUTED))
        files.addView(gapV(12))
        files.addView(btn("pick files", true) { pickFiles() })
        c.addView(files)

        val clip = card()
        clip.addView(label("shared clipboard", 16f, INK, bold = true))
        clip.addView(gapV(6))
        clip.addView(toggle("sync the clipboard", "text only. passwords and one-time codes never leave the device. android only lets swavo read the clipboard while this screen is open.", node.settings.clipboardEnabled) { v ->
            io.execute { node.updateSettings { it.clipboardEnabled = v } }
            if (v) startClipListening() else stopClipListening()
            refresh()
        })
        clip.addView(gapV(10))
        val row = hrow()
        val edit = input("type or paste something", clipDraft)
        edit.addTextChangedListener(object : android.text.TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: android.text.Editable?) { clipDraft = s?.toString() ?: "" }
        })
        row.addView(edit, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = dp(8) })
        row.addView(btn("send") {
            val text = clipDraft.trim()
            if (text.isEmpty()) { toast("nothing to send."); return@btn }
            io.execute {
                val ok = node.sendClipboard(text)
                main.post {
                    if (ok) {
                        clipDraft = ""
                        toast("clipboard sent.")
                        render()
                    } else {
                        toast(if (!node.settings.clipboardEnabled) "turn sync on first." else if (firstConnected() == null) "nobody to send it to." else "that looks like a secret — kept it on this phone.")
                    }
                }
            }
        })
        clip.addView(row)
        c.addView(clip)

        c.addView(section("history"))
        val list = node.transfers.sortedByDescending { it.createdAt }.take(30)
        if (list.isEmpty()) {
            c.addView(label("nothing has moved yet. your transfers will show up here.", 14f, MUTED))
        }
        for (t in list) c.addView(transferCard(t))
    }

    private fun transferCard(t: TransferRecord): View {
        val card = card()
        val head = hrow()
        val dir = if (t.direction == "out") "to ${t.peerName}" else "from ${t.peerName}"
        head.addView(label("${t.kind} · $dir", 12.5f, MUTED, bold = true), LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        head.addView(label(statusWord(t), 12.5f, if (t.status == TransferStatus.FAILED) BAD else MUTED, bold = true))
        card.addView(head)
        card.addView(gapV(6))
        val names = t.items.take(2).joinToString(", ") { it.name } + if (t.items.size > 2) " +${t.items.size - 2} more" else ""
        card.addView(label(names.ifBlank { "no items" }, 15f, INK, bold = true))
        if (t.totalBytes > 0) {
            card.addView(gapV(4))
            val bar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
                max = 1000
                progress = ((t.transferredBytes.toDouble() / t.totalBytes) * 1000).toInt().coerceIn(0, 1000)
                progressTintList = android.content.res.ColorStateList.valueOf(ORANGE)
                progressBackgroundTintList = android.content.res.ColorStateList.valueOf(HAIR)
            }
            card.addView(bar, LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, dp(6)))
            card.addView(gapV(6))
            card.addView(label("${bytesLabel(t.transferredBytes)} of ${bytesLabel(t.totalBytes)}${if (t.failedCount > 0) " · ${t.failedCount} didn't make it" else ""}", 12.5f, MUTED))
        }
        if (t.error.isNotBlank()) {
            card.addView(gapV(4))
            card.addView(label(t.error, 12.5f, BAD))
        }
        val canCancel = t.status == TransferStatus.ACTIVE || t.status == TransferStatus.QUEUED || t.status == TransferStatus.PAUSED
        val canRetry = t.status == TransferStatus.FAILED || t.status == TransferStatus.CANCELLED || t.status == TransferStatus.PARTIAL || (t.status == TransferStatus.DONE && t.failedCount > 0)
        if (canCancel || canRetry) {
            card.addView(gapV(10))
            val row = hrow()
            if (canCancel) row.addView(btn("cancel") { io.execute { node.cancelTransfer(t.id); refresh() } })
            if (canCancel && canRetry) row.addView(gapH())
            if (canRetry) row.addView(btn("retry") { io.execute { node.retryTransfer(t.id); refresh() } })
            card.addView(row)
        }
        return card
    }

    private fun statusWord(t: TransferRecord): String = when (t.status) {
        TransferStatus.DONE -> "all yours."
        TransferStatus.ACTIVE -> "moving"
        TransferStatus.QUEUED -> "waiting"
        TransferStatus.PAUSED -> "paused"
        TransferStatus.FAILED -> "didn't land"
        TransferStatus.CANCELLED -> "cancelled"
        TransferStatus.PARTIAL -> "partly there"
        else -> t.status
    }

    private fun pickFiles() {
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        @Suppress("DEPRECATION")
        startActivityForResult(i, REQ_PICK)
    }

    @Deprecated("Activity result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PICK || resultCode != RESULT_OK || data == null) return
        val uris = ArrayList<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { uris.add(it) }
        } else {
            data.data?.let { uris.add(it) }
        }
        if (uris.isEmpty()) return
        val sources = ArrayList<TransferSource>()
        for (u in uris) {
            try {
                contentResolver.takePersistableUriPermission(u, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } catch (_: Exception) {
            }
            contentSource(this, u.toString())?.let { sources.add(it) }
        }
        if (sources.isEmpty()) { toast("couldn't read those."); return }
        io.execute {
            val peer = firstConnected()
            if (peer == null) {
                main.post { toast("pair a pc first — nothing to send to yet.") }
                return@execute
            }
            node.queueTransfer(peer.deviceId, "share", sources)
            main.post { toast("heading to ${peer.name}.") }
            refresh()
        }
    }

    // ------------------------------------------------------------------ you

    private fun loadPcAccounts() {
        val peer = firstConnected() ?: run { pcAccounts = emptyList(); pcAccountsFrom = null; return }
        io.execute {
            val list = runCatching { node.googleAccounts(peer.deviceId) ?: emptyList() }.getOrDefault(emptyList())
            if (list.isNotEmpty() || pcAccountsFrom != peer.deviceId) {
                pcAccounts = list
                pcAccountsFrom = if (list.isNotEmpty()) peer.deviceId else null
            }
            refresh()
        }
    }

    private fun renderYou(c: LinearLayout) {
        c.addView(headline("Settings"))

        val nameCard = card()
        nameCard.addView(label("this device", 12.5f, MUTED, bold = true))
        nameCard.addView(gapV(8))
        val nameEdit = input("name your phone", node.settings.deviceName)
        nameCard.addView(nameEdit)
        nameCard.addView(gapV(10))
        nameCard.addView(btn("save name") {
            val v = nameEdit.text.toString().trim()
            if (v.isEmpty()) { toast("give it a name first."); return@btn }
            io.execute {
                node.updateSettings { it.deviceName = v }
                main.post { toast("saved.") }
                refresh()
            }
            toast("saved.")
        })
        nameCard.addView(gapV(10))
        nameCard.addView(label("key ${node.identity.fingerprint.take(32)}…", 11.5f, MUTED, mono = true))
        nameCard.addView(gapV(2))
        nameCard.addView(label("files from your pc land in swavo's own folder on this phone. originals are never touched.", 12.5f, MUTED))
        c.addView(nameCard)

        val basics = card()
        basics.addView(label("the basics", 12.5f, MUTED, bold = true))
        basics.addView(gapV(10))
        basics.addView(toggle("take files without asking", "off means swavo asks before anything from your pc is saved.", node.settings.autoAcceptFiles) { v ->
            io.execute { node.updateSettings { it.autoAcceptFiles = v } }
        })
        basics.addView(gapV(14))
        basics.addView(toggle("take screenshots from my pc automatically", "when a screenshot lands on this phone from the pc, don't ask.", node.settings.screenshotAutoAccept) { v ->
            io.execute { node.updateSettings { it.screenshotAutoAccept = v } }
        })
        basics.addView(gapV(14))
        basics.addView(toggle("keep clipboard history", "just the last few things, on this phone only.", node.settings.clipboardHistoryEnabled) { v ->
            io.execute { node.updateSettings { it.clipboardHistoryEnabled = v } }
        })
        basics.addView(gapV(14))
        basics.addView(toggle("share google account names with my pc", "names only. lets your pc show your google accounts (one tap away from real google sign-in). no passwords. no cookies. no tokens. ever.", node.settings.shareGoogleAccounts) { v ->
            if (v && checkSelfPermission(Manifest.permission.GET_ACCOUNTS) != PackageManager.PERMISSION_GRANTED) {
                pendingShareAccounts = true
                requestPermissions(arrayOf(Manifest.permission.GET_ACCOUNTS), REQ_PERMS)
            } else {
                io.execute {
                    node.updateSettings { it.shareGoogleAccounts = v }
                    refresh()
                }
            }
        })
        c.addView(basics)

        val google = card()
        google.addView(label("google continuity", 12.5f, MUTED, bold = true))
        google.addView(gapV(8))
        google.addView(label("swavo never copies your google login. your pc opens google's real sign-in with the account name filled in, and google does the rest.", 13.5f, INK))
        google.addView(gapV(10))
        if (node.settings.shareGoogleAccounts && checkSelfPermission(Manifest.permission.GET_ACCOUNTS) == PackageManager.PERMISSION_GRANTED) {
            val mine = runCatching { node.accounts?.googleAccounts() ?: emptyList() }.getOrDefault(emptyList())
            if (mine.isEmpty()) {
                google.addView(label("no google accounts on this phone.", 13.5f, MUTED))
            } else {
                google.addView(label("on this phone (your pc can see these)", 12.5f, MUTED, bold = true))
                for (a in mine) google.addView(label("· ${a.email}", 15f, INK, bold = true).apply { setPadding(0, dp(4), 0, 0) })
            }
        } else {
            google.addView(label("turn on account sharing above to let your pc list the google accounts on this phone.", 13.5f, MUTED))
        }
        google.addView(gapV(12))
        if (pcAccounts.isNotEmpty() && pcAccountsFrom != null) {
            google.addView(label("on your pc", 12.5f, MUTED, bold = true))
            for (a in pcAccounts) google.addView(label("· ${a.email}", 15f, INK, bold = true).apply { setPadding(0, dp(4), 0, 0) })
            google.addView(gapV(4))
            google.addView(label("open swavo on your pc and hit 'open google sign-in' there. google asks you for the password, not swavo.", 12.5f, MUTED))
        } else if (firstConnected() != null) {
            google.addView(label("your pc hasn't shared any account names. it can, on its end.", 13f, MUTED))
        }
        google.addView(gapV(12))
        google.addView(label("what's legal to automate here is automated; the rest is real google sign-in on the pc. see docs/google-continuity.md. ", 11.5f, MUTED))
        c.addView(google)

        val np = AndroidNotifications.prefs(this)
        val notif = card()
        notif.addView(label("notifications", 12.5f, MUTED, bold = true))
        notif.addView(gapV(6))
        notif.addView(label("swavo uses Android's real notification system. titles never include clipboard text or file names.", 12.5f, MUTED))
        notif.addView(gapV(12))
        fun saveNotif(change: (NotificationPrefs) -> Unit) {
            val p = AndroidNotifications.prefs(this)
            change(p)
            AndroidNotifications.save(this, p)
            refresh()
        }
        notif.addView(toggle("device connects", null, np.devices) { v -> saveNotif { it.devices = v } })
        notif.addView(gapV(12))
        notif.addView(toggle("pairing requests", null, np.pairingRequests) { v -> saveNotif { it.pairingRequests = v } })
        notif.addView(gapV(12))
        notif.addView(toggle("transfer finished or failed", null, np.transfers) { v -> saveNotif { it.transfers = v } })
        notif.addView(gapV(12))
        notif.addView(toggle("transfer progress (quiet)", null, np.transferProgress) { v -> saveNotif { it.transferProgress = v } })
        notif.addView(gapV(12))
        notif.addView(toggle("clipboard synced (no text shown)", null, np.clipboard) { v -> saveNotif { it.clipboard = v } })
        notif.addView(gapV(12))
        notif.addView(toggle("connection errors", null, np.errors) { v -> saveNotif { it.errors = v } })
        notif.addView(gapV(12))
        notif.addView(toggle("show sizes and item counts", null, np.showDetails) { v -> saveNotif { it.showDetails = v } })
        notif.addView(gapV(12))
        notif.addView(toggle("play a sound", null, np.sound) { v -> saveNotif { it.sound = v } })
        notif.addView(gapV(14))
        notif.addView(btn("send a test notification") {
            if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_PERMS)
                toast("allow notifications first, then tap again.")
            } else {
                AndroidNotifications.showTest(this)
                toast("sent. check your notification shade.")
            }
        })
        c.addView(notif)

        val bg = card()
        bg.addView(label("keep it awake", 12.5f, MUTED, bold = true))
        bg.addView(gapV(6))
        bg.addView(label("android likes to nap apps. if transfers stall while swavo is in the background, let swavo ignore battery optimisation.", 13.5f, INK))
        bg.addView(gapV(10))
        bg.addView(btn("battery settings") { openBatterySettings() })
        c.addView(bg)

        c.addView(label("SWAVO $VERSION_NAME · Android · No account, no cloud, nothing to sign up for.", 12.5f, MUTED).apply { setPadding(0, dp(4), 0, 0) })
    }

    // ------------------------------------------------------------------ deep links and manual pairing

    private fun handleDeepLink(intent: Intent?) {
        val data = intent?.data ?: return
        if (!data.scheme.equals("swavo", ignoreCase = true)) return
        when (data.host?.lowercase()) {
            "pair" -> {
                val link = PairingLink.parse(data.toString())
                if (link == null) toast("that pairing link isn't valid.") else main.post { promptManualPair(link.toUri()) }
            }
            "open" -> {
                val section = data.pathSegments?.firstOrNull() ?: "devices"
                select(when (section) {
                    "move" -> "move"
                    "transfers", "send", "clipboard", "pairing", "offers" -> "send"
                    "settings", "you", "notifications" -> "you"
                    else -> "home"
                })
            }
        }
    }

    /** Manual pairing for containers and Chromebooks where UDP discovery is blocked. */
    private fun promptManualPair(prefill: String? = null) {
        val box = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(20), dp(8), dp(20), 0) }
        box.addView(label("use this when devices can't discover each other, for example inside a Linux container on a Chromebook. paste the other device's swavo://pair? link, or type the details.", 13f, MUTED))
        box.addView(gapV(10))
        val link = input("swavo://pair?… link", prefill ?: "")
        val host = input("host or IP address")
        val port = input("port", node.settings.listenPort.toString(), numeric = true)
        val session = input("session id", mono = true)
        val code = input("six-digit code", numeric = true)
        box.addView(link)
        box.addView(gapV(8))
        box.addView(btn("use link") {
            val l = PairingLink.parse(link.text.toString())
            if (l == null) toast("that pairing link isn't valid.") else {
                host.setText(l.host); port.setText(l.port.toString()); session.setText(l.sessionId); code.setText(l.code)
                toast("details filled in. tap Pair.")
            }
        })
        box.addView(gapV(10))
        box.addView(label("host", 12f, MUTED, bold = true)); box.addView(host)
        box.addView(gapV(8))
        box.addView(label("port", 12f, MUTED, bold = true)); box.addView(port)
        box.addView(gapV(8))
        box.addView(label("session id", 12f, MUTED, bold = true)); box.addView(session)
        box.addView(gapV(8))
        box.addView(label("six-digit code", 12f, MUTED, bold = true)); box.addView(code)
        val scroller = ScrollView(this).apply { addView(box) }
        AlertDialog.Builder(this)
            .setTitle("Pair manually")
            .setView(scroller)
            .setPositiveButton("Pair") { _, _ ->
                val raw = link.text.toString().trim()
                val parsed = if (raw.isNotEmpty()) PairingLink.parse(raw) else null
                val target = parsed ?: PairingLink.create(host.text.toString(), port.text.toString(), session.text.toString(), code.text.toString())
                if (target == null) {
                    toast("check the details — host, port, session id and six-digit code are all needed.")
                } else {
                    toast("asking ${target.host} to pair…")
                    io.execute {
                        val peer = node.joinPairing(target.host, target.port, target.sessionId, target.code)
                        main.post {
                            toast(if (peer == null) "that code didn't match." else "paired with ${peer.name}.")
                            refresh()
                        }
                    }
                }
            }
            .setNegativeButton("Cancel", null)
            .show()
    }

    private fun openBatterySettings() {
        try {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
        } catch (_: Exception) {
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            } catch (_: Exception) {
                toast("no battery settings screen on this phone.")
            }
        }
    }

    // ------------------------------------------------------------------ clipboard

    private fun primaryClipText(): String? {
        val cm = clipboard ?: return null
        val clip = cm.primaryClip ?: return null
        if (clip.itemCount == 0) return null
        val item = clip.getItemAt(0)
        return item.coerceToText(this)?.toString()
    }

    private fun startClipListening() {
        if (clipListening || !node.settings.clipboardEnabled) return
        val cm = clipboard ?: return
        cm.addPrimaryClipChangedListener(clipListener)
        clipListening = true
    }

    private fun stopClipListening() {
        if (!clipListening) return
        clipboard?.removePrimaryClipChangedListener(clipListener)
        clipListening = false
    }

    // ------------------------------------------------------------------ share intent

    private fun handleShare(intent: Intent?) {
        if (intent == null) return
        when (intent.action) {
            Intent.ACTION_SEND -> {
                val type = intent.type ?: ""
                val stream = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java) else @Suppress("DEPRECATION") intent.getParcelableExtra(Intent.EXTRA_STREAM)
                if (stream != null) {
                    queueShared(listOf(stream), type)
                } else if (type.startsWith("text/")) {
                    val text = intent.getStringExtra(Intent.EXTRA_TEXT)
                    if (!text.isNullOrBlank()) {
                        sharingText(text)
                    }
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val list = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) else @Suppress("DEPRECATION") intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
                if (!list.isNullOrEmpty()) queueShared(list, intent.type ?: "")
            }
        }
    }

    private fun sharingText(text: String) {
        io.execute {
            val peer = firstConnected()
            if (peer == null) {
                main.post { toast("pair a pc first — nothing to share with yet.") }
                return@execute
            }
            val ok = node.sendClipboard(text)
            main.post { toast(if (ok) "text sent to ${peer.name}." else "couldn't send that text.") }
        }
    }

    private fun queueShared(uris: List<Uri>, type: String) {
        val sources = uris.mapNotNull { contentSource(this, it.toString()) }
        if (sources.isEmpty()) { toast("couldn't read what you shared."); return }
        io.execute {
            val peer = firstConnected()
            if (peer == null) {
                main.post { toast("pair a pc first — nothing to share with yet.") }
                return@execute
            }
            node.queueTransfer(peer.deviceId, "share", sources)
            main.post {
                toast("heading to ${peer.name}.")
                select("send")
            }
        }
    }

    // ------------------------------------------------------------------ permissions

    private fun askPermissions() {
        val want = ArrayList<String>()
        if (Build.VERSION.SDK_INT >= 33) {
            want.add(Manifest.permission.POST_NOTIFICATIONS)
            want.add(Manifest.permission.READ_MEDIA_IMAGES)
            want.add(Manifest.permission.READ_MEDIA_VIDEO)
            want.add(Manifest.permission.READ_MEDIA_AUDIO)
        } else {
            want.add(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
        want.add(Manifest.permission.READ_CONTACTS)
        val missing = want.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isNotEmpty()) requestPermissions(missing.toTypedArray(), REQ_PERMS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_PERMS) return
        val granted = HashMap<String, Boolean>()
        for (i in permissions.indices) granted[permissions[i]] = i < grantResults.size && grantResults[i] == PackageManager.PERMISSION_GRANTED
        if (pendingShareAccounts) {
            pendingShareAccounts = false
            if (granted[Manifest.permission.GET_ACCOUNTS] == true) {
                io.execute {
                    node.updateSettings { it.shareGoogleAccounts = true }
                    refresh()
                }
            } else {
                toast("without that permission swavo can't list account names. everything else still works.")
            }
        }
        SwavoService.rewatch(this)
        loadMoveCategories()
        loadPcAccounts()
        refresh()
    }

    // ------------------------------------------------------------------ core listener

    private fun toast(msg: String) = Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()

    override fun onNearby(devices: List<NearbyDevice>) {
        nearby = devices
        if (tab == "home") refresh()
    }

    override fun onPeersChanged(peers: List<PeerRecord>) {
        if (tab == "home") refresh()
    }

    override fun onPairingSession(session: PairingSession?) {
        pairing = session
        if (tab == "home") refresh()
    }

    override fun onPairingAnnounce(device: app.swavo.core.DeviceInfo, address: String, port: Int, sessionId: String) {
        if (tab == "home") refresh()
    }

    override fun onPairingResult(ok: Boolean, peer: PeerRecord?, error: String) {
        main.post {
            toast(if (ok && peer != null) "paired with ${peer.name}." else "pairing didn't go through. ${if (error.isNotBlank()) error else "try a fresh code."}")
            refresh()
        }
    }

    override fun onPaired(peer: PeerRecord) {
        pairing = null
        refresh()
    }

    override fun onConnection(peer: PeerRecord, connected: Boolean) {
        if (tab == "home" || tab == "move" || tab == "send" || tab == "you") refresh()
    }

    override fun onTransfer(transfer: TransferRecord) {
        if (tab == "send") refresh()
        if (transfer.status == TransferStatus.DONE && transfer.direction == "in") {
            main.post { toast("all yours. ${transfer.peerName} sent ${transfer.items.size} ${if (transfer.items.size == 1) "item" else "items"}.") }
        }
    }

    override fun onOffer(transfer: TransferRecord) {
        main.post {
            if (!active) return@post
            val names = transfer.items.joinToString(", ") { it.name }.take(120)
            AlertDialog.Builder(this)
                .setTitle("coming your way")
                .setMessage("${transfer.peerName} wants to send: $names")
                .setPositiveButton("take it") { _, _ -> io.execute { node.respondToOffer(transfer.id, true) } }
                .setNegativeButton("no thanks") { _, _ -> io.execute { node.respondToOffer(transfer.id, false) } }
                .show()
        }
    }

    override fun onClipboard(entry: app.swavo.core.ClipEntry, incoming: Boolean) {
        if (incoming && node.settings.clipboardEnabled) {
            main.post {
                try {
                    suppressClip = true
                    clipboard?.setPrimaryClip(ClipData.newPlainText("swavo", entry.text))
                    toast("clipboard from ${entry.from}.")
                } catch (_: Exception) {
                }
            }
        }
        if (tab == "send") refresh()
    }

    override fun onScreenshot(peerId: String, notice: app.swavo.core.ScreenshotNotice) {
        // nothing on this side yet; screenshots flow phone -> pc
    }

    companion object {
        private const val REQ_PICK = 41
        private const val REQ_PERMS = 42
    }
}
