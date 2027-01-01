package com.eevee.android.core

import java.time.LocalDate
import org.json.JSONObject

data class Spending(private val rows: List<Row>, private val models: Map<String, String>, private val work: List<String>) {
    data class Row(val day: String, val work: String, val model: String, val cost: Double)
    data class Total(val name: String, val cost: Double)
    enum class Range(val days: Int, val title: String, val caption: String) { Today(1, "Today", "Today"), Week(7, "7 days", "Last 7 days"), Month(30, "30 days", "Last 30 days") }

    fun cost(days: Collection<String>) = rows.filter { it.day in days }.sumOf { it.cost }
    fun byWork(days: Set<String>) = (work + rows.map { it.work }).distinct().map { w -> Total(w, rows.filter { it.work == w && it.day in days }.sumOf { it.cost }) }.filter { it.cost > 0 }.sortedByDescending { it.cost }
    fun byModel(days: Set<String>) = rows.filter { it.day in days }.groupBy { it.model }.map { (m, all) -> Total(models[m]?.ifEmpty { null } ?: m, all.sumOf { it.cost }) }.filter { it.cost > 0 }.sortedByDescending { it.cost }

    companion object {
        fun of(e: JSONObject) = Spending(
            e.objects("rows").map { Row(it.text("day"), it.text("work"), it.text("model"), it.optDouble("cost", 0.0).takeIf(Double::isFinite) ?: 0.0) },
            e.objects("models").associate { it.text("id") to it.text("name") }, e.texts("work"),
        )

        fun days(count: Int, today: LocalDate = LocalDate.now()) = (count - 1 downTo 0).map { today.minusDays(it.toLong()).toString() }
        fun axis(cost: Double): String = if (cost == 0.0) "$0" else if (cost >= 10) "$%.0f".format(cost) else "$%.2f".format(cost)
        fun dollars(cost: Double): String = if (cost > 0 && cost < 0.01) "under 1¢" else "$%.2f".format(cost)
    }
}
