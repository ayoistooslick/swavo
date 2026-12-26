package app.swavo.core

import java.io.File
import java.util.Locale

/**
 * Folder-backed providers. Used by the test CLI and the JVM tests to stand in for Android's
 * MediaStore / ContactsContract / AccountManager while exercising the real protocol.
 */
class FsGallery(private val root: File) : GalleryProvider {
    private val exts = mapOf(
        "jpg" to "photo", "jpeg" to "photo", "png" to "photo", "gif" to "photo", "webp" to "photo",
        "mp4" to "video", "mkv" to "video", "webm" to "video", "mov" to "video",
    )

    private fun all(): List<File> {
        if (!root.isDirectory) return emptyList()
        return root.walkTopDown().filter { it.isFile && exts.containsKey(it.extension.lowercase(Locale.US)) }
            .sortedByDescending { it.lastModified() }.toList()
    }

    override fun list(offset: Int, limit: Int, query: String?): GalleryPage {
        var files = all()
        if (!query.isNullOrBlank()) files = files.filter { it.name.contains(query, ignoreCase = true) }
        val page = files.drop(offset.coerceAtLeast(0)).take(limit.coerceIn(1, 500))
        return GalleryPage(files.size, page.map {
            GalleryItem(it.absolutePath, it.name, exts[it.extension.lowercase(Locale.US)] ?: "photo", it.length(), it.lastModified())
        })
    }

    override fun thumb(mediaId: String, px: Int): ByteArray? {
        val f = File(mediaId)
        if (!f.isFile) return null
        return f.inputStream().use { it.readNBytes(minOf(f.length(), 32_768L).toInt()) }
    }

    override fun resolve(ids: List<String>): List<TransferSource> {
        return ids.mapNotNull { id -> File(id).takeIf { it.isFile }?.let { FileSource(it, "Gallery/${it.name}") } }
    }
}

class FsMove(private val root: File) : MoveProvider {
    private val categories = listOf(
        Triple("photos", "Photos", setOf("jpg", "jpeg", "png", "gif", "webp", "heic")),
        Triple("videos", "Videos", setOf("mp4", "mkv", "webm", "mov", "3gp")),
        Triple("documents", "Documents", setOf("pdf", "doc", "docx", "txt", "md", "xls", "xlsx", "ppt", "pptx", "odt")),
        Triple("downloads", "Downloads", setOf("zip", "apk", "tar", "gz", "iso")),
        Triple("audio", "Audio recordings", setOf("m4a", "amr", "ogg")),
        Triple("music", "Music", setOf("mp3", "flac", "wav", "aac")),
        Triple("other", "Other files", setOf("*")),
    )

    private fun filesFor(cat: String): List<File> {
        if (!root.isDirectory) return emptyList()
        return root.walkTopDown().filter { it.isFile }.filter { f -> classify(f) == cat }.sortedBy { it.absolutePath }.toList()
    }

    private fun classify(f: File): String {
        val ext = f.extension.lowercase(Locale.US)
        val parent = f.parentFile?.name?.lowercase(Locale.US) ?: ""
        for ((id, _, exts) in categories) {
            if (id == "other") continue
            if (id == "audio" && parent.contains("record")) return "audio"
            if (id == "music" && !exts.contains(ext)) continue
            if (exts.contains(ext)) return id
        }
        return "other"
    }

    private fun title(cat: String) = categories.firstOrNull { it.first == cat }?.second ?: cat

    override fun categories(): List<MoveCategory> = categories.map { (id, _, _) ->
        val fs = filesFor(id)
        MoveCategory(id, title(id), fs.size, fs.sumOf { it.length() })
    }

    private fun relFor(category: String, f: File): String {
        val sub = runCatching { f.relativeTo(root).path }.getOrDefault(f.name).replace(File.separatorChar, '/')
        return "${title(category)}/$sub"
    }

    override fun items(category: String, offset: Int, limit: Int): MoveItemsPage {
        val fs = filesFor(category)
        val page = fs.drop(offset.coerceAtLeast(0)).take(limit.coerceIn(1, 1000))
        return MoveItemsPage(fs.size, page.map { MoveItem(it.absolutePath, it.name, relFor(category, it), it.length(), it.lastModified()) })
    }

    override fun resolve(refs: List<MoveRef>): List<TransferSource> {
        val out = ArrayList<TransferSource>()
        for (r in refs) {
            val f = File(r.id)
            if (f.isFile) out.add(FileSource(f, relFor(r.category, f)))
        }
        return out
    }
}

class FsAccounts(private val accounts: List<GoogleAccount>) : AccountProvider {
    override fun googleAccounts(): List<GoogleAccount> = accounts
}
