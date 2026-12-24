import SwiftUI

/// The conversation with the advisor, beside the page. The advisor sees the page during the talk.
struct AdvisorPanel: View {
    @ObservedObject var notebook: Notebook
    @State private var text = ""
    @State private var confirmClear = false
    @FocusState private var writing: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if notebook.chat.isEmpty && !notebook.chatting { start } else { messages }
            Divider()
            input
        }
        .background(Color.white)
        .confirmationDialog("Delete this conversation?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { notebook.clearChat() }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Label("Advisor", systemImage: "sparkles")
                .font(.headline)
                .foregroundStyle(Look.advisor)
            Spacer()
            if let options = notebook.options { ModelMenu(notebook: notebook, options: options).font(.footnote) }
            if !notebook.chat.isEmpty {
                IconButton(title: "Delete the conversation", icon: "trash", color: .secondary, size: 34) { confirmClear = true }
            }
            IconButton(title: "Close the conversation", icon: "xmark", color: .secondary, size: 34) { notebook.panelOpen = false }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 46)
    }

    // MARK: No conversation yet

    private var suggestions: [String] {
        var result = [
            "What is the main idea of this page?",
            "Which part of this do people often understand wrong?",
            "Ask me questions until I really understand this.",
            "What should I learn next, and why?"
        ]
        if notebook.openBook != nil { result.insert("What do I need to know before I read this page?", at: 1) }
        return result
    }

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Talk about the page in front of you. The advisor sees it, together with your notes and your textbook.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 6)
                ForEach(suggestions, id: \.self) { suggestion in
                    Button { notebook.say(suggestion) } label: {
                        Text(suggestion)
                            .font(.callout)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Look.advisorPale, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
    }

    // MARK: Messages

    private var messages: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(notebook.chat) { turn in
                        message(turn).id(turn.id)
                    }
                    if notebook.chatting { DraftView(draft: notebook.draft) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(16)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: notebook.chat.count) {
                // The user reads an answer from its start, so only a question moves to the top.
                guard let last = notebook.chat.last else { return }
                withAnimation { if last.byUser { scroll.scrollTo("end", anchor: .bottom) } }
            }
            .onReceive(notebook.draft.$text) { text in
                // Follow the first lines. Then the user reads, and the text must not move away.
                if text.count < 500 { scroll.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    @ViewBuilder private func message(_ turn: ChatTurn) -> some View {
        if turn.byUser {
            HStack {
                Spacer(minLength: 40)
                Text(turn.text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)
                    .background(Look.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 14))
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                TypesetView(text: turn.text)
                HStack(spacing: 14) {
                    if notebook.openBook != nil {
                        ForEach(Markdown.pages(in: turn.text).prefix(3), id: \.self) { number in
                            Button("p. \(number)", systemImage: "book") { notebook.showBookPage(number) }
                        }
                    }
                    Button("Put on page", systemImage: "text.append") { notebook.putOnPage(turn) }
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = turn.text }
                        .labelStyle(.iconOnly)
                }
                .font(.footnote)
                .buttonStyle(.plain)
                .foregroundStyle(Look.advisor)
            }
        }
    }

    // MARK: Write

    private var input: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let topic = notebook.chatTopic {
                HStack(alignment: .top) {
                    Image(uiImage: topic.picture)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 90)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Look.line))
                        .accessibilityLabel("The selected part of the page")
                    IconButton(title: "Remove the selected part", icon: "xmark.circle.fill", color: .secondary, size: 28) {
                        notebook.chatTopic = nil
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 6) {
                TextField("Ask about this page", text: $text, axis: .vertical)
                    .lineLimit(1...6)
                    .font(.callout)
                    .focused($writing)
                    .onSubmit(send)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Look.bar, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Look.line))
                if notebook.chatting {
                    IconButton(title: "Stop", icon: "stop.circle.fill", color: Look.advisor, size: 38) { notebook.chatTask?.cancel() }
                } else {
                    let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    IconButton(title: "Send", icon: "arrow.up.circle.fill", color: empty ? .secondary : Look.advisor, size: 38, action: send)
                        .disabled(empty)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
        }
        .padding(10)
    }

    private func send() {
        guard !notebook.chatting else { return }
        notebook.say(text)
        // Without a connection the words stay, so that the user can send them later.
        if notebook.chatting { text = "" }
    }
}

/// The answer that arrives now.
private struct DraftView: View {
    @ObservedObject var draft: ChatDraft

    var body: some View {
        if draft.text.isEmpty {
            HStack(spacing: 8) {
                ProgressView().tint(Look.advisor)
                Text("Reads the page").font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            TypesetView(text: draft.text, live: true)
        }
    }
}

struct ModelMenu: View {
    @ObservedObject var notebook: Notebook
    let options: AIOptions

    var body: some View {
        let model = options.model(for: notebook.model)
        let effort = options.effort(for: notebook.effort)
        Menu("\(model.name) · \(effort.name)") {
            Picker("Model", selection: Binding { model.id } set: { notebook.model = $0 }) {
                ForEach(options.models) { Text($0.name).tag($0.id) }
            }
            Picker("Effort", selection: Binding { effort.id } set: { notebook.effort = $0 }) {
                ForEach(options.efforts) { Text($0.name).tag($0.id) }
            }
        }
        .pickerStyle(.inline)
        .tint(Look.advisor)
    }
}
