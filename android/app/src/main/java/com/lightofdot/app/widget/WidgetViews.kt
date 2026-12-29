package com.lightofdot.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import com.lightofdot.app.MainActivity
import com.lightofdot.app.R
import com.lightofdot.app.assistant.ShortcutActivity
import com.lightofdot.app.assistant.ShowLink
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.playback.ShowNotification
import com.lightofdot.app.playback.ShowService
import com.lightofdot.app.ui.StillPictures

/**
 * Draws a widget (spec/widgets.md) as the views the home screen puts up in the app's name. The layouts are in
 * `res/layout/widget_*.xml` and take their colours from the resources, so they follow the device's light or
 * dark appearance by themselves.
 */
object WidgetViews {
    /** The pictures are drawn at these sizes and cut to fit: modest, because the home screen keeps them. */
    private const val LARGE_WIDTH = 480
    private const val LARGE_HEIGHT = 320
    private const val SMALL_WIDTH = 240
    private const val SMALL_HEIGHT = 160

    /** [options] say how much room the widget has with the device upright and on its side. */
    suspend fun build(context: Context, kind: WidgetKind, content: WidgetContent, options: Bundle): RemoteViews {
        if (content.connectFirst || content.tiles.isEmpty()) return connectFirst(context)
        val upright = layout(
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH),
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT),
        )
        val onItsSide = layout(
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH),
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT),
        )
        val views = views(context, kind, content, upright)
        return if (upright == onItsSide) views else RemoteViews(views(context, kind, content, onItsSide), views)
    }

    /** A home screen that does not say how much room there is gets the usual layout. */
    private fun layout(widthDp: Int, heightDp: Int) =
        WidgetLayout.of(widthDp.takeIf { it > 0 } ?: USUAL_DP, heightDp.takeIf { it > 0 } ?: USUAL_DP)

    private suspend fun views(context: Context, kind: WidgetKind, content: WidgetContent, layout: WidgetLayout): RemoteViews =
        when (kind) {
            WidgetKind.SHOW -> show(context, content.tiles.first(), layout)
            WidgetKind.SHOWS -> shows(context, content, layout)
        }

    private suspend fun show(context: Context, tile: WidgetTile, layout: WidgetLayout): RemoteViews {
        val views = RemoteViews(context.packageName, if (layout.inARow) R.layout.widget_show_row else R.layout.widget_show)
        fill(context, views, tile, StillPictures.of(tile.show, LARGE_WIDTH, LARGE_HEIGHT))
        val where = tile.playing?.where
        views.setTextViewText(R.id.widget_place, where.orEmpty())
        views.setViewVisibility(R.id.widget_place, if (where == null) View.GONE else View.VISIBLE)
        return views
    }

    private suspend fun shows(context: Context, content: WidgetContent, layout: WidgetLayout): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_shows)
        views.setTextViewText(R.id.widget_headline, content.headline)
        views.setTextViewText(R.id.widget_stop_all, content.stopLabel.orEmpty())
        views.setViewVisibility(R.id.widget_stop_all, if (content.stopLabel == null) View.GONE else View.VISIBLE)
        views.setOnClickPendingIntent(R.id.widget_stop_all, stop(context, null))
        views.removeAllViews(R.id.widget_tiles)
        for (tile in content.tiles.take(layout.tiles)) {
            val item = RemoteViews(context.packageName, if (layout.names) R.layout.widget_tile else R.layout.widget_tile_low)
            fill(context, item, tile, StillPictures.of(tile.show, SMALL_WIDTH, SMALL_HEIGHT))
            views.addView(R.id.widget_tiles, item)
        }
        return views
    }

    /** The picture, the name and the button, which every tile has. */
    private fun fill(context: Context, views: RemoteViews, tile: WidgetTile, picture: Bitmap) {
        val show = tile.show
        views.setImageViewBitmap(R.id.widget_picture, picture)
        views.setTextViewText(R.id.widget_name, show.name)
        views.setContentDescription(R.id.widget_open, L10n.homeOpenShow(show.name))
        views.setOnClickPendingIntent(R.id.widget_open, open(context, ShowLink.forShow(show.id)))
        val playing = tile.playing
        if (playing == null) {
            views.setImageViewResource(R.id.widget_button, R.drawable.ic_widget_play)
            views.setInt(R.id.widget_button, "setBackgroundResource", R.drawable.widget_button_start)
            views.setContentDescription(R.id.widget_button, L10n.widgetStart(show.name))
            views.setOnClickPendingIntent(R.id.widget_button, start(context, show.id, tile.placeKey))
        } else {
            views.setImageViewResource(R.id.widget_button, R.drawable.ic_widget_stop)
            views.setInt(R.id.widget_button, "setBackgroundResource", R.drawable.widget_button_stop)
            views.setContentDescription(R.id.widget_button, L10n.playingStopIn(show.name, playing.placeName))
            views.setOnClickPendingIntent(R.id.widget_button, stop(context, playing.placeId))
        }
    }

    private fun connectFirst(context: Context): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_connect)
        views.setTextViewText(R.id.widget_connect, L10n.widgetConnectFirst)
        views.setOnClickPendingIntent(android.R.id.background, open(context, link = null))
        return views
    }

    /** Opens the app, on a show's screen when [link] names one. It starts nothing, like any link. */
    private fun open(context: Context, link: String?): PendingIntent {
        val intent = Intent(context, MainActivity::class.java)
        if (link == null) {
            intent.setAction(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        } else {
            intent.setAction(Intent.ACTION_VIEW).setData(Uri.parse(link))
        }
        return PendingIntent.getActivity(context, 0, intent, FLAGS)
    }

    /**
     * Starts a show without bringing the app up: the service plays it. While the app may not show its
     * notification it cannot play behind other apps, so the button opens the app instead and the show plays
     * there, as from the app's shortcuts; that is also where the person is asked to allow the notification.
     */
    private fun start(context: Context, showId: String, placeKey: String?): PendingIntent {
        if (!ShowNotification.canShow(context)) {
            return PendingIntent.getActivity(context, 0, ShortcutActivity.playIntent(context, showId, placeKey), FLAGS)
        }
        val intent = Intent(context, ShowService::class.java)
            .setAction(ShowService.ACTION_PLAY)
            .setData(Uri.parse(ShowLink.forPlaying(showId, placeKey)))
        return PendingIntent.getForegroundService(context, 0, intent, FLAGS)
    }

    /** Stops the show of a place, which is named by its key, or every show. */
    private fun stop(context: Context, placeKey: String?): PendingIntent {
        val intent = Intent(context, WidgetStopReceiver::class.java).setAction(WidgetStopReceiver.ACTION_STOP)
        if (placeKey != null) intent.setData(Uri.parse(ShowLink.forPlaying(STOPPING, placeKey)))
        return PendingIntent.getBroadcast(context, 0, intent, FLAGS)
    }

    private const val FLAGS = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

    /** Stands where a show's id would in the link of a Stop, which is about a place and not about a show. */
    private const val STOPPING = "any"
    private const val USUAL_DP = 250
}
