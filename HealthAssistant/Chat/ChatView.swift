import ChappieSDK
import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct ChatView: View {
    @ObservedObject var authSession: ChappieAuthSession
    let healthService: HealthKitService

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ChatThread.updatedAt, order: .reverse) private var threads: [ChatThread]

    @State private var selectedThreadID: UUID?
    @State private var draft = ""
    @State private var isSending = false
    @State private var errorMessage: String?
    @State private var showsConversationPicker = false
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var pendingImageAttachments: [PersistedChatImageAttachment] = []
    @FocusState private var isComposerFocused: Bool

    private var selectedThread: ChatThread? {
        if let selectedThreadID,
           let thread = threads.first(where: { $0.id == selectedThreadID }) {
            return thread
        }
        return threads.first
    }

    var body: some View {
        ZStack {
            AppBackground()
            if authSession.state.isSignedIn {
                conversationContent
            } else {
                UnauthenticatedChatView(authSession: authSession)
                    .padding()
            }
        }
        .navigationTitle(selectedThread?.title ?? "Chat")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if authSession.state.isSignedIn {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showsConversationPicker = true
                    } label: {
                        Image(systemName: "line.3.horizontal")
                    }
                    .accessibilityLabel("Open conversations")
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        createThread()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New conversation")
                }
            }
        }
        .sheet(isPresented: $showsConversationPicker) {
            ConversationPickerSheet(
                threads: threads,
                selectedThreadID: selectedThread?.id,
                onSelect: { thread in
                    selectedThreadID = thread.id
                    showsConversationPicker = false
                    focusComposerIfThreadIsEmpty(thread)
                },
                onNew: {
                    createThread()
                    showsConversationPicker = false
                }
            )
            .presentationDetents([.medium])
        }
        .onAppear {
            if selectedThreadID == nil {
                selectedThreadID = threads.first?.id
            }
        }
    }

    @ViewBuilder
    private var conversationContent: some View {
        VStack(spacing: 0) {
            if let thread = selectedThread {
                MessageList(messages: thread.messages, isSending: isSending) {
                    isComposerFocused = false
                }
            } else {
                EmptyConversationView {
                    isComposerFocused = false
                }
            }

            if let errorMessage {
                if errorMessage.isUsageLimitMessage {
                    UsageLimitReachedPill(message: errorMessage)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                } else {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                        .padding(.vertical, 6)
                }
            }

            MessageComposer(
                text: $draft,
                pendingImages: $pendingImageAttachments,
                selectedPhotoItems: $selectedPhotoItems,
                isSending: isSending,
                isFocused: $isComposerFocused
            ) {
                Task { await sendMessage() }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            Task {
                await loadSelectedPhotos(newItems)
                selectedPhotoItems = []
            }
        }
    }

    private func createThread() {
        let thread = ChatThread()
        modelContext.insert(thread)
        try? modelContext.save()
        selectedThreadID = thread.id
        focusComposer()
    }

    private func focusComposerIfThreadIsEmpty(_ thread: ChatThread) {
        guard thread.messages.isEmpty else { return }
        focusComposer()
    }

    private func focusComposer() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            isComposerFocused = true
        }
    }

    @MainActor
    private func ensureThread() -> ChatThread {
        if let selectedThread {
            return selectedThread
        }
        let thread = ChatThread()
        modelContext.insert(thread)
        try? modelContext.save()
        selectedThreadID = thread.id
        return thread
    }

    @MainActor
    private func sendMessage() async {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let imageAttachments = pendingImageAttachments
        guard (!trimmed.isEmpty || !imageAttachments.isEmpty), !isSending else { return }

        let thread = ensureThread()
        draft = ""
        pendingImageAttachments = []
        errorMessage = nil
        isSending = true
        thread.append(.user(trimmed, imageAttachments: imageAttachments))
        try? modelContext.save()

        do {
            let client = Chappie.client(
                configuration: AppChappie.configuration,
                tools: AppChappie.tools(healthService: healthService)
            )
            await client.resumeContext(thread.chappieContext)
            await client.selectModel(AppChappie.model)
            let existingMessages = await client.context().messages
            let effectivePrompt = trimmed.isEmpty ? "Please review the attached image." : trimmed
            let healthContext = await HealthContextBuilder(healthService: healthService).context(for: effectivePrompt)
            let userMessage = ChappieInputMessage.user(
                effectivePrompt,
                attachments: imageAttachments.map { .imageURL($0.dataURL, detail: "low") },
                options: ChappieMessageOptions(
                    fastMode: false,
                    responseOptions: ChappieResponseOptions(reasoningEffort: .low)
                )
            )
            let request = ChappieResponseRequest(
                messages: existingMessages + [userMessage],
                instructions: healthContext,
                options: ChappieResponseOptions(reasoningEffort: .low)
            )
            let response = try await client.response(request)
            let reply = response.outputText.trimmingCharacters(in: .whitespacesAndNewlines)
            thread.append(.assistant(reply.isEmpty ? "I do not have a useful response yet." : reply))
            thread.saveContext(await client.context())
            try modelContext.save()
        } catch {
            errorMessage = error.localizedDescription
            thread.append(.assistant("I could not send that. \(error.localizedDescription)"))
            try? modelContext.save()
        }

        isSending = false
    }

    @MainActor
    private func loadSelectedPhotos(_ items: [PhotosPickerItem]) async {
        let remainingCapacity = max(0, 4 - pendingImageAttachments.count)
        guard remainingCapacity > 0 else { return }

        for item in items.prefix(remainingCapacity) {
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let attachment = compressedImageAttachment(from: data) else {
                continue
            }
            pendingImageAttachments.append(attachment)
        }
    }

    private func compressedImageAttachment(from data: Data) -> PersistedChatImageAttachment? {
        guard let image = UIImage(data: data) else { return nil }
        let maxDimension: CGFloat = 1280
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let targetSize = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        guard let jpegData = resized.jpegData(compressionQuality: 0.78) else { return nil }
        return PersistedChatImageAttachment(
            dataURL: "data:image/jpeg;base64,\(jpegData.base64EncodedString())",
            mimeType: "image/jpeg"
        )
    }
}

