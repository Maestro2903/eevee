package com.eevee.android.ui

import android.content.ClipData
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.expandHorizontally
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkHorizontally
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.DragInteraction
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.ClipEntry
import androidx.compose.ui.platform.LocalClipboard
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Line.Status
import com.eevee.android.core.Phase
import com.eevee.android.core.Row as Said
import java.time.LocalTime
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun ChatPage(eevee: Eevee, menu: () -> Unit, draft: TextFieldState, talk: () -> Unit, go: (String) -> Unit, pickModel: () -> Unit) {
    val motion = MaterialTheme.motionScheme
    Scaffold(
        topBar = {
            CenterAlignedTopAppBar(
                title = {
                    val title = if (eevee.rows.isEmpty()) null else eevee.talks.firstOrNull { it.id == eevee.here }?.title
                    AnimatedContent(Triple(whereNow(eevee), title, eevee.talking && eevee.rows.isNotEmpty()), transitionSpec = { motion.swaps() }, label = "title") { (where, name, face) ->
                        if (face && (where == null || eevee.alone)) Flower(eevee.phase, Modifier.size(52.dp).clearAndSetSemantics {}, { if (eevee.phase == Phase.Speaking) eevee.voice.said else eevee.voice.heard })
                        else
                        Text(where ?: name.orEmpty(), if (where != null) Modifier.semantics { liveRegion = LiveRegionMode.Polite } else Modifier, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                },
                navigationIcon = { IconButton(onClick = menu, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_menu), "Chats and settings") } },
                actions = {
                    AnimatedVisibility(!eevee.talking, enter = motion.pops(), exit = motion.shrinks()) { FilledTonalIconButton(onClick = talk, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_graphic_eq), "Talk to Eevee") } }
                    AnimatedVisibility(eevee.rows.isNotEmpty(), enter = motion.pops() + expandHorizontally(motion.fastSpatialSpec()), exit = motion.shrinks() + shrinkHorizontally(motion.fastSpatialSpec())) {
                        IconButton(onClick = eevee::newTalk, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_edit_square), "New chat") }
                    }
                },
            )
        },
        bottomBar = {
            Column(Modifier.imePadding().navigationBarsPadding()) {
                Box(Modifier.fillMaxWidth(), Alignment.Center) {
                    AnimatedContent(eevee.talking, transitionSpec = { (motion.rises() togetherWith fadeOut(motion.fastEffectsSpec())) using SizeTransform(clip = false) { _, _ -> motion.defaultSpatialSpec() } }, contentAlignment = Alignment.BottomCenter, label = "box") {
                        if (it) VoiceBar(eevee) { eevee.stop(); eevee.suggested = draft.text.toString() } else Composer(eevee, draft, { go("files") }, pickModel)
                    }
                }
            }
        },
    ) { inside ->
        Box(Modifier.fillMaxSize()) {
            val shows = if (eevee.opening) "opening" else if (eevee.rows.isEmpty()) "welcome" else "chat ${eevee.page}"
            AnimatedContent(shows, Modifier.fillMaxSize(), transitionSpec = { motion.swaps() }, label = "chat") { now ->
                when (now) {
                    "opening" -> Box(Modifier.fillMaxSize(), Alignment.Center) { LoadingIndicator() }
                    "welcome" -> Welcome(eevee, inside, talk, go)
                    else -> Messages(eevee, inside)
                }
            }
        }
    }
}

private val MINE = RoundedCornerShape(24.dp, 24.dp, 6.dp, 24.dp)

