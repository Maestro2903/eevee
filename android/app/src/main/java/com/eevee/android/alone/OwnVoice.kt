package com.eevee.android.alone

class OwnVoice(private val now: () -> Double = ::nowSecs) {
    class Word(val word: String, val at: Int)

    private var said = listOf<String>()
    private var first: Double? = null

    fun says(text: String) {
        said = (said + words(plain(text)).map { it.word }).takeLast(110)
        if (first == null) first = now()
    }

    fun theirs(text: String, speaking: Boolean, since: Double): String {
        val rest = without(text, speaking, since)
        val words = words(rest).map { it.word }
        val start = words.firstOrNull()
        if (!speaking || start == null || words.joinToString(" ") in ALWAYS || start in QUICK || start in NAMES) return rest
        val settling = first?.let { now() - it < SETTLING } ?: false
        return if (words.size < if (settling) 3 else 2) "" else rest
    }

    fun without(text: String, speaking: Boolean, since: Double): String {
        if (said.isEmpty() || !speaking && since > AFTER) return text
        val plain = plain(text)
        val found = words(plain)
        val heard = found.map { it.word }
        if (heard.isEmpty() || heard.joinToString(" ") in ALWAYS || heard.size == 1 && heard[0] in QUICK && heard[0] !in said.takeLast(12)) return text
        if (answers(heard, speaking)) return text
        val ended = since <= TAIL
        val window = if (speaking || ended) said else said.takeLast(24)
        var own = if (speaking || ended || heard.size > 4) own(heard, window, speaking) else 0
        if (own < heard.size && heard.last() !in QUICK && (speaking || ended) && soundsLike(heard.drop(own), window, speaking)) own = heard.size
        if (own == 0) return text
        if (own == heard.size) return ""
        return if (heard.size - own == 1 && heard.last() !in QUICK) "" else plain.substring(found[own].at)
    }

    private fun answers(heard: List<String>, speaking: Boolean) = heard[0] in ANSWERS && heard[0] !in said.takeLast(40) && (heard.size > 2 || !speaking)

    private fun own(heard: List<String>, said: List<String>, speaking: Boolean): Int {
        var most = 0
        for (start in said.indices) {
            if (heard.take(3).none { same(it, said[start]) }) continue
            var at = start
            var matched = 0
            var missed = 0
            var last = start
            for ((i, word) in heard.withIndex()) {
                val k = i + 1
                val near = (at until minOf(at + 4, said.size)).firstOrNull { same(word, said[it]) && (speaking || heard.size > 4 || !word.startsWith("#") || word == said[it]) }
                if (near != null) {
                    at = near + 1
                    last = near
                    matched += 1
                    missed = 0
                } else {
                    missed += 1
                    if (missed > 3) break
                }
                if (k <= most || missed > 0 && !(k == heard.size && missed == 1 && k > 2 && word !in QUICK)) continue
                val needs = if (speaking) (if (k < 3) k.toDouble() else if (k < 5) k - 1.0 else 0.6 * k) else if (k < 5) k.toDouble() else 0.75 * k
                if (matched >= needs && (k == heard.size || k >= 3) && (speaking || k > 4 || last - start < k && last >= said.size - 2)) most = k
            }
        }
        return most
    }

    private fun soundsLike(heard: List<String>, said: List<String>, speaking: Boolean): Boolean {
        val words = heard.filter { !it.startsWith("#") }
        val whole = words.joinToString("")
        val known = said.filter { !it.startsWith("#") }
        if (heard.size <= 1 || whole.length <= 8) return false
        for (size in maxOf(1, words.size - 2)..words.size + 2) {
            val last = maxOf(0, known.size - size)
            for (start in if (speaking) 0..last else last..last) {
                val part = known.subList(start, minOf(start + size, known.size)).joinToString("")
                if (Math.abs(part.length - whole.length) < 0.3 * whole.length && alike(whole, part) > 0.82) return true
            }
        }
        return false
    }