private struct UnauthenticatedChatView: View {
    @ObservedObject var authSession: ChappieAuthSession

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "spark.bubble.fill")
                .font(.system(size: 56, weight: .semibold))
                .foregroundStyle(.teal)

            Text("Sign in to chat")
                .font(.title2.weight(.bold))

            Text("Connect ChatGPT to talk with your personal trainer using your HealthKit context.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            ChappieSignIn(authSession: authSession)
                .buttonStyle(.glassProminent)
        }
        .padding(24)
        .glassEffect(.regular.tint(.white.opacity(0.08)), in: .rect(cornerRadius: 8))
    }
}

private struct EmptyConversationView: View {
    let onTapOff: () -> Void

    var body: some View {
        VStack {
            Spacer()
            VStack(spacing: 14) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.teal)

                Text("Start a conversation")
                    .font(.title.weight(.bold))

                Text("Ask about sleep, training load, recovery, steps, nutrition, or what to focus on today.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
            .padding(.horizontal, 24)
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTapOff)
    }
}

private struct MessageList: View {
    let messages: [PersistedChatMessage]
    let isSending: Bool
    let onTapOff: () -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if messages.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "figure.strengthtraining.traditional")
                                .font(.system(size: 44, weight: .semibold))
                                .foregroundStyle(.teal)

                            Text("Ready when you are")
                                .font(.title.weight(.bold))
                                .multilineTextAlignment(.center)

                            Text("Ask for a quick read on your recent health trends.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 300)
                        }
                        .padding(.top, 80)
                    }

                    ForEach(messages) { message in
                        MessageBubble(message: message)
                            .id(message.id)
                    }

                    if isSending {
                        TypingIndicator()
                            .id("typing-indicator")
                    }
                }
                .padding()
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTapOff)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) {
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: isSending) {
                scrollToBottom(proxy: proxy)
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        withAnimation(.snappy) {
            if isSending {
                proxy.scrollTo("typing-indicator", anchor: .bottom)
            } else if let last = messages.last {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

private struct MessageBubble: View {
    let message: PersistedChatMessage

    private var isUser: Bool {
        message.role == .user
    }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 44) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 8) {
                ForEach(message.imageAttachments) { attachment in
                    if let image = attachment.uiImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 230, height: 160)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }

                if !message.text.isEmpty {
                    MarkdownMessageText(text: message.text, isUser: isUser)
                }
            }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                .background {
                    if isUser {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.teal.gradient)
                    } else {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(.regularMaterial)
                    }
                }
                .frame(maxWidth: 310, alignment: isUser ? .trailing : .leading)
                .contextMenu {
                    if !message.text.isEmpty {
                        Button {
                            UIPasteboard.general.string = plainText(fromMarkdown: message.text)
                        } label: {
                            Label("Copy", systemImage: "doc.on.doc")
                        }
                    }
                }

            if !isUser { Spacer(minLength: 44) }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }
}

private struct MarkdownMessageText: View {
    let text: String
    let isUser: Bool

    private var attributedText: AttributedString {
        var output = (try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .full,
                failurePolicy: .returnPartiallyParsedIfPossible
            )
        )) ?? AttributedString(text)

        if isUser {
            output.foregroundColor = .white
        }

        return output
    }

    var body: some View {
        Text(attributedText)
            .font(.body)
            .foregroundStyle(isUser ? .white : .primary)
            .tint(isUser ? .white : .teal)
    }
}

