package com.eevee.android.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilterChip
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Model
import kotlinx.coroutines.launch

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun ModelSheet(eevee: Eevee, close: () -> Unit) {
    val sheet = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))
    val scope = rememberCoroutineScope()
    var tab by remember { mutableStateOf<String?>(null) }
    var query by remember { mutableStateOf("") }
    val now = eevee.thinksWith
    val open = eevee.shelves.firstOrNull { it.id == (tab ?: now.company) } ?: eevee.shelves.firstOrNull()
    val words = query.lowercase().split(' ').filter { it.isNotEmpty() }
    LaunchedEffect(Unit) { eevee.lookUpModels() }
    fun pick(company: String, model: String) {
        eevee.choose(company, model)
        scope.launch { sheet.hide(); close() }
    }

    @Composable
    fun Line(name: String, about: String, on: Boolean, press: () -> Unit) = ListItem(
        selected = on, onClick = press, supportingContent = if (about.isEmpty()) null else { { Text(about, maxLines = 1, overflow = TextOverflow.Ellipsis) } },
        trailingContent = if (on) { { Icon(painterResource(R.drawable.ic_check), null) } } else null, colors = ListItemDefaults.colors(containerColor = Color.Transparent),
    ) { Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis) }

    ModalBottomSheet(onDismissRequest = close, sheetState = sheet) {
        Column(Modifier.fillMaxHeight(0.82f).navigationBarsPadding()) {
            TextField(
                query, { query = it }, Modifier.fillMaxWidth().padding(horizontal = 16.dp), singleLine = true, shape = CircleShape, placeholder = { Text("Find a model") }, leadingIcon = { Icon(painterResource(R.drawable.ic_search), null) },
                colors = TextFieldDefaults.colors(focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest, unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHighest),
            )
            if (eevee.shelves.size > 1 && words.isEmpty()) Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 6.dp), Arrangement.spacedBy(8.dp)) {
                for (one in eevee.shelves) FilterChip(one.id == open?.id, { tab = one.id }, { Text(one.name) })
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth().padding(top = 6.dp)) {
                if (words.isEmpty()) {
                    if (open != null && open.id != "own" && !eevee.alone) item { Line("Auto", "A quick one to talk, a stronger one for longer work", now.auto && now.company == open.id) { pick(open.id, "") } }
                    items(open?.models.orEmpty(), key = { it.id }) { Line(it.name, told(it, null), !now.auto && now.company == open?.id && now.model == it.id) { pick(open!!.id, it.id) } }
                    if (open?.failed == true) item { Note("The list couldn’t be read. Check the key on your Mac.") } else if (open == null || open.models.isEmpty()) item { Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) { LoadingIndicator() } }
                } else {
                    val found = eevee.shelves.flatMap { c -> c.models.filter { m -> "${m.id} ${m.name} ${c.name} ${Model.short(m.id)}".lowercase().let { all -> words.all { it in all } } }.map { c to it } }
                    items(found, key = { (c, m) -> "${c.id}/${m.id}" }) { (c, m) -> Line(m.name, told(m, if (eevee.shelves.size > 1) c.name else null), !now.auto && now.company == c.id && now.model == m.id) { pick(c.id, m.id) } }
                    if (found.isEmpty()) item { Note("No model like that") }
                }
            }
            val mine = eevee.shelves.firstOrNull { it.id == now.company }?.models?.firstOrNull { it.id == now.model }
            if (mine?.weighs ?: Model.weighs(now.model)) {
                HorizontalDivider()
                Column(Modifier.padding(horizontal = 20.dp, vertical = 12.dp), Arrangement.spacedBy(8.dp)) {
                    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween), Alignment.CenterVertically) {
                        Text("Effort", Modifier.weight(1f), style = MaterialTheme.typography.titleSmall)
                        Model.efforts.forEachIndexed { i, (id, name) ->
                            ToggleButton(
                                checked = now.effort == id, onCheckedChange = { eevee.weigh(id) }, modifier = Modifier.semantics { role = Role.RadioButton },
                                shapes = when (i) { 0 -> ButtonGroupDefaults.connectedLeadingButtonShapes(); Model.efforts.lastIndex -> ButtonGroupDefaults.connectedTrailingButtonShapes(); else -> ButtonGroupDefaults.connectedMiddleButtonShapes() },
                            ) { Text(name) }
                        }
                    }
                    Text("For typed answers. More takes longer and costs more.", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            eevee.used?.takeIf { it > 0 }?.let { used ->
                HorizontalDivider()
                Column(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 12.dp), Arrangement.spacedBy(8.dp)) {
                    Text("This chat uses ${Model.size(used)}" + (mine?.room?.let { " of ${Model.size(it)}" } ?: "") + " tokens", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    mine?.room?.let { LinearProgressIndicator({ (used.toFloat() / it).coerceIn(0.01f, 1f) }, Modifier.fillMaxWidth()) }
                }
            }
            if (!now.isFirst) {
                HorizontalDivider()
                TextButton(onClick = eevee::makeFirst, shapes = ButtonDefaults.shapes(), modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)) { Text("Use for new chats too") }
            }
        }
    }
}

private fun told(model: Model, company: String?) = listOfNotNull(company, model.room?.let { "${Model.size(it)} context" }, model.about.ifEmpty { null }).joinToString(", ")

@Composable
private fun Note(text: String) = Box(Modifier.fillMaxWidth().padding(24.dp), Alignment.Center) { Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant) }
