import CAdwaita
import Foundation

// What the screens say about the bridges when there are several, or when something is wrong with one
// (spec/bridges.md, section 3): on the home screen, in the list of places and in the settings.

extension BridgeLink.State {
    /// The state in words, where several bridges are listed.
    var title: String {
        switch self {
        case .asking: L10n.homeLoadingLights
        case .reachable: L10n.bridgeStateReachable
        case .unreachable: L10n.bridgeStateUnreachable
        case .needsPairing: L10n.bridgeStateNeedsPairing
        }
    }

    var isTrouble: Bool { self == .unreachable || self == .needsPairing }
}

/// What the way out of a trouble with a bridge is called: pairing again when it no longer accepts the app,
/// otherwise trying again.
func wayOutTitle(needsPairing: Bool, isRefreshing: Bool) -> String {
    needsPairing ? L10n.homePairAgain : isRefreshing ? L10n.homeTrying : L10n.commonTryAgain
}

/// Takes that way.
@MainActor
func takeWayOut(_ model: AppModel, bridgeID: String, needsPairing: Bool) {
    if needsPairing {
        model.beginPairingAgain(with: bridgeID)
    } else if model.bridges.first(where: { $0.id == bridgeID })?.isRefreshing == false {
        Task { await model.refresh(bridgeID: bridgeID) }
    }
}

/// The button for it. `before` is called when it is pressed, for a list that has to close first.
@MainActor
func wayOutButton(_ model: AppModel, bridgeID: String, needsPairing: Bool, isRefreshing: Bool, before: @escaping () -> Void = {}) -> Widget {
    let way = button(wayOutTitle(needsPairing: needsPairing, isRefreshing: isRefreshing), "pill", "huedot-small") {
        if needsPairing { before() }
        takeWayOut(model, bridgeID: bridgeID, needsPairing: needsPairing)
    }
    gtk_widget_set_valign(way, GTK_ALIGN_CENTER)
    setFocusKey(way, "way out " + bridgeID)
    return way
}
