package com.eevee.android.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONObject

class ShellLine(private val scope: CoroutineScope, private val line: Line) {
    var ended by mutableStateOf(false); private set
    var draw: (ByteArray) -> Unit = {}
    var wheel = Wheel(); private set

    var columns = 80; private set
    var rows = 24; private set
    private var drawn = 0L
    private var told = 0L
    private var resizing: Job? = null
    private var sized = false
    private var wants = false

    fun open() {
        ended = false
        drawn = 0
        told = 0
        wheel = Wheel()
        draw("\u001bc".toByteArray())
        wants = !sized
        if (sized) begin()
    }

    private fun begin() {
        wants = false
        line.say(JSONObject().put("shell", "open").put("columns", columns).put("rows", rows))
    }

    var typed = 0; private set

    fun type(keys: ByteArray) {
        typed += 1
        if (keys.isNotEmpty()) line.type(keys)
    }

    fun turn(down: Boolean, column: Int, row: Int) { wheel.turn(down, column, row)?.let(line::type) }
    fun leave() {
        sized = false
        wants = false
        line.say(JSONObject().put("shell", "leave"))
    }

    fun end() = line.say(JSONObject().put("shell", "end"))
    fun said(word: String) { if (word == "closed" || word == "off") ended = true }

    fun came(data: ByteArray) {
        wheel.saw(data)
        draw(data)
        drawn += data.size
        if (drawn - told > 48 * 1024) {
            told = drawn
            line.say(JSONObject().put("shell", "drawn").put("n", drawn))
        }
    }

    fun resized(columns: Int, rows: Int) {
        if (columns < 2 || rows < 2) return
        val same = columns == this.columns && rows == this.rows
        this.columns = columns
        this.rows = rows
        sized = true
        if (wants) {
            begin()
            return
        }
        if (same) return
        resizing?.cancel()
        resizing = scope.launch {
            delay(120)
            line.say(JSONObject().put("shell", "size").put("columns", columns).put("rows", rows))
        }
    }
}
