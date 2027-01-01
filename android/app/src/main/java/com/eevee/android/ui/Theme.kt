package com.eevee.android.ui

import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.LocalActivity
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.Typography
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import com.eevee.android.R
import com.eevee.android.core.Prefs

val TextStyle.numbers get() = copy(fontFeatureSettings = "tnum")
val Petal = Color(0xFFCFB2F0)

@OptIn(ExperimentalTextApi::class)
private fun sans(round: Float, vararg weights: Int) = FontFamily(
    weights.map {
        Font(R.font.google_sans_flex, FontWeight(it), variationSettings = FontVariation.Settings(FontVariation.weight(it), FontVariation.Setting("ROND", round)))
    },
)

private val Text = sans(0f, 400, 500, 600, 700)
private val Round = sans(100f, 500, 600, 700)

private val Type = Typography().run {
    fun TextStyle.round(weight: Int = 600) = copy(fontFamily = Round, fontWeight = FontWeight(weight))
    fun TextStyle.plain() = copy(fontFamily = Text)
    Typography(
        displayLarge = displayLarge.round(), displayMedium = displayMedium.round(), displaySmall = displaySmall.round(),
        headlineLarge = headlineLarge.round(), headlineMedium = headlineMedium.round(), headlineSmall = headlineSmall.round(),
        titleLarge = titleLarge.round(), titleMedium = titleMedium.round(500), titleSmall = titleSmall.plain(),
        bodyLarge = bodyLarge.plain(), bodyMedium = bodyMedium.plain(), bodySmall = bodySmall.plain(),
        labelLarge = labelLarge.plain(), labelMedium = labelMedium.plain(), labelSmall = labelSmall.plain(),
    )
}

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun EeveeTheme(prefs: Prefs, content: @Composable () -> Unit) {
    val dark = when (prefs.look) { Prefs.Look.System -> isSystemInDarkTheme(); Prefs.Look.Light -> false; Prefs.Look.Dark -> true }
    val context = LocalContext.current
    val window = LocalActivity.current as? ComponentActivity
    LaunchedEffect(dark, window) {
        val clear = android.graphics.Color.TRANSPARENT
        val style = if (dark) SystemBarStyle.dark(clear) else SystemBarStyle.light(clear, clear)
        window?.enableEdgeToEdge(style, style)
    }
    val colors = when {
        prefs.wallpaper && dark -> dynamicDarkColorScheme(context)
        prefs.wallpaper -> dynamicLightColorScheme(context)
        dark -> Dark
        else -> Light
    }
    MaterialExpressiveTheme(colorScheme = colors, motionScheme = MotionScheme.expressive(), typography = Type, content = content)
}
