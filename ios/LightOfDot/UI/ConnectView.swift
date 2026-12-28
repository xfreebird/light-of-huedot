import SwiftUI

/// First screen: find a Hue Bridge, type its address, or look around in demo mode.
struct ConnectView: View {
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
                hero
                bridgeList
                actions
            }
            .padding(24)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .pageBackground()
        .withoutNavigationBar()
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
            discovery.start()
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
                        discovery.start()
                    }
                    .wordsOnly()
                    .font(.subheadline.weight(.semibold))
                }
            }

            ForEach(discovery.bridges) { bridge in
                Button {
                    pairingTarget = bridge
                } label: {
                    BridgeRow(bridge: bridge)
                }
                .buttonStyle(.plain)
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
            .buttonStyle(SecondaryButtonStyle())
            .disabled(isProbing)

            Button(L10n.connectTryDemo) {
                model.enterDemo()
            }
            .buttonStyle(SecondaryButtonStyle())

            Text(L10n.connectDemoHint)
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)

            if let bridge = model.bridge, !model.isDemo {
                Button(L10n.connectBackTo(bridge.name)) {
                    model.cancelPairingAgain()
                }
                .wordsOnly()
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
        }
    }

    private func probeManualHost() async {
        isProbing = true
        defer { isProbing = false }
        do {
            pairingTarget = try await HueDiscovery.probe(manualHost)
        } catch {
            manualError = L10n.connectNoBridgeAtAddressReason(error.localizedDescription)
        }
    }
}

private struct BridgeRow: View {
    let bridge: DiscoveredBridge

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
            Image(systemName: "chevron.right")
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius))
        .accessibilityElement(children: .combine)
        .accessibilityHint(L10n.connectBridgeHint)
    }
}
