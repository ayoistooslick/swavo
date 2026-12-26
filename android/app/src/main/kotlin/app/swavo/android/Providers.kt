package app.swavo.android

import android.accounts.AccountManager
import android.content.ContentUris
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.ContactsContract
import android.provider.MediaStore
import android.util.Size
import app.swavo.core.AccountProvider
import app.swavo.core.FileSource
import app.swavo.core.GalleryItem
import app.swavo.core.GalleryPage
import app.swavo.core.GalleryProvider
import app.swavo.core.GoogleAccount
import app.swavo.core.MoveCategory
import app.swavo.core.MoveItem
import app.swavo.core.MoveItemsPage
import app.swavo.core.MoveProvider
import app.swavo.core.MoveRef
import app.swavo.core.TransferSource
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream

private const val MEDIA_IMAGE = 1
private const val MEDIA_AUDIO = 2
private const val MEDIA_VIDEO = 3
private const val CONTACTS_ID = "swavo://contacts"

/** Streams a content:// file. Only the requested offset is seeked to; the file is never loaded into memory. */
class ContentSource(
    private val ctx: Context,
    private val uri: Uri,
    override val name: String,
    override val relPath: String,
    override val size: Long,
    override val mtime: Long,
) : TransferSource {
    override val ref: String get() = uri.toString()

    override fun open(offset: Long): InputStream {
        val pfd = ctx.contentResolver.openFileDescriptor(uri, "r") ?: throw IOException("cannot open $uri")
        val fis = FileInputStream(pfd.fileDescriptor)
        try {
            if (offset > 0) fis.channel.position(offset)
        } catch (e: IOException) {
            fis.close()
            pfd.close()
            throw e
        }
        return object : FilterInputStream(fis) {
            override fun close() {
                try { super.close() } finally { pfd.close() }
            }
        }
    }
}

fun contentSource(ctx: Context, ref: String, rel: String? = null): TransferSource? {
    if (!ref.startsWith("content://")) {
        val f = File(ref)
        return if (f.isFile) FileSource(f, rel ?: f.name) else null
    }
    val uri = Uri.parse(ref)
    var name = "file"
    var size = -1L
    var mtime = 0L
    try {
        ctx.contentResolver.query(
            uri,
            arrayOf(MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_MODIFIED),
            null, null, null,
        )?.use { c ->
            if (c.moveToFirst()) {
                name = c.getString(0) ?: name
                size = c.getLong(1)
                mtime = c.getLong(2) * 1000L
            }
        }
    } catch (_: Exception) {
    }
    if (size < 0) return null
    return ContentSource(ctx, uri, name, rel ?: name, size, mtime)
}

private fun queryRows(
    ctx: Context,
    collection: Uri,
    selection: String?,
    args: Array<String>?,
    sort: String?,
): List<Pair<Uri, String>> {
    val cols = arrayOf(MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME)
    val out = ArrayList<Pair<Uri, String>>()
    try {
        ctx.contentResolver.query(collection, cols, selection, args, sort)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getLong(0)
                val name = c.getString(1) ?: "file"
                out.add(ContentUris.withAppendedId(collection, id) to name)
            }
        }
    } catch (_: Exception) {
    }
    return out
}

private fun rowMeta(ctx: Context, uri: Uri): Triple<Long, Long, String>? {
    try {
        ctx.contentResolver.query(
            uri,
            arrayOf(MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_MODIFIED, MediaStore.MediaColumns.MIME_TYPE),
            null, null, null,
        )?.use { c ->
            if (c.moveToFirst()) {
                val mime = c.getString(2) ?: ""
                return Triple(c.getLong(0), c.getLong(1) * 1000L, mime)
            }
        }
    } catch (_: Exception) {
    }
    return null
}

private val mediaCollection: Uri
    get() = if (Build.VERSION.SDK_INT >= 29) MediaStore.Files.getContentUri(MediaStore.VOLUME_EXTERNAL) else MediaStore.Files.getContentUri("external")

