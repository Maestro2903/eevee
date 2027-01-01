package com.eevee.android.ui

import android.content.res.ColorStateList
import android.view.View
import android.widget.ProgressBar
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.PredictiveBackHandler
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.GraphicsLayerScope
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.PlayerView
import com.eevee.android.sound.Noise
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Kept
import com.eevee.android.core.MacFile
import com.eevee.android.core.MacFiles
import com.eevee.android.sound.MacSource
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

private const val STRIP = 76
private const val LOST = "The connection to your Mac was lost."

@Composable
fun Gallery(eevee: Eevee) {
    val motion = MaterialTheme.motionScheme
    var kept by remember { mutableStateOf<Eevee.Showing?>(null) }
    var from by remember { mutableStateOf<Rect?>(null) }
    val grown = remember { Animatable(0f) }
    var pulled by remember { mutableFloatStateOf(0f) }
    val scope = rememberCoroutineScope()
    var covered by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        if (kept != null && !covered) eevee.filesSeen()
        covered = kept != null
    }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { if (covered) scope.launch { if (eevee.unlocksFiles()) covered = false else eevee.showing = null } }
    LaunchedEffect(eevee.showing) {
        val now = eevee.showing
        if (now == null) {
            if (kept == null) return@LaunchedEffect
            grown.animateTo(0f, motion.slowEffectsSpec())
            kept = null
            covered = false
            pulled = 0f
        } else if (eevee.unlocksFiles()) {
            if (kept == null) { from = Tapped.at; grown.snapTo(0f) }
            Tapped.at = null
            pulled = 0f
            kept = now
            grown.animateTo(1f, motion.defaultSpatialSpec())
        } else eevee.showing = null
    }
    val shown = kept ?: return
    Unseen()
    val window = LocalActivity.current?.window
    DisposableEffect(window) {
        val bars = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        val before = bars?.isAppearanceLightStatusBars
        bars?.isAppearanceLightStatusBars = false
        onDispose { if (before != null) bars.isAppearanceLightStatusBars = before }
    }
    PredictiveBackHandler(eevee.showing != null) { pull ->
        try {
            pull.collect { pulled = it.progress }
            eevee.showing = null
        } catch (e: CancellationException) {
            pulled = 0f
            throw e
        }
    }
    val pull by animateFloatAsState(pulled, motion.fastSpatialSpec(), label = "pull")
    Box(Modifier.fillMaxSize().graphicsLayer { alpha = if (covered) 0f else (grown.value * 2f).coerceIn(0f, 1f) }) {
        Box(Modifier.fillMaxSize().graphicsLayer { alpha = grown.value.coerceIn(0f, 1f) * (1f - pull * 0.5f) }.background(Color.Black))
        Box(
            Modifier.fillMaxSize().graphicsLayer {
                val at = from
                val far = 1f - grown.value
                val small = if (at == null || size.width == 0f) 0.85f else at.width / size.width
                val scale = (1f - (1f - small) * far) * (1f - pull * 0.12f)
                scaleX = scale
                scaleY = scale
                if (at != null) {
                    translationX = (at.center.x - size.width / 2) * far
                    translationY = (at.center.y - size.height / 2) * far
                }
            },
        ) { key(shown) { CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) { Box(Modifier.fillMaxSize()) { Pages(eevee, shown, { grown.value > 0.9f && eevee.showing != null }) { from = null } } } } }
    }
}

