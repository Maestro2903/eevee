package com.eevee.android.ui

import androidx.activity.compose.PredictiveBackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.SeekableTransitionState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.VisibilityThreshold
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.rememberTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.MotionDurationScale
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.IntOffset
import kotlin.coroutines.cancellation.CancellationException
import kotlin.math.exp
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

private const val PULLED = 0.1f

fun eased(now: Float, goal: Float, seconds: Float, speed: Float) = goal + (now - goal) * exp(-speed * seconds.coerceIn(0f, 0.1f))

fun MotionScheme.pops(): EnterTransition = scaleIn(fastSpatialSpec(), 0.6f) + fadeIn(fastEffectsSpec())
fun MotionScheme.shrinks(): ExitTransition = scaleOut(fastEffectsSpec(), 0.6f) + fadeOut(fastEffectsSpec())
fun MotionScheme.rises(): EnterTransition = slideInVertically(defaultSpatialSpec()) { it / 2 } + fadeIn(defaultEffectsSpec())
fun MotionScheme.sinks(): ExitTransition = slideOutVertically(fastSpatialSpec()) { it / 2 } + fadeOut(fastEffectsSpec())
fun MotionScheme.swaps(): ContentTransform = ContentTransform(fadeIn(defaultEffectsSpec()) + scaleIn(defaultSpatialSpec(), 0.92f), fadeOut(fastEffectsSpec()), sizeTransform = SizeTransform(clip = false) { _, _ -> defaultSpatialSpec() })

private fun across(from: Int, to: Int): ContentTransform {
    val move = spring<IntOffset>(Spring.DampingRatioNoBouncy, 380f, IntOffset.VisibilityThreshold)
    val forward = to > from
    return ContentTransform(slideInHorizontally(move) { if (forward) it else -it / 4 }, slideOutHorizontally(move) { if (forward) -it / 4 else it }, to.toFloat(), null)
}

@Composable
fun <S : Any> Stacked(page: S, under: S?, depth: (S) -> Int, back: () -> Unit, content: @Composable (S) -> Unit) {
    val motion = MaterialTheme.motionScheme
    val scope = rememberCoroutineScope()
    val state = remember { SeekableTransitionState(page) }
    val transition = rememberTransition(state, label = "page")
    val settling = remember { arrayOfNulls<Job>(1) }
    PredictiveBackHandler(under != null) { pull ->
        settling[0]?.cancel()
        try {
            pull.collect { if (under != null) state.seekTo(it.progress * PULLED, under) }
            back()
        } catch (e: CancellationException) {
            settling[0] = scope.launch {
                animate(state.fraction, 0f, animationSpec = motion.fastEffectsSpec()) { at, _ -> launch { if (under != null && at > 0f) state.seekTo(at.coerceIn(0f, 1f), under) } }
                state.snapTo(page)
            }
            throw e
        }
    }
    LaunchedEffect(page) {
        settling[0]?.cancel()
        if (state.currentState != page || state.targetState != page) state.animateTo(page)
    }
    transition.AnimatedContent(transitionSpec = { across(depth(initialState), depth(targetState)) }, contentKey = { it }) { content(it) }
}

@Composable
fun Modifier.press(what: () -> Unit): Modifier {
    val touch = remember { MutableInteractionSource() }
    val down by touch.collectIsPressedAsState()
    val size by animateFloatAsState(if (down) 0.96f else 1f, MaterialTheme.motionScheme.fastSpatialSpec(), label = "press")
    return graphicsLayer { scaleX = size; scaleY = size }.clickable(touch, LocalIndication.current, onClick = what)
}

private fun LazyListState.behind(): Float = layoutInfo.let { i ->
    val last = i.visibleItemsInfo.lastOrNull() ?: return 0f
    if (last.index < i.totalItemsCount - 1) (i.viewportEndOffset - i.viewportStartOffset).toFloat() else (last.offset + last.size - (i.viewportEndOffset - i.afterContentPadding)).toFloat()
}

suspend fun LazyListState.follow(wanted: () -> Boolean) {
    val still = currentCoroutineContext()[MotionDurationScale]?.scaleFactor == 0f
    val born = withFrameNanos { it }
    while (true) {
        snapshotFlow { wanted() && canScrollForward }.first { it }
        try {
            scroll {
                var before = withFrameNanos { it }
                while (wanted() && canScrollForward) {
                    val now = withFrameNanos { it }
                    val left = behind()
                    val soft = !still && now - born > 600_000_000L
                    val step = if (soft) left - eased(left, 0f, (now - before) / 1e9f, 14f) else left
                    before = now
                    if (scrollBy(maxOf(step, 1f)) == 0f) break
                }
            }
        } catch (_: CancellationException) {
            currentCoroutineContext().ensureActive()
        }
        withFrameNanos { }
    }
}
