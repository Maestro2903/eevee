package com.eevee.android.ui

import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.MacFile
import com.eevee.android.core.MacFiles
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

object Tapped { var at: Rect? = null }

private class Place {
    var at: LayoutCoordinates? = null
    fun rect() = at?.takeIf { it.isAttached }?.boundsInRoot()
}

object Pictures {
    private val kept = object : LruCache<String, ImageBitmap>((Runtime.getRuntime().maxMemory() / 6).coerceAtMost(200_000_000).toInt()) { override fun sizeOf(key: String, value: ImageBitmap) = value.width * value.height * 4 }

    private fun key(file: MacFile, size: Int) = "${file.path}|${file.changed}|$size"
    fun known(file: MacFile, size: Int): ImageBitmap? = kept.get(key(file, size))
    fun clear() = kept.evictAll()

    suspend fun get(files: MacFiles, file: MacFile, size: Int, rank: Int = 1): ImageBitmap? {
        known(file, size)?.let { return it }
        val data = files.picture(file, size, rank)
        val made = withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(data, 0, data.size)?.asImageBitmap() } ?: return null
        kept.put(key(file, size), made)
        return made
    }
}

private val stackSaver = listSaver<androidx.compose.runtime.snapshots.SnapshotStateList<Pair<String, String>>, String>(
    { all -> all.flatMap { listOf(it.first, it.second) } }, { all -> mutableStateListOf<Pair<String, String>>().apply { addAll(all.chunked(2).map { it[0] to it[1] }) } },
)

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun FilesPage(eevee: Eevee, back: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    var asking by remember { mutableStateOf(false) }
    val stack = rememberSaveable(saver = stackSaver) { mutableStateListOf<Pair<String, String>>() }
    val scope = rememberCoroutineScope()
    val pages = rememberSaveableStateHolder()
    fun unlock() { if (!asking) { asking = true; scope.launch { try { open = eevee.unlocksFiles() } finally { asking = false } } } }
    Unseen()
    LaunchedEffect(Unit) { unlock() }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) {
        if (open) eevee.filesSeen()
        open = false
    }
    DisposableEffect(Unit) { onDispose { if (open) eevee.filesSeen() } }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { unlock() }
    LaunchedEffect(eevee.wanted) {
        eevee.wanted?.takeIf { it.kind == MacFile.Kind.Folder }?.let {
            stack.clear()
            stack += it.name to it.path
            eevee.wanted = null
        }
    }
    LaunchedEffect(eevee.given) { if ("files" !in eevee.given) back() }
    fun up() { if (stack.isEmpty()) back() else stack.removeAt(stack.lastIndex) }
    if (!open) {
        Scaffold(topBar = { Bar("Files", back) }) { Box(Modifier.padding(it)) { Blank(R.drawable.ic_lock, "Your Mac’s files are locked", "", "Unlock", ::unlock) } }
        return
    }
    Stacked(stack.toList(), if (stack.isEmpty()) null else stack.dropLast(1), { it.size }, ::up) { all ->
        val at = all.lastOrNull()
        pages.SaveableStateProvider(all.toString()) { if (at == null) Places(eevee, ::up) { stack += it } else Inside(eevee, at, ::up) { stack += it } }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Bar(title: String, back: () -> Unit, actions: @Composable () -> Unit = {}) = CenterAlignedTopAppBar(
    { Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.MiddleEllipsis) },
    navigationIcon = { IconButton(onClick = back, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_arrow_back), "Back") } }, actions = { actions() },
)

@Composable
fun SearchField(query: String, hint: String, modifier: Modifier = Modifier, change: (String) -> Unit) = TextField(
    query, change, modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), singleLine = true, shape = CircleShape, placeholder = { Text(hint) }, leadingIcon = { Icon(painterResource(R.drawable.ic_search), null) },
    trailingIcon = if (query.isEmpty()) null else { { IconButton(onClick = { change("") }) { Icon(painterResource(R.drawable.ic_close), "Clear") } } },
    colors = TextFieldDefaults.colors(focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh, unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh),
)

private fun icon(name: String) = when (name) {
    "Desktop" -> R.drawable.ic_computer; "Documents" -> R.drawable.ic_description; "Downloads" -> R.drawable.ic_download; "Pictures" -> R.drawable.ic_image; "Movies" -> R.drawable.ic_movie
    "Music" -> R.drawable.ic_music_note; "Home" -> R.drawable.ic_home; "iCloud Drive" -> R.drawable.ic_cloud; else -> R.drawable.ic_hard_drive
}

private sealed interface Got {
    data object Waits : Got
    data class Files(val all: List<MacFile>) : Got
    data class Problem(val why: String) : Got
}