@kotlin.OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun BoxScope.Pages(eevee: Eevee, shown: Eevee.Showing, full: () -> Boolean, moved: () -> Unit) {
    val pager = rememberPagerState(shown.at) { shown.all.size }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val kept = remember { Kept(context.applicationContext) }
    var bare by remember { mutableStateOf(false) }
    val hold = remember { mutableStateOf<Float?>(null) }
    val still by remember { derivedStateOf { hold.value == null } }
    var zoomed by remember { mutableStateOf(false) }
    val here = shown.all[pager.currentPage.coerceIn(shown.all.indices)]
    val motion = MaterialTheme.motionScheme
    val density = LocalDensity.current
    val safe = WindowInsets.safeDrawing
    val room = with(density) { Room(safe.getTop(density) + 68.dp.toPx(), if (shown.all.size > 1) WindowInsets.navigationBars.getBottom(density) + 66.dp.toPx() else 0f) }
    val barred by animateFloatAsState(if (bare) 0f else 1f, motion.defaultEffectsSpec(), label = "barred")
    val now = { Room(room.top * barred, room.bottom * barred) }
    val there by remember { derivedStateOf(full) }
    LaunchedEffect(pager.currentPage) { zoomed = false; bare = false; if (pager.currentPage != shown.at) moved() }
    HorizontalPager(pager, Modifier.fillMaxSize(), userScrollEnabled = !zoomed, key = { "$it ${shown.all[it].path}" }) { i ->
        val file = shown.all[i]
        when {
            file.kind == MacFile.Kind.Picture -> Photo(eevee, file, i == pager.settledPage && still, now, { zoomed = it; if (it && still) bare = true }) { if (still) bare = !bare }
            else -> if (i == pager.settledPage && still) Playing(eevee, file, if (shown.all.size > 1) STRIP else 0, room) { if (still) bare = !it } else Poster(file, now)
        }
    }
    if (shown.all.size > 1) AnimatedVisibility(!bare && there, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 10.dp), enter = motion.rises(), exit = motion.sinks()) { Strip(eevee, shown.all, pager, hold) }
    AnimatedVisibility(!bare && there, enter = fadeIn(motion.defaultEffectsSpec()), exit = fadeOut(motion.defaultEffectsSpec())) {
        Row(Modifier.fillMaxWidth().safeDrawingPadding().padding(12.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
            val look = IconButtonDefaults.filledIconButtonColors(containerColor = Color.Black.copy(alpha = 0.5f), contentColor = Color.White)
            FilledIconButton(onClick = { eevee.showing = null }, shapes = IconButtonDefaults.shapes(), colors = look) { Icon(painterResource(R.drawable.ic_close), "Close") }
            Text(here.name, Modifier.weight(1f), color = Color.White, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.MiddleEllipsis, textAlign = TextAlign.Center)
            if (eevee.coming == here || here in eevee.saving) LoadingIndicator(Modifier.size(40.dp), color = Color.White) else {
                FilledIconButton(onClick = { eevee.download(here) }, shapes = IconButtonDefaults.shapes(), colors = look) { Icon(painterResource(R.drawable.ic_download), "Save to this phone") }
                FilledIconButton(onClick = { eevee.bring(here, share = true) }, shapes = IconButtonDefaults.shapes(), colors = look) { Icon(painterResource(R.drawable.ic_share), "Share") }
            }
        }
    }
}

@kotlin.OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Photo(eevee: Eevee, file: MacFile, here: Boolean, room: () -> Room, zoomed: (Boolean) -> Unit, tap: () -> Unit) {
    val sharp = LocalContext.current.resources.displayMetrics.let { minOf(2000, minOf(it.widthPixels, it.heightPixels) * 4 / 3) }
    var picture by remember { mutableStateOf<ImageBitmap?>(Pictures.known(file, sharp) ?: Pictures.known(file, 360) ?: Pictures.known(file, 160)) }
    var problem by remember { mutableStateOf("") }
    var scale by remember { mutableFloatStateOf(1f) }
    var place by remember { mutableStateOf(Offset.Zero) }
    var glide by remember { mutableStateOf<Job?>(null) }
    val scope = rememberCoroutineScope()
    val motion = MaterialTheme.motionScheme
    fun better(new: ImageBitmap?) { if (new != null && new.width >= (picture?.width ?: 0)) picture = new }
    LaunchedEffect(here, eevee.ready) {
        if (!eevee.ready) return@LaunchedEffect
        try {
            if (picture == null) better(Pictures.get(eevee.files, file, 360, 0))
            better(Pictures.get(eevee.files, file, sharp, if (here) 0 else 2))
            if (picture == null) problem = "That picture couldn’t be opened."
        } catch (e: MacFiles.Problem) { if (picture == null && !e.lost) problem = e.message.orEmpty() }
    }
    val close = scale > 1.6f
    LaunchedEffect(close) { if (close) try { better(Pictures.get(eevee.files, file, 3000, 0)) } catch (_: MacFiles.Problem) { } }
    LaunchedEffect(here) { if (!here) { scale = 1f; place = Offset.Zero } }
    Box(
        Modifier.fillMaxSize().clipToBounds().pointerInput(Unit) {
            fun move(to: Float, by: Offset, around: Offset) {
                val new = to.coerceIn(1f, 6f)
                val middle = Offset(size.width / 2f, size.height / 2f)
                val moved = (place - (around - middle)) * (new / scale) + (around - middle) + by
                val most = Offset(size.width * (new - 1) / 2, size.height * (new - 1) / 2)
                scale = new
                place = if (new == 1f) Offset.Zero else Offset(moved.x.coerceIn(-most.x, most.x), moved.y.coerceIn(-most.y, most.y))
                zoomed(new > 1f)
            }
            awaitEachGesture {
                awaitFirstDown(requireUnconsumed = false)
                glide?.cancel()
                do {
                    val event = awaitPointerEvent()
                    if (event.changes.size > 1 || scale > 1f) {
                        val zoom = event.calculateZoom()
                        val pan = event.calculatePan()
                        if (zoom != 1f || pan != Offset.Zero) {
                            move(scale * zoom, pan, event.calculateCentroid(useCurrent = false).takeIf { it != Offset.Unspecified } ?: Offset(size.width / 2f, size.height / 2f))
                            event.changes.forEach { if (it.positionChanged()) it.consume() }
                        }
                    }
                } while (event.changes.any { it.pressed })
            }
        }.pointerInput(Unit) {
            detectTapGestures(onDoubleTap = { at ->
                val (before, old) = scale to place
                val (after, new) = if (scale > 1f) 1f to Offset.Zero else 2.5f to (Offset(size.width / 2f, size.height / 2f) - at) * 1.5f
                zoomed(after > 1f)
                glide?.cancel()
                glide = scope.launch { animate(0f, 1f, animationSpec = motion.defaultSpatialSpec()) { part, _ -> scale = before + (after - before) * part; place = old + (new - old) * part } }
            }, onTap = { tap() })
        },
        Alignment.Center,
    ) {
        val now = picture
        if (now != null) Image(now, file.name, Modifier.fillMaxSize().graphicsLayer { between(now, room(), scale, place) }, contentScale = ContentScale.Fit)
        else if (problem.isNotEmpty()) Text(problem, Modifier.padding(40.dp), color = Color.White, textAlign = TextAlign.Center) else LoadingIndicator(color = Color.White)
    }
}

