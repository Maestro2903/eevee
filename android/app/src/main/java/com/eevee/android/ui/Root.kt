package com.eevee.android.ui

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
import com.eevee.android.core.Eevee
import com.eevee.android.core.MacFile
import com.eevee.android.core.Prefs
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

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

@Composable
private fun Inside(eevee: Eevee, prefs: Prefs, start: String) {
    val drawer = rememberDrawerState(if (start == "chats") DrawerValue.Open else DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    val rest = remember { FocusRequester() }
    val pages = rememberSaveableStateHolder()
    val context = LocalContext.current
    var page by rememberSaveable { mutableStateOf(if (start in setOf("settings", "files", "terminal")) start else "chat") }
    var models by rememberSaveable { mutableStateOf(start == "models") }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { yes -> if (yes) eevee.talk() else eevee.notice = "Eevee can’t hear you. Allow the microphone for Eevee in your phone’s Settings." }
    val draft = rememberTextFieldState()
    val talk = { if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) eevee.talk() else ask.launch(Manifest.permission.RECORD_AUDIO) }
    LaunchedEffect(drawer.targetValue) { if (drawer.targetValue == DrawerValue.Open) runCatching { rest.requestFocus() } }
    BackHandler(drawer.isOpen) { scope.launch { drawer.close() } }
    Stacked(page, if (page == "chat") null else "chat", { if (it == "chat") 0 else 1 }, { page = "chat" }) { there ->
        pages.SaveableStateProvider(there) {
            val back = { page = "chat" }
            if (there == "settings") SettingsPage(eevee, prefs, back)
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
    eevee.own?.let { TurnPage(it) }
    var front by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { front = true }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { front = false }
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