@Composable
private fun Away(eevee: Eevee, there: @Composable () -> Unit) {
    var away by remember { mutableStateOf(false) }
    LaunchedEffect(eevee.ready) { if (eevee.ready) away = false else { delay(2_000); away = true } }
    if (away) Blank(R.drawable.ic_folder, "Your Mac is away", "Files stay on your Mac, so it has to be awake.") else there()
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Places(eevee: Eevee, back: () -> Unit, open: (Pair<String, String>) -> Unit) {
    var query by rememberSaveable { mutableStateOf("") }
    var places by remember { mutableStateOf<List<Pair<String, String>>?>(null) }
    var problem by remember { mutableStateOf("") }
    var found by remember { mutableStateOf<Got>(Got.Waits) }
    LaunchedEffect(eevee.ready) { if (eevee.ready && places == null) try { places = eevee.files.places(); problem = "" } catch (e: MacFiles.Problem) { if (!e.lost) problem = e.message.orEmpty() } }
    LaunchedEffect(query, eevee.ready) {
        if (query.isBlank() || !eevee.ready) return@LaunchedEffect
        found = Got.Waits
        delay(400)
        found = try { Got.Files(eevee.files.items("find", "query" to query.trim())) } catch (e: MacFiles.Problem) { Got.Problem(e.message.orEmpty()) }
    }
    Scaffold(topBar = { Bar("Files", back) }) { inside ->
        androidx.compose.foundation.layout.Column(Modifier.padding(top = inside.calculateTopPadding())) {
            SearchField(query, "Search your Mac") { query = it }
            Away(eevee) {
                val all = places
                when {
                    query.isNotBlank() -> Listing(eevee, found, false, PaddingValues(bottom = inside.calculateBottomPadding()), "Nothing found", open)
                    problem.isNotEmpty() -> Blank(R.drawable.ic_error, "That didn’t work", problem)
                    all == null -> Box(Modifier.fillMaxSize(), Alignment.Center) { LoadingIndicator() }
                    else -> LazyColumn(contentPadding = PaddingValues(16.dp, 8.dp, 16.dp, 16.dp + inside.calculateBottomPadding()), verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                        itemsIndexed(all, key = { _, p -> p.second }) { i, place ->
                            SegmentedListItem({ open(place) }, ListItemDefaults.segmentedShapes(i, all.size), leadingContent = { Icon(painterResource(icon(place.first)), null) }, colors = ListItemDefaults.segmentedColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)) { Text(place.first) }
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Inside(eevee: Eevee, at: Pair<String, String>, back: () -> Unit, open: (Pair<String, String>) -> Unit) {
    val (name, path) = at
    val known = eevee.folders[path]
    var problem by remember { mutableStateOf("") }
    var refreshing by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var newest by rememberSaveable { mutableStateOf(false) }
    var tiles by rememberSaveable { mutableStateOf<Boolean?>(null) }
    val scope = rememberCoroutineScope()
    suspend fun load() {
        try {
            eevee.folders[path] = eevee.files.items("folder", "path" to path)
            problem = ""
        } catch (e: MacFiles.Problem) { if (!e.lost) problem = e.message.orEmpty() }
    }
    LaunchedEffect(eevee.ready) { if (eevee.ready) load() }
    val all = remember(known, newest) { if (newest) known?.sortedByDescending { it.changed } else known }
    val grid = tiles ?: ((all?.count { it.shows } ?: 0) * 2 > (all?.size ?: 0))
    Scaffold(topBar = {
        Bar(name, back) {
            IconButton(onClick = { menu = true }) { Icon(painterResource(R.drawable.ic_more_vert), "How it’s shown") }
            DropdownMenu(menu, { menu = false }, shape = MaterialTheme.shapes.large) {
                DropdownMenuItem({ Text(if (grid) "Show as a list" else "Show as pictures") }, { menu = false; tiles = !grid }, leadingIcon = { Icon(painterResource(if (grid) R.drawable.ic_list else R.drawable.ic_grid_view), null) })
                DropdownMenuItem({ Text(if (newest) "Order by name" else "Newest first") }, { menu = false; newest = !newest }, leadingIcon = { Icon(painterResource(R.drawable.ic_schedule), null) })
            }
        }
    }) { inside ->
        PullToRefreshBox(refreshing, { scope.launch { refreshing = true; load(); refreshing = false } }, Modifier.padding(top = inside.calculateTopPadding())) {
            val got = all?.let(Got::Files) ?: if (problem.isNotEmpty()) Got.Problem(problem) else Got.Waits
            if (got is Got.Waits) Away(eevee) { Listing(eevee, got, grid, PaddingValues(), "", open) } else Listing(eevee, got, grid, PaddingValues(bottom = inside.calculateBottomPadding()), "This folder is empty", open)
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Listing(eevee: Eevee, got: Got, grid: Boolean, room: PaddingValues, empty: String, open: (Pair<String, String>) -> Unit) {
    val coming = eevee.coming
    val motion = MaterialTheme.motionScheme
    if (got is Got.Waits) { Box(Modifier.fillMaxSize(), Alignment.Center) { LoadingIndicator() }; return }
    if (got is Got.Problem) { Blank(R.drawable.ic_lock, "That didn’t work", got.why); return }
    val all = (got as Got.Files).all
    if (all.isEmpty()) { Blank(R.drawable.ic_folder, empty); return }
    fun press(file: MacFile, from: Rect?) {
        if (file.kind == MacFile.Kind.Folder) { open(file.name to file.path); return }
        if (!file.shows) { eevee.bring(file); return }
        Tapped.at = from
        eevee.filesSeen()
        val shown = all.filter { it.shows }.distinctBy { it.path }
        eevee.showing = Eevee.Showing(shown, shown.indexOfFirst { it.path == file.path }.coerceAtLeast(0))
    }
    Box(Modifier.fillMaxSize()) {
        if (grid) LazyVerticalGrid(GridCells.Adaptive(112.dp), contentPadding = room, horizontalArrangement = Arrangement.spacedBy(3.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            itemsIndexed(all, key = { i, f -> "$i ${f.path}" }) { _, file ->
                val place = remember { Place() }
                Box(Modifier.animateItem(motion.defaultEffectsSpec(), motion.defaultSpatialSpec(), motion.fastEffectsSpec()).aspectRatio(1f).onGloballyPositioned { place.at = it }.press { press(file, place.rect()) }.semantics { contentDescription = file.name }) {
                    Thumb(eevee, file, 360, Modifier.fillMaxSize())
                    if (!file.shows) Text(file.name, Modifier.align(Alignment.BottomCenter).padding(6.dp), style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    if (file.kind == MacFile.Kind.Film) Icon(painterResource(R.drawable.ic_play_arrow_fill1), null, Modifier.align(Alignment.BottomStart).padding(6.dp).background(Color.Black.copy(alpha = 0.5f), CircleShape).padding(3.dp).size(18.dp), tint = Color.White)
                }
            }
        } else LazyColumn(contentPadding = room) {
            itemsIndexed(all, key = { i, f -> "$i ${f.path}" }) { _, file ->
                val place = remember { Place() }
                ListItem(
                    { press(file, place.rect()) }, Modifier.animateItem(motion.defaultEffectsSpec(), motion.defaultSpatialSpec(), motion.fastEffectsSpec()), leadingContent = { Thumb(eevee, file, 160, Modifier.onGloballyPositioned { place.at = it }.size(46.dp).clip(MaterialTheme.shapes.small)) }, colors = ListItemDefaults.colors(containerColor = Color.Transparent),
                    supportingContent = if (file.kind == MacFile.Kind.Folder) null else { { Text(about(file)) } },
                ) { Text(file.name, maxLines = 1, overflow = TextOverflow.MiddleEllipsis) }
            }
        }
        AnimatedVisibility(coming != null, Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(16.dp), enter = motion.rises(), exit = motion.sinks()) {
            Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHighest, shadowElevation = 3.dp) {
                Row(Modifier.padding(start = 20.dp, end = 6.dp), Arrangement.spacedBy(14.dp), Alignment.CenterVertically) {
                    LinearWavyProgressIndicator({ eevee.part }, Modifier.width(96.dp))
                    Text(coming?.name.orEmpty(), Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    IconButton(onClick = eevee::stopBringing) { Icon(painterResource(R.drawable.ic_close), "Stop") }
                }
            }
        }
    }
}

private val DAY = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)

@Composable
private fun about(file: MacFile): String {
    val context = LocalContext.current
    return remember(file) { android.text.format.Formatter.formatShortFileSize(context, file.size) + ", " + DAY.format(Instant.ofEpochSecond(file.changed).atZone(ZoneId.systemDefault())) }
}

@Composable
internal fun Thumb(eevee: Eevee, file: MacFile, size: Int, modifier: Modifier, dark: Boolean = false, drawn: () -> Unit = {}) {
    val picture by produceState(Pictures.known(file, size), file, eevee.ready) {
        if (value == null && eevee.ready && file.kind != MacFile.Kind.Folder && file.kind != MacFile.Kind.Sound) {
            value = try { Pictures.get(eevee.files, file, size) } catch (_: MacFiles.Problem) { null }
            if (value != null) drawn()
        }
    }
    Box(modifier.background(if (dark) Color(0xFF2B2930) else MaterialTheme.colorScheme.surfaceContainerHigh), Alignment.Center) {
        val now = picture
        val seen by animateFloatAsState(if (now == null) 0f else 1f, MaterialTheme.motionScheme.defaultEffectsSpec(), label = "thumb")
        if (now != null) Image(now, null, Modifier.fillMaxSize().graphicsLayer { alpha = seen }, contentScale = ContentScale.Crop)
        else Icon(painterResource(when (file.kind) { MacFile.Kind.Folder -> R.drawable.ic_folder; MacFile.Kind.Picture -> R.drawable.ic_image; MacFile.Kind.Film -> R.drawable.ic_movie; MacFile.Kind.Sound -> R.drawable.ic_music_note; MacFile.Kind.File -> R.drawable.ic_draft }), null, tint = if (dark) Color.LightGray else MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
