package com.eevee.android.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Badge
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.ListItemShapes
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.material3.TimePicker
import androidx.compose.material3.ToggleButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Routine
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

private fun picture(name: String) = when (name) { "mail" -> R.drawable.ic_mail; "chat" -> R.drawable.ic_chat_bubble; "web" -> R.drawable.ic_language; "calendar" -> R.drawable.ic_calendar_month; "music" -> R.drawable.ic_music_note; else -> R.drawable.ic_alarm }

@Composable
fun RoutinesPage(eevee: Eevee, back: () -> Unit) {
    val routines = eevee.routines
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    var editing by remember { mutableStateOf<Routine?>(null) }
    var deletes by remember { mutableStateOf<Routine?>(null) }
    LaunchedEffect(eevee.hasRoutines) { routines.refresh() }
    LaunchedEffect(routines.drafted) { routines.drafted?.let { editing = it; routines.drafted = null } }
    val saved = routines.saved
    var seen by remember { mutableStateOf(saved) }
    LaunchedEffect(saved) { if (saved != seen) { seen = saved; editing = null } }
    val page = if (editing != null) "edit" else if (open != null) "one" else "all"
    fun up() { if (editing != null) { editing = null; routines.problem = null } else if (open != null) open = null else back() }
    Stacked(page, when (page) { "edit" -> if (open != null) "one" else "all"; "one" -> "all"; else -> null }, { when (it) { "all" -> 0; "one" -> 1; else -> 2 } }, ::up) { at ->
        when (at) {
            "edit" -> { val kept = remember { editing }; (editing ?: kept)?.let { Editor(eevee, it, ::up) } }
            "one" -> { val kept = remember { open }; One(eevee, open ?: kept.orEmpty(), ::up, { editing = it }) { deletes = it } }
            else -> All(eevee, ::up, { open = it }) { routines.problem = null; editing = it }
        }
    }
    deletes?.let { one ->
        AlertDialog(
            onDismissRequest = { deletes = null }, title = { Text("Delete “${one.name}”?") }, text = { Text("It stops running, and its results go too.") },
            confirmButton = { TextButton(onClick = { routines.remove(one); deletes = null; open = null }, shapes = ButtonDefaults.shapes(), colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)) { Text("Delete") } },
            dismissButton = { TextButton(onClick = { deletes = null }, shapes = ButtonDefaults.shapes()) { Text("Cancel") } },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun All(eevee: Eevee, back: () -> Unit, open: (String) -> Unit, edit: (Routine) -> Unit) {
    val routines = eevee.routines
    var words by rememberSaveable { mutableStateOf("") }
    Scaffold(topBar = { Bar("Routines", back) { IconButton(onClick = { edit(Routine()) }, shapes = IconButtonDefaults.shapes(), enabled = eevee.hasRoutines) { Icon(painterResource(R.drawable.ic_add), "New routine") } } }) { inside ->
        if (!eevee.hasRoutines && routines.all.isEmpty()) { Box(Modifier.padding(inside)) { Blank(R.drawable.ic_event_repeat, "Your Mac is away", "To use routines without it, turn on Accounts for this phone in Eevee’s Settings on your Mac.") }; return@Scaffold }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(inside).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(24.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(28.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                    Row(Modifier.padding(end = 8.dp), verticalAlignment = Alignment.Bottom) {
                        TextField(
                            words, { words = it }, Modifier.weight(1f), placeholder = { Text(Routine.WISH) }, maxLines = 4,
                            colors = TextFieldDefaults.colors(focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, focusedContainerColor = Color.Transparent, unfocusedContainerColor = Color.Transparent),
                        )
                        FilledIconButton(onClick = { routines.draft(words) }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.padding(bottom = 4.dp), enabled = words.isNotBlank() && !routines.drafting && eevee.hasRoutines) {
                            if (routines.drafting) LoadingIndicator(Modifier.size(24.dp)) else Icon(painterResource(R.drawable.ic_arrow_upward), "Create")
                        }
                    }
                }
                routines.problem?.let { Text(it, Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.error) }
            }
            var asked by remember { mutableStateOf(false) }
            LaunchedEffect(routines.drafting) { if (routines.drafting) asked = true else if (asked) { asked = false; if (routines.problem == null) words = "" } }
            for ((name, some) in Routine.grouped(routines.all)) Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (name.isNotEmpty()) Heading(name)
                Listed(*some.map { one -> @Composable { s: ListItemShapes -> Line(one, s) { open(one.id) } } }.toTypedArray())
            }
            val left = Routine.ideas.filter { (_, idea) -> routines.all.none { it.name == idea.name } }
            if (left.isNotEmpty() && (routines.loaded || routines.all.isNotEmpty())) Group("Ideas", *left.map { (icon, idea) -> @Composable { s: ListItemShapes -> Entry(s, picture(icon), idea.name, idea.what) { edit(idea) } } }.toTypedArray())
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Line(one: Routine, shapes: ListItemShapes, open: () -> Unit) = SegmentedListItem(
    open, shapes, leadingContent = { Icon(painterResource(R.drawable.ic_event_repeat), null) }, colors = rowColors(),
    trailingContent = { if (one.running) LoadingIndicator(Modifier.size(32.dp)) else if (one.unread) Badge(Modifier.size(10.dp).semantics { contentDescription = "New result" }, containerColor = MaterialTheme.colorScheme.primary) },
    supportingContent = {
        Column {
            Text(if (one.running) "Working on it" else if (one.on) one.said else "Paused", maxLines = 1, overflow = TextOverflow.Ellipsis)
            one.runs.firstOrNull()?.let { Text(it.line, Modifier.padding(top = 2.dp), color = if (it.how == Routine.Run.How.Failed) MaterialTheme.colorScheme.error else Color.Unspecified, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        }
    },
) { Text(one.name) }

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun One(eevee: Eevee, id: String, back: () -> Unit, edit: (Routine) -> Unit, delete: (Routine) -> Unit) {
    val routines = eevee.routines
    val one = routines.all.firstOrNull { it.id == id }
    LaunchedEffect(one?.unread) { one?.let(routines::saw) }
    Scaffold(topBar = { Bar(one?.name.orEmpty(), back) }) { inside ->
        if (one == null) { Box(Modifier.padding(inside)) { Blank(R.drawable.ic_event_repeat, "This routine is gone") }; return@Scaffold }
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(inside).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(24.dp)) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Listed(
                    { s -> SegmentedListItem(s, colors = rowColors()) { SelectionContainer { Text(one.what) } } },
                    { s -> Entry(s, R.drawable.ic_schedule, one.said) },
                    { s -> Switched(s, R.drawable.ic_event_repeat, "On", one.on) { routines.turn(one, it) } },
                )
                Text(one.why.ifEmpty { one.coming() + "." }, Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilledTonalButton(onClick = { routines.run(one) }, shapes = ButtonDefaults.shapes(), modifier = Modifier.weight(1f), enabled = eevee.hasRoutines && !one.running) { Text(if (one.running) "Working" else "Run now", maxLines = 1) }
                FilledTonalButton(onClick = { edit(one) }, shapes = ButtonDefaults.shapes(), modifier = Modifier.weight(1f), enabled = eevee.hasRoutines) { Text("Edit") }
                FilledTonalButton(onClick = { delete(one) }, shapes = ButtonDefaults.shapes(), modifier = Modifier.weight(1f), enabled = eevee.hasRoutines) { Text("Delete") }
            }
            if (one.runs.isNotEmpty()) Group("Results", *one.runs.take(10).mapIndexed { i, run -> @Composable { s: ListItemShapes ->
                SegmentedListItem(s, colors = rowColors()) {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterVertically) {
                            Text(listOf(Routine.ago(run.at), Routine.spent(run.cost)).filter { it.isNotEmpty() }.joinToString("   "), Modifier.weight(1f), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            if (run.how == Routine.Run.How.Done) TextButton(onClick = { eevee.talkAbout(one, run) }, shapes = ButtonDefaults.shapes(), enabled = eevee.hasRoutines) { Text("Ask about it") }
                        }
                        SelectionContainer { Text(run.line, color = when (run.how) { Routine.Run.How.Failed -> MaterialTheme.colorScheme.error; Routine.Run.How.Done -> Color.Unspecified; else -> MaterialTheme.colorScheme.onSurfaceVariant }) }
                        if (i == 0 && run.body.isNotBlank()) SelectionContainer { Words(run.body) }
                    }
                }
            } }.toTypedArray())
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun <T> Picked(shapes: ListItemShapes, icon: Int, title: String, now: T, all: List<Pair<T, String>>, pick: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Entry(shapes, icon, title, all.firstOrNull { it.first == now }?.second.orEmpty()) { open = true }
        DropdownMenu(open, { open = false }, shape = MaterialTheme.shapes.large) { for ((value, name) in all) DropdownMenuItem({ Text(name) }, { pick(value); open = false }, trailingIcon = if (value == now) { { Icon(painterResource(R.drawable.ic_check), null) } } else null) }
    }
}

private object FromToday : SelectableDates {
    private val first get() = LocalDate.now().atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    override fun isSelectableDate(utcTimeMillis: Long) = utcTimeMillis >= first
    override fun isSelectableYear(year: Int) = year >= LocalDate.now().year
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Editor(eevee: Eevee, first: Routine, back: () -> Unit) {
    val routines = eevee.routines
    var one by remember { mutableStateOf(first) }
    var clock by remember { mutableStateOf(false) }
    var calendar by remember { mutableStateOf(false) }
    Scaffold(topBar = { Bar(if (one.id.isEmpty()) "New routine" else "Change routine", back) { TextButton(onClick = { routines.save(one) }, shapes = ButtonDefaults.shapes(), enabled = one.ready && eevee.hasRoutines && !routines.saving) { Text(if (routines.saving) "Saving" else "Save") } } }) { inside ->
        Column(Modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(inside).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(24.dp)) {
            OutlinedTextField(one.what, { one = one.copy(what = it) }, Modifier.fillMaxWidth(), label = { Text("What should Eevee do?") }, placeholder = { Text("Tell me what’s on my calendar and who emailed me") }, minLines = 3, shape = MaterialTheme.shapes.large)
            OutlinedTextField(one.name, { one = one.copy(name = it) }, Modifier.fillMaxWidth(), label = { Text("Name") }, singleLine = true, shape = MaterialTheme.shapes.large)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Heading("When")
                val rows = buildList<@Composable (ListItemShapes) -> Unit> {
                    add { s -> Picked(s, R.drawable.ic_repeat, "Repeat", one.kind, Routine.Kind.entries.map { it to it.title }) { one = one.copy(kind = it) } }
                    if (one.kind == Routine.Kind.Month) add { s -> Picked(s, R.drawable.ic_calendar_month, "Day", one.date, (1..31).map { it to if (it == 31) "The last day" else "$it" }) { one = one.copy(date = it) } }
                    if (one.kind == Routine.Kind.Hours) add { s -> Picked(s, R.drawable.ic_history, "How far apart", one.every, listOf(1, 2, 3, 4, 6, 8, 12).map { it to if (it == 1) "1 hour" else "$it hours" }) { one = one.copy(every = it) } }
                    if (one.kind == Routine.Kind.Once) add { s -> Entry(s, R.drawable.ic_calendar_month, "Day", one.day.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.FULL))) { calendar = true } }
                    add { s -> Entry(s, R.drawable.ic_schedule, if (one.kind == Routine.Kind.Hours) "From" else "Time", one.time.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))) { clock = true } }
                }
                Listed(*rows.toTypedArray())
                AnimatedVisibility(one.kind == Routine.Kind.Chosen) {
                    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(4.dp)) {
                        Routine.letters.forEachIndexed { d, letter ->
                            ToggleButton(d in one.days, { on -> one = one.copy(days = if (on) one.days + d else one.days - d) }, Modifier.weight(1f).semantics { contentDescription = Routine.words[d] }, contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) { Text(letter) }
                        }
                    }
                }
            }
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Listed({ s -> Switched(s, R.drawable.ic_volume_up, "Say it on the Mac", one.aloud) { one = one.copy(aloud = it) } })
                Text("When you’re at the Mac and not in a call.", Modifier.padding(horizontal = 16.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            routines.problem?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        }
    }
    if (clock) {
        val state = rememberTimePickerState(one.time.hour, one.time.minute, android.text.format.DateFormat.is24HourFormat(LocalContext.current))
        AlertDialog(
            onDismissRequest = { clock = false }, text = { Box(Modifier.fillMaxWidth(), Alignment.Center) { TimePicker(state) } },
            confirmButton = { TextButton(onClick = { one = one.copy(time = LocalTime.of(state.hour, state.minute)); clock = false }, shapes = ButtonDefaults.shapes()) { Text("OK") } },
            dismissButton = { TextButton(onClick = { clock = false }, shapes = ButtonDefaults.shapes()) { Text("Cancel") } },
        )
    }
    if (calendar) {
        val state = rememberDatePickerState(one.day.atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli(), selectableDates = FromToday)
        DatePickerDialog(
            { calendar = false }, { TextButton(onClick = { state.selectedDateMillis?.let { one = one.copy(day = Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate()) }; calendar = false }, shapes = ButtonDefaults.shapes()) { Text("OK") } },
            dismissButton = { TextButton(onClick = { calendar = false }, shapes = ButtonDefaults.shapes()) { Text("Cancel") } },
        ) { DatePicker(state) }
    }
}
