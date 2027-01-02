package com.eevee.android

import android.app.Application
import android.app.role.RoleManager
import android.content.Intent
import android.content.pm.PackageManager
import android.app.KeyguardManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.snapshotFlow
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.eevee.android.alone.Alone
import com.eevee.android.alone.Folder
import com.eevee.android.alone.Own
import com.eevee.android.alone.Steady
import com.eevee.android.alone.doc
import com.eevee.android.alone.json
import com.eevee.android.core.Eevee
import com.eevee.android.core.Given
import com.eevee.android.core.Glance
import com.eevee.android.core.Keep
import com.eevee.android.core.Kept
import com.eevee.android.core.Link
import com.eevee.android.core.PhoneApps
import com.eevee.android.core.Prefs
import com.eevee.android.sound.PhoneEar
import com.eevee.android.sound.hearsItself
import com.eevee.android.sound.PlainVoice
import com.eevee.android.ui.EeveeTheme
import com.eevee.android.ui.Root
import com.eevee.android.ui.isOwner
import java.io.File
import java.util.concurrent.Executors
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

class EeveeApp : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val prefs by lazy { Prefs(getSharedPreferences("prefs", MODE_PRIVATE)) }
    val renew by lazy { Renew(this, prefs) }
    private var ending: Job? = null
    private var front = false
    var activity: MainActivity? = null

    val eevee by lazy {
        val keep = Keep(this)
        val thread = Executors.newSingleThreadExecutor { Thread(it, "eevee link") }.asCoroutineDispatcher()
        val name = Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME)?.takeIf { it.isNotBlank() } ?: Build.MODEL
        Eevee(scope, Link(scope, thread, name.take(40)), Demo.voice(this), keeps = keep::keep, box = object : Eevee.Box {
            override var unsent: String?
                get() = keep.read("unsent")
                set(value) { keep.write("unsent", value) }
        }, clock = SystemClock::elapsedRealtime).apply {
            val kept = Kept(this@EeveeApp)
            scope.launch(Dispatchers.IO) { kept.tidy() }
            save = { kept.save(files, it) }
            fetch = { file, share, progress -> kept.fetch(files, file, progress).let { uri -> { kept.show(uri, file, share) || !share && kept.show(uri, file, true) } } }
            forget = { kept.forget(); Glance.change(this@EeveeApp) { Glance() }; TodayWidget.refresh(this@EeveeApp) }
            checks = { prefs.check.covers(it) }
            stays = { prefs.staysTalking }
            aloud = { prefs.readsAloud }
            onPhone = { prefs.playsHere }
            val doing = PhoneApps(this@EeveeApp, { activity?.takeIf { front } }) { what -> activity?.takeIf { front }?.asks(what) == true }
            apps = doing::does
            own = madeOwn(this, keep)
            own?.alone?.uses = Alone.Uses(PhoneApps.TOOL) { doing.does(it.json()).doc() }
            begin(keep.pairing(), front)
            own?.begin()
            if (!locked) own?.unlocked()
        }
    }

    private fun madeOwn(eevee: Eevee, keep: Keep): Own {
        Steady.nanos = SystemClock::elapsedRealtimeNanos
        val lock = getSystemService(KeyguardManager::class.java)
        val places = File(filesDir, "own")
        val voice = PlainVoice(this)
        return Own(scope, eevee, object : Own.Safe {
            override fun read(name: String) = keep.read("own-$name")
            override fun write(name: String, value: String?) = (value == null || lock.isDeviceSecure) && keep.write("own-$name", value)
        }, prefs, { Folder(File(places, it)) }, Demo.client(this)).apply {
            alone.plainly = voice::sound
            alone.hushes = voice::stop
            if (hearsItself(this@EeveeApp)) alone.near = { PhoneEar(this@EeveeApp) }
        }
    }

    private var looked = -600_000L
    private val locked get() = getSystemService(KeyguardManager::class.java).isDeviceSecure

    private fun watch() {
        val eevee = eevee
        scope.launch {
            snapshotFlow { eevee.own?.google != null }.drop(1).collect { on ->
                if (!on && Glance.change(this@EeveeApp) { it.copy(events = emptyList(), knowsCalendar = false, unread = null) }) TodayWidget.refresh(this@EeveeApp)
            }
        }
        scope.launch {
            snapshotFlow { listOf(eevee.talking && prefs.staysTalking, eevee.muted, eevee.phase) }.collect { (on) ->
                val service = Intent(this@EeveeApp, TalkService::class.java)
                if (on == true) runCatching { startService(service) } else stopService(service)
            }
        }
        scope.launch {
            snapshotFlow { eevee.byItself && eevee.busy && !(eevee.talking && prefs.staysTalking) }.drop(1).collect { on ->
                val service = Intent(this@EeveeApp, WorkService::class.java)
                if (on) runCatching { startService(service) } else stopService(service)
            }
        }
        scope.launch { snapshotFlow { eevee.waiting.size }.collect { Notes.waits(this@EeveeApp, if (front) 0 else it) } }
        scope.launch {
            snapshotFlow { eevee.track?.takeIf { it.playing }?.let { listOf(it.title, it.artist).filter(String::isNotEmpty).joinToString(", ") }.orEmpty() }.drop(1).collect { song ->
                if (Glance.change(this@EeveeApp) { if (it.song == song) it else it.copy(song = song, songAt = System.currentTimeMillis()) }) TodayWidget.refresh(this@EeveeApp)
            }
        }
    }

    private fun lookAhead() {
        val own = eevee.own ?: return
        scope.launch {
            if (own.google == null) {
                if (Glance.change(this@EeveeApp) { it.copy(events = emptyList(), knowsCalendar = false, unread = null) }) TodayWidget.refresh(this@EeveeApp)
                return@launch
            }
            if (SystemClock.elapsedRealtime() - looked < 600_000) return@launch
            looked = SystemClock.elapsedRealtime()
            val (events, unread) = own.today()
            if (own.google == null) { looked = -600_000; return@launch }
            if (events == null) looked = -600_000
            val changed = Glance.change(this@EeveeApp) { old ->
                val dated = if (events == null) old else old.copy(events = events, knowsCalendar = true)
                if (unread == null) dated else dated.copy(unread = unread, mailAt = System.currentTimeMillis())
            }
            if (changed) TodayWidget.refresh(this@EeveeApp)
        }
    }

    override fun onCreate() {
        super.onCreate()
        Notes.ready(this)
        watch()
        renew.plan()
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                ending?.cancel()
                front = true
                Notes.waits(this@EeveeApp, 0)
                if (!locked) eevee.own?.unlocked()
                eevee.came()
                lookAhead()
            }

            override fun onStop(owner: LifecycleOwner) {
                front = false
                eevee.left()
                ending = scope.launch {
                    delay(20.seconds)
                    withTimeoutOrNull(150.seconds) { snapshotFlow { eevee.byItself && eevee.busy }.first { !it } }
                    if (eevee.byItself && eevee.busy && !(eevee.talking && prefs.staysTalking)) eevee.cutShort()
                    eevee.sleeps()
                    renew.tick()
                }
            }
        })
        getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) { eevee.online(network.networkHandle) }
            override fun onLost(network: Network) { eevee.online(null) }
        })
    }
}

