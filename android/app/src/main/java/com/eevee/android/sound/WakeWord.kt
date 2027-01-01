package com.eevee.android.sound

object WakeWord {
    enum class Call { No, Maybe, Yes }

    private val NAMES = setOf("eevee", "evie", "evee", "evy", "evvie", "yvie")
    private val NEAR = setOf("ivy", "evi", "eve", "ev", "eva", "evey", "eevi", "tv", "ee", "heavy", "evil", "v")
    private val OPENERS = setOf("hey", "hi", "ok", "okay", "hello", "and", "so", "yeah", "no", "yes", "um", "uh", "oh")
    private val ORDERS = setOf("play", "pause", "close", "open", "quit", "show", "send", "call", "search", "find", "turn", "switch", "remind", "remember", "write", "message", "reply", "unlock", "lock", "set", "add", "start", "resume", "skip")
    private val CLIPPED = setOf("ev", "av", "iv", "pv", "ive")
    private val GREETINGS = setOf("hey", "hi", "ok", "okay", "hello")
    private val COMMANDS = (
        "play pause stop close open quit check show tell send call search find what whats who when where how why can could would will please do did does is are turn set switch switched change read " +
            "write message reply unsend remind remember start resume next skip circle point draw look take give get put add make unlock lock let"
        ).split(' ').toSet()
    private val GAP = Regex("[^\\p{L}]+")

    fun hears(text: String): Call {
        val words = text.lowercase().split(GAP).filter { it.isNotEmpty() }
        var doubtful = false
        for (i in words.indices) {
            val two = if (i + 1 < words.size) words[i] + words[i + 1] else ""
            val long = if (words[i] in NAMES) 1 else if (two in setOf("eevee", "evee", "ev") && words[i] in setOf("ee", "e")) 2 else continue
            val before = words.take(i)
            val after = words.drop(i + long)
            if (before.size <= 2 && (after.isEmpty() || before.all { it in OPENERS }) || (after.firstOrNull() ?: before.firstOrNull())?.let { it in COMMANDS } != false) return Call.Yes
            doubtful = true
        }
        if (doubtful || words.size > 1 && words[0] == "hey" && words[1] in ORDERS) return Call.Maybe
        if (words.zipWithNext().any { (first, second) -> first in GREETINGS && second in NEAR }) return Call.Maybe
        val rest = words.dropWhile { it in GREETINGS }
        return if ((1..2).any { rest.size > it && rest.take(it).joinToString("") in CLIPPED && rest[it] in COMMANDS }) Call.Maybe else Call.No
    }

    fun judge(guesses: List<String>): Call {
        val first = guesses.firstOrNull()?.let(::hears) ?: Call.No
        return if (first == Call.Yes) Call.Yes else if (guesses.any { hears(it) != Call.No }) Call.Maybe else Call.No
    }
}
