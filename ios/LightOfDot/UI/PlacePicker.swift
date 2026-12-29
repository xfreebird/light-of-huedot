import SwiftUI

/// The sheet that chooses the current place: the room, zone or whole home the screens act on. Choosing a
/// place never stops anything (spec/rooms.md, section 1); a place that plays says what it plays and has a
/// button that stops it.
struct PlacePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The place whose row has the keyboard's focus: the arrow keys move it up and down the list.
    @FocusState private var focusedPlace: String?

    var body: some View {
        NavigationStack {
            places
            // The sheet takes the focus when it opens, on the place that is the current one. It is moved
            // there once the system has put it on the first row: a default focus that is declared would
            // take it back there with every arrow key.
            .task {
                try? await Task.sleep(for: .milliseconds(150))
                focusedPlace = model.selectedGroup?.id
            }
            .scrollContentBackground(.hidden)
            .sheetBackground()
            .tint(Theme.accent)
            .navigationTitle(L10n.homePlacePickerTitle)
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.commonDone, systemImage: "checkmark") {
                        dismiss()
                    }
                }
                .worksInSideBar()
            }
        }
        #if os(macOS)
        // A sheet on a Mac is as large as what is in it asks for, and a list asks for nothing.
        .frame(minWidth: 420, idealWidth: 460, minHeight: 320, idealHeight: Self.height(places: model.groups.count))
        #endif
        .keyReach()
        // Escape closes the sheet, and nothing else happens.
        .escapeCloses { dismiss() }
    }

    /// The height the sheet asks for on a Mac: its rows, up to a height that fits a small window.
    static func height(places: Int) -> CGFloat {
        min(CGFloat(max(places, 1)) * 59 + 110, 560)
    }

    /// The places, one under the other. On a Mac a list keeps the keyboard's focus to itself and gives
    /// none to what is in its rows, so there the rows stand in a plain column that scrolls: each row
    /// and each Stop takes the focus (spec/keyboard.md).
    @ViewBuilder
    private var places: some View {
        #if os(macOS)
        ScrollView {
            VStack(spacing: 0) {
                if model.groups.isEmpty {
                    Text(L10n.homeNoDimmableLights)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
                ForEach(model.groups) { group in
                    row(for: group)
                        .pressableRow()
                    if group.id != model.groups.last?.id {
                        Theme.hairline.frame(height: 1)
                    }
                }
            }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(16)
        }
        #else
        List {
            if model.groups.isEmpty {
                Text(L10n.homeNoDimmableLights)
                    .foregroundStyle(Theme.secondaryText)
                    .listRowBackground(Theme.surface)
            }
            ForEach(model.groups) { group in
                row(for: group)
                    .pressableRow()
            }
        }
        #endif
    }

    private func row(for group: HueGroup) -> some View {
        let session = model.session(in: group.id)
        return HStack(spacing: 12) {
            Button {
                model.select(groupID: group.id)
                dismiss()
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.name)
                            .font(.headline)
                            .foregroundStyle(Theme.text)
                        if let session {
                            Text(L10n.commonTwoParts(first: session.show.name, second: session.stateWord))
                                .font(.subheadline)
                                .foregroundStyle(Theme.accent)
                        } else {
                            Text(L10n.commonTwoParts(first: kindName(group.kind), second: lightCount(group.lightIDs.count, demo: model.isDemo)))
                                .font(.subheadline)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                    Spacer()
                    if group.id == model.selectedGroup?.id {
                        Image(systemName: "checkmark")
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel(L10n.commonSelected)
                    }
                }
                #if os(macOS)
                // Inside the button, so that the focus ring goes round the whole row.
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                #endif
                .contentShape(Rectangle())
            }
            // Two buttons in one row: each answers only where it is drawn.
            .pressStyle(.plain)
            .arrowKeys(group.id, among: model.groups.map(\.id), focus: $focusedPlace, along: .vertical)
            .accessibilityIdentifier("place-\(group.id)")
            if let session {
                Button {
                    model.stop(placeID: group.id)
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 36, height: 36)
                        .background(Theme.accent, in: Circle())
                }
                .pressStyle(.borderless)
                #if os(macOS)
                .padding(.trailing, 14)
                #endif
                .accessibilityLabel(L10n.playingStopIn(name: session.show.name, place: group.name))
            }
        }
    }

    private func kindName(_ kind: HueGroup.Kind) -> String {
        switch kind {
        case .home: return L10n.placeWholeHome
        case .room: return L10n.placeRoom
        case .zone: return L10n.placeZone
        }
    }
}
