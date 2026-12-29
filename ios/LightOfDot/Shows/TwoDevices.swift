import Foundation

/// Two devices that play in one room (spec/on-the-bridge.md, section 9): the show that was started last
/// has the lights, and the other device gives way. A device sees that another one started a show by the
/// mark in the app's scene of a room.
enum TwoDevices {
    /// What a look at the bridge's scenes comes to for one place.
    struct Decision: Equatable, Sendable {
        /// Another device has started a show on these lights: the place's show ends here.
        var givesWay: Bool
        /// The marks that later looks are compared with, by the scene's id.
        var remembered: [String: String]
    }

    /// `written` is the mark this start put into each of the place's own scenes, by the scene's id, and
    /// `marksOfThisRun` every mark this run of the app has written. `remembered` is what the first look
    /// found; nil makes this the first look. `ownScenes` are the ids of the app's scenes that belong to the
    /// place's own room, zone or rooms.
    static func decide(
        written: [String: String], marksOfThisRun: Set<String>, remembered: [String: String]?, scenes: [HueScene],
        lights: Set<String>, ownScenes: Set<String>
    ) -> Decision {
        let counting = scenes.filter { $0.isOwn && (ownScenes.contains($0.id) || !lights.isDisjoint(with: $0.lightIDs)) }
        guard let remembered else {
            let marks = Dictionary(counting.map { ($0.id, $0.mark) }, uniquingKeysWith: { first, _ in first })
            let lost = written.contains { id, mark in
                marks[id].map { $0 != mark && !marksOfThisRun.contains($0) } ?? false
            }
            return Decision(givesWay: lost, remembered: marks)
        }
        let lost = counting.contains { $0.mark != remembered[$0.id] && !marksOfThisRun.contains($0.mark) }
        return Decision(givesWay: lost, remembered: remembered)
    }
}