private fun GraphicsLayerScope.between(picture: ImageBitmap, room: Room, scale: Float = 1f, place: Offset = Offset.Zero) {
    val (small, down) = room.place(picture.width.toFloat(), picture.height.toFloat(), size.width, size.height)
    scaleX = scale * small
    scaleY = scale * small
    translationX = place.x
    translationY = place.y + down * scale
}

@Composable
private fun Poster(file: MacFile, room: () -> Room) {
    val picture = Pictures.known(file, 360) ?: Pictures.known(file, 160)
    if (picture != null) Image(picture, null, Modifier.fillMaxSize().graphicsLayer { between(picture, room()) }, contentScale = ContentScale.Fit) else Box(Modifier.fillMaxSize())
}

@OptIn(UnstableApi::class)
private fun PlayerView.between(room: Room, moving: Boolean) {
    val film = findViewById<View>(androidx.media3.ui.R.id.exo_content_frame) ?: return
    val (small, down) = room.place(film.width.toFloat(), film.height.toFloat(), width.toFloat(), height.toFloat())
    film.animate().scaleX(small).scaleY(small).translationY(down).setDuration(if (moving) 220 else 0).start()
}

@OptIn(UnstableApi::class)
@Composable
private fun Playing(eevee: Eevee, file: MacFile, below: Int, room: Room, controls: (Boolean) -> Unit) {
    val context = LocalContext.current
    var problem by remember { mutableStateOf("") }
    var time by remember { mutableStateOf(0) }
    var at by remember { mutableLongStateOf(0L) }
    LaunchedEffect(eevee.ready) { if (eevee.ready && problem == LOST) { problem = ""; time += 1 } }
    if (problem.isNotEmpty()) {
        Box(Modifier.fillMaxSize()) { Box(Modifier.align(Alignment.Center)) { Text(problem, Modifier.padding(40.dp), color = Color.White, textAlign = TextAlign.Center) } }
        return
    }
    key(time) {
        val player = remember {
            ExoPlayer.Builder(context).build().apply {
                setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(if (file.kind == MacFile.Kind.Film) C.AUDIO_CONTENT_TYPE_MOVIE else C.AUDIO_CONTENT_TYPE_MUSIC).build(), true)
                setHandleAudioBecomingNoisy(true)
                setMediaSource(ProgressiveMediaSource.Factory(MacSource.Factory(eevee.files, file)).createMediaSource(MediaItem.fromUri("mac://file/" + android.net.Uri.encode(file.name))))
                addListener(object : Player.Listener { override fun onPlayerError(error: PlaybackException) { at = currentPosition; problem = if (eevee.ready) "This phone can’t play that. Save or share it instead." else LOST } })
                if (at > 0) seekTo(at)
                playWhenReady = true
                prepare()
            }
        }
        var loud by remember(player) { mutableStateOf(false) }
        DisposableEffect(player) {
            val listens = object : Player.Listener { override fun onIsPlayingChanged(isPlaying: Boolean) { loud = isPlaying } }
            player.addListener(listens)
            onDispose { player.removeListener(listens); player.release() }
        }
        DisposableEffect(loud) { if (loud) Noise.began(); onDispose { if (loud) Noise.ended() } }
        LifecycleEventEffect(Lifecycle.Event.ON_STOP) { player.pause() }
        AndroidView({ c ->
            PlayerView(c).apply {
                var shows = true
                this.player = player
                setShowNextButton(false)
                setShowPreviousButton(false)
                setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING)
                keepScreenOn = true
                findViewById<ProgressBar>(androidx.media3.ui.R.id.exo_buffering)?.indeterminateTintList = ColorStateList.valueOf(android.graphics.Color.WHITE)
                findViewById<View>(androidx.media3.ui.R.id.exo_controller)?.setPadding(0, 0, 0, (below * resources.displayMetrics.density).toInt())
                setControllerVisibilityListener(PlayerView.ControllerVisibilityListener { shows = it == View.VISIBLE; controls(shows); between(if (shows) room else Room(), true) })
                findViewById<View>(androidx.media3.ui.R.id.exo_content_frame)?.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> between(if (shows) room else Room(), false) }
                showController()
            }
        }, Modifier.fillMaxSize(), onRelease = { it.setControllerVisibilityListener(null as PlayerView.ControllerVisibilityListener?); it.player = null })
    }
}
