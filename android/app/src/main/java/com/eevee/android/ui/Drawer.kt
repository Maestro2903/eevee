package com.eevee.android.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.NavigationDrawerItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Talk
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun Drawer(eevee: Eevee, rest: FocusRequester, close: () -> Unit, go: (String) -> Unit) {
    val motion = MaterialTheme.motionScheme
    var query by rememberSaveable { mutableStateOf("") }
    var renames by remember { mutableStateOf<Talk?>(null) }
    var deletes by remember { mutableStateOf<Talk?>(null) }
    val list = rememberLazyListState()
    val near by remember { derivedStateOf { list.layoutInfo.let { i -> (i.visibleItemsInfo.lastOrNull()?.index ?: 0) >= i.totalItemsCount - 6 } } }
    LaunchedEffect(near, eevee.talks.size) { if (near && query.isBlank()) eevee.loadOlder() }
    LaunchedEffect(query) { if (query.isNotBlank()) delay(250); eevee.find(query) }
    ModalDrawerSheet {
        Column(Modifier.fillMaxHeight().focusRequester(rest).focusable().padding(horizontal = 12.dp)) {
            Row(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 8.dp), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                TextField(
                    query, { query = it }, Modifier.weight(1f), singleLine = true, shape = CircleShape, placeholder = { Text("Search chats") },
                    leadingIcon = { Icon(painterResource(R.drawable.ic_search), null) },
                    trailingIcon = if (query.isEmpty()) null else { { Icon(painterResource(R.drawable.ic_close), "Clear", Modifier.clip(CircleShape).press { query = "" }.padding(12.dp)) } },
                    colors = TextFieldDefaults.colors(focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest, unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest),
                )
                FilledTonalIconButton(onClick = { eevee.newTalk(); close() }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(48.dp)) { Icon(painterResource(R.drawable.ic_edit_square), "New chat") }
            }
            val waiting = eevee.waiting.size
            val news = eevee.routines.all.count { it.unread }
            if (waiting > 0) NavigationDrawerItem({ Text("Waiting for you") }, false, { go("waiting") }, icon = { Icon(painterResource(R.drawable.ic_notifications), null) }, badge = { Text("$waiting") })
            NavigationDrawerItem({ Text("Mail") }, false, { go("mail") }, icon = { Icon(painterResource(R.drawable.ic_mail), null) })
            NavigationDrawerItem({ Text("Music") }, false, { go("music") }, icon = { Icon(painterResource(R.drawable.ic_music_note), null) })
            NavigationDrawerItem({ Text("Routines") }, false, { go("routines") }, icon = { Icon(painterResource(R.drawable.ic_event_repeat), null) }, badge = { if (news > 0) Text("$news") })
            if ("files" in eevee.given) NavigationDrawerItem({ Text("Files") }, false, { go("files") }, icon = { Icon(painterResource(R.drawable.ic_folder), null) })
            if ("shell" in eevee.given) NavigationDrawerItem({ Text("Terminal") }, false, { go("terminal") }, icon = { Icon(painterResource(R.drawable.ic_terminal), null) })
            LazyColumn(Modifier.weight(1f).fillMaxWidth(), list) {
                val groups = if (query.isBlank()) Talk.grouped(eevee.listed) else listOf("Found" to eevee.found.toList())
                for ((name, talks) in groups) {
                    item(key = name) { Text(if (query.isNotBlank() && talks.isEmpty()) "Nothing found" else name, Modifier.padding(start = 16.dp, top = 16.dp, bottom = 6.dp), style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    items(talks, key = { it.id }) { talk -> Box(Modifier.animateItem(motion.defaultEffectsSpec(), motion.defaultSpatialSpec(), motion.fastEffectsSpec())) { Chat(talk, eevee.isHere(talk), { eevee.open(talk); close() }, { eevee.pin(talk) }, { renames = talk }) { deletes = talk } } }
                }
            }
            Column(Modifier.padding(vertical = 8.dp)) {
                NavigationDrawerItem({ Text("Settings") }, false, { go("settings") }, icon = { Icon(painterResource(R.drawable.ic_settings), null) })
            }
        }
    }
    renames?.let { talk ->
        var title by remember(talk) { mutableStateOf(talk.title) }
        AlertDialog(
            onDismissRequest = { renames = null }, title = { Text("Rename chat") }, text = { OutlinedTextField(title, { title = it }, singleLine = true, label = { Text("Name") }) },
            confirmButton = { TextButton(onClick = { eevee.rename(talk, title); renames = null }, shapes = ButtonDefaults.shapes(), enabled = title.isNotBlank()) { Text("Rename") } },
            dismissButton = { TextButton(onClick = { renames = null }, shapes = ButtonDefaults.shapes()) { Text("Cancel") } },
        )
    }
    deletes?.let { talk ->
        AlertDialog(
            onDismissRequest = { deletes = null }, title = { Text("Delete this chat?") }, text = { Text(if (talk.kept) "“${talk.title}” is deleted from your other devices too." else "“${talk.title}” is deleted from your Mac too.") },
            confirmButton = { TextButton(onClick = { eevee.delete(talk); deletes = null }, shapes = ButtonDefaults.shapes(), colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text("Delete") } },
            dismissButton = { TextButton(onClick = { deletes = null }, shapes = ButtonDefaults.shapes()) { Text("Cancel") } },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Chat(talk: Talk, now: Boolean, open: () -> Unit, pin: () -> Unit, rename: () -> Unit, delete: () -> Unit) {
    var menu by remember { mutableStateOf(false) }
    Surface(
        Modifier.fillMaxWidth().clip(CircleShape).combinedClickable(onLongClickLabel = "More", onLongClick = { menu = true }, role = Role.Tab, onClick = open).semantics { selected = now },
        color = if (now) MaterialTheme.colorScheme.secondaryContainer else Color.Transparent,
    ) {
        Row(Modifier.heightIn(min = 52.dp).padding(horizontal = 16.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) {
            Text(talk.title, Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
            if (talk.pinned) Icon(painterResource(R.drawable.ic_keep_fill1), "Pinned", Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        DropdownMenu(menu, { menu = false }, shape = MaterialTheme.shapes.large) {
            fun then(what: () -> Unit) = { menu = false; what() }
            DropdownMenuItem({ Text(if (talk.pinned) "Unpin" else "Pin") }, then(pin), leadingIcon = { Icon(painterResource(if (talk.pinned) R.drawable.ic_keep_off else R.drawable.ic_keep), null) })
            DropdownMenuItem({ Text("Rename") }, then(rename), leadingIcon = { Icon(painterResource(R.drawable.ic_edit), null) })
            DropdownMenuItem({ Text("Delete") }, then(delete), leadingIcon = { Icon(painterResource(R.drawable.ic_delete), null) })
        }
    }
}
