import SwiftUI

/// Where a custom show is built: its steps along a timeline and, for the selected step, how long it lasts,
/// how long the lights take to fade into it, and the colours they take.
struct EditorView: View {
    /// The show to change, or nil to make a new one.
    let showID: String?

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft = CustomShow(id: "", name: "", steps: CustomShow.starterSteps)
    /// The show as it was when the editor opened; nil until it has been loaded.
    @State private var original: CustomShow?
    @State private var isNew = true
    @State private var selectedStep = 0
    @State private var selectedColor = 0
    @State private var preview: ShowEngine?
    /// The step and the colour whose button has the keyboard's focus: the arrow keys move along the row.
    @FocusState private var focusedStep: Int?
    @FocusState private var focusedColour: Int?
    @State private var confirmingDiscard = false
    @State private var confirmingDelete = false
    @State private var space = ScreenSpace()
    @State private var shared = SharedText()

    private var arrangement: PaneArrangement { Layout.arrangement(for: space) }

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

    private var isDirty: Bool {
        original.map { $0 != draft } ?? false
    }

    private var playingStep: Int? {
        preview.map { $0.frameIndex % draft.steps.count }
    }

    var body: some View {
        Group {
            if arrangement == .single {
                narrowBody
            } else {
                paneBody
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageBackground()
        .measuringScreenSpace($space)
        .navigationTitle(isNew ? L10n.homeNewShow : L10n.editorEditShow)
        .inlineTitle()
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(L10n.commonCancel, systemImage: "xmark") {
                    if isDirty {
                        confirmingDiscard = true
                    } else {
                        close()
                    }
                }
                // Escape: it asks before changes are thrown away, as the button does.
                .keyboardShortcut(.cancelAction)
            }
            .worksInSideBar()
            // The show as it stands in the editor, saved or not.
            if original != nil, let text = shared.text(for: draft) {
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: text) {
                        Label(L10n.shareAction, systemImage: "square.and.arrow.up")
                    }
                }
                .worksInSideBar()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(L10n.commonSave, systemImage: "checkmark", action: save)
                    .disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .worksInSideBar()
        }
        .confirmationDialog(L10n.editorDiscardTitle, isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button(L10n.editorDiscard, role: .destructive, action: close)
                .pressedByCommandDelete()
            Button(L10n.editorKeepEditing, role: .cancel) {}
        }
        .onAppear(perform: load)
        .onDisappear(perform: stopPreview)
    }

    // MARK: - Layouts

    /// Everything in one column.
    private var narrowBody: some View {
        ScrollView {
            VStack(spacing: 20) {
                nameField
                stage
                timeline
                stepActions
                timingPanel
                colorsPanel
                deleteButton
            }
            .padding(20)
            .frame(maxWidth: Layout.columnWidth)
            .frame(maxWidth: .infinity)
        }
        .keyboardGoesWithScrolling()
    }

    /// Two panes for iPad, the open iPhone Duo and other wide windows, so the dots and the timeline stay
    /// in view while the selected step is changed: the show in one pane, the step's settings in the other.
    private var paneBody: some View {
        TwoPanes(arrangement: arrangement) {
            ScrollView {
                VStack(spacing: 20) {
                    nameField
                    stage
                    timeline
                    stepActions
                }
                .padding(.bottom, Layout.paneSpacing)
            }
            .keyboardGoesWithScrolling()
        } secondary: {
            ScrollView {
                VStack(spacing: 20) {
                    timingPanel
                    colorsPanel
                    deleteButton
                }
                .padding(.bottom, Layout.paneSpacing)
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var deleteButton: some View {
        if !isNew {
            Button(L10n.editorDeleteShow, role: .destructive) {
                confirmingDelete = true
            }
            .wordsOnly()
            .font(.headline)
            // The question belongs to this button: where iOS shows it as a bubble, it points here.
            .confirmationDialog(L10n.editorDeleteTitle, isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button(L10n.commonDelete, role: .destructive, action: delete)
                    .pressedByCommandDelete()
                Button(L10n.commonCancel, role: .cancel) {}
            }
            .frame(maxWidth: .infinity, minHeight: 52)
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.commonName)
                .font(.headline)
                .foregroundStyle(Theme.text)
            TextField(
                L10n.commonName,
                text: Binding(
                    get: { draft.name },
                    set: { draft.name = String($0.prefix(CustomShow.maxNameLength)) }
                )
            )
            .nameEntry()
            .submitLabel(.done)
            .accessibilityIdentifier("editor-name")
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var stage: some View {
        VStack(spacing: 14) {
            DotField(dots: stageDots)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: 180)
            HStack {
                Text(preview == nil ? L10n.editorStepOf(number: stepIndex + 1, count: draft.steps.count) : L10n.editorPreviewing)
                    .font(.footnote)
                    .foregroundStyle(Theme.onStageSecondary)
                Spacer()
                if !reduceMotion {
                    Button {
                        if preview == nil {
                            startPreview()
                        } else {
                            stopPreview()
                        }
                    } label: {
                        Label(preview == nil ? L10n.commonPreview : L10n.editorStopPreview, systemImage: preview == nil ? "play.fill" : "stop.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .background(Theme.stageControl, in: Capsule())
                    }
                    .pressStyle(.plain)
                    .foregroundStyle(Theme.onStageAccent)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Theme.stage, in: RoundedRectangle(cornerRadius: 28))
        // The glow of a dot near the edge stays on the stage; on a light page it would look like a stain.
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(Theme.stageHairline, lineWidth: 1))
    }

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Array(draft.steps.enumerated()), id: \.offset) { index, item in
                            Button {
                                select(step: index)
                            } label: {
                                StepBlock(step: item, isSelected: index == stepIndex, isPlaying: index == playingStep)
                            }
                            .pressStyle(.plain)
                            .arrowKeys(index, among: Array(draft.steps.indices), focus: $focusedStep, along: .horizontal)
                            .id(index)
                            .accessibilityLabel(L10n.editorStepOfWithLength(number: index + 1, count: draft.steps.count, length: formatDuration(item.durationMs)))
                            .accessibilityAddTraits(index == stepIndex ? .isSelected : [])
                        }
                        Button(action: addStep) {
                            VStack(spacing: 6) {
                                Image(systemName: "plus")
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(Theme.tintedWords)
                                    .frame(width: StepBlock.height, height: StepBlock.height)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .stroke(Theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                                    )
                                Text(L10n.editorAdd)
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .pressStyle(.plain)
                        .disabled(draft.steps.count >= CustomShow.maxSteps)
                        .opacity(draft.steps.count >= CustomShow.maxSteps ? 0.4 : 1)
                        .accessibilityLabel(L10n.editorAddStep)
                    }
                    .padding(.vertical, 2)
                    .padding(.horizontal, 2)
                }
                .onChange(of: selectedStep) { _, index in
                    withAnimation {
                        proxy.scrollTo(index, anchor: .center)
                    }
                }
            }
            Text(L10n.editorLoopSummary(duration: formatDuration(draft.loopMs), steps: L10n.countSteps(draft.steps.count)))
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var stepActions: some View {
        HStack(spacing: 10) {
            StepActionButton(title: L10n.editorDuplicate, systemImage: "plus.square.on.square", action: duplicateStep)
                .disabled(draft.steps.count >= CustomShow.maxSteps)
            StepActionButton(title: L10n.editorEarlier, systemImage: "arrow.left") {
                moveStep(by: -1)
            }
            .disabled(stepIndex == 0)
            .accessibilityLabel(L10n.editorMoveEarlier)
            StepActionButton(title: L10n.editorLater, systemImage: "arrow.right") {
                moveStep(by: 1)
            }
            .disabled(stepIndex == draft.steps.count - 1)
            .accessibilityLabel(L10n.editorMoveLater)
            StepActionButton(title: L10n.commonDelete, systemImage: "trash", action: deleteStep)
                .disabled(draft.steps.count == 1)
                .accessibilityLabel(L10n.editorDeleteStep)
        }
    }

    private var timingPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            TuningSlider(
                title: L10n.editorLength,
                valueText: formatDuration(step.durationMs),
                value: lengthChoice,
                range: 0...Double(TimelineStep.durationChoices.count - 1),
                step: 1
            )
            TuningSlider(
                title: L10n.editorFade,
                valueText: step.fadeMs < 1 ? L10n.editorJump : formatDuration(step.fadeMs),
                value: fadeShare,
                range: 0...1,
                step: 0.05
            )
            Text(L10n.editorFadeHelp)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
            if let note = paceNote {
                Label(note, systemImage: "tortoise.fill")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
        }
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
    }

    private var colorsPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Text(L10n.editorColours)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                RoundIconButton(systemImage: "minus", label: L10n.editorRemoveColour, action: removeColor)
                    .disabled(step.colors.count == 1)
                RoundIconButton(systemImage: "plus", label: L10n.editorAddColour, action: addColor)
                    .disabled(step.colors.count >= TimelineStep.maxColors)
            }
            // Six chips do not fit a narrow phone at full size, so they share the width and shrink together.
            HStack(spacing: 6) {
                ForEach(Array(step.colors.enumerated()), id: \.offset) { index, item in
                    Button {
                        selectedColor = index
                    } label: {
                        Circle()
                            .fill(item.swatch)
                            .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
                            .padding(5)
                            .overlay(Circle().stroke(index == colorIndex ? Theme.accent : .clear, lineWidth: 3))
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 50)
                            .frame(height: 50)
                            .contentShape(Rectangle())
                    }
                    .pressStyle(.plain)
                    .arrowKeys(index, among: Array(step.colors.indices), focus: $focusedColour, along: .horizontal)
                    .accessibilityLabel(L10n.editorColourOf(number: index + 1, count: step.colors.count))
                    .accessibilityAddTraits(index == colorIndex ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            Text(step.colors.count == 1 ? L10n.editorOneColourNote : L10n.editorManyColoursNote)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                ForEach(ColorPreset.all) { preset in
                    Button {
                        apply(preset)
                    } label: {
                        Circle()
                            .fill(Color(RGB(hue: preset.hue, saturation: preset.saturation, value: 1)))
                            .frame(width: 34, height: 34)
                            .frame(width: 44, height: 44)
                    }
                    .pressStyle(.plain)
                    .accessibilityLabel(preset.name)
                }
                Button {
                    editColor { $0.brightness = 0 }
                } label: {
                    Image(systemName: "lightbulb.slash")
                        .font(.subheadline)
                        .foregroundStyle(Theme.onStage)
                        .frame(width: 34, height: 34)
                        .background(StepColor.offSwatch, in: Circle())
                        .overlay(Circle().stroke(Theme.hairline, lineWidth: 1))
                        .frame(width: 44, height: 44)
                }
                .pressStyle(.plain)
                .accessibilityLabel(L10n.editorOff)
            }

            LegendSlider(
                title: L10n.editorColour,
                valueText: "",
                legend: (0...6).map { Color(RGB(hue: Double($0) / 6, saturation: 1, value: 1)) },
                value: Binding(get: { color.hue }, set: { hue in editColor { $0.hue = hue } }),
                step: 0.005
            )
            LegendSlider(
                title: L10n.editorColourStrength,
                valueText: percent(color.saturation),
                legend: [.white, Color(RGB(hue: color.hue, saturation: 1, value: 1))],
                value: Binding(get: { color.saturation }, set: { saturation in editColor { $0.saturation = saturation } }),
                step: 0.01
            )
            LegendSlider(
                title: L10n.commonBrightness,
                valueText: color.isOff ? L10n.editorOff : percent(color.brightness),
                legend: [StepColor.offSwatch, Color(color.rgb)],
                value: Binding(get: { color.brightness }, set: { brightness in editColor { $0.brightness = brightness } }),
                step: 0.01
            )
        }
        .padding(18)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
    }

    // MARK: - Derived values

    /// The selected step as the lights would show it, or the running preview.
    private var stageDots: [DotVisual] {
        if let preview {
            return preview.dots
        }
        return (0..<dotCount).map { index in
            let item = step.colors[index % step.colors.count]
            return DotVisual(id: index, state: DotState(color: item.rgb, brightness: item.brightness), transitionMs: 0)
        }
    }

    private var lengthChoice: Binding<Double> {
        Binding(
            get: {
                let seconds = step.durationMs / 1_000
                let nearest = TimelineStep.durationChoices.enumerated().min { abs($0.element - seconds) < abs($1.element - seconds) }
                return Double(nearest?.offset ?? 0)
            },
            set: { position in
                let choices = TimelineStep.durationChoices
                let seconds = choices[min(max(Int(position.rounded()), 0), choices.count - 1)]
                editStep { step in
                    let share = step.durationMs > 0 ? step.fadeMs / step.durationMs : 0
                    step.durationMs = seconds * 1_000
                    step.fadeMs = share * step.durationMs
                }
            }
        )
    }

    private var fadeShare: Binding<Double> {
        Binding(
            get: { step.durationMs > 0 ? step.fadeMs / step.durationMs : 0 },
            set: { share in editStep { $0.fadeMs = min(max(share, 0), 1) * $0.durationMs } }
        )
    }

    /// Says so when the bridge cannot pass this step on to that many lights in the time it was given.
    private var paceNote: String? {
        let perLight = Double(dotCount) * ShowEngine.lightIntervalMs
        let needed = step.colors.count == 1 && groupAvailable && dotCount > 1 ? ShowEngine.groupIntervalMs : perLight
        guard step.durationMs < needed else { return nil }
        return L10n.editorTooFastNote(lights: lightCount(dotCount, demo: model.isDemo), duration: formatDuration(needed))
    }

    private func percent(_ value: Double) -> String {
        L10n.commonPercent(Int((value * 100).rounded()))
    }

    // MARK: - Changes

    private func load() {
        guard original == nil else { return }
        if let showID, let existing = model.customShow(id: showID) {
            draft = existing
            isNew = false
        } else {
            draft = model.newCustomShow()
            isNew = true
        }
        original = draft
    }

    /// Every change to the steps goes through here, so a running preview never shows something out of date.
    private func edit(_ change: (inout CustomShow) -> Void) {
        stopPreview()
        change(&draft)
    }

    private func editStep(_ change: (inout TimelineStep) -> Void) {
        let index = stepIndex
        edit { change(&$0.steps[index]) }
    }

    private func editColor(_ change: (inout StepColor) -> Void) {
        let index = colorIndex
        editStep { change(&$0.colors[index]) }
    }

    private func select(step index: Int) {
        stopPreview()
        selectedStep = index
        selectedColor = min(selectedColor, draft.steps[index].colors.count - 1)
    }

    /// Puts a copy of the selected step at the end of the show.
    private func addStep() {
        guard draft.steps.count < CustomShow.maxSteps else { return }
        let copy = step
        edit { $0.steps.append(copy) }
        selectedStep = draft.steps.count - 1
    }

    /// Puts a copy of the selected step right after it.
    private func duplicateStep() {
        guard draft.steps.count < CustomShow.maxSteps else { return }
        let copy = step
        let index = stepIndex
        edit { $0.steps.insert(copy, at: index + 1) }
        selectedStep = index + 1
    }

    private func moveStep(by offset: Int) {
        let from = stepIndex
        let to = from + offset
        guard draft.steps.indices.contains(to) else { return }
        edit { $0.steps.swapAt(from, to) }
        selectedStep = to
    }

    private func deleteStep() {
        guard draft.steps.count > 1 else { return }
        let index = stepIndex
        edit { $0.steps.remove(at: index) }
        selectedStep = min(index, draft.steps.count - 1)
        selectedColor = 0
    }

    private func addColor() {
        guard step.colors.count < TimelineStep.maxColors else { return }
        let copy = color
        editStep { $0.colors.append(copy) }
        selectedColor = step.colors.count - 1
    }

    private func removeColor() {
        guard step.colors.count > 1 else { return }
        let index = colorIndex
        editStep { $0.colors.remove(at: index) }
        selectedColor = min(index, step.colors.count - 1)
    }

    private func apply(_ preset: ColorPreset) {
        editColor { color in
            color.hue = preset.hue
            color.saturation = preset.saturation
            if color.isOff {
                color.brightness = 0.8
            }
        }
    }

    // MARK: - Preview, saving and leaving

    private func startPreview() {
        guard preview == nil, !reduceMotion else { return }
        let engine = ShowEngine(config: draft.config, count: dotCount, groupAvailable: groupAvailable)
        preview = engine
        engine.start()
    }

    private func stopPreview() {
        preview?.stop()
        preview = nil
    }

    private func save() {
        stopPreview()
        let saved = model.save(draft)
        if isNew {
            model.path = [.show(saved.id)]
        } else {
            close()
        }
    }

    private func delete() {
        stopPreview()
        model.deleteCustomShow(id: draft.id)
        model.path = []
    }

    private func close() {
        stopPreview()
        if !model.path.isEmpty {
            model.path.removeLast()
        }
    }
}

