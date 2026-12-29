import CAdwaita
import Foundation

/// The editor for a show of the person's own: steps on a timeline, each with a length, a fade and one to
/// six colours. Nothing is stored until Save.
@MainActor
final class EditorPage {
    private(set) var page: Widget!
    private unowned let host: AppWindow
    private var model: AppModel { host.model }

    private var draft: CustomShow
    private let original: CustomShow
    private let isNew: Bool
    private var selectedStep = 0
    private var selectedColor = 0
    private var preview: ShowEngine?
    private var previewWatcher: Watcher?
    private var quiet = false

    private let nameEntry = gtk_entry_new()!
    private let stage = StageView(minimumHeight: 210)
    private let stepChip = label("", "huedot-stage-chip")
    private var previewButton: Widget!
    private let timeline = hbox(spacing: 8)
    private var addStepButton: Widget!
    private let summary = label("", "huedot-secondary")
    private var later: Widget!
    private var earlier: Widget!
    private var duplicate: Widget!
    private var deleteStepButton: Widget!
    private var length: SliderRow!
    private var fade: SliderRow!
    private let paceNote = label("", "huedot-warning", wraps: true)
    private let swatches = hbox(spacing: 8)
    private let coloursNote = label("", "huedot-secondary", wraps: true)
    private let colourTitle = label("", "heading")
    private var hue: SliderRow!
    private var strength: SliderRow!
    private var brightness: SliderRow!
    private var save: Widget!

    private struct Preset {
        let name: String
        let hue: Double
        let saturation: Double
    }

    private static let presets = [
        Preset(name: L10n.colourWarmWhite, hue: 0.09, saturation: 0.25),
        Preset(name: L10n.colourAmber, hue: 0.09, saturation: 0.8),
        Preset(name: L10n.colourOrange, hue: 0.06, saturation: 1),
        Preset(name: L10n.colourRed, hue: 0, saturation: 1),
        Preset(name: L10n.colourRose, hue: 0.95, saturation: 0.6),
        Preset(name: L10n.colourMagenta, hue: 0.86, saturation: 0.9),
        Preset(name: L10n.colourViolet, hue: 0.75, saturation: 0.75),
        Preset(name: L10n.colourBlue, hue: 0.63, saturation: 0.9),
        Preset(name: L10n.colourCyan, hue: 0.52, saturation: 0.8),
        Preset(name: L10n.colourTeal, hue: 0.46, saturation: 0.8),
        Preset(name: L10n.colourGreen, hue: 0.36, saturation: 0.85),
        Preset(name: L10n.colourLime, hue: 0.22, saturation: 0.8),
    ]

