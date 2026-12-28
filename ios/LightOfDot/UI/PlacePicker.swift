import SwiftUI

/// The sheet that chooses the current place: the room, zone or whole home the screens act on. Choosing a
/// place never stops anything (spec/rooms.md, section 1); a place that plays says what it plays and has a
/// button that stops it.
struct PlacePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.groups.isEmpty {
                    Text(L10n.homeNoDimmableLights)
                        .foregroundStyle(Theme.secondaryText)
                        .listRowBackground(Theme.surface)
                }
                ForEach(model.groups) { group in
                    row(for: group)
                        .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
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
                            Text(L10n.commonTwoParts(first: session.show.name, second: session.isPaused ? L10n.commonPaused : L10n.commonPlaying))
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
                .contentShape(Rectangle())
            }
            // Two buttons in one row: each answers only where it is drawn.
            .buttonStyle(.plain)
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
                .buttonStyle(.borderless)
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
