package app.swavo.core

import java.io.File
import java.io.FileInputStream
import java.io.InputStream

/** A readable file that can be offered to a peer. Streaming only: never loads a whole file into memory. */
interface TransferSource {
    val name: String
    val relPath: String
    val size: Long
    val mtime: Long
    /** Local reference (path or content URI) used to re-resolve the source for a retry. */
    val ref: String
    fun open(offset: Long = 0L): InputStream
}

class FileSource(private val file: File, override val relPath: String = file.name) : TransferSource {
    override val name: String get() = file.name
    override val size: Long get() = file.length()
    override val mtime: Long get() = file.lastModified()
    override val ref: String get() = file.absolutePath
    override fun open(offset: Long): InputStream {
        val s = FileInputStream(file)
        if (offset > 0) s.channel.position(offset)
        return s
    }
}

/** Server-side galleries (Android). */
interface GalleryProvider {
    fun list(offset: Int, limit: Int, query: String?): GalleryPage
    fun thumb(mediaId: String, px: Int): ByteArray?
    fun resolve(ids: List<String>): List<TransferSource> = emptyList()
}

/** Server-side SWAVO MOVE categories (Android). */
interface MoveProvider {
    fun categories(): List<MoveCategory>
    fun items(category: String, offset: Int, limit: Int): MoveItemsPage
    fun resolve(refs: List<MoveRef>): List<TransferSource>
}

/** Server-side Google account names the user authorised SWAVO to share (Android). */
interface AccountProvider {
    fun googleAccounts(): List<GoogleAccount>
}

/** Expands files and directories into transfer sources with folder-relative paths. Used on Windows for drag-and-drop. */
object FileExpansion {
    fun expand(paths: List<File>): List<TransferSource> {
        val out = ArrayList<TransferSource>()
        for (f in paths) {
            if (f.isDirectory) {
                val root = f.name
                f.walkTopDown().filter { it.isFile }.forEach { child ->
                    val rel = root + "/" + child.relativeTo(f).path.replace(File.separatorChar, '/')
                    out.add(FileSource(child, rel))
                }
            } else if (f.isFile) {
                out.add(FileSource(f, f.name))
            }
        }
        return out
    }
}