    init(host: AppWindow, showID: String?) {
        self.host = host
        if let showID, let existing = host.model.customShow(id: showID) {
            draft = existing
            isNew = false
        } else {
            draft = host.model.newCustomShow()
            isNew = true
        }
        original = draft

        let left = vbox(spacing: 14)
        gtk_widget_set_hexpand(left, 1)
        let right = vbox(spacing: 14)

        // The show's name.
        gtk_entry_set_placeholder_text(nameEntry.cast(), L10n.commonName)
        gtk_entry_set_max_length(nameEntry.cast(), Int32(CustomShow.maxNameLength))
        gtk_editable_set_text(nameEntry.cast(), draft.name)
        setAccessibleLabel(nameEntry, L10n.commonName)
        addClasses(nameEntry, "title-3")
        onSignal(nameEntry, "changed") { [weak self] in
            guard let self, !self.quiet else { return }
            self.draft.name = String(cString: gtk_editable_get_text(self.nameEntry.cast()))
            self.showSave()
        }

        // The selected step as the lights will show it, or the whole show playing.
        stage.add(stepChip, horizontal: GTK_ALIGN_START, vertical: GTK_ALIGN_START)
        previewButton = iconTextButton("media-playback-start-symbolic", L10n.commonPreview, "pill") { [weak self] in
            guard let self else { return }
            if self.preview == nil {
                self.startPreview()
            } else {
                self.stopPreview()
            }
        }
        stage.add(previewButton, horizontal: GTK_ALIGN_END, vertical: GTK_ALIGN_START)
        // As tall as it needs to be, so that the steps under it are in view.
        gtk_widget_set_size_request(stage.root, -1, 250)
        gtk_widget_set_vexpand(stage.root, 0)

        // The steps, in the order they play.
        addStepButton = iconTextButton("list-add-symbolic", L10n.editorAdd, "flat") { [weak self] in
            self?.addStep()
        }
        setAccessibleLabel(addStepButton, L10n.editorAddStep)
        gtk_widget_set_valign(addStepButton, GTK_ALIGN_CENTER)
        let strip = hbox(spacing: 8)
        append(strip, timeline, addStepButton)
        setMargins(strip, top: 5, bottom: 10, start: 5, end: 5)
        let stripScroller = gtk_scrolled_window_new()!
        gtk_scrolled_window_set_policy(stripScroller.cast(), GTK_POLICY_AUTOMATIC, GTK_POLICY_NEVER)
        gtk_scrolled_window_set_child(stripScroller.cast(), strip)

        duplicate = button(L10n.editorDuplicate) { [weak self] in self?.duplicateStep() }
        earlier = button(L10n.editorEarlier) { [weak self] in self?.moveStep(by: -1) }
        setAccessibleLabel(earlier, L10n.editorMoveEarlier)
        later = button(L10n.editorLater) { [weak self] in self?.moveStep(by: 1) }
        setAccessibleLabel(later, L10n.editorMoveLater)
        deleteStepButton = button(L10n.editorDeleteStep, "destructive-action") { [weak self] in self?.deleteStep() }
        let stepActions = gtk_flow_box_new()!
        gtk_flow_box_set_selection_mode(stepActions.cast(), GTK_SELECTION_NONE)
        gtk_flow_box_set_max_children_per_line(stepActions.cast(), 4)
        gtk_flow_box_set_column_spacing(stepActions.cast(), 8)
        gtk_flow_box_set_row_spacing(stepActions.cast(), 8)
        for action in [duplicate!, earlier!, later!, deleteStepButton!] {
            gtk_flow_box_append(stepActions.cast(), action)
            // The buttons take the keyboard, not the cells they sit in.
            gtk_widget_set_focusable(gtk_widget_get_parent(action), 0)
        }

        append(left, nameEntry, stage.root, stripScroller, summary, stepActions)

        // How long the step is and how much of it is the glide to its colours.
        let timing = vbox(spacing: 14)
        addClasses(timing, "huedot-panel")
        length = SliderRow(title: L10n.editorLength, range: 0...Double(TimelineStep.durationChoices.count - 1), step: 1) { [weak self] position in
            let choices = TimelineStep.durationChoices
            let seconds = choices[min(max(Int(position.rounded()), 0), choices.count - 1)]
            self?.editStep { step in
                let share = step.durationMs > 0 ? step.fadeMs / step.durationMs : 0
                step.durationMs = seconds * 1_000
                step.fadeMs = share * step.durationMs
            }
        }
        fade = SliderRow(title: L10n.editorFade, range: 0...1, step: 0.05) { [weak self] share in
            self?.editStep { $0.fadeMs = min(max(share, 0), 1) * $0.durationMs }
        }
        append(timing, length.root, fade.root, label(L10n.editorFadeHelp, "huedot-secondary", "caption", wraps: true), paceNote)

        // The step's colours: one for all lights, or several that repeat along them.
        let colours = vbox(spacing: 12)
        addClasses(colours, "huedot-panel")
        append(colours, label(L10n.editorColours, "heading"), swatches, coloursNote)

        // The colour that is selected.
        let colour = vbox(spacing: 14)
        addClasses(colour, "huedot-panel")
        let presets = gtk_flow_box_new()!
        gtk_flow_box_set_selection_mode(presets.cast(), GTK_SELECTION_NONE)
        gtk_flow_box_set_min_children_per_line(presets.cast(), 5)
        gtk_flow_box_set_max_children_per_line(presets.cast(), 13)
        gtk_flow_box_set_column_spacing(presets.cast(), 4)
        gtk_flow_box_set_row_spacing(presets.cast(), 4)
        for preset in Self.presets {
            let rgb = RGB(hue: preset.hue, saturation: preset.saturation, value: 1)
            let swatch = Self.swatchButton(size: 34, name: preset.name, colour: { rgb }, ring: { nil }) { [weak self] in
                self?.editColor { colour in
                    colour.hue = preset.hue
                    colour.saturation = preset.saturation
                    if colour.isOff {
                        colour.brightness = 0.8
                    }
                }
            }
            gtk_flow_box_append(presets.cast(), swatch)
            gtk_widget_set_focusable(gtk_widget_get_parent(swatch), 0)
        }
        let off = Self.swatchButton(size: 34, name: L10n.editorOff, colour: { Samples.offSwatch }, ring: { nil }, crossed: true) { [weak self] in
            self?.editColor { $0.brightness = 0 }
        }
        gtk_flow_box_append(presets.cast(), off)
        gtk_widget_set_focusable(gtk_widget_get_parent(off), 0)

        hue = SliderRow(title: L10n.editorColour, range: 0...1, step: 0.005, hasLegend: true) { [weak self] value in
            self?.editColor { $0.hue = value }
        }
        strength = SliderRow(title: L10n.editorColourStrength, range: 0...1, step: 0.01, hasLegend: true) { [weak self] value in
            self?.editColor { $0.saturation = value }
        }
        brightness = SliderRow(title: L10n.commonBrightness, range: 0...1, step: 0.01, hasLegend: true) { [weak self] value in
            self?.editColor { $0.brightness = value }
        }
        append(colour, colourTitle, presets, hue.root, strength.root, brightness.root)

        append(right, timing, colours, colour)

        // A show that exists can be handed on, or removed.
        if !isNew {
            let share = iconTextButton("edit-copy-symbolic", L10n.shareAction, "pill") { [weak self] in
                guard let self else { return }
                self.host.share(self.draft.sanitized)
            }
            let delete = iconTextButton("user-trash-symbolic", L10n.editorDeleteShow, "pill", "destructive-action") { [weak self] in
                self?.askToDelete()
            }
            gtk_widget_set_hexpand(share, 1)
            gtk_widget_set_hexpand(delete, 1)
            let ends = hbox(spacing: 10)
            setMargins(ends, top: 4)
            append(ends, share, delete)
            append(right, ends)
        }

        // The two columns scroll as one.
        // The settings of a step keep a width that suits sliders; the stage and the steps take the rest.
        let side = adw_clamp_new()!
        adw_clamp_set_maximum_size(side.cast(), 440)
        adw_clamp_set_tightening_threshold(side.cast(), 440)
        adw_clamp_set_child(side.cast(), right)
        gtk_widget_set_size_request(side, 320, -1)
        gtk_widget_set_hexpand(side, 0)
        gtk_widget_set_valign(left, GTK_ALIGN_START)
        let panes = twoPanes(left, side, inside: { scrolledPage($0, maximumWidth: 1_120) })
        setMargins(panes.box, top: 8, bottom: 28, start: 20, end: 20)

        let built = navigationPage(title: isNew ? L10n.homeNewShow : L10n.editorEditShow, content: panes.bin)
        page = built.page
        // Leaving is a choice here, with a question when something would be lost: no back button, no swipe.
        adw_navigation_page_set_can_pop(page.cast(), 0)
        adw_header_bar_set_show_back_button(built.bar.cast(), 0)
        adw_header_bar_pack_start(built.bar.cast(), button(L10n.commonCancel) { [weak self] in
            self?.cancel()
        })
        save = button(L10n.commonSave, "suggested-action") { [weak self] in
            self?.saveShow()
        }
        adw_header_bar_pack_end(built.bar.cast(), save)

        onSignal(page, "hidden") { [weak self] in
            self?.stopPreview()
        }
        // Escape leaves like Cancel does.
        let keys = gtk_event_controller_key_new()!
        onKeyPressed(keys) { [weak self] key in
            guard key == UInt32(GDK_KEY_Escape) else { return false }
            MainActor.assumeIsolated { self?.cancel() }
            return true
        }
        gtk_widget_add_controller(page, keys)

        show()
        keepAlive(self, with: page)
    }