private func plainText(fromMarkdown text: String) -> String {
    guard let attributedText = try? AttributedString(
        markdown: text,
        options: AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
    ) else {
        return text
    }

    return String(attributedText.characters)
}

private extension PersistedChatImageAttachment {
    var uiImage: UIImage? {
        guard let commaIndex = dataURL.firstIndex(of: ",") else { return nil }
        let base64 = String(dataURL[dataURL.index(after: commaIndex)...])
        guard let data = Data(base64Encoded: base64) else { return nil }
        return UIImage(data: data)
    }
}

private struct UsageLimitReachedPill: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "hourglass.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
                .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text("Usage limit reached")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(.orange.opacity(0.10)), in: .capsule)
    }
}

private struct TypingIndicator: View {
    @State private var phase = 0

    var body: some View {
        HStack {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(.secondary)
                        .frame(width: 7, height: 7)
                        .opacity(phase == index ? 1 : 0.35)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Spacer(minLength: 44)
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(280))
                phase = (phase + 1) % 3
            }
        }
    }
}

private struct MessageComposer: View {
    @Binding var text: String
    @Binding var pendingImages: [PersistedChatImageAttachment]
    @Binding var selectedPhotoItems: [PhotosPickerItem]
    let isSending: Bool
    @FocusState.Binding var isFocused: Bool
    let onSend: () -> Void
    @State private var fieldHeight: CGFloat = 0

    private let collapsedHeight: CGFloat = 44

    private var isMultiline: Bool {
        fieldHeight > collapsedHeight + 4
    }

    private var sendButtonSize: CGFloat {
        collapsedHeight
    }

    private var canSend: Bool {
        !isSending && (!text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pendingImages.isEmpty)
    }

    var body: some View {
        let controlSize = sendButtonSize

        VStack(alignment: .leading, spacing: 8) {
            if !pendingImages.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(pendingImages) { attachment in
                            ZStack(alignment: .topTrailing) {
                                if let image = attachment.uiImage {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 72, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                }

                                Button {
                                    pendingImages.removeAll { $0.id == attachment.id }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption.weight(.bold))
                                        .frame(width: 22, height: 22)
                                }
                                .buttonStyle(.glass)
                                .buttonBorderShape(.circle)
                            }
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
            }

            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(
                    selection: $selectedPhotoItems,
                    maxSelectionCount: max(1, 4 - pendingImages.count),
                    matching: .images
                ) {
                    Image(systemName: "plus")
                        .font(.headline.weight(.bold))
                        .frame(width: controlSize, height: controlSize)
                }
                .frame(width: controlSize, height: controlSize, alignment: .center)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .clipShape(Circle())
                .disabled(isSending || pendingImages.count >= 4)
                .accessibilityLabel("Attach image")

                TextField("Message", text: $text, axis: .vertical)
                    .focused($isFocused)
                    .lineLimit(1...5)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.vertical, isMultiline ? 12 : 9)
                    .frame(minHeight: collapsedHeight, alignment: .center)
                    .background {
                        GeometryReader { proxy in
                            Color.clear
                                .preference(key: MessageComposerHeightKey.self, value: proxy.size.height)
                        }
                    }
                    .glassEffect(
                        .regular.tint(.white.opacity(0.08)).interactive(),
                        in: .rect(cornerRadius: isMultiline ? 18 : 999)
                    )
                    .animation(.snappy(duration: 0.18), value: isMultiline)

                Button {
                    onSend()
                } label: {
                    Image(systemName: isSending ? "hourglass" : "arrow.up")
                        .font(.headline.weight(.bold))
                        .frame(width: controlSize, height: controlSize)
                }
                .frame(width: controlSize, height: controlSize, alignment: .center)
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .clipShape(Circle())
                .disabled(!canSend)
            }
        }
        .onPreferenceChange(MessageComposerHeightKey.self) { fieldHeight = $0 }
    }
}

private struct MessageComposerHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ConversationPickerSheet: View {
    let threads: [ChatThread]
    let selectedThreadID: UUID?
    let onSelect: (ChatThread) -> Void
    let onNew: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()

                List {
                    if threads.isEmpty {
                        Text("No conversations yet")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(threads) { thread in
                        Button {
                            onSelect(thread)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(thread.title)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    Text(thread.updatedAt, style: .relative)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if thread.id == selectedThreadID {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.teal)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Conversations")
                        .font(.headline)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        onNew()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("New conversation")
                }
            }
        }
    }
}

private extension String {
    var isUsageLimitMessage: Bool {
        let normalized = lowercased()
        return normalized.contains("usage limit")
            || normalized.contains("rate limit")
            || normalized.contains("quota")
            || normalized.contains("too many requests")
            || normalized.contains("429")
    }
}
