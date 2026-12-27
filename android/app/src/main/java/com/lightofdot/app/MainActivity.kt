package com.lightofdot.app

import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.os.SystemClock
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalView
import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.ui.ConnectScreen
import com.lightofdot.app.ui.DotColors
import com.lightofdot.app.ui.EditorScreen
import com.lightofdot.app.ui.HomeScreen
import com.lightofdot.app.ui.LightOfDotTheme
import com.lightofdot.app.ui.PairScreen
import com.lightofdot.app.ui.SettingsScreen
import com.lightofdot.app.ui.ShowScreen

class MainActivity : ComponentActivity() {

    private val viewModel: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before the first frame the bars follow the device; the app's own choice is applied just below.
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)
        // Only for a fresh start: after a rotation the screen it opened is already there.
        if (savedInstanceState == null) openLinkedShow(intent)
        setContent {
            val dark = viewModel.appearance.isDark(deviceIsDark = isSystemInDarkTheme())
            // The clock and the icons in the system bars have to be readable on the page behind them.
            DisposableEffect(dark) {
                val bars = if (dark) {
                    SystemBarStyle.dark(Color.TRANSPARENT)
                } else {
                    SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
                }
                enableEdgeToEdge(statusBarStyle = bars, navigationBarStyle = bars)
                onDispose {}
            }
            LightOfDotTheme(dark = dark) {
                AppRoot(viewModel)
            }
        }
    }

    /** The app was already running when a link, the notification or a shortcut asked for it. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        openLinkedShow(intent)
    }

    override fun onStart() {
        super.onStart()
        viewModel.onForeground()
    }

    override fun onResume() {
        super.onResume()
        // A launcher shortcut or an assistant asked for a show to play, and the app is now there to play it.
        ShowRemote.takePlayRequest(SystemClock.elapsedRealtime())?.let { viewModel.openShowAndPlay(it) }
    }

    override fun onStop() {
        // The view model decides what this means for a show: it carries on behind its notification, or waits.
        viewModel.onBackground()
        super.onStop()
    }

    /**
     * Opens the screen of the show a link names (`lightofhuedot://show/<id>`). That is all a link does: it
     * can come from any app or web page, so it never starts the show.
     */
    private fun openLinkedShow(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        // Reopened from the recent apps: the link was followed the first time.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        ShowLink.showId(intent.dataString)?.let { viewModel.openShow(it) }
    }
}

/** Picks the screen to show from the app's phase and its stack of opened screens. */
@Composable
fun AppRoot(vm: AppViewModel) {
    val view = LocalView.current
    val stayAwake = vm.keepAwake && vm.activeShowId != null
    DisposableEffect(view, stayAwake) {
        view.keepScreenOn = stayAwake
        onDispose { view.keepScreenOn = false }
    }

    BackHandler(enabled = vm.stack.isNotEmpty()) { vm.back() }

    Box(Modifier.fillMaxSize().background(DotColors.Background).safeDrawingPadding()) {
        val top = vm.stack.lastOrNull()
        when {
            vm.phase == Phase.CONNECT && top is Screen.Pairing -> PairScreen(vm)
            vm.phase == Phase.CONNECT -> ConnectScreen(vm)
            top is Screen.Editor -> EditorScreen(vm)
            top is Screen.Show -> ShowScreen(vm, top.showId)
            top is Screen.Settings -> SettingsScreen(vm)
            else -> HomeScreen(vm)
        }
    }
}