    // MARK: - What is selected

    private var stepIndex: Int { min(max(selectedStep, 0), draft.steps.count - 1) }
    private var step: TimelineStep { draft.steps[stepIndex] }
    private var colorIndex: Int { min(max(selectedColor, 0), step.colors.count - 1) }
    private var color: StepColor { step.colors[colorIndex] }

    private var dotCount: Int {
        let count = model.targetLights.count
        return count > 0 ? count : AppModel.demoDotCount
    }

    private var groupAvailable: Bool {
        model.isDemo || model.selectedGroup?.groupedLightID != nil
    }

    private var isDirty: Bool { draft != original }

    // MARK: - Showing the draft

    private func percent(_ value: Double) -> String {
        L10n.commonPercent(Int((value * 100).rounded()))
    }

    private func show() {
        quiet = true
        defer { quiet = false }
        showSave()
        showTimeline()
        showStage()

        let current = step
        let seconds = current.durationMs / 1_000
        let nearest = TimelineStep.durationChoices.enumerated().min { abs($0.element - seconds) < abs($1.element - seconds) }
        length.set(Double(nearest?.offset ?? 0), text: formatDuration(current.durationMs))
        let share = current.durationMs > 0 ? current.fadeMs / current.durationMs : 0
        fade.set(share, text: current.fadeMs < 1 ? L10n.editorJump : formatDuration(current.fadeMs))

        // Says so when the bridge cannot pass this step on to that many lights in the time it was given.
        let perLight = Double(dotCount) * ShowEngine.lightIntervalMs
        let needed = current.colors.count == 1 && groupAvailable && dotCount > 1 ? ShowEngine.groupIntervalMs : perLight
        if current.durationMs < needed {
            setText(paceNote, L10n.editorTooFastNote(lights: lightCount(dotCount, demo: model.isDemo), duration: formatDuration(needed)))
            gtk_widget_set_visible(paceNote, 1)
        } else {
            gtk_widget_set_visible(paceNote, 0)
        }

        showSwatches()
        let chosen = color
        setText(colourTitle, L10n.editorColourNumber(colorIndex + 1))
        hue.set(chosen.hue, text: "", legend: (0...6).map { RGB(hue: Double($0) / 6, saturation: 1, value: 1) })
        strength.set(chosen.saturation, text: percent(chosen.saturation), legend: [.white, RGB(hue: chosen.hue, saturation: 1, value: 1)])
        brightness.set(chosen.brightness, text: chosen.isOff ? L10n.editorOff : percent(chosen.brightness), legend: [Samples.offSwatch, chosen.rgb])
    }

