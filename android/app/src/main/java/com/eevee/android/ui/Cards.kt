package com.eevee.android.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearWavyProgressIndicator
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.height
import android.view.ContextThemeWrapper
import androidx.compose.runtime.key
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import com.eevee.android.R
import com.eevee.android.core.Card as Shown
import com.eevee.android.alone.Own
import com.eevee.android.core.Eevee
import com.eevee.android.core.Item
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun CardView(eevee: Eevee, card: Shown, modifier: Modifier = Modifier) {
    Card(modifier.fillMaxWidth(), shape = MaterialTheme.shapes.extraLarge, colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)) {
        when (val c = card.content) {
            is Shown.Approval -> {
                val drawn = c.fields + eevee.edits[card.id].orEmpty()
                Approval(c, eevee.ready || card.id.startsWith(Own.MINE), drawn, { field, text -> eevee.edit(card.id, field, text) }, { eevee.approve(card, drawn) }) { eevee.reject(card) }
            }
            is Shown.Work -> Framed(if (c.status == "failed") R.drawable.ic_error else R.drawable.ic_description, c.title) {
                if (c.status == "working") {
                    LinearWavyProgressIndicator(Modifier.fillMaxWidth())
                    Text(c.step.ifBlank { "Working on it" }, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    for (name in c.helpers) if (name.isNotBlank()) Text(name, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    FilledTonalButton(onClick = { eevee.stopWork(card) }, shapes = ButtonDefaults.shapes()) { Text("Stop") }
                } else {
                    if (c.summary.isNotBlank()) SelectionContainer { Text(inlined(c.summary)) }
                    More(c.body)
                    if (c.cost >= 0.005) Text("Cost \$%.2f".format(c.cost), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            is Shown.Web -> Framed(R.drawable.ic_language, c.goal.ifBlank { c.site }) {
                if (c.status == "working") LinearWavyProgressIndicator(Modifier.fillMaxWidth())
                Text(c.turn.ifBlank { c.step.ifBlank { c.steps.lastOrNull() ?: c.site } }, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (c.status == "working" && ("shell" in eevee.given || eevee.own?.alone?.browser != null)) {
                    LaunchedEffect(Unit) { while (true) { eevee.lookAtBrowser(); delay(1_200) } }
                    val seen = remember(eevee.glimpse) { eevee.glimpse?.let { BitmapFactory.decodeByteArray(it, 0, it.size)?.asImageBitmap() } }
                    if (seen != null) Image(seen, "What Eevee sees", Modifier.fillMaxWidth().aspectRatio((seen.width.toFloat() / seen.height).coerceIn(0.6f, 2.4f)).clip(MaterialTheme.shapes.medium), contentScale = ContentScale.Crop)
                }
                if (c.turn.isNotBlank() && eevee.handedOver == null) Text("Do this part on your Mac.", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                if (c.status == "working") FilledTonalButton(onClick = eevee::stopBrowsing, shapes = ButtonDefaults.shapes()) { Text("Stop") }
            }
            is Shown.Music -> Music(eevee, c)
            is Shown.Letters -> Framed(R.drawable.ic_mail, "Inbox") {
                for (one in c.all.take(8)) Column {
                    Text(one.from, style = if (one.unread) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(one.subject, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyMedium)
                }
            }
            is Shown.Mail -> Framed(R.drawable.ic_mail, c.letter.subject.ifBlank { "No subject" }) {
                Text("${c.letter.from}  ${c.letter.address}".trim(), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                SelectionContainer { Text(c.letter.text, maxLines = 24, overflow = TextOverflow.Ellipsis) }
            }
            is Shown.Results -> Results(eevee, c)
            is Shown.Note -> Row(Modifier.padding(18.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                Icon(painterResource(R.drawable.ic_info), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(c.text)
            }
            is Shown.Shown -> ShownCard(c.title, c.blocks) { eevee.type(it, tapped = true) }
            is Shown.Widget -> Column(Modifier.padding(top = 14.dp)) {
                if (c.title.isNotBlank()) Text(c.title, Modifier.padding(horizontal = 18.dp), style = MaterialTheme.typography.titleMedium)
                if (c.html.isEmpty()) Row(Modifier.padding(18.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) { LoadingIndicator(Modifier.size(32.dp)); Text("Making it", color = MaterialTheme.colorScheme.onSurfaceVariant) }
                else if (!Sealed.works) Text("Update Android System WebView to see this one here.", Modifier.padding(18.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                else if (eevee.handedOver == null) Played(c.html, c.busy, { eevee.added = it }) { eevee.broke(card.id, it) }
            }
        }
    }
}

@Composable
private fun Played(html: String, busy: Boolean, ask: (String) -> Unit, broke: (String) -> Unit) {
    var tall by rememberSaveable { mutableIntStateOf(160) }
    val asks by rememberUpdatedState(ask)
    val breaks by rememberUpdatedState(broke)
    val dark = MaterialTheme.colorScheme.surface.luminance() < 0.5f
    key(dark) { AndroidView({ SealedWeb(ContextThemeWrapper(it, if (dark) android.R.style.Theme_Material else android.R.style.Theme_Material_Light), { h -> tall = h }, { t -> asks(t) }) { e -> breaks(e) } }, Modifier.fillMaxWidth().height(tall.dp).alpha(if (busy) 0.4f else 1f), onRelease = SealedWeb::end) { it.show(html) } }
}

@Composable
private fun Framed(icon: Int, title: String, content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().animateContentSize(MaterialTheme.motionScheme.defaultSpatialSpec()).padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(painterResource(icon), null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(title, style = MaterialTheme.typography.titleMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
        }
        content()
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun More(body: String) {
    var open by remember { mutableStateOf(false) }
    if (body.isBlank()) return
    if (open) SelectionContainer { Words(body) } else TextButton(onClick = { open = true }, shapes = ButtonDefaults.shapes()) { Text("Read it all") }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Results(eevee: Eevee, c: Shown.Results) {
    val icon = when (c.kind) { Shown.Results.Kind.Web -> R.drawable.ic_language; Shown.Results.Kind.GitHub -> R.drawable.ic_code; Shown.Results.Kind.Songs -> R.drawable.ic_music_note; Shown.Results.Kind.Files -> R.drawable.ic_folder }
    Column {
        Framed(icon, c.title) {
            if (c.busy) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) { LoadingIndicator(Modifier.size(32.dp)); Text("Searching", color = MaterialTheme.colorScheme.onSurfaceVariant) }
            if (c.text.isNotBlank()) SelectionContainer { Words(c.text) }
        }
        for (one in c.items.take(8)) if (one.play != null) Playable(one) { eevee.play(one.play) } else if (one.file != null) Linked(one, icon, null) { eevee.look(one.file) } else Linked(one, icon, one.link)
        if (c.items.isNotEmpty()) Spacer(Modifier.padding(4.dp))
    }
}

@Composable
private fun Playable(one: Item, play: () -> Unit) {
    Row(Modifier.fillMaxWidth().press(play).padding(horizontal = 18.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        AsyncImage(one.picture, null, Modifier.size(48.dp).clip(MaterialTheme.shapes.small), contentScale = ContentScale.Crop)
        Column(Modifier.weight(1f)) {
            Text(one.title, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(one.detail, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Icon(painterResource(R.drawable.ic_play_arrow_fill1), "Play ${one.title}", tint = MaterialTheme.colorScheme.primary)
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Music(eevee: Eevee, c: Shown.Music) {
    val t = eevee.track ?: c.track
    Column(Modifier.padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Surface(Modifier.size(72.dp), shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerHighest) { AsyncImage(t.artwork, null, contentScale = ContentScale.Crop) }
            Column(Modifier.weight(1f)) {
                Text(t.title, style = MaterialTheme.typography.titleLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(t.artist, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (t.duration > 0) {
            var now by remember(t) { mutableStateOf(t.position) }
            LaunchedEffect(t) { while (t.playing) { now = t.position + (System.currentTimeMillis() - t.at) / 1000.0; delay(500) } }
            LinearWavyProgressIndicator({ (now / t.duration).toFloat().coerceIn(0f, 1f) }, Modifier.fillMaxWidth(), amplitude = { if (t.playing) 1f else 0f })
        }
        Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
            IconButton(onClick = { eevee.music("previous") }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_skip_previous_fill1), "Previous") }
            FilledIconButton(onClick = { eevee.music("toggle") }, shapes = IconButtonDefaults.shapes(), modifier = Modifier.size(IconButtonDefaults.mediumContainerSize(IconButtonDefaults.IconButtonWidthOption.Wide))) {
                Icon(painterResource(if (t.playing) R.drawable.ic_pause_fill1 else R.drawable.ic_play_arrow_fill1), if (t.playing) "Pause" else "Play")
            }
            IconButton(onClick = { eevee.music("next") }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_skip_next_fill1), "Next") }
        }
    }
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun Approval(c: Shown.Approval, ready: Boolean, fields: Map<String, String>, edit: (String, String) -> Unit, approve: () -> Unit, cancel: () -> Unit) {
    val open = c.status == "waiting"
    fun now(key: String) = fields[key].orEmpty()

    @Composable
    fun field(name: String, key: String, code: Boolean = false) = OutlinedTextField(
        now(key), { edit(key, it) }, Modifier.fillMaxWidth(), readOnly = !open, label = { Text(name) }, shape = MaterialTheme.shapes.medium,
        textStyle = if (code) MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace) else MaterialTheme.typography.bodyLarge,
    )

    @Composable
    fun shown(text: String) = Surface(Modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.surfaceContainerHighest, shape = MaterialTheme.shapes.medium) { SelectionContainer { Text(text, Modifier.padding(14.dp), style = MaterialTheme.typography.bodyMedium) } }

    @Composable
    fun quiet(text: String) = Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)

    val icon = when {
        c.status == "done" -> R.drawable.ic_check
        c.status == "failed" -> R.drawable.ic_error
        else -> when (c.verb) { "send" -> R.drawable.ic_mail; "event", "change_event", "delete_event" -> R.drawable.ic_calendar_month; "message", "unsend" -> R.drawable.ic_chat_bubble; "control", "press" -> R.drawable.ic_desktop_mac; "tool" -> R.drawable.ic_shield; else -> R.drawable.ic_terminal }
    }
    Framed(icon, titled(c)) {
        when (c.verb) {
            "send" -> {
                field("To", "to")
                if (now("cc").isNotEmpty()) field("Cc", "cc")
                if (now("bcc").isNotEmpty()) field("Bcc", "bcc")
                field("Subject", "subject")
                field("Message", "body")
                for (file in now("attached").lines()) if (file.isNotBlank()) quiet("Attached: ${file.substringAfterLast('/')}")
            }
            "event", "change_event" -> {
                field("Name", "title")
                field("Starts", "start")
                if ("end" in c.fields) field("Ends", "end") else if (now("minutes").isNotEmpty()) field("Minutes", "minutes")
                if (!c.fields["where"].isNullOrEmpty()) field("Where", "where")
                if (!c.fields["guests"].isNullOrEmpty()) { field("Guests", "guests"); quiet("Each guest gets an email from Google.") }
                if (!c.fields["removes"].isNullOrEmpty()) quiet("Takes off: ${now("removes")}")
            }
            "delete_event" -> { shown(now("what")); if (!c.fields["guests"].isNullOrEmpty()) quiet("Google tells the guests it’s cancelled.") }
            "message" -> { quiet("To ${now("to")}"); field("Message", "text") }
            "unsend" -> { quiet("To ${now("to")}, ${now("at")}"); shown(now("text")) }
            "control" -> { Text(now("what")); quiet("It asks again before anything is sent, bought or deleted.") }
            "tool" -> { Text(now("action"), style = MaterialTheme.typography.titleSmall); if (now("details").isNotEmpty()) shown(now("details")) }
            "press" -> { if (now("label").length > 60 && now("app").isNotEmpty()) quiet("In ${now("app")}"); if (now("text").isNotEmpty()) shown(now("text")) }
            else -> { if (now("what").isNotEmpty()) Text(now("what")); field("Command", "command", code = true) }
        }
        if (c.note.isNotEmpty()) SelectionContainer { Text(c.note, maxLines = if (open) Int.MAX_VALUE else 14, overflow = TextOverflow.Ellipsis, color = if (open || c.status == "failed") MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium.copy(fontFamily = if (c.verb == "run" && !open) FontFamily.Monospace else MaterialTheme.typography.bodyMedium.fontFamily)) }
        if (c.status == "acting") LinearWavyProgressIndicator(Modifier.fillMaxWidth())
        if (open) {
            if (!ready) quiet("Your Mac has to be awake to do this.")
            Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(10.dp, Alignment.End)) {
                TextButton(onClick = cancel, shapes = ButtonDefaults.shapes(), enabled = ready) { Text("Cancel") }
                Button(onClick = approve, shapes = ButtonDefaults.shapes(), enabled = ready) { Text(YES[c.verb] ?: "Run") }
            }
        }
    }
}

private val YES = mapOf("send" to "Send", "event" to "Add", "change_event" to "Change", "delete_event" to "Delete", "message" to "Send", "unsend" to "Unsend", "control" to "Allow", "tool" to "Allow", "press" to "Press it")

fun titled(c: Shown.Approval): String {
    val on = c.fields["on"]
    val app = c.fields["app"]
    return when (c.status) {
        "waiting" -> when (c.verb) {
            "send" -> "Send this email?"
            "event" -> "Add this to your calendar?"
            "change_event" -> "Change this event?"
            "delete_event" -> if ("\n" in c.fields["what"].orEmpty()) "Delete these events?" else "Delete this event?"
            "message" -> "Send this on ${on ?: "WhatsApp"}?"
            "unsend" -> "Unsend this on ${on ?: "WhatsApp"}?"
            "control" -> "Let Eevee use ${app ?: "this app"} on your Mac?"
            "press" -> "Press ${c.fields["label"] ?: "this"} in ${app ?: "the app"}?"
            "tool" -> if (app == "Eevee") "Do this?" else "Let Eevee do this in ${app ?: "this service"}?"
            else -> "Run this on ${on ?: "your Mac"}?"
        }
        "acting" -> if (c.verb == "send" || c.verb == "message") "Sending" else "Working"
        "done" -> when (c.verb) { "send" -> "Email sent"; "event" -> "Added to your calendar"; "change_event" -> "Event changed"; "delete_event" -> "Deleted from your calendar"; "message" -> "Message sent"; "unsend" -> "Message unsent"; else -> "Done" }
        else -> "It didn’t work"
    }
}
