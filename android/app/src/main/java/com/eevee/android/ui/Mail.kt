package com.eevee.android.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButtonDefaults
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
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Eevee
import com.eevee.android.core.Letter
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import kotlinx.coroutines.delay

fun whenSent(at: Instant?, today: LocalDate = LocalDate.now(), zone: ZoneId = ZoneId.systemDefault()): String {
    val then = at?.atZone(zone) ?: return ""
    return when (then.toLocalDate()) {
        today -> then.format(DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT))
        today.minusDays(1) -> "Yesterday"
        else -> then.format(DateTimeFormatter.ofPattern(if (then.toLocalDate() > today.minusMonths(10)) "d MMM" else "d MMM yyyy"))
    }
}

@Composable
fun MailPage(eevee: Eevee, back: () -> Unit) {
    var open by rememberSaveable { mutableStateOf<String?>(null) }
    val pages = rememberSaveableStateHolder()
    Unseen()
    fun up() { if (open == null) back() else open = null }
    Stacked(open.orEmpty(), if (open == null) null else "", { if (it.isEmpty()) 0 else 1 }, ::up) { id ->
        pages.SaveableStateProvider(id.ifEmpty { "inbox" }) { if (id.isEmpty()) Inbox(eevee, ::up) { open = it } else LetterPage(eevee, id, ::up) }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Inbox(eevee: Eevee, back: () -> Unit, open: (String) -> Unit) {
    val mail = eevee.mail
    var query by rememberSaveable { mutableStateOf("") }
    var pulled by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(query, eevee.hasMail, eevee.ready) {
        if (query.isNotBlank()) delay(450)
        mail.find(query)
    }
    LaunchedEffect(mail.loading) { if (!mail.loading) pulled = false }
    Scaffold(topBar = { Bar("Mail", back) }) { inside ->
        Column(Modifier.padding(top = inside.calculateTopPadding())) {
            SearchField(query, "Search all your mail") { query = it }
            PullToRefreshBox(pulled && mail.loading, { pulled = true; mail.find(query) }, Modifier.fillMaxSize()) {
                val problem = mail.problem
                when {
                    mail.letters.isNotEmpty() -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, 8.dp, 16.dp, 16.dp + inside.calculateBottomPadding()), verticalArrangement = Arrangement.spacedBy(ListItemDefaults.SegmentedGap)) {
                        itemsIndexed(mail.letters, key = { _, l -> l.id }) { i, letter -> Line(letter, i, mail.letters.size) { open(letter.id) } }
                    }
                    !eevee.hasMail -> Blank(R.drawable.ic_mail, "Your Mac is away", "To read email without it, turn on Google for this phone in Eevee’s Settings on your Mac.")
                    problem != null -> Blank(R.drawable.ic_mail, "Mail isn’t ready", problem)
                    mail.loading -> Box(Modifier.fillMaxSize(), Alignment.Center) { LoadingIndicator() }
                    else -> Blank(R.drawable.ic_inbox, if (query.isBlank()) "No email" else "Nothing found", "")
                }
            }
        }
    }
}

@Composable
private fun Face(letter: Letter) = Box(Modifier.size(40.dp).background(MaterialTheme.colorScheme.primaryContainer, CircleShape), Alignment.Center) {
    val name = letter.from.ifEmpty { letter.address }.trim()
    Text(if (name.isEmpty()) "?" else String(Character.toChars(name.codePointAt(0))).uppercase(), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onPrimaryContainer)
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Line(letter: Letter, at: Int, of: Int, open: () -> Unit) {
    val weight = if (letter.unread) FontWeight.SemiBold else FontWeight.Normal
    SegmentedListItem(
        open, ListItemDefaults.segmentedShapes(at, of), Modifier.semantics { if (letter.unread) stateDescription = "Unread" }, leadingContent = { Face(letter) },
        supportingContent = {
            Column {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(letter.subject.ifBlank { "No subject" }, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurface, fontWeight = weight, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (letter.unread) Box(Modifier.size(8.dp).background(MaterialTheme.colorScheme.primary, CircleShape))
                }
                if (letter.text.isNotBlank()) Text(letter.text.replace('\n', ' '), maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        },
        colors = ListItemDefaults.segmentedColors(containerColor = MaterialTheme.colorScheme.surfaceContainer),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(letter.from.ifEmpty { letter.address }, Modifier.weight(1f).alignByBaseline(), fontWeight = weight, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(whenSent(letter.at), Modifier.alignByBaseline(), style = MaterialTheme.typography.labelMedium, color = if (letter.unread) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun LetterPage(eevee: Eevee, id: String, back: () -> Unit) {
    val mail = eevee.mail
    val full = mail.opened[id]
    val letter = full ?: mail.letters.firstOrNull { it.id == id }
    var words by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(id, eevee.hasMail, eevee.ready) { mail.open(id) }
    Scaffold(
        topBar = { Bar("", back) },
        bottomBar = {
            Surface(Modifier.imePadding().navigationBarsPadding().padding(horizontal = 16.dp, vertical = 8.dp).fillMaxWidth(), shape = RoundedCornerShape(28.dp), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                Row(Modifier.padding(end = 8.dp), verticalAlignment = Alignment.Bottom) {
                    TextField(
                        words, { words = it }, Modifier.weight(1f), placeholder = { Text("Tell Eevee what to answer") }, maxLines = 5,
                        colors = TextFieldDefaults.colors(focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent, focusedContainerColor = Color.Transparent, unfocusedContainerColor = Color.Transparent),
                    )
                    FilledIconButton(onClick = { letter?.let { eevee.answer(it, words) }; words = "" }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.padding(bottom = 4.dp), enabled = words.isNotBlank() && letter != null && eevee.canType) { Icon(painterResource(R.drawable.ic_arrow_upward), "Write the answer") }
                }
            }
        },
    ) { inside ->
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(inside).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(20.dp)) {
            if (letter == null) { Text("This email isn’t here any more."); return@Column }
            Text(letter.subject.ifBlank { "No subject" }, style = MaterialTheme.typography.headlineSmall)
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Face(letter)
                Column(Modifier.weight(1f)) {
                    Text(letter.from.ifEmpty { letter.address }, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (letter.from.isNotEmpty()) Text(letter.address, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Text(whenSent(letter.at), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (letter.text.isNotBlank()) SelectionContainer { Text(letter.text, style = MaterialTheme.typography.bodyLarge) }
            val failed = mail.failed[id]
            when {
                full != null -> if (full.text.isBlank()) Text("This email has no words in it. It may only hold a picture or a file.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                failed != null -> Text(failed, color = MaterialTheme.colorScheme.error)
                !eevee.hasMail -> Text("Your Mac has to be awake to open the whole email.", color = MaterialTheme.colorScheme.onSurfaceVariant)
                else -> Box(Modifier.fillMaxWidth().padding(top = 24.dp), Alignment.Center) { LoadingIndicator() }
            }
        }
    }
}