    private func showSave() {
        let blank = draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        gtk_widget_set_sensitive(save, blank ? 0 : 1)
    }

    private func showTimeline() {
        keepingFocus(in: timeline) {
            removeChildren(timeline)
            let playing = preview.map { $0.frameIndex % draft.steps.count }
            for (index, item) in draft.steps.enumerated() {
                let width = min(max(item.durationMs / 1_000 * 22, 56), 200)
                let selected = index == stepIndex
                let isPlaying = index == playing
                let block = Samples.area(width: Int32(width), height: 56) { cr, width, height in
                    MainActor.assumeIsolated {
                        Self.drawStep(cr, width, height, item, selected: selected, playing: isPlaying)
                    }
                }
                let button = gtk_button_new()!
                addClasses(button, "huedot-step", "flat")
                gtk_button_set_child(button.cast(), block)
                setAccessibleLabel(button, L10n.editorStepOfWithLength(number: index + 1, count: draft.steps.count, length: formatDuration(item.durationMs)))
                onSignal(button, "clicked") { [weak self] in
                    self?.select(step: index)
                }
                setFocusKey(button, "step \(index)")
                append(timeline, button)
            }
        }
        setText(summary, L10n.editorLoopSummary(duration: formatDuration(draft.loopMs), steps: L10n.countSteps(draft.steps.count)))
        let full = draft.steps.count >= CustomShow.maxSteps
        gtk_widget_set_sensitive(addStepButton, full ? 0 : 1)
        gtk_widget_set_sensitive(duplicate, full ? 0 : 1)
        gtk_widget_set_sensitive(earlier, stepIndex > 0 ? 1 : 0)
        gtk_widget_set_sensitive(later, stepIndex < draft.steps.count - 1 ? 1 : 0)
        gtk_widget_set_sensitive(deleteStepButton, draft.steps.count > 1 ? 1 : 0)
    }

