package com.eevee.android.ui

import android.content.ClipboardManager
import android.os.Handler
import android.os.Looper
import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.animateDecay
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.splineBasedDecay
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Line.Status
import com.eevee.android.core.ShellLine
import com.eevee.android.core.web as safe
import kotlin.math.abs
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import org.connectbot.terminal.ModifierManager
import org.connectbot.terminal.Terminal
import org.connectbot.terminal.TerminalEmulatorFactory
import org.connectbot.terminal.VTermKey

private enum class Stage { Locked, Open, NoLock }

private class Held : ModifierManager {
    var ctrl by mutableStateOf(false)
    override fun isCtrlActive() = ctrl
    override fun isAltActive() = false
    override fun isShiftActive() = false
    override fun clearTransients() { ctrl = false }
}

private val DARK = intArrayOf(0x3A3A40, 0xFF6B6B, 0x5FD48A, 0xE8C35A, 0x7FB0FF, 0xCDA6FF, 0x5CD1D6, 0xD6D6DB, 0x7C7C86, 0xFF8F8F, 0x86E5A8, 0xF5D886, 0xA6C8FF, 0xE0C6FF, 0x8BE4E8, 0xFFFFFF)
private val LIGHT = intArrayOf(0x17161A, 0xC42B2B, 0x147A41, 0x8A6200, 0x1F5FCC, 0x7B3FC4, 0x0B7078, 0x5E5E66, 0x7C7C86, 0xD94848, 0x1C8F4F, 0xA07400, 0x3D79E0, 0x9158D6, 0x158790, 0x3A3A40)

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun TerminalPage(eevee: Eevee, back: () -> Unit) {
    var stage by remember { mutableStateOf(Stage.Locked) }
    var asking by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val owner = LocalLifecycleOwner.current
    Unseen()

    fun unlock() {
        if (asking || stage == Stage.Open) return
        asking = true
        scope.launch {
            val known = try { eevee.prove("Open a terminal on your Mac") } finally { asking = false }
            stage = when (known) { null -> Stage.NoLock; true -> Stage.Open; false -> Stage.Locked }
        }
    }
    LaunchedEffect(Unit) { unlock() }
    LaunchedEffect(eevee.given) { if ("shell" !in eevee.given) back() }
    LaunchedEffect(eevee.link, stage) { if (eevee.link == Status.On && stage == Stage.Open) eevee.shell.open() }
    DisposableEffect(owner) {
        val watch = LifecycleEventObserver { _, event ->
            if (asking) return@LifecycleEventObserver
            if (event == Lifecycle.Event.ON_STOP && stage == Stage.Open) {
                eevee.shell.leave()
                stage = Stage.Locked
            } else if (event == Lifecycle.Event.ON_START && stage != Stage.Open) unlock()
        }
        owner.lifecycle.addObserver(watch)
        onDispose {
            owner.lifecycle.removeObserver(watch)
            eevee.shell.leave()
        }
    }
    Scaffold(topBar = {
        CenterAlignedTopAppBar(
            { Text("Terminal", style = MaterialTheme.typography.titleMedium) },
            navigationIcon = { IconButton(onClick = back, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_arrow_back), "Back") } },
            actions = {
                IconButton(onClick = { menu = true }, shapes = IconButtonDefaults.shapes(), enabled = stage == Stage.Open) { Icon(painterResource(R.drawable.ic_more_vert), "More") }
                DropdownMenu(menu, { menu = false }, shape = MaterialTheme.shapes.large) {
                    DropdownMenuItem({ Text("Clear") }, { menu = false; eevee.shell.type(byteArrayOf(12)) })
                    DropdownMenuItem({ Text("End this shell") }, { menu = false; eevee.shell.end() })
                }
            },
        )
    }) { inside ->
        Box(Modifier.fillMaxSize().padding(top = inside.calculateTopPadding())) {
            if (stage == Stage.Open) {
                Shell(eevee)
                Column(Modifier.align(Alignment.TopCenter).padding(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    if (eevee.link != Status.On) Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHigh) { Text("Reconnecting. What’s running goes on.", Modifier.padding(horizontal = 18.dp, vertical = 10.dp), style = MaterialTheme.typography.bodyMedium) }
                    else if (eevee.shell.ended) Button(onClick = eevee.shell::open, shapes = ButtonDefaults.shapes()) { Text("Open a new shell") }
                }
            } else Blank(
                R.drawable.ic_lock, if (stage == Stage.NoLock) "This phone has no screen lock" else "Locked",
                if (stage == Stage.NoLock) "A terminal can do anything on your Mac. Set a PIN or fingerprint in your phone’s Settings first." else "", if (stage == Stage.NoLock) null else "Unlock", ::unlock,
            )
        }
    }
}

