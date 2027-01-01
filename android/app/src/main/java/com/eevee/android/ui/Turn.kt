package com.eevee.android.ui

import android.annotation.SuppressLint
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.eevee.android.R
import com.eevee.android.alone.Own

@SuppressLint("SetJavaScriptEnabled")
@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun TurnPage(own: Own) {
    val url = own.turn ?: return
    BackHandler { own.handedBack(false) }
    Scaffold(topBar = {
        TopAppBar(
            { Text("Your turn") }, navigationIcon = { IconButton(onClick = { own.handedBack(false) }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_close), "Stop") } },
            actions = { Button(onClick = { own.handedBack(true) }, shapes = ButtonDefaults.shapes(), modifier = Modifier.padding(end = 8.dp)) { Text("Done") } },
        )
    }) { inside ->
        AndroidView({ context ->
            WebView(context).apply {
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.allowFileAccess = false
                settings.allowContentAccess = false
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest) = request.isForMainFrame && !Own.ours(request.url.toString())
                }
                loadUrl(url)
            }
        }, Modifier.fillMaxSize().padding(inside).imePadding(), onRelease = WebView::destroy)
    }
}
