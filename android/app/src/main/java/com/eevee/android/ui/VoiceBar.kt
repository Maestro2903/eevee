package com.eevee.android.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.IconToggleButton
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Phase
import kotlin.math.max

val Eevee.now get() = when {
    phase == Phase.Speaking -> "Speaking"
    phase == Phase.Thinking -> "Thinking"
    phase == Phase.Working -> "Working on it"
    muted -> "Muted"
    else -> "Listening"
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun VoiceBar(eevee: Eevee, type: () -> Unit) {
    val alone = eevee.rows.isEmpty()
    Surface(Modifier.padding(horizontal = 12.dp, vertical = 8.dp).widthIn(max = 680.dp).fillMaxWidth(), shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        Row(Modifier.padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = type, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_keyboard), "Type instead") }
            Row(Modifier.weight(1f), Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                Bars { if (eevee.phase == Phase.Speaking) eevee.voice.said else if (eevee.muted) 0f else eevee.voice.heard }
                if (!alone) Text(eevee.now, Modifier.semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            IconToggleButton(
                checked = eevee.muted, onCheckedChange = { eevee.mute() }, shapes = IconButtonDefaults.toggleableShapes(),
                colors = IconButtonDefaults.iconToggleButtonColors(contentColor = MaterialTheme.colorScheme.primary, checkedContainerColor = MaterialTheme.colorScheme.secondaryContainer, checkedContentColor = MaterialTheme.colorScheme.onSecondaryContainer),
            ) { Icon(painterResource(if (eevee.muted) R.drawable.ic_mic_off_fill1 else R.drawable.ic_mic_fill1), if (eevee.muted) "Unmute" else "Mute") }
            IconButton(onClick = eevee::interrupt, shapes = IconButtonDefaults.shapes(), enabled = eevee.busy) { Icon(painterResource(R.drawable.ic_stop_fill1), "Stop the answer") }
            FilledIconButton(
                onClick = eevee::stop, shapes = IconButtonDefaults.shapes(),
                colors = IconButtonDefaults.filledIconButtonColors(containerColor = MaterialTheme.colorScheme.inverseSurface, contentColor = MaterialTheme.colorScheme.inverseOnSurface),
            ) { Icon(painterResource(R.drawable.ic_close), "End the conversation") }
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