    companion object {
        const val AFTER = 2.5
        const val TAIL = 1.1
        const val SETTLING = 3.0
        private val ALWAYS = setOf("stop", "stop it", "cancel", "never mind", "wait", "leave it", "forget it")
        private val QUICK = setOf("no", "nope", "wait", "stop", "hey", "what", "why", "louder", "quieter", "pause", "next", "skip")
        private val NAMES = setOf("eevee", "evie", "evee", "evy")
        private val SIGNS = listOf("%" to " percent ", "$" to " dollars ", "₹" to " rupees ", "€" to " euros ", "£" to " pounds ", "&" to " and ", "+" to " plus ")
        private val ANSWERS = setOf("yes", "yeah", "yep", "sure", "please", "no", "nope", "dont", "not", "never", "okay")
        private val SHORT = mapOf("its" to "it", "im" to "i", "youre" to "you", "youve" to "you", "theres" to "there", "thats" to "that", "whats" to "what", "ive" to "i", "ill" to "i", "gonna" to "going", "ok" to "okay", "am" to "", "pm" to "")
        private val STOPS = setOf("stop", "stop it", "never mind", "leave it", "wait", "enough", "be quiet", "quiet", "shut up", "stop talking")
        private val NUMBERS = buildMap {
            putAll(mapOf("hundred" to "00", "thousand" to "000", "million" to "000000", "lakh" to "00000", "crore" to "0000000", "point" to ""))
            "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen".split(" ").forEachIndexed { n, word -> if (word != "one") put(word, "$n") }
            "twenty thirty forty fifty sixty seventy eighty ninety".split(" ").forEachIndexed { n, word -> put(word, "${(n + 2) * 10}") }
        }
        private val MARKS = setOf(CharCategory.NON_SPACING_MARK, CharCategory.COMBINING_SPACING_MARK, CharCategory.ENCLOSING_MARK)

        private fun Char.isNumber() = category in setOf(CharCategory.DECIMAL_DIGIT_NUMBER, CharCategory.LETTER_NUMBER, CharCategory.OTHER_NUMBER)

        fun isStop(text: String): Boolean = words(text).map { it.word }.filter { it !in setOf("please", "now", "eevee", "evie", "okay", "hey", "that") }.joinToString(" ") in STOPS

        fun counts(text: String): Boolean = words(text).map { it.word }.let { w -> w.firstOrNull()?.let { it in QUICK || it in NAMES } == true || w.joinToString(" ") in ALWAYS }

        fun words(text: String): List<Word> {
            val out = mutableListOf<Word>()
            var from = -1
            fun end(to: Int) {
                if (from < 0) return
                val start = from
                from = -1
                var word = text.substring(start, to).lowercase().filter { it != '\'' && it != '’' }
                val digits = word.takeWhile { it.isNumber() }
                val n = NUMBERS[word]
                if (n != null) word = "#$n" else if (digits.isNotEmpty() && word.drop(digits.length) in setOf("", "am", "pm", "k")) word = "#$digits"
                word = SHORT[word] ?: word
                val last = out.lastOrNull()
                if (word.startsWith("#") && last != null && last.word.startsWith("#")) {
                    val new = word.drop(1)
                    val before = last.word
                    val few = before.dropLast(1).lastOrNull() ?: '0'
                    val tens = before.endsWith("0") && few in '2'..'9' && new.length == 1 && new != "0"
                    out[out.lastIndex] = Word(if (tens) before.dropLast(1) + new else if (new.isEmpty()) before else "$before.$new", last.at)
                } else if (word.isNotEmpty()) out += Word(word, start)
            }
            for ((i, c) in text.withIndex()) {
                if (c.isLetter() || c.isNumber() || from >= 0 && (c == '\'' || c == '’' || c.category in MARKS)) { if (from < 0) from = i } else end(i)
            }
            end(text.length)
            return out
        }

        private fun plain(text: String) = SIGNS.fold(text) { all, (sign, word) -> all.replace(sign, word) }

        fun alike(a: String, b: String): Double {
            if (a.isEmpty() || b.isEmpty()) return 0.0
            val row = IntArray(b.length + 1)
            for (x in a) {
                var corner = 0
                for (j in 1..b.length) {
                    val up = row[j]
                    row[j] = if (x == b[j - 1]) corner + 1 else maxOf(row[j], row[j - 1])
                    corner = up
                }
            }
            return 2.0 * row[b.length] / (a.length + b.length)
        }

        fun same(a: String, b: String): Boolean = a == b || a.startsWith("#") && b.startsWith("#") || minOf(a.length, b.length) > 3 && Math.abs(a.length - b.length) <= 3 && alike(a, b) >= 0.76
    }
}
