package com.eevee.android.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonGroupDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.ListItemShapes
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedListItem
import androidx.compose.material3.Text
import androidx.compose.material3.ToggleButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.eevee.android.R
import com.eevee.android.core.Block
import com.eevee.android.core.Eevee
import com.eevee.android.core.Spending
import java.time.LocalDate
import java.time.format.DateTimeFormatter

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun UsagePage(eevee: Eevee, back: () -> Unit) {
    var range by rememberSaveable { mutableStateOf(Spending.Range.Week) }
    LaunchedEffect(eevee.ready) { eevee.askSpending() }
    Scaffold(topBar = { Bar("Usage", back) }) { inside ->
        val spent = eevee.spending
        if (spent == null) {
            Box(Modifier.fillMaxSize().padding(inside), Alignment.Center) { if (eevee.ready) LoadingIndicator() else Blank(R.drawable.ic_info, "Your Mac is away", "Usage is counted on your Mac, so it has to be awake.") }
            return@Scaffold
        }
        val days = Spending.days(range.days)
        val chosen = days.toSet()
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(inside).padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(24.dp)) {
            Card(Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.extraLarge, colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainer)) {
                Column(Modifier.padding(20.dp), Arrangement.spacedBy(16.dp)) {
                    Column {
                        Text(range.caption, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        Text(Spending.dollars(spent.cost(chosen)), style = MaterialTheme.typography.displaySmall)
                    }
                    if (range != Spending.Range.Today) Chart(Block.Chart("bar", " $", days.map { LocalDate.parse(it).format(DateTimeFormatter.ofPattern(if (range == Spending.Range.Week) "EEE" else "d MMM")) }, listOf(Block.Series("Dollars", days.map { spent.cost(listOf(it)) }))), key = false) { Spending.axis(it) }
                    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(ButtonGroupDefaults.ConnectedSpaceBetween)) {
                        Spending.Range.entries.forEachIndexed { i, one ->
                            ToggleButton(
                                range == one, { range = one }, Modifier.weight(1f).semantics { role = Role.RadioButton },
                                shapes = when (i) { 0 -> ButtonGroupDefaults.connectedLeadingButtonShapes(); 2 -> ButtonGroupDefaults.connectedTrailingButtonShapes(); else -> ButtonGroupDefaults.connectedMiddleButtonShapes() },
                            ) { Text(one.title, maxLines = 1) }
                        }
                    }
                }
            }
            for ((name, all) in listOf("By activity" to spent.byWork(chosen), "By model" to spent.byModel(chosen))) if (all.isNotEmpty()) Group(name, *all.map { total -> @Composable { s: ListItemShapes ->
                SegmentedListItem(s, trailingContent = { Text(Spending.dollars(total.cost), style = MaterialTheme.typography.bodyLarge) }, colors = rowColors()) { Text(total.name) }
            } }.toTypedArray())
            Text("An estimate, at public prices.", Modifier.padding(horizontal = 4.dp), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
fun WaitingPage(eevee: Eevee, back: () -> Unit) = Scaffold(topBar = { Bar("Waiting for you", back) }) { inside ->
    val all = eevee.waiting
    if (all.isEmpty()) Box(Modifier.padding(inside)) { Blank(R.drawable.ic_check, "All done", "Emails, messages and commands wait here until you say yes.") }
    else LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(16.dp, 8.dp + inside.calculateTopPadding(), 16.dp, 16.dp + inside.calculateBottomPadding()), verticalArrangement = Arrangement.spacedBy(16.dp)) { items(all, key = { it.id }) { CardView(eevee, it) } }
}
