import AppIntents
import SwiftUI

/// Asking for a show in plain words. The request goes to the language model on the device, which picks a
/// show or makes a new one and plays it.
struct AssistantView: View {
    @Environment(AppModel.self) private var model
    @State private var conversation: AssistantConversation?
    @State private var text = ""
    @FocusState private var typing: Bool

    private let availability = ShowAssistantSupport.availability
    private let ideas = [L10n.assistantIdeaCalm, L10n.assistantIdeaSunset, L10n.assistantIdeaDimmer, L10n.assistantIdeaStop]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        intro
                        ForEach(conversation?.exchanges ?? []) { exchange in
                            ExchangeRow(exchange: exchange)
                                .id(exchange.id)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: Layout.columnWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: conversation?.exchanges) { _, exchanges in
                    guard let last = exchanges?.last else { return }
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            if availability == .ready {
                inputBar
            }
        }
        .pageBackground()
        .navigationTitle(L10n.assistantTitle)
        .inlineTitle()
        .task {
            if conversation == nil {
                conversation = AssistantConversation(model: model)
            }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(availability.explanation, systemImage: availability == .ready ? "sparkles" : "exclamationmark.circle")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            if availability == .ready {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ideas, id: \.self) { idea in
                            Button(idea) { send(idea) }
                                .drawnByTheApp(in: .capsule)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.text)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(Theme.surface, in: Capsule())
                        }
                    }
                }
                .disabled(conversation?.isWorking ?? true)
            }
        }
    }

    private var inputBar: some View {
        HStack(spacing: 10) {
            TextField(L10n.assistantPlaceholder, text: $text, axis: .vertical)
                .lineLimit(1...4)
                .focused($typing)
                .submitLabel(.send)
                .onSubmit { send(text) }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .foregroundStyle(Theme.text)
            Button {
                send(text)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.headline)
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 40, height: 40)
                    .background(Theme.accent, in: Circle())
            }
            .drawnByTheApp(in: .circle)
            .accessibilityLabel(L10n.assistantSend)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (conversation?.isWorking ?? true))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: Layout.columnWidth)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }

    private func send(_ request: String) {
        guard let conversation, !conversation.isWorking else { return }
        text = ""
        Task { await conversation.ask(request) }
    }
}

private struct ExchangeRow: View {
    let exchange: AssistantConversation.Exchange

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(exchange.request)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
            if let answer = exchange.answer {
                Label(answer, systemImage: exchange.failed ? "exclamationmark.circle" : "sparkles")
                    .font(.body)
                    .foregroundStyle(exchange.failed ? Theme.secondaryText : Theme.text)
            } else {
                ProgressView()
                    .tint(Theme.accent)
                    .accessibilityLabel(L10n.assistantWorking)
            }
        }
    }
}

extension View {
    /// Tells the system which show is on screen, so "play this" said to Siri means the show being looked at.
    @ViewBuilder
    func onScreenShow(_ config: ShowConfig) -> some View {
        if #available(iOS 18.2, macOS 15.2, *) {
            userActivity(ShowOnScreen.activityType) { activity in
                activity.title = config.name
                activity.appEntityIdentifier = EntityIdentifierFactory.show(id: config.id)
            }
        } else {
            self
        }
    }
}

enum ShowOnScreen {
    /// Listed under NSUserActivityTypes in the app's Info.plist.
    static let activityType = "com.xfreebird.lightofhuedot.show"
}
