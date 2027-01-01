package com.eevee.android.core

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.time.LocalDate
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext

class Kept(private val context: Context) {
    private val handed = File(context.cacheDir, "given")
    private val brought = File(context.cacheDir, "from your Mac")

    private fun told(e: Throwable): Throwable = when (e) {
        is CancellationException, is MacFiles.Problem -> e
        is java.io.IOException -> MacFiles.Problem(if (context.cacheDir.usableSpace < 20_000_000) "There isn’t enough room on this phone." else "This phone couldn’t save it.")
        else -> MacFiles.Problem("This phone couldn’t save it.")
    }

    suspend fun save(files: MacFiles, file: MacFile, progress: (Float) -> Unit = {}) {
        val about = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, named(file))
            put(MediaStore.Downloads.MIME_TYPE, type(file))
            put(MediaStore.Downloads.RELATIVE_PATH, "Download/Eevee")
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val there = context.contentResolver
        var uri: Uri? = null
        try {
            val out = withContext(Dispatchers.IO) { there.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, about)?.let { uri = it; there.openOutputStream(it) } } ?: throw MacFiles.Problem("This phone couldn’t save it.")
            out.use { files.bring(file, it, 3, progress) }
            withContext(Dispatchers.IO) { there.update(uri!!, ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }, null, null) }
        } catch (e: Throwable) {
            withContext(NonCancellable + Dispatchers.IO) { uri?.let { runCatching { there.delete(it, null, null) } } }
            throw told(e)
        }
    }

    suspend fun fetch(files: MacFiles, file: MacFile, progress: (Float) -> Unit = {}): Uri {
        if (file.size > MOST) throw MacFiles.Problem("That file is too big to open here. Save it to Downloads instead.")
        val place = withContext(Dispatchers.IO) { File(brought, UUID.randomUUID().toString()).apply { mkdirs() } }
        val here = File(place, named(file))
        try {
            withContext(Dispatchers.IO) { here.outputStream() }.use { files.bring(file, it, 1, progress) }
        } catch (e: Throwable) {
            withContext(NonCancellable + Dispatchers.IO) { place.deleteRecursively() }
            throw told(e)
        }
        return FileProvider.getUriForFile(context, context.packageName + ".files", here)
    }

    fun show(uri: Uri, file: MacFile, share: Boolean): Boolean {
        if (share) return begin(Intent(Intent.ACTION_SEND).setType(type(file)).putExtra(Intent.EXTRA_STREAM, uri), uri, true)
        return listOfNotNull(type(file), "text/plain".takeIf { isText(file) }, "*/*").distinct().any { begin(Intent(Intent.ACTION_VIEW).setDataAndType(uri, it), uri, false) }
    }

    private fun begin(what: Intent, uri: Uri, share: Boolean): Boolean {
        what.clipData = android.content.ClipData.newRawUri(null, uri)
        what.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        val pick = if (share) Intent.createChooser(what, null) else what
        return runCatching { context.startActivity(pick.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess
    }

    fun tidy() {
        for ((place, days) in listOf(brought to 1, handed to 7)) place.listFiles()?.forEach { if (System.currentTimeMillis() - it.lastModified() > days * 86_400_000L) it.deleteRecursively() }
    }

    fun forget() {
        brought.deleteRecursively()
        handed.deleteRecursively()
    }

    fun shot(): Pair<File, Uri> = File(handed, UUID.randomUUID().toString()).apply { mkdirs() }.let { File(it, "shot.jpg") }.let { it to FileProvider.getUriForFile(context, context.packageName + ".files", it) }

    suspend fun given(uri: Uri): Given? = withContext(Dispatchers.IO) {
        runCatching {
            if (uri.scheme != "content") return@runCatching null
            val there = context.contentResolver
            val place = File(handed, UUID.randomUUID().toString()).apply { mkdirs() }
            if (there.getType(uri)?.startsWith("image/") == true) pictured(uri, place)?.let { return@runCatching it }
            val name = there.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null } ?: uri.lastPathSegment ?: "File"
            val safe = named(MacFile(name, name, MacFile.Kind.File, 0, 0))
            val here = File(place, safe)
            val size = there.openInputStream(uri)?.use { from -> here.outputStream().use { to -> copied(from, to) } } ?: 0
            if (size > 0) Given(safe, here.path, false) else { place.deleteRecursively(); null }
        }.getOrNull()
    }

    private fun copied(from: InputStream, to: OutputStream): Long {
        val piece = ByteArray(64 * 1024)
        var all = 0L
        while (true) {
            val got = from.read(piece)
            if (got < 0) return all
            all += got
            if (all > GIVEN) return -1
            to.write(piece, 0, got)
        }
    }

    private fun pictured(uri: Uri, place: File): Given? = runCatching {
        val picture = ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, about, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val small = 1568f / maxOf(about.size.width, about.size.height)
            if (small < 1) decoder.setTargetSize((about.size.width * small).toInt().coerceAtLeast(1), (about.size.height * small).toInt().coerceAtLeast(1))
        }
        val name = "Photo ${LocalDate.now()} ${place.name.take(4)}.jpg"
        val here = File(place, name)
        for (quality in listOf(85, 65, 45, 25)) {
            here.outputStream().use { picture.compress(Bitmap.CompressFormat.JPEG, quality, it) }
            if (here.length() < 700_000) break
        }
        Given(name, here.path, true)
    }.getOrNull()

    companion object {
        const val MOST = 500_000_000L
        private const val GIVEN = 50_000_000L

        fun named(file: MacFile): String {
            val clean = file.name.map { if (it in "/\\:*?\"<>|" || it.code < 32) '-' else it }.joinToString("").trim().trimStart('.')
            val end = clean.substringAfterLast('.', "").takeIf { it.length in 1..12 && it.length < clean.length - 1 }?.let { ".$it" }.orEmpty()
            return (cut(clean.removeSuffix(end), 180 - end.toByteArray().size) + end).ifEmpty { "From your Mac" }
        }

        private fun cut(text: String, bytes: Int): String {
            var end = 0
            var size = 0
            while (end < text.length) {
                val letter = text.codePointAt(end)
                size += if (letter < 0x80) 1 else if (letter < 0x800) 2 else if (letter < 0x10000) 3 else 4
                if (size > bytes) break
                end += Character.charCount(letter)
            }
            return text.substring(0, end)
        }
        private val TEXT = setOf(
            "", "txt", "md", "markdown", "log", "json", "jsonl", "xml", "yml", "yaml", "toml", "ini", "cfg", "conf", "plist", "csv", "tsv", "sh", "zsh", "py", "swift", "kt", "kts", "java", "js", "ts", "tsx", "jsx", "css", "scss",
            "c", "h", "cpp", "hpp", "m", "rs", "go", "rb", "php", "sql", "tex", "srt", "vtt", "lock", "gradle", "properties",
        )
        private fun end(file: MacFile) = file.name.substringAfterLast('.', "").lowercase()
        fun isText(file: MacFile) = end(file) in TEXT
        private fun type(file: MacFile) = (if (end(file) == "ts") null else MimeTypeMap.getSingleton().getMimeTypeFromExtension(end(file))) ?: if (isText(file)) "text/plain" else "application/octet-stream"
    }
}
