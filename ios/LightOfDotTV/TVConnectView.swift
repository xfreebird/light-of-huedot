import SwiftUI

/// First screen: find a Hue Bridge, type its address, or look around in demo mode. The same search opens
/// from Settings, to add a bridge to the ones that are paired (spec/bridges.md, section 1).
struct TVConnectView: View {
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
        HStack(alignment: .center, spacing: 80) {
            hero
                .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 28) {
                bridgeList
                actions
            }
            .frame(width: 800)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .navigationDestination(item: $pairingTarget) { bridge in
            TVPairView(bridge: bridge)
        }
        .alert(L10n.connectBridgeAddress, isPresented: $showingManualEntry) {
            TextField("192.168.1.20", text: $manualHost)
                .keyboardType(.numbersAndPunctuation)
                .autocorrectionDisabled()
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
        VStack(spacing: 24) {
            BrandDot(size: 64, pulsing: true)
                .padding(.bottom, 24)
            Text(isAdding ? L10n.settingsAddBridge : L10n.appName)
                .font(.title.bold())
                .foregroundStyle(Theme.text)
            Text(L10n.connectIntro)
                .font(.body)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 640)
        }
    }

    private var bridgeList: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 20) {
                Text(discovery.isSearching ? L10n.connectSearching : L10n.connectFoundTitle)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                if discovery.isSearching {
                    ProgressView()
                }
            }

            ForEach(discovery.bridges) { bridge in
                let isPaired = model.isPaired(bridge.id)
                Button {
                    choose(bridge)
                } label: {
                    HStack(spacing: 20) {
                        BrandDot(size: 18)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(bridge.name)
                                .font(.headline)
                            Text(L10n.commonTwoParts(first: bridge.host, second: bridge.id.suffix(6).uppercased()))
                                .font(.caption)
                        }
                        Spacer()
                        if isPaired {
                            Label(L10n.connectPaired, systemImage: "checkmark")
                                .font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(isPaired)
                .accessibilityHint(isPaired ? "" : L10n.connectBridgeHint)
            }

            if discovery.bridges.isEmpty && !discovery.isSearching {
                Text(L10n.tvConnectNoneFoundHelp)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
            }

            if let manualError {
                Text(manualError)
                    .font(.callout)
                    .foregroundStyle(Theme.warning)
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 20) {
            if !discovery.isSearching {
                Button(L10n.connectSearchAgain) {
                    discovery.start(demo: model.isDemo)
                }
            }
            Button(L10n.connectEnterAddress) {
                manualError = nil
                showingManualEntry = true
            }
            .disabled(isProbing)

            if !isAdding {
                Button(L10n.connectTryDemo) {
                    model.enterDemo()
                }
                .accessibilityIdentifier("try-demo")

                Text(L10n.connectDemoHint)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }

            if !isAdding, !model.isDemo, let bridge = model.bridges.first {
                Button(L10n.connectBackTo(bridge.name)) {
                    model.cancelPairingAgain()
                }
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

/// Waits for someone to press the button on the bridge, then stores the key it hands out.
struct TVPairView: View {
    private enum Step: Equatable {
        case waiting(until: Date)
        case timedOut
        case finishing
    }

    static let window: TimeInterval = 30
    static let pollInterval: Duration = .seconds(2)

    let bridge: DiscoveredBridge
    @Environment(AppModel.self) private var model
    @State private var step: Step = .finishing
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 32) {
            BrandDot(size: 96, pulsing: step != .timedOut)
                .id("\(attempt)-\(step == .timedOut)")
                .padding(.bottom, 32)

            switch step {
            case .waiting(let deadline):
                Text(L10n.pairPressButton)
                    .font(.title2.bold())
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = max(0, Int(deadline.timeIntervalSince(context.date).rounded(.up)))
                    Text(L10n.pairWaitingFor(name: bridge.name, seconds: remaining))
                        .font(.body.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
            case .timedOut:
                Text(L10n.pairTimedOut)
                    .font(.title2.bold())
                    .foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center)
                Text(L10n.pairTimedOutHelp)
                    .font(.body)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            case .finishing:
                Text(L10n.pairConnecting)
                    .font(.title2.bold())
                    .foregroundStyle(Theme.text)
            }

            if let problem {
                Text(problem)
                    .font(.callout)
                    .foregroundStyle(Theme.warning)
                    .multilineTextAlignment(.center)
            }

            if step == .timedOut {
                Button(L10n.commonTryAgain) {
                    attempt += 1
                }
                .padding(.top, 24)
            }
        }
        .frame(maxWidth: 1_100)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
        .task(id: attempt) {
            await pair()
        }
    }

    /// The same steps as on iPhone: ask the bridge for a key every two seconds until its button was pressed.
    private func pair() async {
        let deadline = Date().addingTimeInterval(Self.window)
        step = .waiting(until: deadline)
        problem = nil
        guard !model.isDemo else {
            // There is no bridge whose button could be pressed, and nothing on the network is asked.
            try? await Task.sleep(for: .seconds(Self.window))
            if !Task.isCancelled {
                step = .timedOut
            }
            return
        }
        let transport = HueTransport(host: bridge.host, pinnedFingerprint: nil)
        let api = HueAPI(http: transport, appKey: nil)

        while Date() < deadline {
            if Task.isCancelled { return }
            do {
                let key = try await api.createAppKey()
                guard let fingerprint = transport.observedFingerprint else {
                    throw HueError.unreachable(L10n.pairNoIdentity)
                }
                step = .finishing
                // Ask the bridge itself for its id and its name, so a wrong id from discovery cannot be stored.
                let config = try? await api.config()
                let found = DiscoveredBridge(
                    id: config?.id ?? bridge.id, host: bridge.host, name: config?.name ?? bridge.name, modelID: bridge.modelID
                )
                await model.completePairing(with: found, appKey: key, fingerprint: fingerprint)
                return
            } catch HueError.linkButtonNotPressed {
                problem = nil
            } catch {
                problem = error.localizedDescription
            }
            try? await Task.sleep(for: Self.pollInterval)
        }
        if !Task.isCancelled {
            step = .timedOut
        }
    }
}
