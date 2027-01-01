package com.eevee.android.sound

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue

object Noise {
    private var playing by mutableIntStateOf(0)
    val none get() = playing == 0
    fun began() { playing += 1 }
    fun ended() { playing = (playing - 1).coerceAtLeast(0) }
}