/** Phone gallery for the Windows app: list, search, thumbnails and selective resolve. */
class MediaGallery(private val ctx: Context) : GalleryProvider {
    private fun all(query: String?): List<GalleryItem> {
        val args = ArrayList<String>()
        var sel = "((${MediaStore.Files.FileColumns.MEDIA_TYPE}=$MEDIA_IMAGE OR ${MediaStore.Files.FileColumns.MEDIA_TYPE}=$MEDIA_VIDEO)"
        if (!query.isNullOrBlank()) {
            sel += " AND ${MediaStore.MediaColumns.DISPLAY_NAME} LIKE ?"
            args.add("%${query.trim()}%")
        }
        sel += ")"
        val cols = arrayOf(
            MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED, MediaStore.MediaColumns.MIME_TYPE,
            MediaStore.MediaColumns.WIDTH, MediaStore.MediaColumns.HEIGHT, MediaStore.MediaColumns.DURATION,
        )
        val out = ArrayList<GalleryItem>()
        try {
            val c = ctx.contentResolver.query(mediaCollection, cols, sel, args.toTypedArray(), "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
            c?.use {
                while (it.moveToNext()) {
                    val id = it.getLong(0)
                    val mime = it.getString(4) ?: ""
                    out.add(
                        GalleryItem(
                            id = ContentUris.withAppendedId(mediaCollection, id).toString(),
                            name = it.getString(1) ?: "file",
                            kind = if (mime.startsWith("video")) "video" else "photo",
                            size = it.getLong(2),
                            mtime = it.getLong(3) * 1000L,
                            width = it.getInt(5),
                            height = it.getInt(6),
                            durationMs = it.getLong(7),
                        ),
                    )
                }
            }
        } catch (_: Exception) {
        }
        return out
    }

    override fun list(offset: Int, limit: Int, query: String?): GalleryPage {
        val items = all(query)
        return GalleryPage(items.size, items.drop(offset.coerceAtLeast(0)).take(limit.coerceIn(1, 500)))
    }

    override fun thumb(mediaId: String, px: Int): ByteArray? {
        val uri = Uri.parse(mediaId)
        val size = px.coerceIn(32, 1024)
        try {
            val bmp: Bitmap? = if (Build.VERSION.SDK_INT >= 29) {
                ctx.contentResolver.loadThumbnail(uri, Size(size, size), null)
            } else {
                val raw = ctx.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = 4 }) }
                raw?.let { scaleTo(it, size) }
            }
            if (bmp != null) {
                val bos = ByteArrayOutputStream()
                bmp.compress(Bitmap.CompressFormat.PNG, 100, bos)
                if (Build.VERSION.SDK_INT >= 29) bmp.recycle()
                return bos.toByteArray()
            }
        } catch (_: Exception) {
        }
        return null
    }

    private fun scaleTo(src: Bitmap, px: Int): Bitmap {
        val w = src.width
        val h = src.height
        if (w <= px && h <= px) return src
        val scale = px.toFloat() / maxOf(w, h)
        return Bitmap.createScaledBitmap(src, (w * scale).toInt().coerceAtLeast(1), (h * scale).toInt().coerceAtLeast(1), true)
    }

    override fun resolve(ids: List<String>): List<TransferSource> {
        return ids.mapNotNull { id ->
            val s = contentSource(ctx, id) ?: return@mapNotNull null
            ContentSource(ctx, Uri.parse(id), s.name, "Gallery/${s.name}", s.size, s.mtime)
        }
    }
}

/** What SWAVO MOVE can offer the PC: photos, videos, documents, downloads, audio, music, contacts, other. */
class MediaMove(private val ctx: Context) : MoveProvider {
    private val titles = listOf(
        "photos" to "Photos", "videos" to "Videos", "documents" to "Documents", "downloads" to "Downloads",
        "audio" to "Audio recordings", "music" to "Music", "contacts" to "Contacts", "other" to "Other files",
    )
    private val docExts = listOf("pdf", "doc", "docx", "txt", "md", "rtf", "odt", "xls", "xlsx", "ods", "ppt", "pptx", "odp", "csv")

    private fun title(cat: String) = titles.firstOrNull { it.first == cat }?.second ?: cat

