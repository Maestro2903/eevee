package com.eevee.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.FilledTonalIconToggleButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Phase
import kotlin.math.max

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun VoiceBar(eevee: Eevee) {
    val word = when {
        eevee.phase == Phase.Speaking -> "Speaking"
        eevee.phase == Phase.Thinking -> "Thinking"
        eevee.phase == Phase.Working -> "Working on it"
        eevee.muted -> "Muted"
        else -> "Listening"
    }
    Surface(Modifier.padding(horizontal = 12.dp, vertical = 8.dp), shape = MaterialTheme.shapes.extraLargeIncreased, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        Column(Modifier.padding(horizontal = 20.dp, vertical = 16.dp), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
            Row(Modifier.width(248.dp), Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                Bars({ if (eevee.phase == Phase.Speaking) eevee.voice.said else if (eevee.muted) 0f else eevee.voice.heard })
                Text(word, Modifier.width(120.dp).semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.titleMedium)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                val size = Modifier.size(72.dp, 64.dp)
                FilledTonalIconToggleButton(checked = eevee.muted, onCheckedChange = { eevee.mute() }, shapes = IconButtonDefaults.toggleableShapes(), modifier = size) {
                    Icon(painterResource(if (eevee.muted) R.drawable.ic_mic_off_fill1 else R.drawable.ic_mic_fill1), if (eevee.muted) "Unmute" else "Mute", Modifier.size(28.dp))
                }
                FilledTonalIconButton(onClick = eevee::interrupt, shapes = IconButtonDefaults.shapes(), modifier = size, enabled = eevee.busy) { Icon(painterResource(R.drawable.ic_stop_fill1), "Stop the answer", Modifier.size(28.dp)) }
                FilledIconButton(
                    onClick = eevee::stop, shapes = IconButtonDefaults.shapes(), modifier = size,
                    colors = IconButtonDefaults.filledIconButtonColors(containerColor = MaterialTheme.colorScheme.errorContainer, contentColor = MaterialTheme.colorScheme.onErrorContainer),
                ) { Icon(painterResource(R.drawable.ic_call_end_fill1), "End the conversation", Modifier.size(28.dp)) }
            }
        }
    }
}

@Composable
internal fun Bars(level: () -> Float) {
    val now = remember { mutableStateListOf(0f, 0f, 0f, 0f, 0f) }
    val color = MaterialTheme.colorScheme.primary
    LaunchedEffect(Unit) {
        var before = withFrameNanos { it }
        while (true) withFrameNanos { t ->
            val gone = (t - before) / 1e9f
            before = t
            val loud = level()
            for (i in now.indices) {
                val goal = loud * (0.55f + 0.45f * kotlin.math.sin(t / 1e9 * (5.1 + i * 1.7) + i).toFloat())
                now[i] = eased(now[i], goal, gone, 21f)
            }
        }
    }
    Canvas(Modifier.width(44.dp).height(28.dp)) {
        val wide = 5.dp.toPx()
        now.forEachIndexed { i, v ->
            val x = wide / 2 + (size.width - wide) * i / 4
            val tall = max(0.01f, v.coerceIn(0f, 1f)) * (size.height - wide)
            drawLine(color, Offset(x, size.height / 2 - tall / 2), Offset(x, size.height / 2 + tall / 2), wide, StrokeCap.Round)
        }
    }
}
