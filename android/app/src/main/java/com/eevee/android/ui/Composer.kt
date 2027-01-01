package com.eevee.android.ui

import android.Manifest
import android.content.pm.PackageManager
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.content.ReceiveContentListener
import androidx.compose.foundation.content.consume
import androidx.compose.foundation.content.contentReceiver
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import coil3.compose.AsyncImage
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Given
import com.eevee.android.core.Kept
import com.eevee.android.sound.Dictation
import java.io.File
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3ExpressiveApi::class, ExperimentalFoundationApi::class)
@Composable
fun Composer(eevee: Eevee, text: TextFieldState, files: () -> Unit, pickModel: () -> Unit) {
    val context = LocalContext.current
    val motion = MaterialTheme.motionScheme
    val scope = rememberCoroutineScope()
    val focus = remember { FocusRequester() }
    val away = LocalFocusManager.current
    val kept = remember { Kept(context.applicationContext) }
    val ear = remember { Dictation(context.applicationContext) }
    val dictates = remember { Dictation.works(context) }
    var before by remember { mutableStateOf("") }
    var ending by remember { mutableStateOf(false) }
    var last by remember { mutableStateOf<Job?>(null) }
    var adds by remember { mutableStateOf(false) }
    var shot by rememberSaveable { mutableStateOf<String?>(null) }
    val typed = text.text.isNotBlank() || eevee.attached.isNotEmpty()

    fun take(all: List<Uri>) = eevee.attach(all.map { uri -> suspend { kept.given(uri) } })
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(Given.MOST), ::take)
    val documents = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments(), ::take)
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { took -> if (took) shot?.let { take(listOf(Uri.parse(it))) }; shot = null }
    fun shoot() = kept.shot().second.let { shot = it.toString(); runCatching { camera.launch(it) }.onFailure { eevee.notice = "This phone has no camera app." } }
    val sees = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { if (it) shoot() else eevee.notice = "Allow the camera for Eevee in your phone’s Settings." }
    fun allowed(what: String) = ContextCompat.checkSelfPermission(context, what) == PackageManager.PERMISSION_GRANTED

    fun listen() {
        away.clearFocus()
        before = text.text.toString()
        ending = false
        eevee.dictating = true
        eevee.hushName()
        ear.start()
        eevee.dictating = ear.on
    }
    val hears = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { if (it) listen() else eevee.notice = "Eevee can’t hear you. Allow the microphone for Eevee in your phone’s Settings." }

    fun send() {
        if (text.text.isBlank() && eevee.attached.isEmpty()) return
        eevee.type(text.text.toString(), with = eevee.attached.toList())
        text.clearText()
        eevee.attached.clear()
    }
    fun end(sending: Boolean) {
        if (ending) return
        ending = true
        last = scope.launch {
            val words = ear.end()
            text.setTextAndPlaceCursorAtEnd(Dictation.join(before, words))
            ending = false
            if (sending) send()
        }
    }
    DisposableEffect(ear) {
        ear.onProblem = { eevee.notice = it }
        onDispose { ear.stop() }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { ear.stop() }
    LaunchedEffect(ear.on, eevee.dictating) { eevee.dictating = ear.on }
    DisposableEffect(Unit) { onDispose { eevee.dictating = false } }
    LaunchedEffect(ear.words) { if (ear.on && !ending && ear.words.isNotEmpty()) text.setTextAndPlaceCursorAtEnd(Dictation.join(before, ear.words)) }
    LaunchedEffect(eevee.added) {
        eevee.added?.let {
            text.setTextAndPlaceCursorAtEnd(listOf(text.text.toString().trim(), it).filter(String::isNotEmpty).joinToString("\n"))
            eevee.added = null
        }
    }
    LaunchedEffect(eevee.suggested) {
        eevee.suggested?.let {
            text.setTextAndPlaceCursorAtEnd(it)
            eevee.suggested = null
            runCatching { focus.requestFocus() }
        }
    }
    Surface(Modifier.padding(horizontal = 12.dp, vertical = 8.dp).widthIn(max = 680.dp).fillMaxWidth(), shape = RoundedCornerShape(28.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
        Column(Modifier.animateContentSize(motion.defaultSpatialSpec())) {
            if (eevee.attached.isNotEmpty()) GivenRow(eevee.attached, Modifier.padding(start = 12.dp, end = 12.dp, top = 12.dp)) { eevee.attached -= it }
            BasicTextField(
                text, Modifier.fillMaxWidth().heightIn(min = 52.dp).focusRequester(focus).contentReceiver(ReceiveContentListener { given ->
                    given.consume { item -> (item.uri != null).also { if (it) take(listOf(item.uri)) } }
                }),
                readOnly = ear.on, textStyle = MaterialTheme.typography.bodyLarge.copy(color = MaterialTheme.colorScheme.onSurface), cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                lineLimits = TextFieldLineLimits.MultiLine(1, 7), keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                decorator = { field ->
                    Box(Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp, bottom = 6.dp), Alignment.TopStart) {
                        if (text.text.isEmpty()) Text(if (ear.on) "I’m listening" else "Ask anything", style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        field()
                    }
                },
            )
            AnimatedContent(ear.on || ending, transitionSpec = { motion.swaps() }, label = "row") { listening ->
                Row(Modifier.fillMaxWidth().padding(start = 4.dp, end = 8.dp, bottom = 8.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
                    if (listening) {
                        IconButton(onClick = { last?.cancel(); ending = false; ear.stop(); text.setTextAndPlaceCursorAtEnd(before) }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_close), "Cancel dictation") }
                        Box(Modifier.weight(1f), Alignment.Center) { Bars { ear.level } }
                        FilledTonalIconButton(onClick = { end(false) }, shapes = IconButtonDefaults.shapes(), enabled = !ending) { Icon(painterResource(R.drawable.ic_stop_fill1), "Stop dictating") }
                        FilledIconButton(onClick = { end(true) }, shapes = IconButtonDefaults.shapes(), enabled = !ending) { Icon(painterResource(R.drawable.ic_arrow_upward), "Send") }
                    } else {
                        Box {
                            IconButton(onClick = { adds = true }, shapes = IconButtonDefaults.shapes(), enabled = eevee.attached.size < Given.MOST) { Icon(painterResource(R.drawable.ic_add), "Add a photo or file") }
                            DropdownMenu(adds, { adds = false }, shape = MaterialTheme.shapes.large) {
                                DropdownMenuItem({ Text("Camera") }, { adds = false; if (allowed(Manifest.permission.CAMERA)) shoot() else sees.launch(Manifest.permission.CAMERA) }, leadingIcon = { Icon(painterResource(R.drawable.ic_photo_camera), null) })
                                DropdownMenuItem({ Text("Photos") }, { adds = false; photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }, leadingIcon = { Icon(painterResource(R.drawable.ic_image), null) })
                                DropdownMenuItem({ Text("Files on this phone") }, { adds = false; runCatching { documents.launch(arrayOf("*/*")) } }, leadingIcon = { Icon(painterResource(R.drawable.ic_description), null) })
                                if ("files" in eevee.given) {
                                    HorizontalDivider()
                                    DropdownMenuItem({ Text("Your Mac’s files") }, { adds = false; files() }, leadingIcon = { Icon(painterResource(R.drawable.ic_computer), null) })
                                }
                            }
                        }
                        Box(Modifier.weight(1f)) {
                            if (eevee.thinksWith.model.isNotEmpty()) TextButton(onClick = { away.clearFocus(); pickModel() }, shapes = ButtonDefaults.shapes(), contentPadding = ButtonDefaults.TextButtonContentPadding, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurfaceVariant)) {
                                Text(eevee.thinksWith.label, Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Icon(painterResource(R.drawable.ic_expand_more), "Change the model", Modifier.size(18.dp))
                            }
                        }
                        AnimatedVisibility(dictates && !(typed && eevee.busy), enter = motion.pops(), exit = motion.shrinks()) {
                            IconButton(onClick = { if (allowed(Manifest.permission.RECORD_AUDIO)) listen() else hears.launch(Manifest.permission.RECORD_AUDIO) }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_mic), "Dictate") }
                        }
                        AnimatedVisibility(eevee.busy, enter = motion.pops(), exit = motion.shrinks()) {
                            FilledTonalIconButton(onClick = eevee::interrupt, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_stop_fill1), "Stop") }
                        }
                        AnimatedVisibility(typed, enter = motion.pops(), exit = motion.shrinks()) {
                            FilledIconButton(onClick = ::send, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_arrow_upward), "Send") }
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun GivenRow(all: List<Given>, modifier: Modifier = Modifier, remove: ((Given) -> Unit)? = null) {
    Row(modifier.horizontalScroll(rememberScrollState()), Arrangement.spacedBy(8.dp)) {
        for (one in all) Box(Modifier.clip(MaterialTheme.shapes.large)) {
            val size = if (remove == null) 128.dp else 68.dp
            if (one.picture) AsyncImage(File(one.path), one.name, Modifier.size(size).background(MaterialTheme.colorScheme.surfaceContainerHighest), contentScale = ContentScale.Crop)
            else Row(Modifier.background(MaterialTheme.colorScheme.surfaceContainerHighest).heightIn(min = 68.dp).widthIn(max = 220.dp).padding(start = 14.dp, end = if (remove == null) 16.dp else 36.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_description), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(one.name, style = MaterialTheme.typography.labelLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
            if (remove != null) Box(Modifier.align(Alignment.TopEnd).size(34.dp).press { remove(one) }, Alignment.Center) {
                Icon(painterResource(R.drawable.ic_close), "Remove ${one.name}", Modifier.background(Color.Black.copy(alpha = 0.6f), CircleShape).padding(4.dp).size(14.dp), tint = Color.White)
            }
        }
        Spacer(Modifier)
    }
}
