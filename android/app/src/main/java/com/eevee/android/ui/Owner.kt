package com.eevee.android.ui

import android.app.Activity
import android.app.KeyguardManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG
import android.hardware.biometrics.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.CancellationSignal
import android.view.WindowManager
import androidx.activity.compose.LocalActivity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import kotlin.coroutines.resume
import kotlinx.coroutines.suspendCancellableCoroutine

private var hidden = 0

@Composable
fun Unseen() {
    val activity = LocalActivity.current ?: return
    DisposableEffect(activity) {
        fun hide(on: Boolean) = if (Build.VERSION.SDK_INT >= 33) activity.setRecentsScreenshotEnabled(!on) else if (on) activity.window.addFlags(WindowManager.LayoutParams.FLAG_SECURE) else activity.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        hidden += 1
        hide(true)
        onDispose {
            hidden -= 1
            if (hidden == 0) hide(false)
        }
    }
}

suspend fun Activity.isOwner(why: String): Boolean? {
    val kinds = BIOMETRIC_STRONG or DEVICE_CREDENTIAL
    if (getSystemService(BiometricManager::class.java).canAuthenticate(kinds) != BiometricManager.BIOMETRIC_SUCCESS) return if (getSystemService(KeyguardManager::class.java).isDeviceSecure) false else null
    return suspendCancellableCoroutine { waits ->
        val over = CancellationSignal()
        waits.invokeOnCancellation { over.cancel() }
        BiometricPrompt.Builder(this).setTitle(why).setAllowedAuthenticators(kinds).build().authenticate(
            over, mainExecutor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) { if (waits.isActive) waits.resume(true) }
                override fun onAuthenticationError(code: Int, text: CharSequence) { if (waits.isActive) waits.resume(false) }
            },
        )
    }
}