    /// A step on the timeline: its colours side by side, its length in words, and a frame when it is the
    /// selected one or the one the preview is at.
    private static func drawStep(_ cr: OpaquePointer, _ width: Double, _ height: Double, _ step: TimelineStep, selected: Bool, playing: Bool) {
        let colours = step.colors.map(Samples.swatch)
        cairo_save(cr)
        roundedRectangle(cr, x: 1.5, y: 1.5, width: width - 3, height: height - 3, radius: 11)
        cairo_clip(cr)
        let band = width / Double(colours.count)
        for (index, colour) in colours.enumerated() {
            setSource(cr, colour)
            cairo_rectangle(cr, Double(index) * band, 0, band + 1, height)
            cairo_fill(cr)
        }
        cairo_restore(cr)
        roundedRectangle(cr, x: 1.5, y: 1.5, width: width - 3, height: height - 3, radius: 11)
        let theme = Theme.colours
        if selected {
            setSource(cr, RGB(hex: theme.accent))
            cairo_set_line_width(cr, 3)
        } else if playing {
            setSource(cr, RGB(hex: theme.text))
            cairo_set_line_width(cr, 2)
        } else {
            setSource(cr, RGB(hex: theme.text), theme.hairline)
            cairo_set_line_width(cr, 1)
        }
        cairo_stroke(cr)

        // The length, readable on any colour: white on a dark plate.
        let text = formatDuration(step.durationMs)
        cairo_select_font_face(cr, "sans-serif", CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_BOLD)
        cairo_set_font_size(cr, 11)
        var extents = cairo_text_extents_t()
        cairo_text_extents(cr, text, &extents)
        let plateWidth = extents.width + 12
        roundedRectangle(cr, x: (width - plateWidth) / 2, y: height - 24, width: plateWidth, height: 17, radius: 8.5)
        cairo_set_source_rgba(cr, 0, 0, 0, 0.45)
        cairo_fill(cr)
        cairo_set_source_rgba(cr, 1, 1, 1, 0.95)
        cairo_move_to(cr, (width - extents.width) / 2 - extents.x_bearing, height - 11.5)
        cairo_show_text(cr, text)
    }

    private func showStage() {
        if let preview {
            stage.field.show(preview.dots)
            setText(stepChip, L10n.editorPreviewing)
            setIconText(previewButton, icon: "media-playback-stop-symbolic", title: L10n.editorStopPreview)
        } else {
            let colours = step.colors
            stage.field.show((0..<dotCount).map { index in
                let item = colours[index % colours.count]
                return DotVisual(id: index, state: DotState(color: item.rgb, brightness: item.brightness), transitionMs: 0)
            })
            setText(stepChip, L10n.editorStepOf(number: stepIndex + 1, count: draft.steps.count))
            setIconText(previewButton, icon: "media-playback-start-symbolic", title: L10n.commonPreview)
        }
        gtk_widget_set_visible(previewButton, animationsEnabled() ? 1 : 0)
    }