extension StepColor {
    static let offSwatch = Color(RGB(hex: 0x23273A))

    /// How the editor paints this colour: dimmer when the light is dimmer, a dark stub when it is off.
    var swatch: Color {
        isOff ? Self.offSwatch : Color(RGB(hex: 0x23273A).mixed(with: rgb, amount: 0.15 + 0.85 * brightness))
    }
}

/// A colour offered as a one-tap choice.
private struct ColorPreset: Identifiable {
    let name: String
    let hue: Double
    let saturation: Double

    var id: String { name }

    static let all: [ColorPreset] = [
        ColorPreset(name: L10n.colourWarmWhite, hue: 0.09, saturation: 0.25),
        ColorPreset(name: L10n.colourAmber, hue: 0.09, saturation: 0.8),
        ColorPreset(name: L10n.colourOrange, hue: 0.06, saturation: 1),
        ColorPreset(name: L10n.colourRed, hue: 0, saturation: 1),
        ColorPreset(name: L10n.colourRose, hue: 0.95, saturation: 0.6),
        ColorPreset(name: L10n.colourMagenta, hue: 0.86, saturation: 0.9),
        ColorPreset(name: L10n.colourViolet, hue: 0.75, saturation: 0.75),
        ColorPreset(name: L10n.colourBlue, hue: 0.63, saturation: 0.9),
        ColorPreset(name: L10n.colourCyan, hue: 0.52, saturation: 0.8),
        ColorPreset(name: L10n.colourTeal, hue: 0.46, saturation: 0.8),
        ColorPreset(name: L10n.colourGreen, hue: 0.36, saturation: 0.85),
        ColorPreset(name: L10n.colourLime, hue: 0.22, saturation: 0.8),
    ]
}

