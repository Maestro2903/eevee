package com.eevee.android

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.service.quicksettings.TileService
import android.view.View
import android.widget.RemoteViews
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.eevee.android.core.Eevee
import com.eevee.android.core.Glance
import com.eevee.android.core.Phase

object Goes {
    const val TALK = "com.eevee.android.TALK"
    const val TYPE = "com.eevee.android.TYPE"
    const val MAIL = "com.eevee.android.MAIL"
    const val MUSIC = "com.eevee.android.MUSIC"
    const val WAITING = "com.eevee.android.WAITING"
    const val UPDATE = "com.eevee.android.UPDATE"
    val all = setOf(TALK, TYPE, MAIL, MUSIC, WAITING, UPDATE)

    fun to(context: Context, what: String): PendingIntent = PendingIntent.getActivity(context, what.hashCode(), Intent(context, Door::class.java).setAction(what).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
}

class Door : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        intent.action?.takeIf { it in Goes.all }?.let { (application as EeveeApp).eevee.goes = it }
        if (intent.action == Goes.UPDATE) (application as EeveeApp).renew.now()
        startActivity(Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }
}

class TalkTile : TileService() {
    override fun onClick() {
        fun open() {
            if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(Goes.to(this, Goes.TALK))
            else @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated") startActivityAndCollapse(Intent(this, Door::class.java).setAction(Goes.TALK).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
        if (isLocked) unlockAndRun(::open) else open()
    }
}

object Notes {
    private const val TALKS = "talking"
    private const val ASKS = "asks"
    const val TALKING = 1
    const val WORKING = 3
    private const val WAITING = 2
    private const val UPDATED = 4

    fun ready(context: Context) {
        context.getSystemService(NotificationManager::class.java).createNotificationChannels(
            listOf(
                NotificationChannel(TALKS, "While talking", NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
                NotificationChannel(ASKS, "Waiting for you", NotificationManager.IMPORTANCE_HIGH),
            ),
        )
    }

    private fun press(context: Context, what: String) = PendingIntent.getService(context, what.hashCode(), Intent(context, TalkService::class.java).setAction(what), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun talking(context: Context, eevee: Eevee, since: Long) = NotificationCompat.Builder(context, TALKS).setSmallIcon(R.drawable.ic_note)
        .setContentTitle(when { eevee.muted -> "Muted"; eevee.phase == Phase.Speaking -> "Speaking"; eevee.phase == Phase.Thinking -> "Thinking"; eevee.phase == Phase.Working -> "Working on it"; else -> "Listening" })
        .setContentIntent(PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
        .setOngoing(true).setSilent(true).setShowWhen(true).setWhen(since).setUsesChronometer(true).setRequestPromotedOngoing(true)
        .setVisibility(NotificationCompat.VISIBILITY_PUBLIC).setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        .addAction(0, if (eevee.muted) "Unmute" else "Mute", press(context, TalkService.MUTE)).addAction(0, "End", press(context, TalkService.END)).build()

    fun working(context: Context) = NotificationCompat.Builder(context, TALKS).setSmallIcon(R.drawable.ic_note).setContentTitle("Working on your answer").setOngoing(true).setSilent(true).setShowWhen(false)
        .setContentIntent(PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)).setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_DEFERRED).build()

    private fun may(context: Context) = Build.VERSION.SDK_INT < 33 || ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    fun ready(context: Context, version: String) {
        if (may(context)) context.getSystemService(NotificationManager::class.java).notify(UPDATED, NotificationCompat.Builder(context, ASKS).setSmallIcon(R.drawable.ic_note).setContentTitle("Eevee $version is ready").setContentText("Tap to install it").setSilent(true).setAutoCancel(true).setContentIntent(Goes.to(context, Goes.UPDATE)).build())
    }

    fun waits(context: Context, count: Int) {
        val all = context.getSystemService(NotificationManager::class.java)
        if (count == 0 || !may(context)) { all.cancel(WAITING); return }
        all.notify(WAITING, NotificationCompat.Builder(context, ASKS).setSmallIcon(R.drawable.ic_note).setContentTitle(if (count == 1) "One thing is waiting for you" else "$count things are waiting for you").setAutoCancel(true).setOnlyAlertOnce(true).setVisibility(NotificationCompat.VISIBILITY_PRIVATE).setContentIntent(Goes.to(context, Goes.WAITING)).build())
    }
}

class TalkService : Service() {
    private val since = System.currentTimeMillis()

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val eevee = (application as EeveeApp).eevee
        when (intent?.action) { MUTE -> eevee.mute(); END -> eevee.stop() }
        if (!eevee.talking) { stopSelf(); return START_NOT_STICKY }
        runCatching { ServiceCompat.startForeground(this, Notes.TALKING, Notes.talking(this, eevee, since), ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK) }.onFailure { stopSelf() }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        (application as EeveeApp).eevee.stop()
        stopSelf()
    }

    companion object {
        const val MUTE = "mute"
        const val END = "end"
    }
}

class WorkService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!holds()) stopSelf()
        return START_NOT_STICKY
    }

    private fun holds() = runCatching { ServiceCompat.startForeground(this, Notes.WORKING, Notes.working(this), if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE else 0) }.isSuccess

    override fun onTimeout(startId: Int) {
        val eevee = (application as EeveeApp).eevee
        if (eevee.inFront && holds()) return
        if (!eevee.inFront) eevee.cutShort()
        stopSelf()
    }
}

class TodayWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = ids.forEach { manager.updateAppWidget(it, drawn(context, Glance.read(context))) }

    companion object {
        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(context, TodayWidget::class.java))
            if (ids.isNotEmpty()) manager.updateAppWidget(ids, drawn(context, Glance.read(context)))
        }

        private fun drawn(context: Context, glance: Glance): RemoteViews = RemoteViews(context.packageName, R.layout.today).apply {
            val now = System.currentTimeMillis()
            val next = glance.next(now)
            setTextViewText(R.id.next, next?.first ?: if (glance.knowsCalendar) "Nothing else today" else "Eevee")
            setTextViewText(R.id.time, next?.second.orEmpty())
            setViewVisibility(R.id.time, if (next == null) View.GONE else View.VISIBLE)
            setTextViewText(R.id.mail, glance.mail(now))
            setTextViewText(R.id.music, glance.playing(now) ?: "Music")
            setOnClickPendingIntent(R.id.face, Goes.to(context, Goes.TALK))
            setOnClickPendingIntent(R.id.talk, Goes.to(context, Goes.TALK))
            setOnClickPendingIntent(R.id.mail, Goes.to(context, Goes.MAIL))
            setOnClickPendingIntent(R.id.music, Goes.to(context, Goes.MUSIC))
            setOnClickPendingIntent(R.id.all, Goes.to(context, Goes.TYPE))
        }
    }
}