class MainActivity : ComponentActivity() {
    private var owner: (suspend (String) -> Boolean)? = null
    private var shown: Eevee? = null
    private var answers: CompletableDeferred<Boolean>? = null
    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { answers?.complete(it) }

    suspend fun asks(what: String): Boolean {
        if (ContextCompat.checkSelfPermission(this, what) == PackageManager.PERMISSION_GRANTED) return true
        answers?.cancel()
        val waits = CompletableDeferred<Boolean>().also { answers = it }
        permission.launch(what)
        return withTimeoutOrNull(40.seconds) { waits.await() } == true
    }

    private fun take(intent: Intent) {
        val eevee = shown ?: return
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0 || eevee.pairing == null) return
        when (intent.action) {
            Intent.ACTION_ASSIST -> if (getSystemService(RoleManager::class.java).isRoleHeld(RoleManager.ROLE_ASSISTANT)) eevee.goes = Goes.TALK
            Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE -> {
                val all = if (intent.action == Intent.ACTION_SEND) listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java)) else IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
                val theirs = all.filter { it.scheme == "content" && it.authority?.substringAfterLast('@')?.startsWith(packageName) == false }.take(Given.MOST + 1)
                val kept = Kept(applicationContext)
                eevee.shared(intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty(), theirs.map { uri -> suspend { kept.given(uri) } })
            }
        }
        intent.action = Intent.ACTION_MAIN
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        take(intent)
    }

    override fun onDestroy() {
        (application as EeveeApp).let { if (it.activity === this) it.activity = null }
        if (shown?.confirm === owner) shown?.let {
            it.confirm = { false }
            it.prove = { false }
        }
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val app = application as EeveeApp
        val demo = if (BuildConfig.DEBUG) intent.getStringExtra("demo") else null
        val eevee = if (demo != null) Demo.made(app.scope, demo) else app.eevee
        if (BuildConfig.DEBUG && savedInstanceState == null) intent.getStringExtra("pair")?.let(eevee::pair)
        if (demo != null) intent.getStringExtra("look")?.let { app.prefs.look = Prefs.Look.valueOf(it) }
        if (demo != null) app.prefs.wallpaper = intent.getBooleanExtra("wallpaper", false)
        if (BuildConfig.DEBUG && savedInstanceState == null) intent.getStringExtra("does")?.let { all -> app.scope.launch { delay(1.seconds); android.util.Log.i("eevee does", eevee.apps(org.json.JSONObject(all)).toString()) } }
        owner = { why -> isOwner(why) ?: true }
        eevee.confirm = owner!!
        eevee.prove = { why -> isOwner(why) }
        shown = eevee
        app.activity = this
        if (demo == null) app.renew.updates.welcome()?.let { eevee.notice = it }
        if (demo == null && savedInstanceState == null) take(intent)
        setContent { EeveeTheme(app.prefs) { Root(eevee, app.prefs, demo ?: "chat") } }
    }
}
