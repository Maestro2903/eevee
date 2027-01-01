package com.eevee.android

import android.content.Context
import com.eevee.android.alone.Straight
import com.eevee.android.core.Eevee
import com.eevee.android.sound.Sound
import com.eevee.android.sound.Voice
import kotlinx.coroutines.CoroutineScope

object Demo {
    fun voice(app: Context): Voice = Sound(app)

    fun said(app: Context): ((ByteArray) -> Unit)? = null

    fun client(app: Context) = Straight.client

    fun made(scope: CoroutineScope, part: String): Eevee = error("$part isn't in this app: $scope")
}
