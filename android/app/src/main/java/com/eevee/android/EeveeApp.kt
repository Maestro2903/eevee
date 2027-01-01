package com.eevee.android

import android.app.Application
import android.app.KeyguardManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner
import com.eevee.android.alone.Folder
import com.eevee.android.alone.Own
import com.eevee.android.alone.Steady
import com.eevee.android.core.Eevee
import com.eevee.android.core.Keep
import com.eevee.android.core.Kept
import com.eevee.android.core.Link
import com.eevee.android.core.Prefs
import com.eevee.android.sound.PhoneEar
import com.eevee.android.sound.PlainVoice
import com.eevee.android.ui.EeveeTheme
import com.eevee.android.ui.Root
import com.eevee.android.ui.isOwner
import java.io.File
import java.util.concurrent.Executors
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class EeveeApp : Application() {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val prefs by lazy { Prefs(getSharedPreferences("prefs", MODE_PRIVATE)) }
    private var ending: Job? = null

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
            forget = kept::forget
            own = madeOwn(this, keep)
            begin(keep.pairing())
            own?.begin()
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
        }, prefs, { Folder(File(places, it)) }).apply {
            alone.plainly = voice::sound
            alone.hushes = voice::stop
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU && PhoneEar.works(this@EeveeApp)) alone.near = { PhoneEar(this@EeveeApp) }
        }
    }

    override fun onCreate() {
        super.onCreate()
        ProcessLifecycleOwner.get().lifecycle.addObserver(object : DefaultLifecycleObserver {
            override fun onStart(owner: LifecycleOwner) {
                ending?.cancel()
                eevee.came()
            }

            override fun onStop(owner: LifecycleOwner) {
                eevee.left()
                ending = scope.launch {
                    delay(20.seconds)
                    eevee.sleeps()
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

    override fun onDestroy() {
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
        owner = { why -> isOwner(why) ?: true }
        eevee.confirm = owner!!
        eevee.prove = { why -> isOwner(why) }
        shown = eevee
        setContent { EeveeTheme(app.prefs) { Root(eevee, app.prefs, demo ?: "chat") } }
    }
}
