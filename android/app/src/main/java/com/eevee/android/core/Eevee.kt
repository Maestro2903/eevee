package com.eevee.android.core

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.eevee.android.alone.Own
import com.eevee.android.alone.Show
import com.eevee.android.core.Line.Status
import com.eevee.android.sound.Noise
import com.eevee.android.sound.Voice
import java.io.File
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject

class Eevee(
    private val scope: CoroutineScope,
    private val line: Line,
    val voice: Voice,
    private val patience: Duration = 12.seconds,
    private val keeps: (Pairing?) -> Boolean = { true },
    private val box: Box = object : Box { override var unsent: String? = null },
    private val clock: () -> Long = System::currentTimeMillis,
) {
    interface Box { var unsent: String? }


    enum class Felt { Asks, Done, Failed, Began, Ended, Sent }
    private enum class Session { None, Opening, Open }

    var pairing by mutableStateOf<Pairing?>(null); private set
    var link by mutableStateOf(Status.Off); private set
    var given by mutableStateOf<Set<String>>(emptySet()); private set
    var phase by mutableStateOf(Phase.Asleep); private set
    var talking by mutableStateOf(false); private set
    var muted by mutableStateOf(false); private set
    var here by mutableStateOf<Int?>(null); private set
    var page by mutableIntStateOf(0); private set
    var opening by mutableStateOf(false); private set
    var more by mutableStateOf(false); private set
    var chosen by mutableStateOf(Chosen()); private set
    val track get() = music.track
    var notice by mutableStateOf<String?>(null)
    val rows = mutableStateListOf<Row>()
    val cards = mutableStateMapOf<String, Card>()
    val talks = mutableStateListOf<Talk>()
    val found = mutableStateListOf<Talk>()
    val companies = mutableStateListOf<Company>()
    val attached = mutableStateListOf<Given>()
    var suggested by mutableStateOf<String?>(null)
    var used by mutableStateOf<Int?>(null); private set
    val edits = mutableStateMapOf<String, Map<String, String>>()
    val files = MacFiles(scope, { ready }, { "files" in given }, line::say)
    val shell = ShellLine(scope, line)
    val mail = Mail({ type, more -> if (ready) line.ask(type, *more) else own?.askMail(type, more.toMap()) }) { hasMail }
    val music = Music({ type, more -> line.ask(type, *more) }) { ready }
    val routines = Routines(scope, { type, more -> if (ready) line.ask(type, *more) else own?.askRoutines(type, more.toMap()) }) { hasRoutines }
    var spending by mutableStateOf<Spending?>(null); private set
    var checks: (String) -> Boolean = { it in GUARDED }
    var stays: () -> Boolean = { false }
    var aloud: () -> Boolean = { false }
    var onPhone: () -> Boolean = { false }
    var apps: suspend (JSONObject) -> JSONObject = { JSONObject().put("problem", "This phone can’t do that.") }
    var home by mutableIntStateOf(0); private set
    var closings by mutableIntStateOf(0); private set
    var onScreen: List<Pair<String, List<String>>> = emptyList()
    var goes by mutableStateOf<String?>(null)
    var added by mutableStateOf<String?>(null)
    var glimpse by mutableStateOf<ByteArray?>(null); private set
    var turn by mutableStateOf<Turn?>(null); private set
    private var looking = false
    val folders = mutableStateMapOf<String, List<MacFile>>()
    var showing by mutableStateOf<Showing?>(null)
    var confirm: suspend (String) -> Boolean = { false }
    var prove: suspend (String) -> Boolean? = { false }
        set(value) {
            field = value
            proof?.cancel()
            proof = null
        }
    var save: suspend (MacFile) -> Unit = { throw MacFiles.Problem("This phone couldn’t save it.") }
    private var filesOpened: Long? = null
    var forget: () -> Unit = {}
    var wanted by mutableStateOf<MacFile?>(null)
    val saving = mutableStateMapOf<MacFile, Deferred<String?>>()
    var fetch: suspend (MacFile, Boolean, (Float) -> Unit) -> (() -> Boolean) = { _, _, _ -> throw MacFiles.Problem("This phone couldn’t open it.") }
    var coming by mutableStateOf<MacFile?>(null); private set
    var part by mutableFloatStateOf(0f); private set
    var arrived by mutableStateOf<(() -> Boolean)?>(null)
    private var bringing: Job? = null
    private var proof: Deferred<Boolean>? = null
    private var copying = 0
    private var tired = false

    data class Turn(val id: String, val url: String)
    data class Showing(val all: List<MacFile>, val at: Int)

    private val _felt = MutableSharedFlow<Felt>(extraBufferCapacity = 8, onBufferOverflow = BufferOverflow.DROP_OLDEST)
    val felt: SharedFlow<Felt> = _felt

    val ready get() = link == Status.On
    val waiting get() = cards.values.filter { it.waits }.sortedBy { card -> rows.indexOfFirst { (it.what as? Row.Shows)?.card == card.id } }
    var own: Own? = null
    var hereOwn by mutableStateOf<String?>(null); private set
    var byItself by mutableStateOf(false); private set
    private var fromHere = false
    val alone get() = own?.isAlone == true
    val canTalk get() = ready || alone
    val hasMail get() = ready || own?.google != null
    val hasRoutines get() = ready || own?.hasRoutines == true
    val handedOver get() = turn?.url ?: own?.turn
    val canType get() = canTalk || own?.inCloud == true
    val inFront get() = leftAt == null
    val rests get() = leftAt != null && !talking && !busy && copying == 0
    val listed: List<Talk> get() = if (ready) talks else own?.listed?.ifEmpty { null } ?: talks
    val shelves: List<Company> get() = if (alone) own!!.companies else companies
    fun isHere(talk: Talk) = if (talk.kept) hereOwn?.replace("-", "")?.lowercase() == talk.uid else talk.id == here
    val busy get() = phase in setOf(Phase.Thinking, Phase.Working, Phase.Speaking)
    val thinksWith get() = (if (alone) own?.chosen else null) ?: if (newPage) chosen.onNewPage else chosen
    val newPage get() = here == null && hereOwn == null && rows.none { it.what is Row.Eevee || it.what is Row.Mine && it.sent == Row.Sent.Yes }

    private var session = Session.None
    @Volatile var reads = false; private set
    private var pen = false
    private var closing = 0
    private var starting: Job? = null
    private var eager: Job? = null
    private var wakes = ""
    private var woken = ""
    private var quits: Job? = null
    private var resting: Job? = null
    var wasGone = true
    private var liveMine: String? = null
    private var liveEevee: String? = null
    private var asked: Waiting? = null
    private var retrying: Row? = null
    private var tidying: Job? = null
    private var stale = emptySet<String>()
    private var leftAt: Long? = null
    @Volatile private var mine: String? = null
    private var older: Int? = null
    private var query = ""
    private var before = ArrayDeque<ByteArray>()
    private val waits = LinkedHashMap<String, Waiting>()
    private val reached = HashSet<String>()
    private var joining: Joining? = null

    private class Waiting(val text: String, val tapped: Boolean, val chat: Int?, val times: Int, val at: Long, var out: Boolean = false, var went: Boolean = false, var tries: Int = 0, val given: List<Given> = emptyList(), var there: List<String>? = null, var taking: Job? = null, val own: String? = null)
    private class Joining(val id: Int, val turns: Int, val known: Set<String>, val mine: Boolean)

    init {
        line.onWords = { scope.launch { told(it) } }
        line.onGiven = {
            scope.launch {
                given = it
                own?.given(it)
                if ("files" !in it) {
                    files.shut()
                    bringing?.cancel()
                    arrived = null
                    showing = null
                    wanted = null
                    folders.clear()
                }
            }
        }
        line.onPairing = { new ->
            val saved = synchronized(this) { mine == new.id && keeps(new) }
            if (saved) scope.launch { if (pairing?.id == new.id) pairing = new }
            saved
        }
        line.onStatus = { scope.launch { turned(it) } }
        line.onSound = { if (talking || reads) voice.play(it) }
        line.onFile = { scope.launch { files.came(it) } }
        line.onShell = { scope.launch { shell.came(it) } }
        voice.onMic = { scope.launch { mic(it) } }
        voice.onLost = { scope.launch { if (talking) stop() else if (reads) { reads = false; voice.stop() } } }
    }

    fun begin(kept: Pairing?, here: Boolean = true) {
        pairing = kept
        mine = kept?.id
        if (here) kept?.let(line::open) else leftAt = clock()
        runCatching { JSONArray(box.unsent.orEmpty()) }.getOrNull().objects().forEach {
            val items = it.objects("given").map(Given::of)
            val row = Row(Row.Mine(it.text("text"), items), it.text("id"), Row.Sent.Failed)
            if (row.id.isEmpty() || rows.any { r -> r.id == row.id }) return@forEach
            waits[row.id] = Waiting(it.text("text"), it.optBoolean("tapped"), it.whole("chat"), it.whole("times") ?: UNKNOWN, it.optLong("at"), went = true, given = items, own = it.text("own").ifEmpty { null })
            rows += row
        }
    }

    private fun pack() {
        val all = waits.map { (id, w) -> JSONObject().put("id", id).put("text", w.text).put("tapped", w.tapped).put("chat", w.chat).put("times", w.times).put("at", w.at).put("given", JSONArray(w.given.map { it.json })).put("own", w.own) }
        val now = if (all.isEmpty()) null else JSONArray(all).toString()
        if (now != box.unsent) box.unsent = now
    }

    fun pair(code: String): Boolean {
        val new = Pairing.of(code) ?: return false
        if (!synchronized(this) { keeps(new).also { if (it) mine = new.id } }) {
            notice = "This phone couldn’t keep the pairing. Restart it and try again."
            return true
        }
        pairing = new
        line.open(new)
        return true
    }

    fun unpair() {
        stop()
        line.close()
        own?.unpair()
        hereOwn = null
        pairing = null
        forget()
        saving.values.forEach { it.cancel() }
        bringing?.cancel()
        arrived = null
        wanted = null
        synchronized(this) { mine = null; keeps(null) }
        waits.values.forEach { it.taking?.cancel() }
        attached.clear()
        used = null
        rows.clear(); cards.clear(); talks.clear(); found.clear(); companies.clear(); waits.clear(); reached.clear(); edits.clear()
        here = null
        mail.clear(); music.clear(); routines.clear()
        glimpse = null
        turn = null
        spending = null
        given = emptySet()
        folders.clear()
        showing = null
        filesOpened = null
        asked = null
        retrying = null
        joining = null
        older = null
        more = false
        opening = false
        chosen = Chosen()
        pack()
    }

    fun came() {
        val away = leftAt?.let { clock() - it } ?: 0
        tired = false
        leftAt = null
        quits?.cancel()
        quits = null
        resting?.cancel()
        resting = null
        voice.deafen(false)
        if (away > NEW_AFTER && !talking && !busy && !newPage && waits.isEmpty() && attached.isEmpty() && cards.values.none { it.waits }) { if (pen && ready) newTalk() else freshPage() }
        pairing?.let {
            line.open(it)
            line.hurry()
        }
        own?.came()
    }

    fun left() {
        settled()
        pack()
        leftAt = clock()
        wasGone = true
        if (talking && stays()) return
        if (session == Session.None || !going) return stop()
        voice.deafen(true)
        quits = scope.launch {
            while (going) delay(200.milliseconds)
            quits = null
            stop()
        }
    }

    private val going get() = busy || voice.speaksFor > 0.05

    fun sleeps() {
        if (quits != null) stop()
        tired = copying > 0
        if (!talking && !tired) line.close()
    }

    suspend fun <T> working(what: suspend () -> T): T {
        copying += 1
        try { return what() } finally {
            copying -= 1
            if (copying == 0 && tired) scope.launch {
                delay(patience)
                if (copying == 0 && tired && leftAt != null) sleeps()
            }
        }
    }

    fun keep(file: MacFile): Deferred<String?> = saving.getOrPut(file) {
        scope.async(start = CoroutineStart.LAZY) {
            try {
                working { save(file) }
                null
            } catch (e: MacFiles.Problem) { e.message } finally { saving.remove(file) }
        }
    }.also { it.start() }

    fun download(file: MacFile) { scope.launch { kept(listOf(file)) } }

    private suspend fun kept(all: List<MacFile>): String? {
        val problem = all.map { keep(it) }.awaitAll().firstNotNullOfOrNull { it }
        notice = problem ?: if (all.size == 1) "“${all[0].name}” is in Downloads, in the folder Eevee." else "${all.size} files are in Downloads, in the folder Eevee."
        return problem
    }

    fun attach(all: List<suspend () -> Given?>) {
        scope.launch {
            for (bring in all) {
                if (attached.size >= Given.MOST) { notice = "Only the first ${Given.MOST} could be added."; break }
                val one = bring()
                if (one == null) notice = "That couldn’t be opened." else if (attached.size < Given.MOST) attached += one
            }
        }
    }

    fun shared(text: String, all: List<suspend () -> Given?>) {
        leavePages()
        if (text.isNotBlank()) added = text.trim().take(4000)
        attach(all)
    }

    fun online(network: Long?) = line.moved(network)

    private fun turned(now: Status) {
        val before = link
        link = now
        if (now == Status.On && before != Status.On) {
            here?.takeIf { opening }?.let(::fetch)
            waits.keys.toList().forEach { id -> if (rows.any { it.id == id && it.sent == Row.Sent.Going } && waits[id]?.out == false) deliver(id) }
            line.ask("models")
            routines.refresh()
            line.ask("plays", "here" to onPhone())
            tidy()
        }
        if (before == Status.On && now != Status.On) lost()
        own?.turned(now)
        if (eager != null && !unsettled) { settled(); talk() }
        if (alone) waits.filter { (id, w) -> !w.out && rows.any { it.id == id && it.sent == Row.Sent.Going } }.keys.toList().forEach(::deliver)
        else if (now == Status.Refused || now == Status.Offline || now == Status.Unreachable) waits.filter { !it.value.out }.keys.toList().forEach(::unsent)
    }

    private fun lost() {
        waits.filter { it.value.out }.keys.toList().forEach(::unsent)
        closing = 0
        files.lost()
        mail.lost(); music.lost(); routines.lost()
        turn = null
        joining = null
        tidying?.cancel()
        putBack()
        if (byItself) return
        if (talking) notice = "The connection to your Mac was lost."
        finished()
    }

    private fun tidy() {
        stale = cards.filter { (id, card) -> card.unfinished && !id.startsWith(Own.MINE) && !id.startsWith("cloud-") }.keys.toSet()
        tidying?.cancel()
        tidying = scope.launch {
            delay(3.seconds)
            stale.forEach(::remove)
            stale = emptySet()
        }
    }

    val away: String get() = own?.why ?: when (link) {
        Status.Offline -> "Your phone is offline."
        Status.Refused -> "Your Mac doesn’t know this phone any more. Pair it again in Settings."
        else -> "Your Mac isn’t answering. Wake it, and check that Eevee is open."
    }

    var dictating by mutableStateOf(false)
    val awaitsName get() = canTalk && !talking && !reads && !busy && !dictating && Noise.none && handedOver == null
    var quiets: () -> Unit = {}
    var quieted by mutableStateOf(0); private set
    fun hushName() {
        quiets()
        quieted += 1
    }

    fun called(how: String, last: List<ByteArray>): Boolean {
        if (!awaitsName) return false
        wakes = how
        talk(last)
        wakes = ""
        return talking
    }

    fun talk(last: List<ByteArray> = emptyList()) {
        if (talking) return
        if (!canTalk) {
            line.hurry()
            if (!unsettled) notice = away else if (eager == null) eager = scope.launch { delay(20.seconds); eager = null; notice = away }
            return
        }
        before.clear()
        before.addAll(last)
        hushName()
        if (!voice.start()) { notice = "Eevee couldn’t use the microphone. Another app may be using it."; return }
        talking = true
        muted = false
        _felt.tryEmit(Felt.Began)
        if (session == Session.None) open() else if (byItself) own?.alone?.listen()
    }

    private val unsettled get() = link == Status.Off || link == Status.Connecting
    private fun settled() { eager?.cancel(); eager = null }

    private fun open() {
        if (pen) {
            pen = false
            closing += 1
            line.say(JSONObject().put("voice", "close"))
        }
        session = Session.Opening
        phase = Phase.Listening
        byItself = alone
        val how = wakes
        woken = how
        if (byItself) {
            starting?.cancel()
            own!!.whenHere { here ->
                if (session == Session.Opening && byItself) if (here) { own!!.bringAlong(); own!!.alone.open(how) } else finished()
            }
            return
        }
        giveUpIfSilent { session == Session.Opening }
        line.say(JSONObject().put("voice", "open").put("talk", shows).apply { if (how.isNotEmpty()) put("called", how) })
    }

    private fun giveUpIfSilent(still: () -> Boolean) {
        starting?.cancel()
        starting = scope.launch {
            delay(patience)
            if (!still()) return@launch
            finished()
            silent()
        }
    }

    private fun silent() {
        notice = "Your Mac didn’t answer. Try again in a moment."
        line.again()
    }

    private fun mic(sound: ByteArray) {
        if (!talking || muted) return
        if (session == Session.Open) hear(sound) else {
            before += sound
            while (before.size > 300) before.removeFirst()
        }
    }

    private fun hear(sound: ByteArray) { if (byItself) own?.alone?.hear(sound) else line.hear(sound) }

    fun mute() { muted = !muted }

    fun stop() {
        settled()
        quits?.cancel()
        quits = null
        if (!talking && !reads && session == Session.None) return
        if (byItself) {
            byItself = false
            session = Session.None
            own?.alone?.shut()
        } else if (session != Session.None) {
            closing += 1
            line.ask("sleep")
            line.say(JSONObject().put("voice", "close"))
        }
        finished()
        _felt.tryEmit(Felt.Ended)
    }

    fun cutShort() {
        notice = "Android stopped Eevee in the background. Ask again."
        stop()
    }

    fun interrupt() {
        voice.hush()
        if (byItself) own?.alone?.interrupt() else line.ask("interrupt")
        if (busy) phase = if (session == Session.None) Phase.Asleep else Phase.Listening
    }

    private fun lastWords() {
        session = Session.None
        phase = Phase.Speaking
        starting?.cancel()
        starting = scope.launch {
            withTimeoutOrNull(6.seconds) { while (voice.speaksFor > 0.0) delay(50) }
            delay(120)
            finished()
        }
    }

    private fun finished() {
        starting?.cancel()
        session = Session.None
        pen = false
        byItself = false
        talking = false
        muted = false
        phase = Phase.Asleep
        liveMine = null
        before.clear()
        voice.stop()
        reads = false
        resting?.cancel()
        resting = if (leftAt == null) null else scope.launch {
            delay(20.seconds)
            if (leftAt != null && !talking && copying == 0) sleeps()
        }
        own?.giveBack()
    }

    private val shows get() = if (newPage) "new" else here?.toString() ?: hereOwn?.replace("-", "")?.lowercase().orEmpty()

    fun type(text: String, tapped: Boolean = false, with: List<Given> = emptyList(), own: String? = null) {
        val said = Given.asks(text.trim().take(4000), with)
        if (said.isEmpty()) return
        rows.removeAll { it.what is Row.Failed }
        val row = Row(Row.Mine(said, with), sent = Row.Sent.Going)
        val times = if (opening) UNKNOWN else rows.count { it.sent == Row.Sent.Yes && (it.what as? Row.Mine)?.text?.plain() == said.plain() }
        waits[row.id] = Waiting(said, tapped, here, times, System.currentTimeMillis() / 1000, given = with, own = own)
        rows += row
        _felt.tryEmit(Felt.Sent)
        deliver(row.id)
    }

    private fun mark(id: String, sent: Row.Sent) {
        val at = rows.indexOfFirst { it.id == id }
        if (at >= 0) rows[at] = rows[at].copy(sent = sent)
    }

    private fun deliver(id: String) {
        val one = waits[id] ?: return
        one.tries += 1
        mark(id, Row.Sent.Going)
        if (byItself || alone) return byMyself(id, one)
        own?.passOver()
        if (ready && one.given.isNotEmpty() && one.there == null) take(id, one) else if (ready) {
            voice.hush()
            one.there?.let { line.ask("handed", "paths" to JSONArray(it)) }
            one.out = true
            one.went = true
            val more = buildList<Pair<String, Any?>> { add("text" to one.text); add("n" to id); if (one.tapped) add("tapped" to true) }
            line.ask("text", *more.toTypedArray())
            expire(id)
            if (session == Session.None) answerTyped()
        } else if (own?.inCloud == true && one.given.isEmpty()) {
            one.out = true
            own!!.toCloud(one.text) { problem ->
                if (problem == null) { arrived(id); asked = null } else { unsent(id); notice = problem }
            }
        } else if (link == Status.Connecting || link == Status.WaitingForMac || link == Status.Off) {
            came()
            expire(id)
        } else {
            unsent(id)
            notice = away
        }
    }

    private fun take(id: String, one: Waiting) {
        if (one.taking?.isActive == true) return
        voice.hush()
        one.taking = scope.launch {
            try {
                one.there = working { one.given.map { files.put(File(it.path), it.name) } }
                if (waits[id] === one) deliver(id)
            } catch (e: MacFiles.Problem) {
                notice = e.message
                unsent(id)
            } catch (_: java.io.IOException) {
                notice = "What you added isn’t on this phone any more."
                unsent(id)
            }
        }
    }

    private fun byMyself(id: String, one: Waiting) {
        val own = own ?: return unsent(id)
        if (!own.hasKeys) return own.whenHere { here -> if (waits[id] === one && !one.out) if (here) deliver(id) else unsent(id) }
        voice.hush()
        one.out = true
        if (!talking && aloud() && voice.start(false)) reads = true
        own.post(one.text, id, one.tapped, one.given, again = false, own = one.own) {
            if (id in waits) unsent(id) else if (session == Session.None) open()
        }
    }

    fun ask(type: String, vararg more: Pair<String, Any?>) = line.ask(type, *more)
    fun begun(id: String) { if (here == null && hereOwn == null) hereOwn = id }
    fun moved(id: String) { here = null; hereOwn = id; opening = false }
    fun kept(id: String, talk: Int) { if (hereOwn == id) { here = talk; hereOwn = null } }
    fun show(card: Card) {
        if (cards[card.id] != card) cards[card.id] = card
        if (rows.none { (it.what as? Row.Shows)?.card == card.id }) add(Row.Shows(card.id))
    }

    fun fromOwn(words: JSONObject) {
        fromHere = true
        try { told(words) } finally { fromHere = false }
    }

    private fun answerTyped() {
        if (talking) finished()
        if (aloud() && voice.start(false)) {
            reads = true
            open()
            phase = Phase.Thinking
            return
        }
        phase = Phase.Thinking
        if (pen) return
        pen = true
        giveUpIfSilent { pen && session == Session.None }
        line.say(JSONObject().put("voice", "open").put("called", "written").put("talk", shows))
    }

    private fun expire(id: String) {
        val tries = waits[id]?.tries
        scope.launch {
            delay(patience)
            val one = waits[id] ?: return@launch
            if (one.tries != tries || rows.none { it.id == id && it.sent == Row.Sent.Going }) return@launch
            val out = one.out
            unsent(id)
            if (!out) notice = away else if (session == Session.None) {
                finished()
                silent()
            }
        }
    }

    private fun unsent(id: String) {
        waits[id]?.out = false
        if (rows.any { it.id == id && it.sent == Row.Sent.Going }) {
            mark(id, Row.Sent.Failed)
            _felt.tryEmit(Felt.Failed)
        }
        pack()
    }

    fun again(id: String) {
        val row = rows.firstOrNull { it.id == id && it.sent == Row.Sent.Failed } ?: return
        rows.remove(row)
        rows += row
        deliver(id)
    }

    fun discard(id: String) {
        val one = waits.remove(id)
        one?.taking?.cancel()
        if (one != null && ready) line.ask("unsend", "n" to id)
        rows.removeAll { it.id == id }
        pack()
    }

    private fun arrived(id: String) {
        val one = waits.remove(id) ?: return
        mark(id, Row.Sent.Yes)
        reached += id
        asked = one
        pack()
    }

    fun retry() {
        val one = asked ?: return
        if (!canTalk) { notice = away; return }
        val row = rows.lastOrNull { it.what is Row.Failed } ?: return
        rows.removeAll { it.what is Row.Failed }
        if (byItself || alone) return own!!.whenHere { here ->
            if (here && !talking && aloud() && voice.start(false)) reads = true
            if (!here) rows += row else own!!.post(one.text, "", one.tapped, one.given, again = true, own = one.own) { if (session == Session.None) open() }
        }
        retrying = row
        val more = buildList<Pair<String, Any?>> { add("text" to one.text); add("again" to true); if (one.tapped) add("tapped" to true) }
        line.ask("text", *more.toTypedArray())
        if (session == Session.None) answerTyped()
        scope.launch {
            delay(patience)
            if (retrying !== row) return@launch
            putBack()
            if (session == Session.None) {
                finished()
                silent()
            }
        }
    }

    private fun putBack() {
        retrying?.let { rows += it }
        retrying = null
    }

    fun newTalk() {
        freshPage()
        if (ready) line.ask("new_talk")
    }

    private fun freshPage() {
        stop()
        used = null
        val kept = standing()
        rows.clear()
        rows += kept
        here = null
        hereOwn = null
        asked = null
        retrying = null
        joining = null
        opening = false
        page += 1
        own?.freshPage()
    }

    fun open(talk: Talk) {
        own?.passOver()
        if (talk.kept) {
            stop()
            val past = own?.open(talk) ?: return
            asked = null
            retrying = null
            joining = null
            used = null
            opening = false
            show(past + standing())
            return
        }
        if (!ready) { notice = "Your Mac has to be awake to open that."; return }
        stop()
        val kept = standing()
        rows.clear()
        rows += kept
        asked = null
        retrying = null
        joining = null
        hereOwn = null
        here = talk.id
        used = null
        opening = true
        page += 1
        fetch(talk.id)
    }

    private fun fetch(id: Int) {
        line.ask("talk", "id" to id)
        line.ask("continue_talk", "id" to id)
    }

    fun pin(talk: Talk) = if (talk.kept) own?.pin(talk) ?: Unit else line.ask("pin_talk", "id" to talk.id, "on" to !talk.pinned)
    fun rename(talk: Talk, title: String) { title.trim().take(80).takeIf { it.isNotEmpty() }?.let { if (talk.kept) own?.rename(talk, it) else line.ask("rename_talk", "id" to talk.id, "title" to it) } }
    fun delete(talk: Talk) {
        if (talk.kept) { own?.delete(talk); return }
        if (!ready) { notice = away; return }
        line.ask("delete_talk", "id" to talk.id)
        talks.remove(talk)
        found.remove(talk)
        if (here == talk.id) newTalk()
    }

    fun find(text: String) {
        query = text.trim()
        found.clear()
        if (query.isEmpty()) return
        if (ready) line.ask("find_talks", "query" to query) else {
            val words = query.lowercase().split(' ').filter { it.isNotEmpty() }
            found += listed.filter { talk -> "${talk.title} ${talk.last}".lowercase().let { all -> words.all { it in all } } }
        }
    }

    fun loadOlder() {
        val last = talks.lastOrNull { !it.pinned } ?: return
        if (!more || older != null || !ready) return
        older = last.id
        line.ask("talks_more", "before" to last.id)
    }

    fun edit(id: String, field: String, text: String) { edits[id] = edits[id].orEmpty() + (field to text) }

    fun approve(card: Card, fields: Map<String, String>) {
        val now = card.content as? Card.Approval ?: return
        val mine = card.id.startsWith(Own.MINE)
        if (!ready && !mine) { notice = away; return }
        if (checks(now.verb)) scope.launch { if (confirm(if (mine) "Approve this" else "Approve this on your Mac")) asShown(card, now, fields) else if (mine) own?.alone?.learned("They didn’t unlock the phone, so the card is still waiting.") } else asShown(card, now, fields)
    }

    private fun asShown(card: Card, now: Card.Approval, fields: Map<String, String>) {
        if (cards[card.id] != card || now.fields + edits[card.id].orEmpty() != fields) notice = "That card has changed. Read it again." else carryOut(card, now, fields)
    }

    private fun carryOut(card: Card, now: Card.Approval, fields: Map<String, String>) {
        if (card.id.startsWith(Own.MINE)) { own?.approve(card, fields); return }
        if (!ready) { notice = away; return }
        if (now.status != "waiting") return
        cards[card.id] = card.copy(content = now.copy(fields = fields, status = "acting"))
        line.ask("approve", "id" to card.id, "fields" to JSONObject(fields))
    }

    fun reject(card: Card) {
        if (card.id.startsWith(Own.MINE)) { own?.reject(card); return }
        declined += card.id
        if (ready) line.ask("reject", "id" to card.id)
        remove(card.id)
    }

    private val declined = HashSet<String>()

    fun stopWork(card: Card) { if (card.id.startsWith("cloud-")) own?.stopJob(card) else if (ready) line.ask("cancel_job", "id" to card.id) else notice = away }
    fun lookAtBrowser() {
        own?.alone?.browser?.let { glimpse = it.latest; return }
        if (!ready || looking || "shell" !in given) return
        looking = true
        line.ask("browse_look")
        scope.launch { delay(8.seconds); looking = false }
    }

    fun finishTurn(done: Boolean) {
        val one = turn ?: return own?.handedBack(done) ?: Unit
        turn = null
        line.ask("phone_reply", "id" to one.id, "done" to done)
        if (!done) stopBrowsing()
    }

    fun broke(card: String, why: String) { if (ready) line.ask("widget_failed", "id" to card, "error" to why) }
    fun stopBrowsing() { if (own?.alone?.browser != null) own?.alone?.stopBrowsing() else if (ready) line.ask("browse_stop") }
    fun play(uri: String) { if (ready) line.ask("play", "uri" to uri) else notice = away }
    fun playsHere(here: Boolean) { if (ready) line.ask("plays", "here" to here) }
    fun queue(uri: String) { if (ready) line.ask("queue", "uri" to uri) else notice = away }
    fun music(action: String, value: Double = 0.0) { if (ready) music.does(action, value) else notice = away }
    fun askSpending() { if (ready) line.ask("spending") }
    fun talkAbout(routine: Routine, run: Routine.Run) {
        if (ready) return routines.talk(routine, run)
        val own = own ?: return
        freshPage()
        show(own.talkAbout(routine.name, run.line, run.body) + standing())
        leavePages()
    }

    fun leavePages() { home += 1 }

    fun answer(letter: Letter, words: String) {
        if (words.isBlank()) return
        leavePages()
        type("Reply to the email from ${letter.from.ifEmpty { letter.address }} called “${letter.subject}”: ${words.trim()}", own = words.trim())
    }
    fun choose(company: String, model: String) { if (alone) own?.choose(company, model) else if (ready) line.ask("choose_model", "service" to company, "model" to model, "fresh" to newPage) else notice = away }

    fun makeFirst() = if (!ready) notice = away else chosen.let { line.ask("default_model", "service" to it.company, "model" to if (it.auto) "" else it.model) }
    fun lookUpModels() { if (ready) line.ask("models") }

    fun weigh(effort: String) {
        own?.weigh(effort)
        if (!ready) { if (!alone) notice = away; return }
        chosen = chosen.copy(effort = effort)
        line.ask("choose_effort", "effort" to effort)
    }

    private fun remove(id: String) {
        cards.remove(id)
        edits.remove(id)
        rows.removeAll { (it.what as? Row.Shows)?.card == id }
    }

    private fun standing() = rows.filter { row ->
        row.id in waits || (row.what as? Row.Shows)?.let { cards[it.card]?.unfinished } == true
    }

    private fun past(e: JSONObject, most: Int = Int.MAX_VALUE): List<Row> {
        val out = mutableListOf<Row>()
        val shown = ArrayDeque(
            e.objects("shown").mapNotNull { one ->
                val after = one.whole("after") ?: return@mapNotNull null
                val name = one.text("id")
                if (after > most || name.isEmpty()) return@mapNotNull null
                val id = if (name in ONCE) "$name-${e.whole("id") ?: 0}" else name
                val card = Card.of(id, one.text("kind"), one.optJSONObject("data") ?: JSONObject()) ?: return@mapNotNull null
                cards[id] = card
                after to id
            },
        )
        fun place(upTo: Int) { while (shown.isNotEmpty() && shown.first().first <= upTo) out += Row(Row.Shows(shown.removeFirst().second), old = true) }
        place(0)
        e.objects("turns").take(most).forEachIndexed { i, turn ->
            val text = turn.text("text")
            if (text.isNotEmpty()) out += Row(if (turn.text("who") == "User") Row.Mine(text) else Row.Eevee(text), old = true)
            place(i + 1)
        }
        place(Int.MAX_VALUE)
        return out
    }

    private fun show(rowsNow: List<Row>) {
        val new = rowsNow.distinctBy { it.id }
        rows.clear()
        rows += new
        page += 1
    }

    fun told(words: JSONObject) {
        if (pairing == null || own?.heard(words) == true) return
        if (words.has("file")) {
            files.ended(words)
            return
        }
        words.text("shell").takeIf { it.isNotEmpty() }?.let(shell::said)
        words.optString("voice").takeIf { words.has("voice") }?.let(::voiced)
        words.optJSONObject("event")?.let(::event)
    }

    private fun voiced(what: String) {
        when (what) {
            "open" -> {
                if (pen && session == Session.None && closing == 0 && !fromHere) {
                    starting?.cancel()
                    waits.filter { it.value.out }.keys.forEach { waits[it]!!.tries += 1; expire(it) }
                } else if (session == Session.Opening && (closing == 0 || fromHere) && byItself == fromHere) {
                    session = Session.Open
                    starting?.cancel()
                    if (!muted) before.forEach(::hear)
                    before.clear()
                }
            }
            "flush" -> voice.hush()
            "busy", "closed" -> {
                if (closing > 0 && !fromHere) { closing -= 1; return }
                if (byItself != fromHere) return
                putBack()
                waits.filter { it.value.out }.keys.toList().forEach(::unsent)
                if (what == "busy" && !(woken == "maybe" && session == Session.Opening)) notice = "Eevee is busy on your Mac. Try again in a moment."
                if (pen && session == Session.None) {
                    pen = false
                    phase = Phase.Asleep
                } else if (what == "closed" && (talking || reads) && voice.speaksFor > 0.05) lastWords() else finished()
            }
        }
    }

    private fun add(what: Row.What) = Row(what).also { rows += it }.id
    private fun swap(id: String?, what: Row.What): Boolean {
        val at = rows.indexOfLast { it.id == id }
        if (id == null || at < 0) return false
        rows[at] = rows[at].copy(what = what)
        return true
    }

    private fun event(e: JSONObject) {
        when (e.text("type")) {
            "state" -> {
                val next = Phase.of(e.text("state")) ?: return
                if (next == Phase.Thinking || next == Phase.Working) retrying = null
                if (session == Session.None) {
                    if (!pen) return
                    phase = if (next == Phase.Thinking || next == Phase.Working) next else Phase.Asleep
                    if (next == Phase.Thinking) liveEevee = null
                } else if (next != Phase.Asleep) {
                    phase = next
                    if (next == Phase.Thinking) { liveEevee = null; voice.hush() }
                }
            }
            "say" -> if (session == Session.Open && (talking || reads)) voice.say(e.text("text"))
            "user_text" -> mine(e)
            "false_wake" -> {
                rows.lastOrNull()?.let { if (it.what is Row.Mine && it.sent == Row.Sent.Yes) rows.remove(it) }
                liveMine = null
            }
            "eevee_text" -> {
                val written = e.optBoolean("written")
                val piece = if (written) e.text("text") else e.text("text").trim()
                if (piece.isEmpty() || liveEevee == null && piece.isBlank()) return
                val said = (rows.lastOrNull { it.id == liveEevee }?.what as? Row.Eevee)?.text
                val whole = if (said == null) piece else if (written) said + piece else "$said $piece"
                val safe = Row.Eevee(if (written) whole else Show.unlinked(whole))
                if (said == null) liveEevee = add(safe) else swap(liveEevee, safe)
            }
            "eevee_line" -> {
                e.text("text").takeIf { it.isNotEmpty() }?.let { swap(liveEevee, Row.Eevee(it)) }
                liveEevee = null
            }
            "card" -> {
                val id = e.text("id")
                val card = Card.of(id, e.text("kind"), e.optJSONObject("data") ?: JSONObject()) ?: return
                if (id.isEmpty()) return
                val old = cards[id]
                if (id in declined && card.waits) { if (ready) line.ask("reject", "id" to id); return }
                stale = stale - id
                if ((old?.content as? Card.Approval)?.fields != (card.content as? Card.Approval)?.fields) edits.remove(id)
                cards[id] = card
                (card.content as? Card.Web)?.let { if (it.status != "working" || it.turn.isEmpty()) turn?.let { open -> turn = null; line.ask("phone_reply", "id" to open.id, "done" to false) } }
                (card.content as? Card.Music)?.let { music.came(it.track) }
                if (rows.none { (it.what as? Row.Shows)?.card == id }) add(Row.Shows(id))
                if (card.waits && old?.waits != true) _felt.tryEmit(Felt.Asks)
                if (old?.unfinished == true && !card.unfinished) _felt.tryEmit(if (failed(card)) Felt.Failed else Felt.Done)
            }
            "card_removed" -> remove(e.text("id"))
            "talks" -> {
                val newest = e.objects("items").mapNotNull(Talk::of)
                val all = Talk.joined(talks.toList(), newest, e.optBoolean("more"))
                if (all.size == newest.size) more = e.optBoolean("more")
                older = null
                talks.clear()
                talks += all
                if (session != Session.None) here = e.whole("current") ?: here
            }
            "talks_older" -> {
                if (older == null || older != e.whole("before")) return
                older = null
                val have = talks.map { it.id }.toSet()
                talks += e.objects("items").mapNotNull(Talk::of).filter { it.id !in have }
                more = e.optBoolean("more")
            }
            "talks_found" -> if (e.text("query") == query && query.isNotEmpty()) { found.clear(); found += e.objects("items").mapNotNull(Talk::of) }
            "talk_now" -> {
                val id = e.whole("id")
                if (id == here && rows.isNotEmpty() && e.optBoolean("same")) return
                if (id == null) {
                    if (here != null || rows.any { it.old }) show(standing())
                    here = null
                    return
                }
                joining = Joining(id, e.whole("turns") ?: 0, rows.map { it.id }.toSet() - waits.keys, id == here || newPage)
                line.ask("talk", "id" to id)
            }
            "talk" -> {
                val id = e.whole("id")
                val one = joining
                if (one != null && one.id == id) {
                    joining = null
                    settle(e.objects("turns").take(one.turns)) { it.chat == id || it.chat == null && one.mine }
                    val since = rows.filter { it.id !in one.known && it.id !in waits }
                    here = id
                    opening = false
                    show(past(e, one.turns) + standing() + since)
                } else if (id == here) {
                    opening = false
                    val began = talks.firstOrNull { it.id == id }?.started ?: 0
                    settle(e.objects("turns")) { it.chat == id || it.chat == null && began >= it.at - 120 }
                    show(past(e) + standing())
                }
            }
            "now_playing" -> music.came(Track.of(e.optJSONObject("track")))
            "music_found" -> music.found(e)
            "mail_list", "mail_letter" -> mail.came(e)
            "routines", "routine_drafted" -> routines.came(e)
            "routine_talk" -> e.whole("talk")?.let { id -> talks.firstOrNull { it.id == id } }?.let { open(it); leavePages() }
            "spending" -> spending = Spending.of(e)
            "models" -> e.objects("companies").mapNotNull(Company::of).distinctBy { it.id }.takeIf { it.isNotEmpty() }?.let { companies.clear(); companies += it }
            "model_now" -> chosen = Chosen.of(e)
            "room" -> used = e.whole("used")
            "show_file" -> {
                val file = e.optJSONObject("file")?.let(MacFile::of)
                val here = file != null && leftAt == null && "files" in given
                if (here) look(file)
                if (here) line.ask("phone_reply", "id" to e.text("id"), "ok" to true) else line.ask("phone_reply", "id" to e.text("id"), "ok" to false, "problem" to "It’s on a card on the phone. Eevee isn’t in front there, so it isn’t open yet.")
            }
            "take_files" -> take(e.text("id"), e.objects("files").mapNotNull(MacFile::of))
            "use_phone" -> scope.launch { reply(e.text("id"), apps(e)) }
            "close_shown" -> {
                val open = onScreen
                val which = e.text("which").ifEmpty { "latest" }
                val at = if (open.isEmpty()) -1 else if (which == "latest" || which == "all") 0 else picked(which, open)
                if (at >= 0) { showing = null; closings += 1 }
                line.ask("phone_reply", "id" to e.text("id"), "closed" to open.getOrNull(at)?.first.orEmpty())
            }
            "browse_live" -> if ("shell" in given && isLive(e.text("url"))) turn = Turn(e.text("id"), e.text("url")) else line.ask("phone_reply", "id" to e.text("id"), "done" to false)
            "browse_seen" -> {
                looking = false
                glimpse = runCatching { java.util.Base64.getDecoder().decode(e.text("image")) }.getOrNull()?.takeIf { it.isNotEmpty() }
            }
            "notice", "error" -> {
                val message = e.text("message").ifEmpty { e.text("text") }
                if (e.text("type") == "error" && e.optBoolean("failed") && asked != null && !talking) {
                    retrying = null
                    rows.removeAll { it.what is Row.Failed }
                    add(Row.Failed(message.ifEmpty { "That didn’t work. Try again." }))
                    phase = Phase.Asleep
                } else if (message.isNotEmpty()) notice = message
            }
        }
    }

    private fun settle(turns: List<JSONObject>, here: (Waiting) -> Boolean) {
        val there = turns.filter { it.text("who") == "User" }.map { it.text("text").plain() }
        val came = waits.filter { (_, w) -> w.went && w.times != UNKNOWN && here(w) && w.text.plain().let { mine -> there.count { it == mine || it.length > 3000 && mine.startsWith(it) } } > w.times }
        for ((id, w) in came) {
            waits.remove(id)
            reached += id
            asked = w
            rows.removeAll { it.id == id }
        }
        if (came.isNotEmpty()) pack()
    }

    suspend fun unlocksFiles(): Boolean {
        if (filesOpened?.let { clock() - it < NEW_AFTER } == true) return true
        val going = proof?.takeIf { it.isActive } ?: scope.async { (prove("See your Mac’s files") != false).also { if (it) filesOpened = clock() } }.also { proof = it }
        return going.await()
    }

    fun filesSeen() { if (filesOpened != null) filesOpened = clock() }

    fun bring(file: MacFile, share: Boolean = false) {
        if (coming == file) return
        bringing?.cancel()
        coming = file
        part = 0f
        val one = scope.launch(start = CoroutineStart.LAZY) {
            val me = coroutineContext[Job]
            try {
                arrived = working { fetch(file, share) { part = it } }
            } catch (e: MacFiles.Problem) { notice = e.message } finally { if (bringing === me) coming = null }
        }
        bringing = one
        one.start()
    }

    fun stopBringing() { bringing?.cancel() }

    fun look(file: MacFile) {
        showing = if (file.shows) Showing(listOf(file), 0) else null
        wanted = file.takeIf { showing == null }
    }

    fun look(path: String) {
        if ("files" !in given) { notice = "Turn on Files for this phone on your Mac first: Eevee, Settings, Phone."; return }
        scope.launch {
            try {
                files.items("about", "path" to path).firstOrNull()?.let(::look)
            } catch (e: MacFiles.Problem) { notice = e.message }
        }
    }

    private fun reply(id: String, said: JSONObject) = line.ask("phone_reply", "id" to id, *said.keys().asSequence().filter { it != "id" && it != "type" }.map { it to said.opt(it) }.toList().toTypedArray())

    private fun take(id: String, wanted: List<MacFile>) {
        scope.launch {
            val problem = kept(wanted)
            if (problem == null) line.ask("phone_reply", "id" to id, "ok" to true) else line.ask("phone_reply", "id" to id, "ok" to false, "problem" to problem)
        }
    }

    private fun failed(card: Card) = when (val c = card.content) { is Card.Approval -> c.status == "failed"; is Card.Work -> c.status == "failed"; is Card.Web -> c.status == "failed"; else -> false }

    private fun mine(e: JSONObject) {
        if (!fromHere && e.optBoolean("final")) own?.passOver()
        liveEevee = null
        val text = e.text("text")
        val n = e.text("n")
        if (n in reached) return
        if (e.optBoolean("final") && n in waits) { arrived(n); return }
        if (liveMine == null) {
            asked = null
            rows.removeAll { it.what is Row.Failed }
        }
        if (!swap(liveMine, Row.Mine(text))) liveMine = add(Row.Mine(text))
        if (e.optBoolean("final")) liveMine = null
    }

    private fun String.plain() = trim().split(SPACE).joinToString(" ")

    companion object {
        private val FILLER = setOf("the", "a", "an", "my", "that", "this", "it", "one", "of", "on", "in", "for", "you", "i", "opened", "close", "please", "mac", "iphone", "android", "phone", "named", "called")
        private val APART = Regex("[^\\p{L}\\p{N}.]+")

        fun picked(said: String, open: List<Pair<String, List<String>>>): Int {
            fun plain(text: String) = text.lowercase().filter(Char::isLetterOrDigit)
            fun fits(name: String, part: String) = plain(name).let { part.length > 1 && it.length > 1 && (part in it || it in part) }
            val kinds = open.flatMap { it.second }.toSet()
            val all = said.lowercase().split(APART).filter { it.isNotEmpty() && it !in FILLER }
            val core = plain(all.filter { it !in kinds }.joinToString(""))
            val whole = plain(all.joinToString(""))
            val at = open.indexOfFirst { fits(it.first, core) || fits(it.first, whole) }
            return if (at >= 0 || core.isNotEmpty()) at else open.indexOfFirst { one -> one.second.any { it in all } }
        }

        private val ONCE = setOf("files", "songs", "music")
        private val GUARDED = setOf("run", "control", "press", "tool")
        private val SPACE = Regex("\\s+")
        private const val NEW_AFTER = 300_000L
        private const val UNKNOWN = -1
    }
}
