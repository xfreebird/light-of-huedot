import SwiftUI

/// Waits for someone to press the button on the bridge, then stores the key it hands out.
struct PairView: View {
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
        GeometryReader { proxy in
            ScrollView {
                message
                    .padding(24)
                    .frame(maxWidth: 560)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(bridge.name)
        .inlineTitle()
        .task(id: attempt) {
            await pair()
        }
    }

    private var message: some View {
        VStack(spacing: 24) {
            Spacer()
            BrandDot(size: 72, pulsing: step != .timedOut)
                .id("\(attempt)-\(step == .timedOut)")
                .padding(.bottom, 24)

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
                    .font(.subheadline)
                    .foregroundStyle(Theme.warning)
                    .multilineTextAlignment(.center)
            }

            Spacer()

            if step == .timedOut {
                Button(L10n.commonTryAgain) {
                    attempt += 1
                }
                .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private func pair() async {
        let deadline = Date().addingTimeInterval(Self.window)
        step = .waiting(until: deadline)
        problem = nil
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
                // Ask the bridge itself for its id, so a wrong id from discovery cannot be stored.
                let confirmed = (try? await api.config())?.id ?? bridge.id
                let found = DiscoveredBridge(id: confirmed, host: bridge.host, name: bridge.name, modelID: bridge.modelID)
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
