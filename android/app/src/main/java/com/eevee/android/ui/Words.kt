package com.eevee.android.ui

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.eevee.android.core.web

sealed interface Piece {
    data class Head(val text: String) : Piece
    data class Said(val text: String) : Piece
    data class Point(val mark: String, val text: String, val depth: Int) : Piece
    data class Quote(val text: String) : Piece
    data class Code(val text: String) : Piece
    data class Grid(val columns: List<String>, val rows: List<List<String>>) : Piece
    data object Line : Piece
}

private val HEAD = Regex("#{1,6}\\s+(.+)")
private val DOT = Regex("[-*•]\\s+(.+)")
private val NUMBER = Regex("(\\d{1,3})[.)]\\s+(.+)")
private val RULE = Regex("(-{3,}|\\*{3,}|_{3,})")
private fun isUnder(line: String) = '-' in line && line.all { it in " \t:|-" }

fun pieces(text: String): List<Piece> {
    val out = mutableListOf<Piece>()
    val said = mutableListOf<String>()
    fun close() { if (said.isNotEmpty()) { out += Piece.Said(said.joinToString("\n")); said.clear() } }
    fun cells(row: String) = row.trim().trim('|').split('|').map(String::trim)
    val lines = ArrayDeque(text.replace("\r\n", "\n").split("\n"))
    while (lines.isNotEmpty()) {
        val raw = lines.removeFirst()
        val line = raw.trim()
        val depth = (raw.takeWhile { it == ' ' || it == '\t' }.sumOf { if (it == '\t') 4L else 1L }.toInt() / 2).coerceAtMost(3)
        when {
            line.isEmpty() -> close()
            line.startsWith("```") -> {
                close()
                val code = mutableListOf<String>()
                while (lines.isNotEmpty() && !lines.first().trim().startsWith("```")) code += lines.removeFirst()
                if (lines.isNotEmpty()) lines.removeFirst()
                out += Piece.Code(code.joinToString("\n"))
            }
            line.startsWith("|") && lines.isNotEmpty() && isUnder(lines.first()) -> {
                close()
                lines.removeFirst()
                val columns = cells(line)
                val rows = mutableListOf<List<String>>()
                while (lines.isNotEmpty() && lines.first().trim().startsWith("|")) rows += cells(lines.removeFirst()).let { c -> List(columns.size) { c.getOrElse(it) { "" } } }
                out += Piece.Grid(columns, rows)
            }
            RULE.matches(line) -> { close(); out += Piece.Line }
            HEAD.matches(line) -> { close(); out += Piece.Head(HEAD.matchEntire(line)!!.groupValues[1]) }
            DOT.matches(line) -> { close(); out += Piece.Point("•", DOT.matchEntire(line)!!.groupValues[1], depth) }
            NUMBER.matches(line) -> { close(); NUMBER.matchEntire(line)!!.groupValues.let { out += Piece.Point("${it[1]}.", it[2], depth) } }
            line.startsWith(">") -> { close(); out += Piece.Quote(line.drop(1).trim()) }
            else -> said += line
        }
    }
    close()
    return out
}

private val MARK = Regex("`([^`\n]{1,2000}+)`|\\*\\*([^*\n]{1,2000}+)\\*\\*|(?<![\\w*])\\*([^*\n]{1,2000}+)\\*(?![\\w*])|(?<![\\w_])_([^_\n]{1,2000}+)_(?![\\w_])|!?\\[([^\\[\\]\n]{0,300}+)\\]\\(([^()\\s]{1,2000}+)\\)|<(https://[^<>\\s]{1,2000}+)>")

fun inline(text: String, link: TextLinkStyles, code: SpanStyle): AnnotatedString = buildAnnotatedString {
    var at = 0
    for (m in MARK.findAll(text)) {
        append(text.substring(at, m.range.first))
        at = m.range.last + 1
        val (mono, bold, lean, lean2, name, address, bare) = m.destructured
        when {
            mono.isNotEmpty() -> withStyle(code) { append(mono) }
            bold.isNotEmpty() -> withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(bold) }
            lean.isNotEmpty() || lean2.isNotEmpty() -> withStyle(SpanStyle(fontStyle = FontStyle.Italic)) { append(lean + lean2) }
            else -> {
                val there = web(address.ifEmpty { bare })
                val shown = name.ifEmpty { bare.ifEmpty { address }.removePrefix("https://") }
                if (there != null) withLink(LinkAnnotation.Url(there, link)) { append(shown) } else append(shown)
            }
        }
    }
    append(text.substring(at))
}

@Composable
fun inlined(text: String): AnnotatedString {
    val colors = MaterialTheme.colorScheme
    return remember(text, colors) {
        inline(text, TextLinkStyles(SpanStyle(color = colors.primary, textDecoration = TextDecoration.Underline)), SpanStyle(fontFamily = FontFamily.Monospace, background = colors.surfaceContainerHighest))
    }
}

@Composable
fun Words(text: String, modifier: Modifier = Modifier) {
    val all = remember(text) { pieces(text) }
    Column(modifier, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        for (one in all) when (one) {
            is Piece.Head -> Text(inlined(one.text), style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(top = 4.dp))
            is Piece.Said -> Text(inlined(one.text), style = MaterialTheme.typography.bodyLarge)
            is Piece.Point -> Row(Modifier.padding(start = (one.depth * 16).dp)) {
                Text(one.mark, Modifier.width(if (one.mark == "•") 16.dp else 26.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge)
                Text(inlined(one.text), style = MaterialTheme.typography.bodyLarge)
            }
            is Piece.Quote -> Text(inlined(one.text), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyLarge.copy(fontStyle = FontStyle.Italic))
            is Piece.Code -> Coded(one.text)
            is Piece.Grid -> Grid(one.columns, one.rows)
            Piece.Line -> HorizontalDivider()
        }
    }
}

@Composable
fun Coded(text: String) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainerHighest, shape = MaterialTheme.shapes.medium) {
        Text(text, Modifier.horizontalScroll(rememberScrollState()).padding(14.dp), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace))
    }
}
