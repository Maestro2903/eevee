package com.eevee.android.ui

import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.animateDecay
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.animateTo
import androidx.compose.animation.rememberSplineBasedDecay
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.pager.PagerState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.eevee.android.core.Eevee
import com.eevee.android.core.MacFile
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

data class Room(val top: Float = 0f, val bottom: Float = 0f) {
    fun place(wide: Float, tall: Float, across: Float, down: Float): Pair<Float, Float> {
        if (wide <= 0f || tall <= 0f || across <= 0f || down <= top + bottom) return 1f to 0f
        val full = minOf(across / wide, down / tall)
        val scale = minOf(across / wide, (down - top - bottom) / tall)
        val middle = ((down - tall * scale) / 2).coerceIn(top, maxOf(top, down - bottom - tall * scale)) + tall * scale / 2
        return scale / full to middle - down / 2
    }
}

data class Slice(val index: Int, val middle: Float, val wide: Float)

class Slices(private val slice: Float, private val gap: Float, private val air: Float) {
    val step = slice + gap

    fun places(at: Float, count: Int, across: Float, open: Float, full: (Int) -> Float): List<Slice> {
        if (count <= 0) return emptyList()
        val p = at.coerceIn(0f, (count - 1).toFloat())
        val reach = (across / 2 / step).toInt() + 3
        val near = p.roundToInt()
        val first = maxOf(0, near - reach)
        val last = minOf(count - 1, near + reach)
        fun opens(i: Int) = (1f - abs(i - p)).coerceAtLeast(0f) * open
        val out = ArrayList<Slice>(last - first + 1)
        var x = 0f
        for (i in first..last) {
            val wide = slice + (maxOf(slice, full(i)) - slice) * opens(i)
            out.lastOrNull()?.let { x += it.wide / 2 + gap + (air - gap) * maxOf(opens(i), opens(it.index)) + wide / 2 }
            out += Slice(i, x, wide)
        }
        val low = floor(p).toInt()
        val a = out[low - first].middle
        val b = out[minOf(low + 1, last) - first].middle
        val middle = a + (b - a) * (p - low) + (at - p) * step
        return out.map { it.copy(middle = it.middle - middle) }
    }
}

@Composable
fun Strip(eevee: Eevee, files: List<MacFile>, pager: PagerState, hold: MutableState<Float?>, modifier: Modifier = Modifier) {
    val motion = MaterialTheme.motionScheme
    val touch = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    val slices = remember(density) { with(density) { Slices(26.dp.toPx(), 2.dp.toPx(), 9.dp.toPx()) } }
    val tall = with(density) { 46.dp.toPx() }
    val decay = rememberSplineBasedDecay<Float>()
    var held by hold
    var across by remember { mutableIntStateOf(0) }
    var drawn by remember { mutableIntStateOf(0) }
    var gliding by remember { mutableStateOf<Job?>(null) }
    var moving by remember { mutableStateOf(false) }
    val open by animateFloatAsState(if (held == null) 1f else 0f, motion.fastSpatialSpec(), label = "open")
    val last = files.lastIndex
    fun at() = held ?: (pager.currentPage + pager.currentPageOffsetFraction)
    fun full(i: Int) = Pictures.known(files[i], 160)?.let { (tall * it.width / it.height).coerceIn(tall * 0.56f, tall * 1.7f) } ?: tall
    val near by remember(files) { derivedStateOf { at().roundToInt().coerceIn(0, last) } }
    val shown = remember(near, across, files) { slices.places(near.toFloat(), files.size, across.toFloat(), 0f) { 0f }.map { it.index } }

    fun lead(to: Float, ticks: Boolean = true) {
        held = to
        val page = to.roundToInt().coerceIn(0, last)
        if (page != pager.currentPage) {
            if (ticks) touch.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
            scope.launch { pager.scrollToPage(page) }
        }
    }
    fun glide(go: suspend CoroutineScope.() -> Unit) {
        gliding?.cancel()
        moving = true
        gliding = scope.launch { try { go() } finally { if (gliding === coroutineContext[Job]) moving = false } }
    }
    DisposableEffect(Unit) { onDispose { held = null } }
    Layout(
        { for (i in shown) key(files[i].path) { Thumb(eevee, files[i], 160, Modifier.clip(RoundedCornerShape(5.dp)), dark = true) { drawn += 1 } } },
        modifier.fillMaxWidth().height(46.dp).onSizeChanged { across = it.width }
            .clearAndSetSemantics {
                contentDescription = "All photos here"
                stateDescription = "${near + 1} of ${files.size}, ${files[near].name}"
                progressBarRangeInfo = ProgressBarRangeInfo(near.toFloat(), 0f..last.toFloat(), (last - 1).coerceAtLeast(0))
                setProgress { scope.launch { pager.scrollToPage(it.roundToInt().coerceIn(0, last)) }; true }
            }
            .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
            .drawWithContent {
                drawContent()
                drawRect(Brush.horizontalGradient(0f to Color.Transparent, 0.07f to Color.Black, 0.93f to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
            }
            .pointerInput(files) {
                detectTapGestures { place ->
                    val one = slices.places(at(), files.size, across.toFloat(), 1f, ::full).minByOrNull { abs(it.middle + across / 2f - place.x) } ?: return@detectTapGestures
                    if (one.index != pager.currentPage) {
                        touch.performHapticFeedback(HapticFeedbackType.SegmentTick)
                        glide {
                            if (abs(one.index - pager.currentPage) == 1) { held = null; pager.animateScrollToPage(one.index, animationSpec = motion.defaultSpatialSpec()) }
                            else { AnimationState(at()).animateTo(one.index.toFloat(), motion.defaultEffectsSpec()) { lead(value, false) }; held = null }
                        }
                    }
                }
            }
            .draggable(
                rememberDraggableState { by ->
                    val now = held ?: return@rememberDraggableState
                    val past = now < 0f || now > last
                    lead((now - by / slices.step * if (past) 0.35f else 1f).coerceIn(-1.5f, last + 1.5f))
                },
                Orientation.Horizontal, startDragImmediately = moving,
                onDragStarted = { gliding?.cancel(); moving = false; held = at() },
                onDragStopped = { speed ->
                    glide {
                        val glide = AnimationState(held ?: at(), -speed / slices.step)
                        if (abs(speed) > 200f) AnimationState(0f, -speed).animateDecay(decay) {
                            val to = glide.value + value / slices.step
                            lead(to.coerceIn(0f, last.toFloat()))
                            if (to < 0f || to > last) cancelAnimation()
                        }
                        val from = held ?: at()
                        AnimationState(from).animateTo(from.roundToInt().coerceIn(0, last).toFloat(), motion.fastEffectsSpec()) { lead(value) }
                        held = null
                    }
                },
            ),
    ) { all, room ->
        drawn
        val places = slices.places(at(), files.size, room.maxWidth.toFloat(), open, ::full).associateBy { it.index }
        val placed = all.mapIndexedNotNull { n, one ->
            val place = places[shown[n]] ?: return@mapIndexedNotNull null
            one.measure(Constraints.fixed(place.wide.roundToInt().coerceAtLeast(1), room.maxHeight)) to place
        }
        layout(room.maxWidth, room.maxHeight) { for ((one, place) in placed) one.place((room.maxWidth / 2f + place.middle - place.wide / 2).roundToInt(), 0) }
    }
}
