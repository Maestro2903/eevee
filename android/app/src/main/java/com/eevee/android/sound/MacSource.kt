package com.eevee.android.sound

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import com.eevee.android.core.MacFile
import com.eevee.android.core.MacFiles
import java.io.IOException
import java.io.InterruptedIOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext

@OptIn(UnstableApi::class)
class MacSource(private val files: MacFiles, private val file: MacFile) : BaseDataSource(true) {
    private var uri: Uri? = null
    private var at = 0L
    private var left = 0L
    private var piece = ByteArray(0)
    private var used = 0
    private var open = false

    override fun open(spec: DataSpec): Long {
        transferInitializing(spec)
        if (spec.position > file.size) throw DataSourceException(androidx.media3.common.PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE)
        uri = spec.uri
        at = spec.position
        left = if (spec.length == C.LENGTH_UNSET.toLong()) file.size - at else minOf(spec.length, file.size - at)
        piece = ByteArray(0)
        used = 0
        open = true
        transferStarted(spec)
        return left
    }

    override fun read(to: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (left == 0L) return C.RESULT_END_OF_INPUT
        if (used == piece.size) {
            piece = bring(minOf(left, PIECE).toInt())
            used = 0
            if (piece.isEmpty()) throw IOException("The file on the Mac got shorter.")
        }
        val n = minOf(length.toLong(), (piece.size - used).toLong(), left).toInt()
        piece.copyInto(to, offset, used, used + n)
        used += n
        at += n
        left -= n
        bytesTransferred(n)
        return n
    }

    private fun bring(count: Int): ByteArray = try {
        runBlocking {
            withContext(Dispatchers.Main) {
                var tries = 0
                while (true) try {
                    return@withContext files.part(file.path, at, count, 0).first
                } catch (e: MacFiles.Problem) {
                    if (!e.lost || tries++ > 60) throw e
                    delay(500)
                }
                @Suppress("UNREACHABLE_CODE") ByteArray(0)
            }
        }
    } catch (_: InterruptedException) {
        throw InterruptedIOException()
    } catch (e: MacFiles.Problem) {
        throw IOException(e.message)
    }

    override fun getUri() = uri

    override fun close() {
        uri = null
        piece = ByteArray(0)
        if (open) {
            open = false
            transferEnded()
        }
    }

    class Factory(private val files: MacFiles, private val file: MacFile) : DataSource.Factory { override fun createDataSource() = MacSource(files, file) }

    private companion object { const val PIECE = 512L * 1024 }
}
