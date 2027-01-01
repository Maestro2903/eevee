package com.eevee.android.ui

import android.Manifest
import android.content.pm.PackageManager
import android.util.Size
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceOrientedMeteringPointFactory
import androidx.camera.core.resolutionselector.AspectRatioStrategy
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.eevee.android.R
import com.eevee.android.core.Phase
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.common.GlobalHistogramBinarizer
import com.google.zxing.common.HybridBinarizer
import java.util.concurrent.Executors
import kotlin.math.roundToInt
import kotlinx.coroutines.delay

@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun PairingPage(pair: (String) -> Boolean, notice: (String) -> Unit) {
    var scans by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { yes -> if (yes) scans = true else notice("Eevee needs the camera to scan the code. Allow it in your phone’s Settings, under Apps, then Eevee.") }
    if (scans) {
        BackHandler { scans = false }
        Scanner({ scans = false }) { code -> if (pair(code)) { scans = false; true } else false }
        return
    }
    Surface(Modifier.fillMaxSize()) {
        Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 32.dp), Arrangement.spacedBy(28.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
            Flower(Phase.Listening, Modifier.size(132.dp))
            Text("Connect to your Mac", style = MaterialTheme.typography.displaySmall, textAlign = TextAlign.Center)
            Column(Modifier.widthIn(max = 420.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                for ((n, step) in listOf("Install Eevee on your Mac from github.com/Maestro2903/eevee", "On your Mac, open Eevee’s Settings, then Phone", "Press Add phone there, and scan it with this phone").withIndex()) Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(36.dp).background(MaterialTheme.colorScheme.primaryContainer, CircleShape), Alignment.Center) { Text("${n + 1}", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onPrimaryContainer) }
                    Text(step, Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                }
            }
            Column(Modifier.widthIn(max = 420.dp).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                val tall = ButtonDefaults.MediumContainerHeight
                Button(
                    onClick = { if (ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) scans = true else ask.launch(Manifest.permission.CAMERA) },
                    shapes = ButtonDefaults.shapesFor(tall), modifier = Modifier.fillMaxWidth().heightIn(tall), contentPadding = ButtonDefaults.contentPaddingFor(tall),
                ) {
                    Icon(painterResource(R.drawable.ic_qr_code_scanner), null, Modifier.size(ButtonDefaults.iconSizeFor(tall)))
                    Text("Scan the code", Modifier.padding(start = ButtonDefaults.iconSpacingFor(tall)), style = ButtonDefaults.textStyleFor(tall))
                }
            }
        }
    }
}

@Composable
private fun Scanner(close: () -> Unit, found: (String) -> Boolean) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val view = remember { PreviewView(context) }
    val take by rememberUpdatedState(found)
    var wrong by remember { mutableStateOf(false) }
    var camera by remember { mutableStateOf<Camera?>(null) }
    LaunchedEffect(camera) {
        val now = camera ?: return@LaunchedEffect
        val middle = SurfaceOrientedMeteringPointFactory(1f, 1f).createPoint(0.5f, 0.5f, 0.35f)
        runCatching { now.cameraControl.startFocusAndMetering(FocusMeteringAction.Builder(middle, FocusMeteringAction.FLAG_AE).disableAutoCancel().build()) }
        val can = now.cameraInfo.exposureState
        if (!can.isExposureCompensationSupported) return@LaunchedEffect
        val step = can.exposureCompensationStep.toFloat()
        while (true) for (dark in DARKER) {
            runCatching { now.cameraControl.setExposureCompensationIndex((dark / step).roundToInt().coerceIn(can.exposureCompensationRange.lower, can.exposureCompensationRange.upper)) }
            delay(1_400)
        }
    }
    DisposableEffect(owner) {
        val eyes = Executors.newSingleThreadExecutor()
        val main = ContextCompat.getMainExecutor(context)
        val coming = ProcessCameraProvider.getInstance(context)
        var over = false
        coming.addListener({
            if (over) return@addListener
            val provider = runCatching { coming.get() }.getOrNull() ?: return@addListener
            val seen = Preview.Builder().setResolutionSelector(sharp()).build().apply { surfaceProvider = view.surfaceProvider }
            val reads = ImageAnalysis.Builder().setResolutionSelector(sharp()).setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST).build()
            reads.setAnalyzer(eyes) { image -> image.use(::read)?.let { text -> main.execute { if (!over && take(text)) over = true else if (!over) wrong = true } } }
            runCatching { provider.unbindAll(); camera = provider.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, seen, reads) }
        }, main)
        onDispose {
            over = true
            if (coming.isDone) runCatching { coming.get().unbindAll() }
            eyes.shutdown()
        }
    }
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        AndroidView({ view }, Modifier.fillMaxSize())
        Box(Modifier.fillMaxSize().safeDrawingPadding().padding(16.dp)) {
            FilledTonalIconButton(onClick = close, Modifier.align(Alignment.TopStart)) { Icon(painterResource(R.drawable.ic_close), "Close") }
            Surface(Modifier.align(Alignment.BottomCenter), shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                Text(if (wrong) "That isn’t a code from Eevee" else "Point at the code on your Mac", Modifier.padding(horizontal = 22.dp, vertical = 14.dp))
            }
        }
    }
}

private fun read(image: ImageProxy): String? {
    val plane = image.planes[0]
    val bytes = ByteArray(plane.buffer.remaining()).also(plane.buffer::get)
    return read(bytes, plane.rowStride, image.width, image.height)
}

private val DARKER = listOf(0f, -1f, -2f, -3f)
private val LOOKS = mapOf(DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE), DecodeHintType.TRY_HARDER to true)

private fun sharp() = ResolutionSelector.Builder().setAspectRatioStrategy(AspectRatioStrategy.RATIO_4_3_FALLBACK_AUTO_STRATEGY)
    .setResolutionStrategy(ResolutionStrategy(Size(1600, 1200), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER)).build()

fun read(bytes: ByteArray, stride: Int, width: Int, height: Int): String? {
    val light = PlanarYUVLuminanceSource(bytes, stride, height, 0, 0, width, height, false)
    for (way in listOf(HybridBinarizer(light), GlobalHistogramBinarizer(light))) runCatching { return MultiFormatReader().decode(BinaryBitmap(way), LOOKS).text }
    return null
}
