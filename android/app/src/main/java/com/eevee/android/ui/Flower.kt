package com.eevee.android.ui

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.rotate
import androidx.compose.ui.semantics.clearAndSetSemantics
import com.eevee.android.core.Phase
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlinx.coroutines.delay

@Composable
fun Flower(phase: Phase, modifier: Modifier = Modifier, level: () -> Float = { 0f }, lively: Boolean = true) {
    var loud by remember { mutableFloatStateOf(0f) }
    var shut by remember { mutableStateOf(false) }
    val turn = if (lively) rememberInfiniteTransition(label = "turn").animateFloat(0f, 360f, infiniteRepeatable(tween(90_000, easing = LinearEasing), RepeatMode.Restart), label = "turn") else null
    val think by animateFloatAsState(if (phase == Phase.Thinking || phase == Phase.Working) 1f else 0f, MaterialTheme.motionScheme.slowSpatialSpec(), label = "think")
    val open by animateFloatAsState(if (shut) 0.12f else 1f, MaterialTheme.motionScheme.fastEffectsSpec(), label = "open")
    if (lively) {
        LaunchedEffect(phase) {
            var before = withFrameNanos { it }
            while (phase == Phase.Listening || phase == Phase.Speaking || loud > 0.001f) withFrameNanos {
                loud = eased(loud, if (phase == Phase.Listening || phase == Phase.Speaking) level() else 0f, (it - before) / 1e9f, 17f)
                before = it
            }
            loud = 0f
        }
        LaunchedEffect(Unit) {
            while (true) {
                delay((2600..5600).random().toLong())
                shut = true
                delay(110)
                shut = false
            }
        }
    }
    Canvas(modifier.aspectRatio(1f).clearAndSetSemantics { }) {
        rotate(turn?.value ?: 0f) { drawPath(petals(size, 1f + loud * 0.06f), Petal) }
        val side = size.minDimension
        val eye = Size(side * (0.21f - 0.01f * think), side * (0.23f - 0.08f * think) * open)
        val off = Offset(side * 0.03f * think, side * 0.01f - side * 0.05f * think)
        for ((n, x) in listOf(1L to -1f, 3L to 1f)) {
            val at = center + off + Offset(x * side * 0.155f, 0f)
            if (eye.height < side * 0.08f) drawLine(Color.Black, at - Offset(eye.width / 2, 0f), at + Offset(eye.width / 2, 0f), side * 0.045f, StrokeCap.Round)
            else scribble(at, eye, side * 0.06f, n)
        }
    }
}

private fun petals(size: Size, grown: Float): Path {
    val full = size.minDimension / 2 / 1.06f * grown
    return Path().apply {
        for (i in 0..180) {
            val a = i / 180.0 * 2 * PI
            val far = full * (0.91 + 0.065 * cos(8 * a + PI))
            val x = (size.width / 2 + far * sin(a)).toFloat()
            val y = (size.height / 2 - far * cos(a)).toFloat()
            if (i == 0) moveTo(x, y) else lineTo(x, y)
        }
        close()
    }
}

private fun DrawScope.scribble(at: Offset, size: Size, width: Float, seed: Long) {
    var random = (seed * -0x61c8864680b583ebL) or 1L
    fun wobble(): Float {
        random = random xor (random shl 13)
        random = random xor (random ushr 7)
        random = random xor (random shl 17)
        return java.lang.Long.remainderUnsigned(random, 2000L) / 1000f - 1f
    }
    val halfWide = size.width / 2 - width * 0.55f
    val halfHigh = size.height / 2 - width * 0.55f
    if (halfWide <= 0 || halfHigh <= 0) return
    val along = Offset(cos(0.98).toFloat(), -sin(0.98).toFloat())
    val across = Offset(-along.y, along.x)
    val far = halfWide * abs(across.x) + halfHigh * abs(across.y)
    val count = max(2, (2 * far / (width * 0.72f)).roundToInt())
    val path = Path()
    for (i in 0..count) {
        val bend = wobble() to wobble()
        val off = -far + 2 * far * i / count
        val o = across * off
        val d = Offset(along.x / halfWide, along.y / halfHigh)
        val p = Offset(o.x / halfWide, o.y / halfHigh)
        val a = d.x * d.x + d.y * d.y
        val b = d.x * p.x + d.y * p.y
        val inside = b * b - a * (p.x * p.x + p.y * p.y - 1)
        if (inside <= 0) continue
        var from = (-b - sqrt(inside)) / a
        var to = (-b + sqrt(inside)) / a
        val give = min(width * 0.42f, (to - from) * 0.2f)
        from += give * bend.first
        to += give * bend.second
        val one = at + o + along * from
        val two = at + o + along * to
        path.moveTo(one.x, one.y)
        path.lineTo(two.x, two.y)
    }
    drawPath(path, Color.Black, style = Stroke(width, cap = StrokeCap.Round))
}