private fun whereNow(eevee: Eevee) = if (eevee.alone && eevee.link != Status.Offline) "Without your Mac" else when (eevee.link) {
    Status.On -> null
    Status.Off, Status.Connecting -> "Connecting"
    Status.WaitingForMac -> "Your Mac is asleep"
    Status.Offline -> "No internet"
    Status.Unreachable -> "Can’t reach your Mac"
    Status.Refused -> "Not paired any more"
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalLayoutApi::class)
@Composable
private fun Welcome(eevee: Eevee, inside: PaddingValues, talk: () -> Unit, go: (String) -> Unit) {
    val motion = MaterialTheme.motionScheme
    val writing = WindowInsets.isImeVisible
    val size by animateDpAsState(if (eevee.talking) 200.dp else if (writing) 104.dp else 156.dp, motion.defaultSpatialSpec(), label = "flower")
    BoxWithConstraints(Modifier.fillMaxSize().padding(inside)) {
        Column(Modifier.verticalScroll(rememberScrollState()).heightIn(min = maxHeight).fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp), Arrangement.Center, Alignment.CenterHorizontally) {
            Flower(eevee.phase, Modifier.size(size).clip(CircleShape).clickable(onClickLabel = if (eevee.talking) "Stop talking" else "Talk to Eevee") { if (eevee.phase == Phase.Speaking) eevee.interrupt() else if (eevee.talking) eevee.stop() else talk() }, { if (eevee.phase == Phase.Speaking) eevee.voice.said else eevee.voice.heard })
            if (eevee.talking) Text(eevee.now, Modifier.padding(top = 22.dp).semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.headlineSmall)
            else Text(remember { when (LocalTime.now().hour) { in 5..11 -> "Good morning"; in 12..17 -> "Good afternoon"; else -> "Good evening" } }, Modifier.padding(top = 22.dp), style = MaterialTheme.typography.headlineMedium)
            AnimatedVisibility(eevee.canTalk && !eevee.talking && !writing, enter = motion.rises() + expandVertically(motion.defaultSpatialSpec()), exit = fadeOut(motion.fastEffectsSpec()) + shrinkVertically(motion.defaultSpatialSpec())) {
                Column(Modifier.padding(top = 32.dp).widthIn(max = 480.dp), Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                    val waiting = eevee.waiting.size
                    if (waiting > 0) Listed({ s -> Entry(s, R.drawable.ic_notifications, if (waiting == 1) "One thing is waiting for you" else "$waiting things are waiting for you") { go("waiting") } })
                    eevee.track?.let { track -> Box(Modifier.padding(bottom = 10.dp)) { NowPlaying(eevee, track) { go("music") } } }
                    val all = listOf(R.drawable.ic_calendar_today to "What’s on my calendar today?", R.drawable.ic_mail to "Read my latest email") + if (eevee.ready) listOf(R.drawable.ic_computer to "How’s my Mac doing?") else emptyList()
                    all.forEachIndexed { i, (icon, words) ->
                        SegmentedListItem({ eevee.type(words) }, ListItemDefaults.segmentedShapes(i, all.size), leadingContent = { Icon(painterResource(icon), null, tint = MaterialTheme.colorScheme.primary) }, colors = ListItemDefaults.segmentedColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)) { Text(words) }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Messages(eevee: Eevee, inside: PaddingValues) {
    val list = rememberLazyListState(Int.MAX_VALUE)
    val motion = MaterialTheme.motionScheme
    val atEnd by remember { derivedStateOf { list.layoutInfo.let { i -> i.visibleItemsInfo.lastOrNull()?.let { it.index >= i.totalItemsCount - 1 && it.offset + it.size <= i.viewportEndOffset - i.afterContentPadding + 120 } != false } } }
    var follows by rememberSaveable { mutableStateOf(true) }
    LaunchedEffect(list) { list.interactionSource.interactions.collect { if (it is DragInteraction.Start) follows = false } }
    LaunchedEffect(list.isScrollInProgress) { if (!list.isScrollInProgress) follows = atEnd || follows && !list.lastScrolledBackward }
    LaunchedEffect(list) { list.follow { follows } }
    LaunchedEffect(eevee.rows.size) { if (eevee.rows.lastOrNull()?.what is Said.Mine) follows = true }
    LaunchedEffect(inside.calculateBottomPadding()) { if (follows) list.scrollToItem(eevee.rows.size, 100_000) }
    Box(Modifier.fillMaxSize()) {
        LazyColumn(
            Modifier.fillMaxSize(), list, contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = inside.calculateTopPadding() + 8.dp, bottom = inside.calculateBottomPadding() + 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            itemsIndexed(eevee.rows, key = { _, r -> r.id }) { i, row ->
                val before = eevee.rows.getOrNull(i - 1)?.what
                val close = before != null && before is Said.Mine == row.what is Said.Mine
                Box((if (row.old) Modifier else Modifier.animateItem(motion.defaultEffectsSpec(), null, motion.fastEffectsSpec())).widthIn(max = 680.dp).fillMaxWidth().padding(top = if (close) 6.dp else 20.dp)) { Bubble(eevee, row) }
            }
            item(key = "end") {
                Box(Modifier.widthIn(max = 680.dp).fillMaxWidth().heightIn(min = 1.dp)) {
                    androidx.compose.animation.AnimatedVisibility(!eevee.talking && (eevee.phase == Phase.Thinking || eevee.phase == Phase.Working), enter = motion.pops(), exit = ExitTransition.None) {
                        Row(Modifier.padding(top = 20.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            LoadingIndicator(Modifier.size(36.dp))
                            Text(if (eevee.phase == Phase.Working) "Working on it" else "Thinking", color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }
        AnimatedVisibility(!atEnd && !follows, Modifier.align(Alignment.BottomEnd).padding(inside).padding(16.dp), enter = motion.pops(), exit = motion.shrinks()) {
            SmallFloatingActionButton(onClick = { follows = true }) { Icon(painterResource(R.drawable.ic_expand_more), "To the newest message") }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Bubble(eevee: Eevee, row: Said) {
    when (val what = row.what) {
        is Said.Mine -> Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(6.dp), Alignment.End) {
            var menu by remember { mutableStateOf(false) }
            val copies = LocalClipboard.current
            val scope = rememberCoroutineScope()
            val touch = LocalHapticFeedback.current
            if (what.given.isNotEmpty()) GivenRow(what.given)
            Box(Modifier.padding(start = 48.dp)) {
                Surface(
                    Modifier.clip(MINE).combinedClickable(onClickLabel = null, onLongClickLabel = "More", onLongClick = { touch.performHapticFeedback(HapticFeedbackType.LongPress); menu = true }) {},
                    shape = MINE, color = MaterialTheme.colorScheme.primaryContainer,
                ) { Text(what.text, Modifier.padding(horizontal = 18.dp, vertical = 12.dp), style = MaterialTheme.typography.bodyLarge) }
                DropdownMenu(menu, { menu = false }, shape = MaterialTheme.shapes.large) {
                    DropdownMenuItem({ Text("Copy") }, { menu = false; scope.launch { copies.setClipEntry(ClipEntry(ClipData.newPlainText(null, what.text))) } }, leadingIcon = { Icon(painterResource(R.drawable.ic_content_copy), null) })
                    DropdownMenuItem({ Text("Edit and send again") }, { menu = false; eevee.suggested = what.text }, leadingIcon = { Icon(painterResource(R.drawable.ic_edit), null) })
                }
            }
            if (row.sent == Said.Sent.Failed) Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Not sent", color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.labelLarge)
                TextButton(onClick = { eevee.discard(row.id) }, shapes = ButtonDefaults.shapes()) { Text("Remove") }
                TextButton(onClick = { eevee.again(row.id) }, shapes = ButtonDefaults.shapes()) { Text("Send again") }
            }
        }
        is Said.Eevee -> SelectionContainer { Words(what.text, Modifier.fillMaxWidth()) }
        is Said.Shows -> eevee.cards[what.card]?.let { CardView(eevee, it) }
        is Said.Failed -> Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
            Icon(painterResource(R.drawable.ic_error), null, tint = MaterialTheme.colorScheme.error)
            Text(what.text, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
            TextButton(onClick = eevee::retry, shapes = ButtonDefaults.shapes()) { Text("Try again") }
        }
    }
}
