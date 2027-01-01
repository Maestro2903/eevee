package com.eevee.android.ui

import android.media.AudioManager
import android.media.AudioPlaybackConfiguration
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.log10
import kotlin.math.pow
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import android.view.View
import android.view.ViewGroup
import android.webkit.WebChromeClient
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.TextButton
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.eevee.android.sound.Loud
import com.eevee.android.R
import com.eevee.android.core.Block
import com.eevee.android.core.Item
import java.text.NumberFormat
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun ShownCard(title: String, blocks: List<Block>, say: (String) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(vertical = 18.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
        val side = Modifier.padding(horizontal = 18.dp)
        if (title.isNotEmpty()) Text(title, side, style = MaterialTheme.typography.titleLarge)
        for (one in blocks) when (one) {
            is Block.Words -> Words(one.text, side)
            is Block.Code -> Box(side) { Coded(one.text) }
            is Block.Pictures -> Strip(one.all, tall = 168, wide = 168)
            is Block.Videos -> Strip(one.all, tall = 124, wide = 220, plays = true)
            is Block.Chart -> Box(side) { Chart(one) }
            is Block.Table -> Box(side) { Grid(one.columns, one.rows) }
            is Block.Facts -> FlowRow(side, horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (fact in one.all) Surface(color = MaterialTheme.colorScheme.secondaryContainer, shape = MaterialTheme.shapes.large, modifier = Modifier.widthIn(min = 130.dp).weight(1f).fillMaxRowHeight()) {
                    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(fact.name, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSecondaryContainer)
                        Text(fact.value, style = MaterialTheme.typography.headlineSmall, color = MaterialTheme.colorScheme.onSecondaryContainer)
                        if (fact.note.isNotEmpty()) Text(fact.note, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSecondaryContainer)
                    }
                }
            }
            is Block.Steps -> Column(side, verticalArrangement = Arrangement.spacedBy(14.dp)) {
                one.all.forEachIndexed { i, step ->
                    Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        Box(Modifier.size(30.dp).background(MaterialTheme.colorScheme.primaryContainer, CircleShape), Alignment.Center) { Text("${i + 1}", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onPrimaryContainer) }
                        Column(Modifier.weight(1f).padding(top = 3.dp)) {
                            Text(step.title, style = MaterialTheme.typography.titleSmall)
                            if (step.detail.isNotEmpty()) Text(inlined(step.detail), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
            is Block.Places -> Column { for (place in one.all) Linked(place, R.drawable.ic_location_on, "geo:0,0?q=${android.net.Uri.encode("${place.title} ${place.detail}".trim())}") }
            is Block.Links -> Column { for (link in one.all) Linked(link, R.drawable.ic_link, link.link) }
            is Block.Choices -> Column(side, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (one.ask.isNotEmpty()) Text(one.ask, style = MaterialTheme.typography.titleSmall)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { for (choice in one.all) FilledTonalButton(onClick = { say(choice) }, shapes = androidx.compose.material3.ButtonDefaults.shapes()) { Text(choice) } }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Linked(item: Item, icon: Int, address: String?, press: (() -> Unit)? = null) {
    val open = LocalUriHandler.current
    val under: (@Composable () -> Unit)? = item.detail.ifBlank { null }?.let { { Text(it, maxLines = 2, overflow = TextOverflow.Ellipsis) } }
    val lead: @Composable () -> Unit = { if (item.picture != null) AsyncImage(item.picture, null, Modifier.size(44.dp).clip(MaterialTheme.shapes.small), contentScale = ContentScale.Crop) else Icon(painterResource(icon), null) }
    val title: @Composable () -> Unit = { Text(item.title.ifBlank { item.link.orEmpty() }, maxLines = 2, overflow = TextOverflow.Ellipsis) }
    val colors = ListItemDefaults.colors(containerColor = Color.Transparent)
    if (press != null) ListItem(press, supportingContent = under, leadingContent = lead, colors = colors, content = title)
    else if (address == null) ListItem(supportingContent = under, leadingContent = lead, colors = colors, content = title)
    else ListItem({ runCatching { open.openUri(address) } }, supportingContent = under, leadingContent = lead, colors = colors, content = title)
}

@Composable
private fun Strip(all: List<Item>, tall: Int, wide: Int, plays: Boolean = false) {
    val open = LocalUriHandler.current
    var playing by rememberSaveable { mutableStateOf<String?>(null) }
    playing?.let { code -> key(code) { Player(code) { playing = null } } }
    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 18.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for (one in all) Column(Modifier.width(wide.dp).clip(MaterialTheme.shapes.large).press { if (plays && one.play != null) playing = one.play else one.link?.let { runCatching { open.openUri(it) } } }) {
            Box(Modifier.fillMaxWidth().height(tall.dp).clip(MaterialTheme.shapes.large).background(MaterialTheme.colorScheme.surfaceContainerHighest), Alignment.Center) {
                AsyncImage(one.picture, one.title, Modifier.fillMaxWidth().height(tall.dp), contentScale = ContentScale.Crop)
                if (plays) Box(Modifier.size(48.dp).background(MaterialTheme.colorScheme.primary, CircleShape), Alignment.Center) { Icon(painterResource(R.drawable.ic_play_arrow_fill1), null, tint = MaterialTheme.colorScheme.onPrimary) }
            }
            if (one.title.isNotEmpty()) Text(one.title, Modifier.padding(start = 6.dp, end = 6.dp, top = 8.dp), style = MaterialTheme.typography.labelLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (one.detail.isNotEmpty()) Text(one.detail, Modifier.padding(horizontal = 6.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(6.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Player(code: String, close: () -> Unit) {
    val open = LocalUriHandler.current
    val context = LocalContext.current
    var full by remember { mutableStateOf<Pair<View, WebChromeClient.CustomViewCallback?>?>(null) }
    val audio = remember { context.getSystemService(AudioManager::class.java) }
    var plays by remember { mutableStateOf(audio.isMusicActive) }
    DisposableEffect(audio) {
        val listens = object : AudioManager.AudioPlaybackCallback() { override fun onPlaybackConfigChanged(all: List<AudioPlaybackConfiguration>) { plays = audio.isMusicActive } }
        audio.registerAudioPlaybackCallback(listens, null)
        onDispose { audio.unregisterAudioPlaybackCallback(listens) }
    }
    Loud(plays)
    Column(Modifier.padding(horizontal = 18.dp)) {
        AndroidView({ TubeWeb(it, code) { view, callback -> full = view?.let { v -> v to callback } } }, Modifier.fillMaxWidth().aspectRatio(16f / 9).clip(MaterialTheme.shapes.large), onRelease = TubeWeb::end)
        Row(Modifier.fillMaxWidth(), Arrangement.End) {
            TextButton(onClick = { close(); runCatching { open.openUri("https://www.youtube.com/watch?v=$code") } }, shapes = ButtonDefaults.shapes()) { Text("Open in YouTube") }
            TextButton(onClick = close, shapes = ButtonDefaults.shapes()) { Text("Close") }
        }
    }
    full?.let { (view, callback) ->
        Dialog({ callback?.onCustomViewHidden(); full = null }, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
            AndroidView({ view.also { v -> (v.parent as? ViewGroup)?.removeView(v) } }, Modifier.fillMaxSize().background(Color.Black))
        }
    }
}

@Composable
fun Grid(columns: List<String>, rows: List<List<String>>) {
    Row(Modifier.horizontalScroll(rememberScrollState())) {
        columns.forEachIndexed { c, name ->
            Column(Modifier.width(androidx.compose.foundation.layout.IntrinsicSize.Max)) {
                Text(name, Modifier.padding(end = 22.dp, bottom = 8.dp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1)
                for (row in rows) {
                    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                    Text(row[c], Modifier.padding(end = 22.dp, top = 10.dp, bottom = 10.dp).widthIn(max = 220.dp), style = MaterialTheme.typography.bodyMedium.numbers, fontWeight = if (c == 0) FontWeight.Medium else null, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
fun ticks(low: Double, high: Double): List<Double> {
    if (!low.isFinite() || !high.isFinite() || high - low < 1e-9 || high - low > 1e15) return if (low.isFinite() && low != 0.0) listOf(low - abs(low), low, low + abs(low)) else listOf(0.0, 1.0)
    val rough = (high - low) / 3
    val ten = 10.0.pow(floor(log10(rough)))
    val step = ten * (listOf(1.0, 2.0, 2.5, 5.0, 10.0).first { it * ten >= rough * 0.999 })
    return (floor(low / step + 1e-9).toLong()..ceil(high / step - 1e-9).toLong()).map { it * step }
}

@Composable
fun Chart(chart: Block.Chart, key: Boolean = true, value: (Double) -> String = { NumberFormat.getInstance().apply { maximumFractionDigits = 2 }.format(it) + chart.unit }) {
    val colors = MaterialTheme.colorScheme
    val tints = listOf(colors.primary, colors.tertiary, colors.secondary, colors.error, colors.outline)
    val grid = colors.outlineVariant
    val number = NumberFormat.getInstance().apply { maximumFractionDigits = 2 }
    val spoken = chart.series.joinToString(". ") { s -> s.name + ": " + chart.labels.zip(s.values).joinToString { (l, v) -> "$l ${v?.let(number::format) ?: "nothing"}" } }
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { contentDescription = spoken }, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (chart.kind == "pie") {
            val slices = chart.series.first().values.map { max(0.0, it ?: 0.0) }
            val sum = slices.sum().takeIf { it > 0 } ?: 1.0
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                Canvas(Modifier.size(132.dp).aspectRatio(1f)) {
                    var from = -90f
                    slices.forEachIndexed { i, v ->
                        val turn = (v / sum * 360).toFloat()
                        drawArc(tints[i % tints.size], from + 1.5f, max(0.5f, turn - 3f), false, topLeft = Offset(14.dp.toPx(), 14.dp.toPx()), size = Size(size.width - 28.dp.toPx(), size.height - 28.dp.toPx()), style = Stroke(26.dp.toPx()))
                        from += turn
                    }
                }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) { chart.labels.forEachIndexed { i, l -> Key(tints[i % tints.size], "$l  ${number.format(slices[i])}${chart.unit}") } }
            }
            return@Column
        }
        val values = chart.series.flatMap { it.values }.filterNotNull()
        val marks = ticks(if (chart.kind == "line") values.minOrNull() ?: 0.0 else min(0.0, values.minOrNull() ?: 0.0), if (chart.kind == "line") values.maxOrNull() ?: 1.0 else max(0.0, values.maxOrNull() ?: 1.0))
        val (from, to) = marks.first() to marks.last()
        val n = chart.labels.size
        val measure = rememberTextMeasurer()
        val small = MaterialTheme.typography.labelSmall.copy(color = colors.onSurfaceVariant)
        val sides = remember(marks, small) { marks.map { measure.measure(value(it), small) } }
        val names = remember(chart.labels, small) { chart.labels.map { measure.measure(it, small, maxLines = 1) } }
        Canvas(Modifier.fillMaxWidth().height(196.dp)) {
            val left = sides.maxOf { it.size.width } + 10.dp.toPx()
            val top = sides[0].size.height / 2f
            val low = size.height - names.maxOf { it.size.height } - 8.dp.toPx()
            val across = size.width - left
            fun y(v: Double) = (low - (low - top) * (v - from) / (to - from)).toFloat()
            fun middle(i: Int) = left + if (chart.kind == "bar" || n == 1) across / n * (i + 0.5f) else across * i / (n - 1)
            marks.forEachIndexed { i, v ->
                drawLine(grid, Offset(left, y(v)), Offset(size.width, y(v)), 1f)
                drawText(sides[i], topLeft = Offset(left - 10.dp.toPx() - sides[i].size.width, y(v) - sides[i].size.height / 2f))
            }
            if (chart.kind == "bar") {
                val wide = min(across / n * 0.64f / chart.series.size, 32.dp.toPx())
                chart.series.forEachIndexed { s, one ->
                    one.values.forEachIndexed { i, v ->
                        if (v == null || v == 0.0) return@forEachIndexed
                        val tall = max(2f, abs(y(v) - y(0.0)))
                        drawRoundRect(tints[s % tints.size], Offset(middle(i) - wide * chart.series.size / 2 + wide * s + 1, min(y(v), y(0.0))), Size(wide - 2, tall), CornerRadius(min(min(wide / 3, tall / 2), 8.dp.toPx())))
                    }
                }
            } else chart.series.forEachIndexed { s, one ->
                val path = Path()
                var on = false
                one.values.forEachIndexed { i, v -> if (v == null) on = false else { if (on) path.lineTo(middle(i), y(v)) else path.moveTo(middle(i), y(v)); on = true } }
                drawPath(path, tints[s % tints.size], style = Stroke(3.dp.toPx(), cap = StrokeCap.Round))
                one.values.forEachIndexed { i, v -> if (v != null && n <= 16) drawCircle(tints[s % tints.size], 4.dp.toPx(), Offset(middle(i), y(v))) }
            }
            val step = (1..n).first { s -> names.indices.filter { it % s == 0 }.zipWithNext().all { (a, b) -> middle(b) - middle(a) >= (names[a].size.width + names[b].size.width) / 2f + 8.dp.toPx() } }
            for (i in names.indices) if (i % step == 0) {
                val wide = names[i].size.width
                drawText(names[i], topLeft = Offset((middle(i) - wide / 2f).coerceIn(0f, max(0f, size.width - wide)), size.height - names[i].size.height))
            }
        }
        if (key) FlowRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            chart.series.forEachIndexed { s, one -> one.values.lastOrNull { it != null }?.let { Key(tints[s % tints.size], "${one.name.ifBlank { "Now" }}  ${number.format(it)}${chart.unit}") } }
        }
    }
}

@Composable
private fun Key(color: Color, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
        Box(Modifier.size(10.dp).background(color, CircleShape))
        Text(text, style = MaterialTheme.typography.labelMedium)
    }
}