    private func showSwatches() {
        keepingFocus(in: swatches) {
            removeChildren(swatches)
            let colours = step.colors
            let chosen = colorIndex
            let accent = RGB(hex: Theme.colours.accent)
            for (index, item) in colours.enumerated() {
                let rgb = Samples.swatch(item)
                let name = L10n.editorColourOf(number: index + 1, count: colours.count)
                let swatch = Self.swatchButton(size: 44, name: name, colour: { rgb }, ring: { index == chosen ? accent : nil }) { [weak self] in
                    guard let self else { return }
                    self.selectedColor = index
                    self.show()
                }
                setFocusKey(swatch, "colour \(index)")
                append(swatches, swatch)
            }
            if colours.count < TimelineStep.maxColors {
                let add = iconButton("list-add-symbolic", L10n.editorAddColour, "circular") { [weak self] in self?.addColor() }
                gtk_widget_set_valign(add, GTK_ALIGN_CENTER)
                setFocusKey(add, "add")
                append(swatches, add)
            }
            if colours.count > 1 {
                let remove = iconButton("list-remove-symbolic", L10n.editorRemoveColour, "circular") { [weak self] in self?.removeColor() }
                gtk_widget_set_valign(remove, GTK_ALIGN_CENTER)
                setFocusKey(remove, "remove")
                append(swatches, remove)
            }
        }
        setText(coloursNote, step.colors.count == 1 ? L10n.editorOneColourNote : L10n.editorManyColoursNote)
    }

    /// A round colour sample that can be pressed.
    private static func swatchButton(
        size: Int32, name: String, colour: @escaping () -> RGB, ring: @escaping () -> RGB?, crossed: Bool = false, action: @escaping () -> Void
    ) -> Widget {
        let sample = Samples.area(width: size, height: size) { cr, width, height in
            MainActor.assumeIsolated {
                Samples.circle(cr, width, height, colour(), ring: ring())
                if crossed {
                    // Off: a line through it.
                    cairo_set_source_rgba(cr, 1, 1, 1, 0.6)
                    cairo_set_line_width(cr, 2)
                    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND)
                    cairo_move_to(cr, width * 0.3, height * 0.7)
                    cairo_line_to(cr, width * 0.7, height * 0.3)
                    cairo_stroke(cr)
                }
            }
        }
        let button = gtk_button_new()!
        addClasses(button, "huedot-swatch", "flat")
        gtk_button_set_child(button.cast(), sample)
        gtk_widget_set_tooltip_text(button, name)
        setAccessibleLabel(button, name)
        gtk_widget_set_halign(button, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(button, GTK_ALIGN_CENTER)
        onSignal(button, "clicked", action)
        return button
    }

    // MARK: - Changes

    /// Every change to the steps goes through here, so a running preview never shows something out of date.
    private func edit(_ change: (inout CustomShow) -> Void) {
        guard !quiet else { return }
        endPreview()
        change(&draft)
    }

    private func editStep(_ change: (inout TimelineStep) -> Void) {
        guard !quiet else { return }
        let index = stepIndex
        edit { change(&$0.steps[index]) }
        show()
    }

    private func editColor(_ change: (inout StepColor) -> Void) {
        guard !quiet else { return }
        let index = stepIndex
        let which = colorIndex
        edit { change(&$0.steps[index].colors[which]) }
        show()
    }

    private func select(step index: Int) {
        endPreview()
        selectedStep = index
        selectedColor = min(selectedColor, draft.steps[index].colors.count - 1)
        show()
    }

