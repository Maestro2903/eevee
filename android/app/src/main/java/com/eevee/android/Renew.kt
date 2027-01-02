package com.eevee.android

import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.ConnectivityManager
import androidx.core.content.IntentCompat
import com.eevee.android.core.Prefs
import com.eevee.android.core.Update
import com.eevee.android.core.Updates
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class Renew(private val app: EeveeApp, prefs: Prefs) {
    val updates = Updates(BuildConfig.VERSION_NAME, File(app.noBackupFilesDir, "update"), Demo.client(app), prefs, put = ::put).apply { onAsks = { Notes.ready(app, it) } }

    suspend fun tick() = updates.tick(!app.getSystemService(ConnectivityManager::class.java).isActiveNetworkMetered) { app.eevee.rests }

    val allowed get() = app.packageManager.canRequestPackageInstalls()

    fun now() {
        app.scope.launch {
            if (updates.state !is Update.Found) updates.check()
            updates.install(true)
        }
    }

    fun plan() {
        val all = app.getSystemService(JobScheduler::class.java)
        if (all.getPendingJob(JOB) == null) all.schedule(
            JobInfo.Builder(JOB, ComponentName(app, RenewJob::class.java)).setPeriodic(Updates.HALF_A_DAY).setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED).setRequiresBatteryNotLow(true).setPersisted(true).build(),
        )
    }

    private suspend fun put(file: File, now: Updates.Try) = withContext(Dispatchers.IO) {
        @Suppress("DEPRECATION") val inside = app.packageManager.getPackageArchiveInfo(file.path, 0)
        if (inside?.packageName != app.packageName || inside.versionName != now.version) throw Updates.Wrong("The update isn’t the version it says it is, so it wasn’t used.")
        val installer = app.packageManager.packageInstaller
        installer.mySessions.forEach { runCatching { installer.abandonSession(it.sessionId) } }
        var id = -1
        try {
            id = installer.createSession(
                PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
                    setAppPackageName(app.packageName)
                    setSize(file.length())
                    setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                },
            )
            installer.openSession(id).use { session ->
                session.openWrite("eevee", 0, file.length()).use { to ->
                    file.inputStream().use { it.copyTo(to) }
                    session.fsync(to)
                }
                val answer = Intent(app, RenewAnswer::class.java).putExtra(BY_USER, now.byUser).putExtra(TURN, now.turn)
                ensureActive()
                withContext(NonCancellable + Dispatchers.Main) {
                    if (!now.free()) return@withContext
                    now.sent = true
                    session.commit(PendingIntent.getBroadcast(app, id, answer, PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT).intentSender)
                }
            }
        } catch (_: SecurityException) {
            now.sent = false
            throw Updates.Wrong("Android didn’t let Eevee update itself. Get the new version from GitHub.")
        } finally {
            if (!now.sent && id >= 0) runCatching { installer.abandonSession(id) }
        }
    }

    companion object {
        const val JOB = 7
        const val BY_USER = "byUser"
        const val TURN = "turn"
    }
}

class RenewAnswer : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val app = context.applicationContext as EeveeApp
        val byUser = intent.getBooleanExtra(Renew.BY_USER, false)
        val how = when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_SUCCESS -> Updates.End.Done
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val asks = IntentCompat.getParcelableExtra(intent, Intent.EXTRA_INTENT, Intent::class.java)
                when {
                    !byUser -> Updates.End.Asks
                    asks != null && runCatching { app.startActivity(asks.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }.isSuccess -> Updates.End.Asks
                    else -> Updates.End.Broken
                }
            }
            PackageInstaller.STATUS_FAILURE_ABORTED -> Updates.End.Dropped
            PackageInstaller.STATUS_FAILURE_STORAGE -> Updates.End.NoRoom
            PackageInstaller.STATUS_FAILURE_CONFLICT -> Updates.End.NotOurs
            else -> Updates.End.Broken
        }
        app.renew.updates.ended(intent.getIntExtra(Renew.TURN, 0), how, byUser)
    }
}

class RenewJob : JobService() {
    private var work: Job? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val app = application as EeveeApp
        work = app.scope.launch {
            app.renew.tick()
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        work?.cancel()
        return false
    }
}
