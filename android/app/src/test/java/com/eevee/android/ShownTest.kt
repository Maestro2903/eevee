package com.eevee.android

import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import com.eevee.android.core.web
import com.eevee.android.sound.Playback
import com.eevee.android.ui.Piece
import com.eevee.android.ui.inline
import com.eevee.android.ui.pieces
import com.eevee.android.ui.read
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.random.Random
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ShownTest {
    @Test fun markdownIsTakenApart() {
        val all = pieces("# Title\nOne\ntwo\n\n- a\n  - b\n3. c\n> q\n```py\nx = 1\n```\n| A | B |\n|---|---|\n| 1 | 2 |\n---\n")
        assertEquals(
            listOf(Piece.Head("Title"), Piece.Said("One\ntwo"), Piece.Point("•", "a", 0), Piece.Point("•", "b", 1), Piece.Point("3.", "c", 0), Piece.Quote("q"), Piece.Code("x = 1"), Piece.Grid(listOf("A", "B"), listOf(listOf("1", "2"))), Piece.Line), all,
        )
        assertEquals(listOf(Piece.Code("half")), pieces("```\nhalf"))
    }

    private fun made(text: String) = inline(text, TextLinkStyles(), SpanStyle())

    @Test fun onlySafeLinksCanBeOpened() {
        val one = made("**Bold** and *lean*, `x*y*z`, 2*3*4, a_b_c, [here](https://example.com/a?b=c) and [bad](javascript:alert) and [odd](http://example.com)")
        assertEquals("Bold and lean, x*y*z, 2*3*4, a_b_c, here and bad and odd", one.text)
        assertEquals(listOf("https://example.com/a?b=c"), one.getLinkAnnotations(0, one.length).map { (it.item as LinkAnnotation.Url).url })
        assertTrue(made("see https://example.com now").getLinkAnnotations(0, 30).isEmpty())
        for (bad in listOf("http://a.com", "https://user@a.com", "https://user:pw@a.com/x", "intent://x", "https://", "https://a b")) assertNull(bad, web(bad))
    }

    @Test fun longOddTextIsReadAtOnce() {
        val began = System.nanoTime()
        for (odd in listOf("*", "_", "[", "`", "|", "- ", "**a", "[a](", "<https://")) { pieces(odd.repeat(20_000)); made(odd.repeat(20_000)) }
        assertTrue("${(System.nanoTime() - began) / 1e9} s", System.nanoTime() - began < 5_000_000_000)
    }

    @Test fun theCodeOnTheMacIsRead() {
        val text = "eevee://pair?u=https%3A%2F%2Feevee.example.dev&a=${"a".repeat(43)}&i=0011223344556677&k=${"A".repeat(43)}&n=Mac"
        val code = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 480, 480)
        val stride = 512
        fun seen(dark: Int, light: Int) = ByteArray(stride * 480) { i -> val x = i % stride; (if (x < 480 && code.get(x, i / stride)) dark else light).toByte() }
        assertEquals(text, read(seen(20, 230), stride, 480, 480))
        assertNull(read(ByteArray(stride * 480), stride, 480, 480))
    }

    private fun filmed(text: String, height: Int, glare: Float): ByteArray {
        val width = height * 4 / 3
        val code = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 1, 1, mapOf(EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M, EncodeHintType.MARGIN to 0))
        val side = height * 0.25f
        val one = side / code.width
        val (left, top) = (width - side) / 2 + 0.3f to (height - side) / 2 + 0.3f
        val noise = Random(7)
        val spread = height / 480f * 0.9f
        fun bright(x: Float, y: Float): Float {
            val (cx, cy) = (x - left) / one to (y - top) / one
            if (cx < -4 || cy < -4 || cx >= code.width + 4 || cy >= code.height + 4) return 20f
            return if (cx >= 0 && cy >= 0 && cx < code.width && cy < code.height && code.get(cx.toInt(), cy.toInt())) 30f else 235f * glare
        }
        return ByteArray(width * height) { i ->
            val (x, y) = (i % width).toFloat() to (i / width).toFloat()
            var sum = 0f
            for (dx in -2..2) for (dy in -2..2) sum += bright(x + dx * spread / 2, y + dy * spread / 2)
            (sum / 25 + noise.nextInt(-8, 8)).toInt().coerceIn(0, 255).toByte()
        }
    }

    @Test fun aCodeFilmedFromAMacIsReadAtTheSizeTheCameraIsAskedFor() {
        val text = "eevee://pair?u=https%3A%2F%2Feevee-link.someone-with-a-long-name.workers.dev&a=${"aB3_".repeat(11)}&i=0011223344556677&k=${"Zx9-".repeat(11).take(43)}&n=Someone%E2%80%99s%20MacBook%20Air"
        assertNull("the camera's own default is too coarse", read(filmed(text, 480, 1f), 640, 640, 480))
        assertEquals(text, read(filmed(text, 1200, 1f), 1600, 1600, 1200))
        assertEquals("on a bright screen", text, read(filmed(text, 1200, 1.6f), 1600, 1600, 1200))
    }

    private fun wave(n: Int, from: Int = 0) = ByteArray(n * 2).also { out -> for (i in 0 until n) { val s = (sin(2 * PI * 220 * (i + from) / Playback.RATE) * 12_000).toInt(); out[i * 2] = s.toByte(); out[i * 2 + 1] = (s shr 8).toByte() } }

    private fun jumps(all: List<Short>) = all.zipWithNext().maxOf { (a, b) -> abs(a - b) }

    @Test fun theVoiceNeverJumps() {
        val one = Playback()
        val out = mutableListOf<Short>()
        fun run(frames: Int) = repeat(frames) { ShortArray(Playback.FRAME).also(one::fill).forEach(out::add) }
        run(3)
        one.add(wave(9_000))
        run(20)
        one.hush()
        run(5)
        one.add(wave(7_777, 50))
        run(50)
        one.add(wave(6_000, 99))
        run(40)
        assertTrue("${jumps(out)}", jumps(out) < 1_300)
        assertTrue(out.any { it > 11_000 })
        assertEquals(0, out.last().toInt())
        assertEquals(0.0, one.left, 0.0)
    }

    @Test fun stoppedAtTheVeryStartNothingIsLeft() {
        val one = Playback()
        one.add(wave(1_000))
        one.hush()
        assertEquals(0.0, one.left, 0.0)
    }
}
