package com.lightofdot.app

import android.content.Intent
import android.content.pm.ApplicationInfo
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
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalView
import androidx.core.graphics.drawable.toDrawable
import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.playback.ShowRemote
import com.lightofdot.app.ui.AddBridgeScreen
import com.lightofdot.app.ui.ConnectScreen
import com.lightofdot.app.ui.DotColors
import com.lightofdot.app.ui.EditorScreen
import com.lightofdot.app.ui.HomeScreen
import com.lightofdot.app.ui.IncomingShowDialog
import com.lightofdot.app.ui.IntroField
import com.lightofdot.app.ui.IntroOverlay
import com.lightofdot.app.ui.LightOfDotTheme
import com.lightofdot.app.ui.NoticeDialog
import com.lightofdot.app.ui.PairScreen
import com.lightofdot.app.ui.SettingsScreen
import com.lightofdot.app.ui.ShowScreen

class MainActivity : ComponentActivity() {

    private val viewModel: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before the first frame the bars follow the window's own appearance, which from Android 12 on is the
        // one chosen in Settings (see SystemAppearance) and before that the device's. The app's choice is
        // applied just below, whatever the version.
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT),
        )
        super.onCreate(savedInstanceState)
        // Only for a fresh start: after a rotation the screen it opened is already there.
        if (savedInstanceState == null) {
            // `--ei demoBridges 2` starts demo mode with two bridges that are not there, for checks and
            // pictures (spec/bridges.md, section 6).
            intent?.getIntExtra("demoBridges", 0)?.takeIf { it > 0 }?.let { viewModel.showDemoBridges(it) }
            followLink(intent)
        }
        // The intro (spec/intro.md) plays when the app is started from its icon: not after a rotation, not
        // when a link, a shortcut or the notification opened the app, and not with `--ez intro false`.
        val heldAt = introHeldAt()
        var introShowing by mutableStateOf(
            heldAt != null || (savedInstanceState == null && intent?.action == Intent.ACTION_MAIN &&
                intent?.getBooleanExtra("intro", true) != false && viewModel.stack.isEmpty()),
        )
        setContent {
            val dark = viewModel.appearance.isDark(deviceIsDark = isSystemInDarkTheme())
            LightOfDotTheme(dark = dark) {
                // The clock and the icons in the system bars have to be readable on the page behind them:
                // dark on the light page, light on the dark one, also when the device itself is the other
                // way round. What is behind the screens while they move takes the page's colour too.
                val page = DotColors.Background
                DisposableEffect(dark, page, introShowing) {
                    // The intro's field is dark whatever the appearance.
                    val bars = if (dark || introShowing) {
                        SystemBarStyle.dark(Color.TRANSPARENT)
                    } else {
                        SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT)
                    }
                    enableEdgeToEdge(statusBarStyle = bars, navigationBarStyle = bars)
                    window.setBackgroundDrawable((if (introShowing) IntroField else page).toArgb().toDrawable())
                    onDispose {}
                }
                AppRoot(viewModel)
                if (introShowing) {
                    IntroOverlay(
                        // A show that came in, something to say about one, or a screen that was asked for.
                        interrupted = viewModel.incomingShow != null || viewModel.notice != null || viewModel.stack.isNotEmpty(),
                        heldAt = heldAt,
                    ) { introShowing = false }
                }
            }
        }
    }

    /**
     * `--ef introAt 1.2` holds the intro still at that many seconds, to compare it with the other apps'.
     * Only builds made for development listen to it.
     */
    private fun introHeldAt(): Double? {
        val debuggable = applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        val at = intent?.getFloatExtra("introAt", -1f) ?: -1f
        return if (debuggable && at >= 0f) at.toDouble() else null
    }

    /** The app was already running when a link, the notification or a shortcut asked for it. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        followLink(intent)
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
     * Follows a link the app was opened with. `lightofhuedot://show/<id>` opens that show's screen.
     * `lightofhuedot://import/<token>` carries a show someone shared: the app shows what it is and asks
     * whether to add it. That is all a link does. It can come from any app or web page, so it never starts a
     * show and never adds one by itself, and what it carries is read by the link reader and nothing else.
     */
    private fun followLink(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW) return
        // Reopened from the recent apps: the link was followed the first time.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        val link = intent.dataString ?: return
        val showId = ShowLink.showId(link)
        when {
            showId != null -> viewModel.openShow(showId)
            ShowLink.carriesShow(link) -> viewModel.receiveLink(link)
        }
    }
}

/** Picks the screen to show from the app's phase and its stack of opened screens. */
@Composable
fun AppRoot(vm: AppViewModel) {
    val view = LocalView.current
    val stayAwake = vm.keepAwake && vm.sessions.isNotEmpty()
    DisposableEffect(view, stayAwake) {
        view.keepScreenOn = stayAwake
        onDispose { view.keepScreenOn = false }
    }

    BackHandler(enabled = vm.stack.isNotEmpty()) { vm.back() }

    // Home is not drawn while another screen is on top of it. How far its cards are scrolled is kept here,
    // so that coming back from a show finds them where they were. Another bridge, or demo mode, starts at
    // the top again.
    val homeGrid = rememberSaveable(vm.demo, vm.firstBridgeId, saver = LazyGridState.Saver) { LazyGridState() }

    Box(Modifier.fillMaxSize().background(DotColors.Background).safeDrawingPadding()) {
        val top = vm.stack.lastOrNull()
        when {
            vm.phase == Phase.CONNECT && top is Screen.Pairing -> PairScreen(vm)
            vm.phase == Phase.CONNECT -> ConnectScreen(vm)
            // One more bridge, or one paired again, from Settings.
            top is Screen.Pairing -> PairScreen(vm)
            top is Screen.AddBridge -> AddBridgeScreen(vm)
            top is Screen.Editor -> EditorScreen(vm)
            top is Screen.Show -> ShowScreen(vm, top.showId)
            top is Screen.Settings -> SettingsScreen(vm)
            else -> HomeScreen(vm, homeGrid)
        }
    }

    // A show that arrived in a link, and what there is to say about a link, lie over whichever screen is up.
    IncomingShowDialog(vm)
    NoticeDialog(vm)
}
