import SwiftUI

/// The sheet that adds a show someone shared. It opens with a place to paste a link ("Add from a link" on
/// the home screen), or with the show itself when a link came in from outside the app. Either way the person
/// sees what the show is and decides; nothing is stored and nothing plays before that.
///
/// A show from the community gallery may come with a sound (spec/community-sound.md). Then the sheet says
/// so and how large the file is, and offers the show with its sound or without. Nothing is fetched before
/// that choice.
struct ImportShowView: View {
    let entry: LinkEntry

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text = ""
    /// What the pasted text holds; nil while there is no text.
    @State private var content: AppModel.LinkContent?
    @State private var preview: ShowEngine?
    @FocusState private var typing: Bool

    /// The show the person is asked about, once there is one.
    private var offered: CustomShow? {
        if case .offer(let show, _) = entry { return show }
        if case .offer(let show, _) = content { return show }
        return nil
    }

    /// The sound that show comes with, when its link names one.
    private var offeredSound: CommunitySound? {
        if case .offer(_, let sound) = entry { return sound }
        if case .offer(_, let sound) = content { return sound }
        return nil
    }

    private var dotCount: Int {
        let count = model.targetLights.count
        return count > 0 ? count : AppModel.demoDotCount
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if entry == .paste {
                        pasteField
                    }
                    if let show = offered {
                        offer(show)
                    } else if content == .unreadable {
                        Label(L10n.importInvalid, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.warning)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.warningPanel(0.14), in: RoundedRectangle(cornerRadius: 16))
                    }
                }
                .padding(20)
                .frame(maxWidth: Layout.columnWidth)
                .frame(maxWidth: .infinity)
            }
            .keyboardGoesWithScrolling()
            #if !os(visionOS)
            .pageBackground()
            #endif
            // The button that adds the show stays in view however much there is above it.
            .bottomBar {
                if let show = offered {
                    VStack(spacing: 10) {
                        if let sound = offeredSound {
                            Button(L10n.importAddWithSound) {
                                stopPreview()
                                model.add(shared: show, sound: sound)
                            }
                            .pressStyle(PrimaryButtonStyle())
                            .accessibilityIdentifier("import-add-with-sound")
                            Button(L10n.importAddWithoutSound) {
                                stopPreview()
                                model.add(shared: show)
                            }
                            .pressStyle(SecondaryButtonStyle())
                            .accessibilityIdentifier("import-add-without-sound")
                        } else {
                            Button(L10n.importAdd) {
                                stopPreview()
                                model.add(shared: show)
                            }
                            .pressStyle(PrimaryButtonStyle())
                        }
                    }
                    .frame(maxWidth: Layout.columnWidth)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                }
            }
            #if os(visionOS)
            // Behind the page and the bar alike: there the page ends above the bar.
            .pageBackground()
            #endif
            .navigationTitle(offered == nil ? L10n.importAction : L10n.importTitle)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.commonCancel, systemImage: "xmark") {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }
                .worksInSideBar()
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 500, minHeight: 600)
        #elseif os(visionOS)
        // Tall enough that what is said about the sound is seen above the two buttons without scrolling.
        .frame(minHeight: offeredSound == nil ? nil : 800)
        #endif
        .onChange(of: text) { _, _ in
            read()
        }
        .onChange(of: offered) { _, _ in
            stopPreview()
        }
        .onDisappear(perform: stopPreview)
    }

    // MARK: - Pasting a link

    private var pasteField: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(L10n.importPrompt, text: $text, axis: .vertical)
                .lineLimit(1...4)
                .linkEntry()
                .focused($typing)
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(minHeight: 50)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel(L10n.importPrompt)
            // The system's own button: it may read what was copied without asking the person first.
            PasteButton(payloadType: String.self) { copied in
                guard let first = copied.first else { return }
                text = first
            }
            .labelStyle(.titleAndIcon)
            .tint(Theme.accent)
            .accessibilityLabel(L10n.importPaste)
        }
    }

    private func read() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            content = nil
            return
        }
        let found = model.read(link: trimmed)
        if case .already(let id) = found {
            // Nothing to add: the sheet makes way for the show the person already has.
            model.openExisting(showID: id)
            return
        }
        content = found
        if case .offer = found {
            // The keyboard makes way, so that the show and the button that adds it can be seen.
            typing = false
        }
    }

    // MARK: - The show on offer

    private func offer(_ show: CustomShow) -> some View {
        let config = show.config
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(config.name)
                    .font(.title2.bold())
                    .foregroundStyle(Theme.text)
                Text(config.tagline)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            stage(show)
            if config.intense {
                Label(L10n.showFlashesNote, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.warningPanel(0.14), in: RoundedRectangle(cornerRadius: 16))
            }
            if let sound = offeredSound {
                Label {
                    Text(L10n.importSoundNote(Self.size(of: sound)))
                } icon: {
                    Image(systemName: "music.note")
                        .foregroundStyle(Theme.tintedWords)
                }
                .font(.subheadline)
                .foregroundStyle(Theme.text)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                .accessibilityIdentifier("import-sound-note")
            }
            Text(L10n.importNote)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    /// How large the sound is, as the system writes the size of a file: "403 KB", "2.1 MB".
    static func size(of sound: CommunitySound) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(sound.size), countStyle: .file)
    }

    /// The show's first step, still. It moves only when the person asks for the preview: the show comes from
    /// someone else, and it may change quickly.
    private func stage(_ show: CustomShow) -> some View {
        VStack(spacing: 14) {
            DotField(dots: dots(of: show))
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity, minHeight: 180)
            if !reduceMotion {
                HStack {
                    Spacer()
                    Button {
                        if preview == nil {
                            startPreview(of: show)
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
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .overlay(RoundedRectangle(cornerRadius: 28).stroke(Theme.stageHairline, lineWidth: 1))
    }

    private func dots(of show: CustomShow) -> [DotVisual] {
        if let preview {
            return preview.dots
        }
        guard let first = show.steps.first, !first.colors.isEmpty else { return [] }
        return (0..<dotCount).map { index in
            let colour = first.colors[index % first.colors.count]
            return DotVisual(id: index, state: DotState(color: colour.rgb, brightness: colour.brightness), transitionMs: 0)
        }
    }

    /// On screen only: this engine has no lights to send anything to.
    private func startPreview(of show: CustomShow) {
        guard preview == nil, !reduceMotion else { return }
        let engine = ShowEngine(config: show.config, count: dotCount, groupAvailable: true)
        preview = engine
        engine.start()
    }

    private func stopPreview() {
        preview?.stop()
        preview = nil
    }
}

private extension View {
    /// A field for a link: taken as it is typed or pasted, with no capitals put in and no words corrected.
    func linkEntry() -> some View {
        #if os(iOS) || os(visionOS)
        textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(.URL)
        #else
        autocorrectionDisabled()
        #endif
    }
}
