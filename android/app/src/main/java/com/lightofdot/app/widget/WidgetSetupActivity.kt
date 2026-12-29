package com.lightofdot.app.widget

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.lightofdot.app.data.Storage
import com.lightofdot.app.l10n.L10n
import com.lightofdot.app.shows.ShowConfig
import com.lightofdot.app.ui.Button
import com.lightofdot.app.ui.ContentMaxWidth
import com.lightofdot.app.ui.Dot
import com.lightofdot.app.ui.DotColors
import com.lightofdot.app.ui.LightOfDotTheme
import com.lightofdot.app.ui.ShowIllustration
import com.lightofdot.app.ui.TextButton
import com.lightofdot.app.ui.focusEdge
import kotlinx.coroutines.launch

/**
 * Sets one widget up (spec/widgets.md, section 2): its show or its four shows, and the place they play in.
 * The home screen opens it when the person asks to change the widget, and before Android 12 also when they
 * put the widget there. It plays nothing and asks no bridge: the places are the ones the app knows.
 */
class WidgetSetupActivity : ComponentActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val widgetId = intent?.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, NONE) ?: NONE
        val answer = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
        // Left without Save, a new widget is not put on the home screen, and one that is there stays as it is.
        setResult(Activity.RESULT_CANCELED, answer)
        val kind = if (widgetId == NONE) null else Widgets.kindOf(this, widgetId)
        if (kind == null) {
            finish()
            return
        }
        val memory = WidgetMemory(this)
        val facts = Widgets.facts(this)
        val appearance = Storage(this).appearance
        setContent {
            LightOfDotTheme(dark = appearance.isDark(deviceIsDark = isSystemInDarkTheme())) {
                WidgetSetup(
                    kind = kind,
                    before = memory.choice(widgetId),
                    facts = facts,
                    onCancel = { finish() },
                    onSave = { choice ->
                        memory.choose(widgetId, choice)
                        val app = applicationContext
                        Widgets.scope.launch { Widgets.draw(app, kind, intArrayOf(widgetId)) }
                        setResult(Activity.RESULT_OK, answer)
                        finish()
                    },
                )
            }
        }
    }

    /** Escape goes back, as everywhere in the app (spec/keyboard.md). */
    override fun onKeyUp(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode == KeyEvent.KEYCODE_ESCAPE && event.hasNoModifiers()) {
            finish()
            return true
        }
        return super.onKeyUp(keyCode, event)
    }

    private companion object {
        const val NONE = AppWidgetManager.INVALID_APPWIDGET_ID
    }
}

@Composable
private fun WidgetSetup(
    kind: WidgetKind,
    before: WidgetChoice,
    facts: WidgetFacts,
    onCancel: () -> Unit,
    onSave: (WidgetChoice) -> Unit,
) {
    var showIds by rememberSaveable(saver = ShowIds) {
        mutableStateOf(WidgetContent.showsOf(kind, before, facts.shows).map { it.id })
    }
    var placeKey by rememberSaveable { mutableStateOf(before.placeKey) }
    var tile by rememberSaveable { mutableIntStateOf(0) }
    val offered = remember(facts) { WidgetContent.offered(facts.shows) }
    val several = kind == WidgetKind.SHOWS

    Box(
        modifier = Modifier.fillMaxSize().background(DotColors.Background).safeDrawingPadding(),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(Modifier.widthIn(max = ContentMaxWidth).fillMaxSize()) {
            Text(
                text = if (several) L10n.widgetShowsName else L10n.widgetShowName,
                style = MaterialTheme.typography.headlineSmall,
                fontWeight = FontWeight.SemiBold,
                color = DotColors.Text,
                modifier = Modifier.padding(horizontal = 20.dp, vertical = 14.dp).semantics { heading() },
            )
            if (several) {
                // The tiles as they will stand on the widget. The one with the edge takes the next show pressed.
                Row(
                    modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(bottom = 12.dp).selectableGroup(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    showIds.forEachIndexed { index, id ->
                        val show = offered.firstOrNull { it.id == id } ?: return@forEachIndexed
                        ShowChoice(show, selected = index == tile, role = Role.Tab, modifier = Modifier.weight(1f)) { tile = index }
                    }
                }
            }
            LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 100.dp),
                modifier = Modifier.weight(1f).fillMaxWidth(),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(offered, key = { it.id }) { show ->
                    ShowChoice(show, selected = showIds.getOrNull(tile) == show.id, role = Role.RadioButton) {
                        showIds = showIds.mapIndexed { index, id -> if (index == tile) show.id else id }
                    }
                }
                item(key = "places", span = { GridItemSpan(maxLineSpan) }) {
                    Places(facts.places, placeKey) { placeKey = it }
                }
            }
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onCancel) { Text(L10n.commonCancel) }
                Button(onClick = { onSave(WidgetChoice(showIds, placeKey)) }) { Text(L10n.commonSave) }
            }
        }
    }
}

/** A show to choose: its picture and its name. */
@Composable
private fun ShowChoice(
    show: ShowConfig,
    selected: Boolean,
    role: Role,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val shape = RoundedCornerShape(14.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(if (selected) DotColors.SurfaceHigh else DotColors.Surface)
            .border(2.dp, if (selected) DotColors.Accent else Color.Transparent, shape)
            .focusEdge(shape)
            .selectable(selected = selected, role = role, onClick = onClick)
            .padding(6.dp),
    ) {
        ShowIllustration(show = show, modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(9.dp)), animated = false)
        Text(
            text = show.name,
            style = MaterialTheme.typography.labelMedium,
            color = DotColors.Text,
            textAlign = TextAlign.Center,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.fillMaxWidth().padding(top = 5.dp),
        )
    }
}

/** Where the widget's shows play: the place chosen in the app, or one of the places, bridge by bridge. */
@Composable
private fun Places(places: List<WidgetPlace>, chosen: String?, onChoose: (String?) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(top = 14.dp).selectableGroup()) {
        Text(
            text = L10n.homePlacePickerTitle,
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            color = DotColors.Text,
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 6.dp).semantics { heading() },
        )
        PlaceChoice(L10n.widgetCurrentPlace, selected = chosen == null) { onChoose(null) }
        var bridge: String? = null
        for (place in places) {
            if (place.bridge != bridge) {
                bridge = place.bridge
                Text(
                    text = bridge.orEmpty(),
                    style = MaterialTheme.typography.labelLarge,
                    color = DotColors.TextDim,
                    modifier = Modifier.padding(start = 6.dp, top = 12.dp, bottom = 2.dp).semantics { heading() },
                )
            }
            PlaceChoice(place.name, selected = chosen == place.key) { onChoose(place.key) }
        }
    }
}

@Composable
private fun PlaceChoice(name: String, selected: Boolean, onClick: () -> Unit) {
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .focusEdge(shape)
            .selectable(selected = selected, role = Role.RadioButton, onClick = onClick)
            .heightIn(min = 48.dp)
            .padding(horizontal = 6.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = name,
            style = MaterialTheme.typography.bodyLarge,
            color = if (selected) DotColors.Accent else DotColors.Text,
            modifier = Modifier.weight(1f),
        )
        if (selected) Dot(diameter = 22.dp, color = DotColors.Accent, level = 1f)
    }
}

/** Keeps the chosen shows over a rotation. */
private val ShowIds = listSaver<androidx.compose.runtime.MutableState<List<String>>, String>(
    save = { it.value },
    restore = { mutableStateOf(it) },
)
