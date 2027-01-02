package com.eevee.android.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.ui.viewinterop.AndroidView
import android.Manifest
import android.content.pm.PackageManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.eevee.android.Goes
import com.eevee.android.core.Eevee
import com.eevee.android.sound.NameEar
import com.eevee.android.sound.hearsItself
import com.eevee.android.core.MacFile
import com.eevee.android.core.Prefs
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

@Composable
fun Root(eevee: Eevee, prefs: Prefs, start: String = "chat") {
    val notes = remember { SnackbarHostState() }
    val touch = LocalHapticFeedback.current
    val window = LocalActivity.current?.window
    LaunchedEffect(Unit) { eevee.felt.collect { touch.performHapticFeedback(when (it) { Eevee.Felt.Failed -> HapticFeedbackType.Reject; Eevee.Felt.Done, Eevee.Felt.Asks -> HapticFeedbackType.Confirm; else -> HapticFeedbackType.ContextClick }) } }
    LaunchedEffect(eevee.notice) { eevee.notice?.let { notes.currentSnackbarData?.dismiss(); notes.showSnackbar(it); if (eevee.notice == it) eevee.notice = null } }
    LaunchedEffect(eevee.talking, prefs.staysOn) {
        val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
        if (eevee.talking && prefs.staysOn) window?.addFlags(flag) else window?.clearFlags(flag)
    }
    Box(Modifier.fillMaxSize()) {
        if (eevee.pairing == null) PairingPage(eevee::pair) { eevee.notice = it } else Inside(eevee, prefs, start)
        SnackbarHost(notes, Modifier.align(Alignment.BottomCenter).safeDrawingPadding().imePadding().padding(bottom = if (eevee.pairing == null) 8.dp else 84.dp))
    }
}