@Composable
private fun Shell(eevee: Eevee) {
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < 0.5f
    val page = if (dark) Color(0xFF0C0B0E) else Color.White
    val ink = if (dark) Color(0xFFEDEDEF) else Color(0xFF17161A)
    val touch = LocalHapticFeedback.current
    val web = LocalUriHandler.current
    val context = LocalContext.current
    val held = remember { Held() }
    val focus = remember { FocusRequester() }
    var typing by remember { mutableStateOf(false) }
    var settled by remember { mutableStateOf(false) }
    val window = LocalWindowInfo.current
    val emulator = remember {
        TerminalEmulatorFactory.create(
            initialRows = 24, initialCols = 80, defaultForeground = ink, defaultBackground = page, onKeyboardInput = { eevee.shell.type(it) },
            onBell = { touch.performHapticFeedback(HapticFeedbackType.ContextClick) }, onResize = { eevee.shell.resized(it.columns, it.rows) }, maxScrollbackLines = 5_000,
        )
    }
    LaunchedEffect(Unit) {
        snapshotFlow { window.isWindowFocused }.first { it }
        delay(450)
        runCatching { focus.requestFocus() }
        typing = true
        delay(900)
        settled = true
    }
    LaunchedEffect(dark) { emulator.applyColorScheme(IntArray(16) { (if (dark) DARK else LIGHT)[it] or 0xFF000000.toInt() }, ink.toArgb32(), page.toArgb32()) }
    DisposableEffect(emulator) {
        eevee.shell.draw = { emulator.writeInput(it) }
        onDispose {
            eevee.shell.draw = {}
            Handler(Looper.getMainLooper()).post(emulator::close)
        }
    }
    fun press(key: Int) {
        emulator.dispatchKey(if (held.ctrl) 4 else 0, key)
        held.ctrl = false
    }
    fun paste() {
        held.ctrl = false
        context.getSystemService(ClipboardManager::class.java).primaryClip?.getItemAt(0)?.coerceToText(context)?.toString()?.replace("\u001b", "")?.takeIf { it.isNotEmpty() }?.let(emulator::pasteText)
    }
    Column(Modifier.fillMaxSize().background(page).imePadding()) {
        Terminal(
            emulator, Modifier.weight(1f).fillMaxWidth().padding(start = 6.dp).pointerInput(Unit) { turns(eevee.shell) }, initialFontSize = 13.sp, minFontSize = 8.sp, maxFontSize = 24.sp, backgroundColor = page, foregroundColor = ink,
            keyboardEnabled = true, showSoftKeyboard = typing, focusRequester = focus, onTerminalTap = { typing = true }, onImeVisibilityChanged = { if (settled) typing = it }, modifierManager = held,
            onHyperlinkClick = { link -> safe(link)?.let { runCatching { web.openUri(it) } } }, onPasteRequest = ::paste,
        )
        Row(Modifier.fillMaxWidth().background(colors.surfaceContainer).navigationBarsPadding().height(56.dp).horizontalScroll(rememberScrollState()).padding(horizontal = 8.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
            Key("esc", "Escape") { press(VTermKey.ESCAPE) }
            Key("ctrl", "Control", held.ctrl) { held.ctrl = !held.ctrl }
            Key("tab", "Tab") { press(VTermKey.TAB) }
            Key("^C", "Stop the command") { held.ctrl = false; eevee.shell.type(byteArrayOf(3)) }
            Key(R.drawable.ic_arrow_back, "Left", true) { press(VTermKey.LEFT) }
            Key(R.drawable.ic_arrow_downward, "Down", true) { press(VTermKey.DOWN) }
            Key(R.drawable.ic_arrow_upward, "Up", true) { press(VTermKey.UP) }
            Key(R.drawable.ic_arrow_forward, "Right", true) { press(VTermKey.RIGHT) }
            for ((sign, name) in listOf("/" to "Slash", "-" to "Dash", "|" to "Pipe", "~" to "Tilde")) Key(sign, name) { held.ctrl = false; eevee.shell.type(sign.toByteArray()) }
            Key(R.drawable.ic_content_paste, "Paste", false, ::paste)
            Key(R.drawable.ic_keyboard_hide, "Hide the keyboard", false) { typing = false }
        }
    }
}

private suspend fun PointerInputScope.turns(shell: ShellLine) = coroutineScope {
    var gliding: Job? = null
    val decay = splineBasedDecay<Float>(this@turns)
    awaitEachGesture {
        val first = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        if (gliding?.isActive == true) first.consume()
        gliding?.cancel()
        if (!shell.wheel.takes) return@awaitEachGesture
        val speed = VelocityTracker()
        var left = 0f
        var turning = false
        fun turn(by: Float) {
            val tall = size.height.toFloat() / shell.rows.coerceAtLeast(1)
            left += by
            var most = 12
            while (abs(left) >= tall && most-- > 0) {
                val down = left < 0
                left += if (down) tall else -tall
                shell.turn(down, (first.position.x / size.width * shell.columns).toInt().coerceIn(0, shell.columns - 1), (first.position.y / tall).toInt().coerceIn(0, shell.rows - 1))
            }
        }
        while (true) {
            val event = awaitPointerEvent(PointerEventPass.Initial)
            val finger = event.changes.firstOrNull { it.id == first.id } ?: break
            if (event.changes.size > 1 && !turning) break
            speed.addPosition(finger.uptimeMillis, finger.position)
            if (!turning) {
                val moved = finger.position - first.position
                if (!finger.pressed || finger.uptimeMillis - first.uptimeMillis > viewConfiguration.longPressTimeoutMillis || abs(moved.x) > viewConfiguration.touchSlop && abs(moved.x) > abs(moved.y)) break
                if (abs(moved.y) < viewConfiguration.touchSlop) continue
                turning = true
            }
            event.changes.forEach { it.consume() }
            turn(finger.position.y - finger.previousPosition.y)
            if (!finger.pressed) {
                val fast = speed.calculateVelocity().y
                if (abs(fast) > 400f) gliding = launch {
                    var was = 0f
                    val typed = shell.typed
                    AnimationState(0f, fast.coerceIn(-9000f, 9000f)).animateDecay(decay) { if (shell.typed != typed || !shell.wheel.takes) cancelAnimation() else turn(value - was); was = value }
                }
                break
            }
        }
    }
}

private fun Color.toArgb32() = (value shr 32).toInt()

@Composable
private fun Key(word: String, name: String, on: Boolean = false, press: () -> Unit) = KeyFrame(name, on, false, press) { Text(word, style = MaterialTheme.typography.labelLarge.copy(fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Medium)) }

@Composable
private fun Key(icon: Int, name: String, repeats: Boolean, press: () -> Unit) = KeyFrame(name, false, repeats, press) { Icon(painterResource(icon), null) }

@Composable
private fun KeyFrame(name: String, on: Boolean, repeats: Boolean, press: () -> Unit, content: @Composable () -> Unit) {
    val scope = rememberCoroutineScope()
    val act by rememberUpdatedState(press)
    var down by remember { mutableStateOf(false) }
    val grown by animateFloatAsState(if (down) 0.9f else 1f, MaterialTheme.motionScheme.fastSpatialSpec(), label = "key")
    Surface(
        Modifier.graphicsLayer { scaleX = grown; scaleY = grown }.clip(MaterialTheme.shapes.medium).semantics { contentDescription = name; role = Role.Button; selected = on; onClick { act(); true } }.pointerInput(repeats) {
            awaitEachGesture {
                awaitFirstDown()
                down = true
                if (repeats) act()
                val again = if (repeats) scope.launch { delay(400); while (true) { act(); delay(60) } } else null
                val up = try { waitForUpOrCancellation() } finally { again?.cancel(); down = false }
                if (!repeats && up != null) act()
            }
        },
        color = if (on) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHighest, shape = MaterialTheme.shapes.medium,
    ) { Box(Modifier.height(42.dp).widthIn(min = 46.dp).padding(horizontal = 10.dp), Alignment.Center) { content() } }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Blank(icon: Int, title: String, text: String = "", button: String? = null, press: () -> Unit = {}) {
    Column(Modifier.fillMaxSize().padding(40.dp), Arrangement.spacedBy(14.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Icon(painterResource(icon), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
        if (text.isNotEmpty()) Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
        if (button != null) FilledTonalButton(onClick = press, shapes = ButtonDefaults.shapes()) { Text(button) }
    }
}
