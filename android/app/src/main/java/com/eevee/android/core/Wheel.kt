package com.eevee.android.core

class Wheel {
    private val on = HashSet<Int>()
    private var half = ""

    val takes get() = on.any { it == 1000 || it == 1002 || it == 1003 } || on.any { it in SCREENS }

    fun saw(data: ByteArray) {
        val text = half + String(data, Charsets.ISO_8859_1)
        for (found in MODE.findAll(text)) {
            val these = found.groupValues[1].split(';').mapNotNull { it.toIntOrNull() }
            when (found.groupValues[2]) {
                "h" -> on += these
                "l" -> on -= these.toSet()
                else -> on.clear()
            }
        }
        half = HALF.find(text, maxOf(0, text.length - 70))?.value.orEmpty()
    }

    fun turn(down: Boolean, column: Int, row: Int): ByteArray? {
        if (on.none { it == 1000 || it == 1002 || it == 1003 }) return if (on.any { it in SCREENS }) "\u001b${if (1 in on) "O" else "["}${if (down) "B" else "A"}".toByteArray() else null
        val button = if (down) 65 else 64
        if (1006 in on) return "\u001b[<$button;${column + 1};${row + 1}M".toByteArray()
        return byteArrayOf(27, 91, 77, (32 + button).toByte(), (33 + column.coerceIn(0, 222)).toByte(), (33 + row.coerceIn(0, 222)).toByte())
    }

    private companion object {
        val SCREENS = setOf(47, 1047, 1049)
        val MODE = Regex("\\u001b(?:c|\\[\\?([0-9;]{1,60})([hl]))")
        val HALF = Regex("\\u001b(?:\\[(?:\\?[0-9;]{0,60})?)?$")
    }
}