private val PAGES = setOf("settings", "files", "terminal", "mail", "music", "routines", "waiting", "usage")
private val WORDS = mapOf(
    "mail" to ("Mail" to listOf("mail", "email")), "music" to ("Music" to listOf("music")), "files" to ("Files" to listOf("files", "folder")), "routines" to ("Routines" to listOf("routines")),
    "settings" to ("Settings" to listOf("settings")), "terminal" to ("Terminal" to listOf("terminal")), "usage" to ("Usage" to listOf("usage", "spending")), "waiting" to ("Waiting for you" to listOf("waiting")),
)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Inside(eevee: Eevee, prefs: Prefs, start: String) {
    val drawer = rememberDrawerState(if (start == "chats") DrawerValue.Open else DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    val rest = remember { FocusRequester() }
    val pages = rememberSaveableStateHolder()
    val context = LocalContext.current
    var page by rememberSaveable { mutableStateOf(if (start in PAGES) start else "chat") }
    var models by rememberSaveable { mutableStateOf(start == "models") }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { yes -> if (yes) eevee.talk() else eevee.notice = "Eevee can’t hear you. Allow the microphone for Eevee in your phone’s Settings." }
    val draft = rememberTextFieldState()
    val talk = { if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) eevee.talk() else ask.launch(Manifest.permission.RECORD_AUDIO) }
    LaunchedEffect(drawer.targetValue) { if (drawer.targetValue == DrawerValue.Open) runCatching { rest.requestFocus() } }
    BackHandler(drawer.isOpen) { scope.launch { drawer.close() } }
    LaunchedEffect(eevee.own?.wantsRoutines) {
        val words = eevee.own?.wantsRoutines ?: return@LaunchedEffect
        eevee.own?.wantsRoutines = null
        drawer.snapTo(DrawerValue.Closed)
        page = "routines"
        if (words.isNotBlank()) eevee.routines.draft(words)
    }
    fun under(there: String) = if (there == "chat") null else if (there == "usage") "settings" else "chat"
    LaunchedEffect(page) { eevee.onScreen = WORDS[page]?.let { (name, words) -> listOf(name to words + listOf("page", "tab", "window")) }.orEmpty() }
    val home = eevee.home
    val closings = eevee.closings
    var atHome by remember { mutableStateOf(home to closings) }
    LaunchedEffect(home, closings) { if (atHome != home to closings) { atHome = home to closings; page = "chat"; drawer.snapTo(DrawerValue.Closed) } }
    LaunchedEffect(eevee.goes) {
        val what = eevee.goes ?: return@LaunchedEffect
        drawer.snapTo(DrawerValue.Closed)
        page = when (what) { Goes.MAIL -> "mail"; Goes.MUSIC -> "music"; Goes.WAITING -> if (eevee.waiting.isEmpty()) "chat" else "waiting"; Goes.UPDATE -> "settings"; else -> "chat" }
        if (what == Goes.TALK && !eevee.talking) {
            withTimeoutOrNull(12.seconds) { snapshotFlow { eevee.canTalk }.first { it } }
            talk()
        }
        eevee.goes = null
    }
    LifecycleEventEffect(Lifecycle.Event.ON_START) {
        if (!eevee.wasGone) return@LifecycleEventEffect
        eevee.wasGone = false
        if (prefs.startsListening && page == "chat" && eevee.goes == null && ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) scope.launch {
            if (withTimeoutOrNull(12.seconds) { snapshotFlow { eevee.canTalk }.first { it } } == true && !eevee.wasGone) talk()
        }
    }
    Stacked(page, under(page), { if (it == "chat") 0 else if (it == "usage") 2 else 1 }, { page = under(page) ?: "chat" }) { there ->
        pages.SaveableStateProvider(there) {
            val back = { page = under(there) ?: "chat" }
            if (there == "settings") SettingsPage(eevee, prefs, back) { page = it }
            else if (there == "usage") UsagePage(eevee, back)
            else if (there == "mail") MailPage(eevee, back)
            else if (there == "music") MusicPage(eevee, prefs, back)
            else if (there == "routines") RoutinesPage(eevee, back)
            else if (there == "waiting") WaitingPage(eevee, back)
            else if (there == "files") FilesPage(eevee, back)
            else if (there == "terminal") TerminalPage(eevee, back)
            else ModalNavigationDrawer(
                drawerContent = { Drawer(eevee, rest, { scope.launch { drawer.close() } }) { page = it; scope.launch { drawer.snapTo(DrawerValue.Closed) } } },
                drawerState = drawer,
            ) { ChatPage(eevee, { scope.launch { drawer.open() } }, draft, talk, { page = it }) { models = true } }
        }
    }
    if (models) ModelSheet(eevee) { models = false }
    Gallery(eevee)
    TurnPage(eevee)
    var front by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { front = true }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { front = false }
    var hears by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { hears = true }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { hears = false }
    if (hearsItself(context)) {
        val ear = remember { NameEar(context.applicationContext) { call, last -> eevee.called(call.name.lowercase(), last) } }
        val listens = hears && prefs.answersToName && eevee.awaitsName && ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        LaunchedEffect(listens, eevee.quieted) { ear.listen(listens) }
        DisposableEffect(ear) {
            eevee.quiets = { ear.listen(false) }
            onDispose { eevee.quiets = {}; ear.listen(false) }
        }
    }
    LaunchedEffect(eevee.arrived) {
        val open = eevee.arrived ?: return@LaunchedEffect
        snapshotFlow { front }.first { it }
        if (eevee.unlocksFiles() && !open()) eevee.notice = "No app on this phone opens that."
        if (eevee.arrived === open) eevee.arrived = null
    }
    LaunchedEffect(eevee.wanted) {
        val file = eevee.wanted ?: return@LaunchedEffect
        if (file.kind == MacFile.Kind.Folder) { page = "files"; return@LaunchedEffect }
        if (eevee.unlocksFiles()) {
            eevee.notice = "Opening “${file.name}”"
            eevee.bring(file)
        }
        if (eevee.wanted == file) eevee.wanted = null
    }
}