    /// Puts a copy of the selected step at the end of the show.
    private func addStep() {
        guard draft.steps.count < CustomShow.maxSteps else { return }
        let copy = step
        edit { $0.steps.append(copy) }
        selectedStep = draft.steps.count - 1
        show()
        focusStepIfLost()
    }

    /// Puts a copy of the selected step right after it.
    private func duplicateStep() {
        guard draft.steps.count < CustomShow.maxSteps else { return }
        let copy = step
        let index = stepIndex
        edit { $0.steps.insert(copy, at: index + 1) }
        selectedStep = index + 1
        show()
        focusStepIfLost()
    }

    private func moveStep(by offset: Int) {
        let from = stepIndex
        let to = from + offset
        guard draft.steps.indices.contains(to) else { return }
        edit { $0.steps.swapAt(from, to) }
        selectedStep = to
        show()
        focusStepIfLost()
    }

    private func deleteStep() {
        guard draft.steps.count > 1 else { return }
        let index = stepIndex
        edit { $0.steps.remove(at: index) }
        selectedStep = min(index, draft.steps.count - 1)
        selectedColor = 0
        show()
        focusStepIfLost()
    }

    /// A button that can do no more, such as Earlier on the first step, cannot keep the focus: it goes to
    /// the step itself.
    private func focusStepIfLost() {
        let focus = focusedWidget(near: page)
        guard focus == nil || focus.map({ gtk_widget_is_sensitive($0) == 0 }) == true else { return }
        let steps = widgetsWithFocusKey(in: timeline)
        if steps.indices.contains(stepIndex) {
            gtk_widget_grab_focus(steps[stepIndex])
        }
    }

    private func addColor() {
        guard step.colors.count < TimelineStep.maxColors else { return }
        let copy = color
        let index = stepIndex
        edit { $0.steps[index].colors.append(copy) }
        selectedColor = step.colors.count - 1
        show()
    }

    private func removeColor() {
        guard step.colors.count > 1 else { return }
        let index = stepIndex
        let which = colorIndex
        edit { $0.steps[index].colors.remove(at: which) }
        selectedColor = min(which, step.colors.count - 1)
        show()
    }

    // MARK: - Preview, saving and leaving

    private func startPreview() {
        guard preview == nil, animationsEnabled() else { return }
        let engine = ShowEngine(config: draft.config, count: dotCount, groupAvailable: groupAvailable)
        preview = engine
        engine.start()
        // Follows the engine: the dots, and which step it is at.
        previewWatcher = Watcher { [weak self] in
            guard let self, self.preview != nil else { return }
            self.showStage()
            self.showTimeline()
        }
    }

    /// Ends the preview without drawing; whoever calls this draws afterwards.
    private func endPreview() {
        previewWatcher?.cancel()
        previewWatcher = nil
        preview?.stop()
        preview = nil
    }

    private func stopPreview() {
        guard preview != nil else { return }
        endPreview()
        showStage()
        showTimeline()
    }

    private func saveShow() {
        endPreview()
        let saved = model.save(draft)
        if isNew {
            model.path = [.show(saved.id)]
        } else {
            close()
        }
    }

    private func cancel() {
        guard isDirty else {
            close()
            return
        }
        host.confirm(title: L10n.editorDiscardTitle, message: L10n.editorDiscardMessage, confirm: L10n.editorDiscard, cancel: L10n.editorKeepEditing) { [weak self] in
            self?.close()
        }
    }

    private func askToDelete() {
        host.confirm(title: L10n.editorDeleteTitle, message: L10n.editorDeleteMessage(original.name), confirm: L10n.commonDelete) { [weak self] in
            guard let self else { return }
            self.endPreview()
            self.model.deleteCustomShow(id: self.draft.id)
            self.model.path = []
        }
    }

    private func close() {
        endPreview()
        if !model.path.isEmpty {
            model.path.removeLast()
        }
    }
}
