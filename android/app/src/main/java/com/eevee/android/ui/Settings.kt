package com.eevee.android.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LargeFlexibleTopAppBar
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.ListItemShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.unit.dp
import com.eevee.android.BuildConfig
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Line.Status
import com.eevee.android.core.Prefs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun SettingsPage(eevee: Eevee, prefs: Prefs, back: () -> Unit) {
    val bar = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    var leaves by remember { mutableStateOf(false) }
    var licences by remember { mutableStateOf(false) }
    val web = LocalUriHandler.current
    Scaffold(
        Modifier.nestedScroll(bar.nestedScrollConnection),
        topBar = { LargeFlexibleTopAppBar({ Text("Settings") }, navigationIcon = { IconButton(onClick = back, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_arrow_back), "Back") } }, scrollBehavior = bar) },
    ) { inside ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(inside).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(24.dp)) {
            Group(
                "Your Mac",
                { s -> Entry(s, R.drawable.ic_desktop_mac, eevee.pairing?.mac ?: "Mac", when (eevee.link) { Status.On -> "Connected"; Status.WaitingForMac -> "Asleep"; Status.Refused -> "Not paired any more"; Status.Offline -> "This phone is offline"; Status.Unreachable -> "Can’t be reached"; else -> "Connecting" }) },
                { s -> Entry(s, R.drawable.ic_folder, "Files", if ("files" in eevee.given) "On. They’re in the menu beside the chats" else "Turn them on at your Mac, in Settings, under Phone") },
                { s -> Entry(s, R.drawable.ic_terminal, "Terminal", if ("shell" in eevee.given) "On. It’s in the menu beside the chats" else "Turn it on at your Mac, in Settings, under Phone") },
                { s -> Entry(s, R.drawable.ic_close, "Unpair this phone") { leaves = true } },
            )
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Heading("Look")
                Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween)) {
                    Prefs.Look.entries.forEachIndexed { i, look ->
                        ToggleButton(
                            checked = prefs.look == look, onCheckedChange = { prefs.look = look }, modifier = Modifier.weight(1f).semantics { role = Role.RadioButton },
                            shapes = when (i) { 0 -> ButtonGroupDefaults.connectedLeadingButtonShapes(); Prefs.Look.entries.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes(); else -> ButtonGroupDefaults.connectedMiddleButtonShapes() },
                        ) { Text(look.name) }
                    }
                }
                Listed({ s -> Switched(s, R.drawable.ic_palette, "Colors from your wallpaper", prefs.wallpaper) { prefs.wallpaper = it } })
            }
            eevee.own?.takeIf { it.keys != null }?.let { own ->
                Group("Without your Mac", { s -> Switched(s, R.drawable.ic_smartphone, "Work on this phone alone", own.standalone) { own.standalone = it } })
            }
            Group("Talking", { s -> Switched(s, R.drawable.ic_smartphone, "Keep the screen on", prefs.staysOn) { prefs.staysOn = it } })
            Group(
                "About",
                { s -> Entry(s, R.drawable.ic_info, "Version", BuildConfig.VERSION_NAME) },
                { s -> Entry(s, R.drawable.ic_code, "Source code", "github.com/Maestro2903/eevee") { runCatching { web.openUri("https://github.com/Maestro2903/eevee") } } },
                { s -> Entry(s, R.drawable.ic_description, "Licences") { licences = true } },
            )
        }
    }
    if (licences) Licences { licences = false }
    if (leaves) AlertDialog(
        onDismissRequest = { leaves = false }, title = { Text("Unpair this phone?") }, text = { Text("To connect again you need a new code from your Mac. Your chats stay there.") },
        confirmButton = { TextButton(onClick = { leaves = false; eevee.unpair() }, shapes = ButtonDefaults.shapes(), colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text("Unpair") } },
        dismissButton = { TextButton(onClick = { leaves = false }, shapes = ButtonDefaults.shapes()) { Text("Cancel") } },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Licences(close: () -> Unit) {
    val context = LocalContext.current
    val parts by produceState(emptyList<String>()) { value = withContext(Dispatchers.IO) { context.assets.open("licences.txt").bufferedReader().readText().split("\n\n") } }
    ModalBottomSheet(onDismissRequest = close) {
        LazyColumn(Modifier.fillMaxWidth().padding(horizontal = 24.dp)) { items(parts) { Text(it, Modifier.padding(bottom = 12.dp), style = MaterialTheme.typography.bodySmall) } }
    }
}

@Composable
private fun Heading(name: String) = Text(name, Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary)

@Composable
private fun Group(name: String, vararg all: @Composable (ListItemShapes) -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    Heading(name)
    Listed(*all)
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Listed(vararg all: @Composable (ListItemShapes) -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
    all.forEachIndexed { i, one -> one(ListItemDefaults.segmentedShapes(i, all.size)) }
}

@Composable
private fun colors() = ListItemDefaults.segmentedColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Entry(shapes: ListItemShapes, icon: Int, title: String, detail: String = "", press: (() -> Unit)? = null) {
    val under: (@Composable () -> Unit)? = detail.ifEmpty { null }?.let { { Text(it) } }
    val lead: @Composable () -> Unit = { Icon(painterResource(icon), null) }
    if (press == null) SegmentedListItem(shapes, supportingContent = under, leadingContent = lead, colors = colors()) { Text(title) }
    else SegmentedListItem(press, shapes, supportingContent = under, leadingContent = lead, colors = colors()) { Text(title) }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Switched(shapes: ListItemShapes, icon: Int, title: String, on: Boolean, change: (Boolean) -> Unit) =
    SegmentedListItem({ change(!on) }, shapes, Modifier.semantics { role = Role.Switch; toggleableState = ToggleableState(on) }, leadingContent = { Icon(painterResource(icon), null) }, trailingContent = { Switch(on, null) }, colors = colors()) { Text(title) }
