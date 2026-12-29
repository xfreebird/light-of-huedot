package com.lightofdot.app

import android.app.Application
import android.content.Context
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.lightofdot.app.data.Storage

/**
 * Holds the one view model of the app, which plays the shows. It is there while the app has a screen, as it
 * always was, and it is also there without one while a show plays that was started from a widget
 * (spec/widgets.md, section 3): the service asks for it then, and a screen that opens in the meantime takes
 * over the same one, with the show it plays.
 *
 * It goes when the last screen closes for good, and when the service has nothing left to do and there is no
 * screen. Everything here runs on the main thread.
 */
object AppHost {
    private val store = ViewModelStore()
    private var screens = 0

    /** The view model for a screen of the app that has just been created. */
    fun forScreen(app: Application): AppViewModel {
        screens += 1
        return viewModel(app, onScreen = true)
    }

    /** The view model for the service. One that is made here behaves as the app does behind other apps. */
    fun withoutScreen(app: Application): AppViewModel = viewModel(app, onScreen = screens > 0)

    /** Whether there is anything to play on: a bridge is paired, or demo mode is on. */
    fun isSetUp(context: Context): Boolean = Storage(context).let { it.demo || it.loadBridges().isNotEmpty() }

    /** A screen is gone. It is [forGood] unless the system is only making it again, as after a rotation. */
    fun screenGone(forGood: Boolean) {
        screens -= 1
        if (forGood) clearWithoutScreen()
    }

    /** The service has ended: without a screen nobody needs the view model any more. */
    fun serviceGone() = clearWithoutScreen()

    private fun clearWithoutScreen() {
        if (screens == 0) store.clear()
    }

    private fun viewModel(app: Application, onScreen: Boolean): AppViewModel {
        val factory = viewModelFactory { initializer { AppViewModel(app, onScreen) } }
        return ViewModelProvider(store, factory)[AppViewModel::class.java]
    }
}
