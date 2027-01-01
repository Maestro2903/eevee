package com.eevee.android

import com.eevee.android.ui.Room
import com.eevee.android.ui.Slices
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class StripTest {
    private val slices = Slices(26f, 2f, 9f)

    @Test fun theOneInFrontIsInTheMiddleAndNothingOverlaps() {
        for (at in 0..39) for (open in listOf(0f, 0.5f, 1f)) {
            val all = slices.places(at.toFloat(), 40, 390f, open) { 60f }
            assertEquals(0f, all.first { it.index == at }.middle, 0.01f)
            for ((a, b) in all.zipWithNext()) assertTrue(b.middle - b.wide / 2 - (a.middle + a.wide / 2) >= 1.99f)
        }
    }

    @Test fun itMovesWithoutJumps() {
        var before = slices.places(3f, 40, 390f, 1f) { if (it % 2 == 0) 26f else 78f }.associateBy { it.index }
        for (n in 1..400) {
            val now = slices.places(3f + n / 100f, 40, 390f, 1f) { if (it % 2 == 0) 26f else 78f }.associateBy { it.index }
            for (i in before.keys intersect now.keys) assertTrue("$n $i", abs(now[i]!!.middle - before[i]!!.middle) < 1.5f)
            before = now
        }
    }

    @Test fun heldItMovesExactlyWithTheFinger() {
        val a = slices.places(10f, 40, 390f, 0f) { 78f }.first { it.index == 12 }.middle
        val b = slices.places(10.5f, 40, 390f, 0f) { 78f }.first { it.index == 12 }.middle
        assertEquals(slices.step / 2, a - b, 0.01f)
        assertEquals(1, slices.places(0f, 1, 390f, 1f) { 40f }.size)
        assertTrue(slices.places(0f, 0, 390f, 1f) { 40f }.isEmpty())
    }

    @Test fun tallPicturesStayBetweenTheBarsAndOthersDoNotMove() {
        val bars = Room(120f, 100f)
        assertEquals(1f to 0f, bars.place(1600f, 1200f, 400f, 900f))
        val (small, down) = bars.place(1080f, 1920f, 400f, 900f)
        val tall = 400f * 1920 / 1080 * small
        assertTrue(450 + down - tall / 2 >= 119.9f && 450 + down + tall / 2 <= 800.1f && small < 1f)
        assertEquals(1f to 0f, Room().place(1080f, 1920f, 400f, 900f))
        assertEquals(1f to 0f, bars.place(0f, 0f, 400f, 900f))
        assertEquals(1f to 0f, bars.place(9f, 9f, 50f, 50f))
    }
}