    private fun rowsFor(cat: String): List<Pair<Uri, String>> {
        val files = mediaCollection
        return when (cat) {
            "photos" -> queryRows(ctx, files, "${MediaStore.Files.FileColumns.MEDIA_TYPE}=$MEDIA_IMAGE AND ${MediaStore.MediaColumns.SIZE}>0", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
            "videos" -> queryRows(ctx, files, "${MediaStore.Files.FileColumns.MEDIA_TYPE}=$MEDIA_VIDEO AND ${MediaStore.MediaColumns.SIZE}>0", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
            "music" -> queryRows(ctx, MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "${MediaStore.Audio.Media.IS_MUSIC}!=0", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
            "audio" -> queryRows(ctx, MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "${MediaStore.Audio.Media.IS_MUSIC}=0", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
            "downloads" -> {
                if (Build.VERSION.SDK_INT >= 29) {
                    queryRows(ctx, MediaStore.Downloads.EXTERNAL_CONTENT_URI, "${MediaStore.MediaColumns.SIZE}>0", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
                } else {
                    queryRows(ctx, files, "${MediaStore.Files.FileColumns.MEDIA_TYPE}=0 AND ${MediaStore.MediaColumns.DATA} LIKE '%/Download/%'", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
                }
            }
            "documents" -> {
                val like = docExts.joinToString(" OR ") { "${MediaStore.MediaColumns.DISPLAY_NAME} LIKE '%.$it'" }
                queryRows(ctx, files, "${MediaStore.Files.FileColumns.MEDIA_TYPE}=0 AND ($like)", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
            }
            "contacts" -> {
                val granted = ctx.checkSelfPermission(android.Manifest.permission.READ_CONTACTS) == android.content.pm.PackageManager.PERMISSION_GRANTED
                if (granted) listOf(Uri.parse(CONTACTS_ID) to "contacts.vcf") else emptyList()
            }
            else -> {
                val notDocs = docExts.joinToString(" AND ") { "${MediaStore.MediaColumns.DISPLAY_NAME} NOT LIKE '%.$it'" }
                queryRows(ctx, files, "${MediaStore.Files.FileColumns.MEDIA_TYPE}=0 AND $notDocs", null, "${MediaStore.MediaColumns.DATE_MODIFIED} DESC")
            }
        }
    }

    private fun summary(cat: String): Pair<Int, Long> {
        if (cat == "contacts") {
            val r = rowsFor("contacts")
            return r.size to if (r.isEmpty()) 0L else 2048L
        }
        val rows = rowsFor(cat)
        var bytes = 0L
        for ((uri, _) in rows) {
            val meta = rowMeta(ctx, uri)
            if (meta != null) bytes += meta.first
        }
        return rows.size to bytes
    }

    override fun categories(): List<MoveCategory> = titles.map { (id, t) ->
        val (count, bytes) = summary(id)
        MoveCategory(id, t, count, bytes)
    }

    override fun items(category: String, offset: Int, limit: Int): MoveItemsPage {
        val rows = rowsFor(category)
        val page = rows.drop(offset.coerceAtLeast(0)).take(limit.coerceIn(1, 500))
        val items = page.mapNotNull { (uri, name) ->
            if (uri.toString() == CONTACTS_ID) {
                MoveItem(CONTACTS_ID, "contacts.vcf", "Contacts/contacts.vcf", 2048, System.currentTimeMillis())
            } else {
                val meta = rowMeta(ctx, uri) ?: return@mapNotNull null
                MoveItem(uri.toString(), name, "${title(category)}/$name", meta.first, meta.second)
            }
        }
        return MoveItemsPage(rows.size, items)
    }

    override fun resolve(refs: List<MoveRef>): List<TransferSource> {
        val out = ArrayList<TransferSource>()
        var vcard: File? = null
        for (r in refs) {
            if (r.id == CONTACTS_ID) {
                val f = vcard ?: writeVCard().also { vcard = it }
                if (f != null && f.isFile) out.add(FileSource(f, "Contacts/contacts.vcf"))
                continue
            }
            val s = contentSource(ctx, r.id) ?: continue
            out.add(ContentSource(ctx, Uri.parse(r.id), s.name, "${title(r.category)}/${s.name}", s.size, s.mtime))
        }
        return out
    }

    private fun writeVCard(): File? {
        if (ctx.checkSelfPermission(android.Manifest.permission.READ_CONTACTS) != android.content.pm.PackageManager.PERMISSION_GRANTED) return null
        val dir = File(ctx.cacheDir, "export").apply { mkdirs() }
        val out = File(dir, "contacts.vcf")
        val sb = StringBuilder()
        try {
            ctx.contentResolver.query(
                ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                arrayOf(
                    ContactsContract.CommonDataKinds.Phone.CONTACT_ID,
                    ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                    ContactsContract.CommonDataKinds.Phone.NUMBER,
                    ContactsContract.CommonDataKinds.Phone.NORMALIZED_NUMBER,
                ),
                null, null, null,
            )?.use { c ->
                val seen = HashSet<String>()
                while (c.moveToNext()) {
                    val key = "${c.getString(0)}|${c.getString(2)}"
                    if (!seen.add(key)) continue
                    val name = (c.getString(1) ?: "Contact").replace("\n", " ").replace(",", " ")
                    val number = c.getString(2) ?: continue
                    sb.append("BEGIN:VCARD\r\nVERSION:3.0\r\nFN:").append(name).append("\r\n")
                    sb.append("TEL;TYPE=CELL:").append(number).append("\r\nEND:VCARD\r\n")
                }
            }
        } catch (_: Exception) {
            return null
        }
        if (sb.isEmpty()) return null
        FileOutputStream(out).use { it.write(sb.toString().toByteArray(Charsets.UTF_8)) }
        return out
    }
}

/** Google account names on this phone. Only read when the user turns on account sharing. */
class AndroidAccounts(private val ctx: Context) : AccountProvider {
    override fun googleAccounts(): List<GoogleAccount> {
        val am = AccountManager.get(ctx)
        return am.getAccountsByType("com.google").map { GoogleAccount(it.name, it.name.substringBefore('@')) }
    }
}
