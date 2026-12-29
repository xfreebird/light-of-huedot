import SwiftUI

/// First screen: find a Hue Bridge, type its address, or look around in demo mode. The same search opens
/// from Settings, to add a bridge to the ones that are paired (spec/bridges.md, section 1).
struct ConnectView: View {
    /// Opened from Settings: a paired bridge stays, and one is added.
    var isAdding = false
    @Environment(AppModel.self) private var model
    @State private var discovery = HueDiscovery()
    @State private var pairingTarget: DiscoveredBridge?
    @State private var showingManualEntry = false
    @State private var manualHost = ""
    @State private var manualError: String?
    @State private var isProbing = false

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                if !isAdding {
                    hero
                }
                bridgeList
                actions
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .modifier(ConnectBar(isAdding: isAdding))
        .navigationDestination(item: $pairingTarget) { bridge in
            PairView(bridge: bridge)
        }
        .alert(L10n.connectBridgeAddress, isPresented: $showingManualEntry) {
            TextField("192.168.1.20", text: $manualHost)
                .addressEntry()
            Button(L10n.connectConnect) {
                Task { await probeManualHost() }
            }
            Button(L10n.commonCancel, role: .cancel) {}
        } message: {
            Text(L10n.connectAddressHint)
        }
        .onAppear {
            discovery.start(demo: model.isDemo)
        }
        .onDisappear {
            discovery.stop()
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            BrandDot(size: 34, pulsing: true)
                .padding(.top, 36)
                .padding(.bottom, 10)
            Text(L10n.appName)
                .font(.largeTitle.bold())
                .foregroundStyle(Theme.text)
            Text(L10n.connectIntro)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
        }
    }

    private var bridgeList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(discovery.isSearching ? L10n.connectSearching : L10n.connectFoundTitle)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Spacer()
                if discovery.isSearching {
                    ProgressView()
                } else {
                    Button(L10n.connectSearchAgain) {
                        discovery.start(demo: model.isDemo)
                    }
                    .wordsOnly()
                    .font(.subheadline.weight(.semibold))
                }
            }

            ForEach(discovery.bridges) { bridge in
                let isPaired = model.isPaired(bridge.id)
                Button {
                    choose(bridge)
                } label: {
                    BridgeRow(bridge: bridge, isPaired: isPaired)
                }
                .pressStyle(.plain)
                .disabled(isPaired)
                .accessibilityIdentifier("bridge-\(bridge.id)")
            }

            if discovery.bridges.isEmpty && !discovery.isSearching {
                Text(L10n.connectNoneFoundHelpIos)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
            }

            if let manualError {
                Text(manualError)
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                manualError = nil
                showingManualEntry = true
            } label: {
                if isProbing {
                    ProgressView()
                } else {
                    Text(L10n.connectEnterAddress)
                }
            }
            .pressStyle(SecondaryButtonStyle())
            .disabled(isProbing)

            if !isAdding {
                Button(L10n.connectTryDemo) {
                    model.enterDemo()
                }
                .pressStyle(SecondaryButtonStyle())

                Text(L10n.connectDemoHint)
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            }

            if !isAdding, !model.isDemo, let bridge = model.bridges.first {
                Button(L10n.connectBackTo(bridge.name)) {
                    model.cancelPairingAgain()
                }
                .wordsOnly()
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
        }
    }

    /// Goes on to pairing with a bridge.
    private func choose(_ bridge: DiscoveredBridge) {
        if !isAdding {
            pairingTarget = bridge
        } else if model.isDemo {
            model.addDemoBridge(bridge.id)
        } else {
            model.path.append(.pair(bridge))
        }
    }

    private func probeManualHost() async {
        isProbing = true
        defer { isProbing = false }
        do {
            // In demo mode nothing on the network is asked.
            guard !model.isDemo else { throw HueError.unreachable(L10n.hueErrorUnreachable) }
            let found = try await HueDiscovery.probe(manualHost)
            if model.isPaired(found.id) {
                manualError = L10n.commonTwoParts(first: found.name, second: L10n.connectPaired)
            } else {
                choose(found)
            }
        } catch {
            manualError = L10n.connectNoBridgeAtAddressReason(error.localizedDescription)
        }
    }
}

/// The first screen fills the window; the one that is opened from Settings has a title and a way back.
private struct ConnectBar: ViewModifier {
    let isAdding: Bool

    func body(content: Content) -> some View {
        if isAdding {
            content
                .navigationTitle(L10n.settingsAddBridge)
                .inlineTitle()
        } else {
            content
                .withoutNavigationBar()
        }
    }
}

private struct BridgeRow: View {
    let bridge: DiscoveredBridge
    /// This device is paired with it already, so it cannot be chosen.
    let isPaired: Bool

    var body: some View {
        HStack(spacing: 14) {
            BrandDot(size: 12)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(bridge.name)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Text(L10n.commonTwoParts(first: bridge.host, second: bridge.id.suffix(6).uppercased()))
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            if isPaired {
                Label(L10n.connectPaired, systemImage: "checkmark")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            } else {
                Image(systemName: "chevron.right")
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .accessibilityElement(children: .combine)
        .accessibilityHint(isPaired ? "" : L10n.connectBridgeHint)
    }
}
