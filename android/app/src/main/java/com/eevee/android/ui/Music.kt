package com.eevee.android.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.IconToggleButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.SliderState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpSize
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Prefs
import com.eevee.android.core.Song
import com.eevee.android.core.Track
import kotlinx.coroutines.delay

@Composable
fun Art(url: String?, modifier: Modifier, shape: Shape = MaterialTheme.shapes.medium) = Surface(modifier, shape = shape, color = MaterialTheme.colorScheme.surfaceContainerHighest) {
    Box(contentAlignment = Alignment.Center) {
        Icon(painterResource(R.drawable.ic_music_note), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        if (url != null) AsyncImage(url, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
    }
}

@Composable
fun elapsed(track: Track): Double {
    var now by remember(track) { mutableDoubleStateOf(track.elapsed()) }
    LaunchedEffect(track) { while (track.playing) { now = track.elapsed(); delay(500) } }
    return now
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun NowPlaying(eevee: Eevee, track: Track, open: () -> Unit) = Surface(open, Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.extraLarge, color = MaterialTheme.colorScheme.surfaceContainer) {
    Row(Modifier.padding(10.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
        Art(track.artwork, Modifier.size(48.dp))
        Column(Modifier.weight(1f)) {
            Text(track.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(track.artist, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        IconButton(onClick = { eevee.music("previous") }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_skip_previous_fill1), "Previous") }
        IconButton(onClick = { eevee.music("toggle") }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(if (track.playing) R.drawable.ic_pause_fill1 else R.drawable.ic_play_arrow_fill1), if (track.playing) "Pause" else "Play") }
        IconButton(onClick = { eevee.music("next") }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_skip_next_fill1), "Next") }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun MusicPage(eevee: Eevee, prefs: Prefs, back: () -> Unit) {
    val music = eevee.music
    var query by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(query, eevee.ready) {
        if (query.isBlank()) { if (music.playlists.isEmpty()) music.find("") else return@LaunchedEffect } else { delay(350); music.find(query) }
    }
    LaunchedEffect(eevee.ready) { while (eevee.ready) { music.does("refresh"); delay(10_000) } }
    Scaffold(topBar = { Bar("Music", back) }) { inside ->
        Column(Modifier.padding(top = inside.calculateTopPadding())) {
            SearchField(query, "Songs, artists or albums") { query = it }
            val track = music.track
            val problem = music.problem
            val searching = query.isNotBlank()
            when {
                !eevee.ready -> Blank(R.drawable.ic_music_note, "Your Mac is away", "Music is played through your Mac, so it has to be awake.")
                problem != null && (if (searching) music.songs.isEmpty() else track == null && music.playlists.isEmpty()) -> Blank(R.drawable.ic_music_note, "Spotify isn’t ready", problem)
                (if (searching) music.songs.isEmpty() else track == null && music.playlists.isEmpty()) ->
                    if (music.loading) Box(Modifier.fillMaxSize(), Alignment.Center) { LoadingIndicator() } else Blank(R.drawable.ic_music_note, if (searching) "Nothing found" else "Nothing is playing", "")
                else -> LazyVerticalGrid(GridCells.Adaptive(152.dp), Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, 8.dp, 16.dp, 24.dp + inside.calculateBottomPadding()), horizontalArrangement = Arrangement.spacedBy(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    if (searching) items(music.songs, key = { it.uri }, span = { GridItemSpan(maxLineSpan) }) { Found(eevee, it, prefs.playsHere) }
                    else {
                        item(span = { GridItemSpan(maxLineSpan) }) { Where(eevee, prefs) }
                        if (track != null) item(span = { GridItemSpan(maxLineSpan) }) { Player(eevee, track) }
                        if (problem != null) item(span = { GridItemSpan(maxLineSpan) }) { Text(problem, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center) }
                        if (music.playlists.isNotEmpty()) item(span = { GridItemSpan(maxLineSpan) }) { Text("Your playlists", Modifier.padding(top = 12.dp), style = MaterialTheme.typography.titleLarge) }
                        items(music.playlists, key = { it.uri }) { list ->
                            Column(Modifier.clip(MaterialTheme.shapes.large).press { eevee.play(list.uri) }, Arrangement.spacedBy(8.dp)) {
                                Art(list.artwork, Modifier.fillMaxWidth().aspectRatio(1f), MaterialTheme.shapes.large)
                                Text(list.title, Modifier.padding(start = 4.dp, end = 4.dp, bottom = 4.dp), style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Where(eevee: Eevee, prefs: Prefs) = Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween)) {
        listOf(false to "On your Mac", true to "On this phone").forEachIndexed { i, (here, name) ->
            ToggleButton(
                checked = prefs.playsHere == here, onCheckedChange = { prefs.playsHere = here; eevee.playsHere(here) }, modifier = Modifier.weight(1f).semantics { role = Role.RadioButton },
                shapes = if (i == 0) ButtonGroupDefaults.connectedLeadingButtonShapes() else ButtonGroupDefaults.connectedTrailingButtonShapes(),
            ) { Text(name) }
        }
    }
    if (prefs.playsHere) Text("Needs Spotify Premium.", Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Thin(at: Float, change: (Float) -> Unit, modifier: Modifier = Modifier, done: () -> Unit) {
    val touch = remember { MutableInteractionSource() }
    val state = remember { SliderState(at) }
    state.value = at
    Slider(
        state, change, modifier, onValueChangeFinished = done, interactionSource = touch, thumb = { SliderDefaults.Thumb(touch, thumbSize = DpSize(4.dp, 24.dp)) },
        track = { SliderDefaults.Track(it, Modifier.height(8.dp), drawStopIndicator = null, thumbTrackGapSize = 4.dp) },
    )
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalMaterial3Api::class)
@Composable
private fun Player(eevee: Eevee, track: Track) {
    val motion = MaterialTheme.motionScheme
    Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 8.dp).wrapContentWidth().widthIn(max = 304.dp), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
        val size by animateFloatAsState(if (track.playing) 1f else 0.92f, motion.slowSpatialSpec(), label = "cover")
        Art(track.artwork, Modifier.fillMaxWidth().aspectRatio(1f).graphicsLayer { scaleX = size; scaleY = size }, MaterialTheme.shapes.extraLarge)
        AnimatedContent(track.title to track.artist, transitionSpec = { motion.swaps() }, label = "song") { (title, artist) ->
            Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(title, style = MaterialTheme.typography.headlineSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(artist, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (track.duration > 0) {
            var pulled by remember(track.title) { mutableStateOf<Float?>(null) }
            val now = pulled?.toDouble() ?: elapsed(track)
            Column {
                Thin(
                    (now / track.duration).toFloat().coerceIn(0f, 1f), { pulled = (it * track.duration).toFloat() }, done = { pulled?.let { eevee.music("seek", it.toDouble()) }; pulled = null },
                    modifier = Modifier.semantics { contentDescription = "Where the song is"; stateDescription = "${Track.clock(now)} of ${Track.clock(track.duration)}" },
                )
                Row(Modifier.fillMaxWidth().offset(y = (-6).dp), Arrangement.SpaceBetween) {
                    for (text in listOf(Track.clock(now), "-" + Track.clock(track.duration - now))) Text(text, style = MaterialTheme.typography.labelMedium.copy(fontFeatureSettings = "tnum"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
            IconToggleButton(track.shuffling, { eevee.music("shuffle") }, IconButtonDefaults.toggleableShapes(), Modifier.offset(x = (-12).dp).size(48.dp)) { Icon(painterResource(R.drawable.ic_shuffle), "Shuffle") }
            IconButton(onClick = { eevee.music("previous") }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(56.dp)) { Icon(painterResource(R.drawable.ic_skip_previous_fill1), "Previous", Modifier.size(32.dp)) }
            FilledIconButton(onClick = { eevee.music("toggle") }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(96.dp, 72.dp)) { Icon(painterResource(if (track.playing) R.drawable.ic_pause_fill1 else R.drawable.ic_play_arrow_fill1), if (track.playing) "Pause" else "Play", Modifier.size(36.dp)) }
            IconButton(onClick = { eevee.music("next") }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(56.dp)) { Icon(painterResource(R.drawable.ic_skip_next_fill1), "Next", Modifier.size(32.dp)) }
            IconToggleButton(track.repeating, { eevee.music("repeat") }, IconButtonDefaults.toggleableShapes(), Modifier.offset(x = 12.dp).size(48.dp)) { Icon(painterResource(R.drawable.ic_repeat), "Repeat") }
        }
        var loud by remember(track.volume) { mutableStateOf((track.volume / 100).toFloat().coerceIn(0f, 1f)) }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_volume_up), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Thin(loud, { loud = it }, modifier = Modifier.weight(1f).semantics { contentDescription = if (track.onPhone) "Volume on this phone" else "Volume on your Mac" }, done = { eevee.music("volume", (loud * 100).toDouble()) })
        }
    }
}

@Composable
private fun Found(eevee: Eevee, song: Song, here: Boolean) {
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clip(MaterialTheme.shapes.large).press { eevee.play(song.uri) }, Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
        Art(song.artwork, Modifier.size(52.dp))
        Column(Modifier.weight(1f)) {
            Text(song.title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(song.by, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (!here) Box {
            IconButton(onClick = { menu = true }) { Icon(painterResource(R.drawable.ic_more_vert), "More for ${song.title}") }
            DropdownMenu(menu, { menu = false }, shape = MaterialTheme.shapes.large) {
                DropdownMenuItem({ Text("Play now") }, { menu = false; eevee.play(song.uri) }, leadingIcon = { Icon(painterResource(R.drawable.ic_play_arrow_fill1), null) })
                DropdownMenuItem({ Text("Add to the queue") }, { menu = false; eevee.queue(song.uri) }, leadingIcon = { Icon(painterResource(R.drawable.ic_add), null) })
            }
        }
    }
}
