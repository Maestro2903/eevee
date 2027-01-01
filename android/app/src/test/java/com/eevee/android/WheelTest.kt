package com.eevee.android

import com.eevee.android.core.Wheel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WheelTest {
    private fun Wheel.saw(text: String) = saw(text.toByteArray(Charsets.ISO_8859_1))
    private fun Wheel.said(down: Boolean) = turn(down, 4, 9)?.toString(Charsets.ISO_8859_1)

    @Test fun aSwipeIsTheWheelOnlyWhereTheProgramTakesIt() {
        val wheel = Wheel()
        assertFalse(wheel.takes)
        assertNull(wheel.said(true))
        wheel.saw("\u001b[?10")
        wheel.saw("49h hello \u001b")
        assertFalse(!wheel.takes)
        assertEquals("\u001b[B", wheel.said(true))
        wheel.saw("[?1h")
        assertEquals("\u001bOA", wheel.said(false))
        wheel.saw("\u001b[?1000;1002;1006h")
        assertEquals("\u001b[<65;5;10M", wheel.said(true))
        assertEquals("\u001b[<64;5;10M", wheel.said(false))
        wheel.saw("\u001b[?1006l")
        assertEquals("\u001b[M" + 96.toChar() + 37.toChar() + 42.toChar(), wheel.said(false))
        wheel.saw("\u001b[?1000l\u001b[?1002l\u001b[?1049l")
        assertFalse(wheel.takes)
        wheel.saw("\u001b[?1003h")
        assertTrue(wheel.takes)
        wheel.saw("\u001bc")
        assertFalse(wheel.takes)
    }

    @Test(timeout = 4000) fun oddOutputCostsNoTime() {
        val wheel = Wheel()
        for (hard in listOf("\u001b[?" + "1".repeat(200_000), "\u001b[?".repeat(80_000), "\u001b".repeat(200_000), "\u001b[?99999999999999h")) wheel.saw(hard)
        assertFalse(wheel.takes)
    }
}
