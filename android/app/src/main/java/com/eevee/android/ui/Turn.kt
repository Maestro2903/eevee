package com.eevee.android.ui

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
import androidx.compose.runtime.key
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import com.eevee.android.R
import com.eevee.android.core.Eevee

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun TurnPage(eevee: Eevee) {
    val url = eevee.handedOver ?: return
    BackHandler { eevee.finishTurn(false) }
    Scaffold(topBar = {
        TopAppBar(
            { Text("Your turn") }, navigationIcon = { IconButton(onClick = { eevee.finishTurn(false) }, shapes = IconButtonDefaults.shapes()) { Icon(painterResource(R.drawable.ic_close), "Stop") } },
            actions = { Button(onClick = { eevee.finishTurn(true) }, shapes = ButtonDefaults.shapes(), modifier = Modifier.padding(end = 12.dp)) { Text("Done") } },
        )
    }) { inside -> key(url) { AndroidView({ LiveWeb(it, url) }, Modifier.fillMaxSize().padding(inside).imePadding(), onRelease = LiveWeb::end) } }
}