/// One step on the timeline: as wide as it is long, striped with its colours.
private struct StepBlock: View {
    let step: TimelineStep
    let isSelected: Bool
    let isPlaying: Bool

    static let height: CGFloat = 56

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(Array(step.colors.enumerated()), id: \.offset) { _, color in
                    Rectangle().fill(color.swatch)
                }
            }
            .frame(width: Self.width(for: step), height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(border, lineWidth: isSelected || isPlaying ? 3 : 1)
            )
            Text(formatDuration(step.durationMs))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isSelected ? Theme.text : Theme.secondaryText)
        }
    }

    private var border: Color {
        if isPlaying { return Theme.text }
        return isSelected ? Theme.accent : Theme.hairline
    }

    static func width(for step: TimelineStep) -> CGFloat {
        min(max(step.durationMs / 1_000 * 22, 56), 200)
    }
}

private struct StepActionButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
            .opacity(isEnabled ? 1 : 0.4)
        }
        .pressStyle(.plain)
    }
}

private struct RoundIconButton: View {
    let systemImage: String
    let label: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.bold))
                .foregroundStyle(Theme.text)
                .frame(width: 44, height: 44)
                .background(Theme.surfaceRaised, in: Circle())
                .opacity(isEnabled ? 1 : 0.4)
        }
        .pressStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// A slider with a strip of colour above it that shows what each end means.
private struct LegendSlider: View {
    let title: String
    let valueText: String
    let legend: [Color]
    @Binding var value: Double
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(valueText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
            LinearGradient(colors: legend, startPoint: .leading, endPoint: .trailing)
                .frame(height: 8)
                .clipShape(Capsule())
                // A legend that ends in white would run out into a white panel.
                .overlay(Capsule().stroke(Theme.hairline, lineWidth: 1))
                .accessibilityHidden(true)
            StepSlider(value: $value, range: 0...1, step: step)
                .accessibilityLabel(title)
                .accessibilityValue(valueText.isEmpty ? L10n.commonPercentSpoken(Int((value * 100).rounded())) : valueText)
        }
    }
}
