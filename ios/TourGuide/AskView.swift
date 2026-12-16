import PhotosUI
import SwiftUI

/// The questions asked during a tour, kept while its stops are open.
@Observable final class Conversation {
    struct Exchange: Identifiable {
        enum State {
            case working(String?)
            case writing(String)
            case answered(Assistant.Answer)
            case failed(String)
        }
        let id = UUID()
        /// Empty if a photo was sent by itself.
        let question: String
        var photo: UIImage?
        let stop: Stop
        var state = State.working(nil)
        var isOnline = true

        var answer: Assistant.Answer? { if case .answered(let answer) = state { answer } else { nil } }
        var isBusy: Bool {
            switch state {
            case .working, .writing: true
            case .answered, .failed: false
            }
        }
    }

    private(set) var exchanges: [Exchange] = []
    private var task: Task<Void, Never>?
    var isBusy: Bool { exchanges.contains(where: \.isBusy) }

    func ask(_ question: String, about photo: UIImage? = nil, with assistant: Assistant) {
        let question = String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        guard !question.isEmpty || photo != nil, !isBusy else { return }
        let last = exchanges.last { $0.stop.id == assistant.stop.id && $0.answer?.isKnown == true }
        exchanges.append(Exchange(question: question, photo: photo, stop: assistant.stop))
        run(exchanges.count - 1, assistant, after: last)
    }

    /// Checks the source pages for an answer that came from the phone.
    func lookUp(_ exchange: Exchange, with assistant: Assistant) {
        guard !isBusy, let i = exchanges.firstIndex(where: { $0.id == exchange.id }) else { return }
        run(i, assistant, after: i > 0 ? exchanges[i - 1] : nil, lookUp: true)
    }

    func stop() { task?.cancel() }

    private func run(_ i: Int, _ assistant: Assistant, after last: Exchange?, lookUp: Bool = false) {
        let before = exchanges[i].answer
        exchanges[i].isOnline = assistant.isOnline
        exchanges[i].state = .working(nil)
        task = Task {
            do {
                var answer = try await assistant.answer(exchanges[i].question, about: exchanges[i].photo?.cgImage, after: last.map { ($0.question.isEmpty ? "What is this?" : $0.question, $0.answer?.text ?? "") }, lookUp: lookUp) { step in
                    switch step {
                    case .thinking: exchanges[i].state = .working(nil)
                    case .looking: exchanges[i].state = .working("Looking at your photo…")
                    case .reading(let source): exchanges[i].state = .working("Reading \(source.title)…")
                    case .writing(let text): exchanges[i].state = .writing(text)
                    }
                }
                // Looking it up shouldn't lose an answer that was already there.
                if lookUp, !answer.isKnown || answer.isFromPhoto, var before, before.isKnown {
                    (before.opened, before.isCutOff, before.foundNoMore) = (answer.opened, answer.isCutOff, true)
                    answer = before
                }
                exchanges[i].state = .answered(answer)
            } catch is CancellationError {
                exchanges[i].state = before.map { .answered($0) } ?? .failed("Stopped.")
            } catch {
                let message = switch Assistant.problem(error) {
                case .refused: "I can’t help with that question."
                case .language: "I can’t answer in that language yet."
                case .tooLong: "That’s too much for me at once. Try a shorter question."
                case .other: "Something went wrong. Try asking again."
                }
                exchanges[i].state = .failed(message)
            }
        }
    }
}

/// Ask about the stop you're at.
struct AskView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let tour: Tour
    let stop: Stop
    let conversation: Conversation
    @State private var draft = ""
    @State private var photo: UIImage?
    @State private var picked: PhotosPickerItem?
    @State private var isPicking = false
    @State private var isTakingPhoto = false
    @FocusState private var isTyping: Bool

    private var assistant: Assistant {
        Assistant(tour: tour, stop: stop, inside: tour.detailIDs.compactMap { store.tours[$0] }, isOnline: store.isOnline)
    }
    private var suggestions: [String] { ["What should I look for here?", "Why is this place important?"] + (stop.id == tour.stops.last?.id ? [] : ["What’s the next stop?"]) }

    var body: some View {
        NavigationStack {
            Group {
                switch Assistant.availability {
                case .ready: chat
                case .turnedOff:
                    unavailable("Turn on Apple Intelligence", "Questions are answered on your iPhone by Apple Intelligence. Turn it on in Settings, under Apple Intelligence & Siri.")
                case .downloading:
                    unavailable("Not ready yet", "Your iPhone is still downloading Apple Intelligence. Leave it on Wi-Fi and power, then try again.")
                case .unsupported:
                    unavailable("Not available on this iPhone", "Questions need an iPhone with Apple Intelligence.")
                }
            }
            .navigationTitle(stop.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .onAppear { Assistant.warmUp() }
        .onDisappear { conversation.stop() }
    }

    private func unavailable(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        ContentUnavailableView { Label(title, systemImage: "questionmark.bubble") } description: { Text(text) }
    }

    private var chat: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if conversation.exchanges.isEmpty { welcome }
                ForEach(conversation.exchanges) { exchange in
                    ExchangeView(exchange: exchange, tour: tour, canLookUp: store.isOnline && !conversation.isBusy && exchange.stop.id == stop.id) {
                        conversation.lookUp(exchange, with: assistant)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
        }
        .defaultScrollAnchor(conversation.exchanges.isEmpty ? .top : .bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) { field }
        .photosPicker(isPresented: $isPicking, selection: $picked, matching: .images)
        .onChange(of: picked) {
            guard let item = picked else { return }
            picked = nil
            Task { if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { photo = image.readyToAsk } }
        }
        .fullScreenCover(isPresented: $isTakingPhoto) { Camera { photo = $0.readyToAsk }.ignoresSafeArea() }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Ask about this stop").font(.title2.bold())
            Text("Answers come from the tour and its sources. They’re written on your iPhone and can be wrong.").font(.subheadline).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(suggestions, id: \.self) { question in
                    Button(question) { send(question) }.buttonStyle(.bordered).buttonBorderShape(.capsule).multilineTextAlignment(.leading)
                }
            }
            .padding(.top, 8)
        }
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: 84, height: 84).clipShape(.rect(cornerRadius: 14))
                    .accessibilityLabel("Your photo")
                    .overlay(alignment: .topTrailing) {
                        Button("Remove photo", systemImage: "xmark.circle.fill") { self.photo = nil }
                            .labelStyle(.iconOnly).font(.title3).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.6))
                            .buttonStyle(.plain).frame(width: 44, height: 44).offset(x: 10, y: -10)
                    }
                    .padding(.top, 12).padding(.leading, 12)
            }
            row
        }
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12).padding(.bottom, 8)
        .animation(.snappy, value: photo)
    }

    @ViewBuilder private var photoButton: some View {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Menu {
                Button("Take Photo", systemImage: "camera") { isTakingPhoto = true }
                Button("Choose Photo", systemImage: "photo.on.rectangle") { isPicking = true }
            } label: { Label("Add a photo", systemImage: "camera") }
        } else {
            Button("Add a photo", systemImage: "camera") { isPicking = true }
        }
    }

    private var row: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if Assistant.canSee { photoButton.labelStyle(.iconOnly).font(.system(size: 20)).frame(width: 40, height: 44).buttonStyle(.plain).foregroundStyle(.tint) }
            TextField(photo == nil ? "Ask a question" : "Ask, or just send", text: $draft, axis: .vertical)
                .lineLimit(1...4).focused($isTyping).submitLabel(.send)
                .onChange(of: draft) {
                    // Return makes a new line in a field that can grow, so send there instead.
                    if draft.last == "\n" { draft.removeLast(); send(draft) }
                }
                .padding(.vertical, 9)
            if conversation.isBusy {
                Button("Stop", systemImage: "stop.circle.fill") { conversation.stop() }.sendStyle()
            } else {
                Button("Send", systemImage: "arrow.up.circle.fill") { send(draft) }.sendStyle().disabled(photo == nil && draft.allSatisfy(\.isWhitespace))
            }
        }
        .padding(.leading, Assistant.canSee ? 8 : 18).padding(.trailing, 5).padding(.vertical, 3)
    }

    private func send(_ question: String) {
        guard !conversation.isBusy else { return }
        conversation.ask(question, about: photo, with: assistant)
        draft = ""
        photo = nil
        isTyping = false
    }
}

private extension UIImage {
    /// Upright, and small enough for the model while signs can still be read.
    var readyToAsk: UIImage {
        let scale = min(1, 1600 / max(size.width, size.height, 1))
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}

private struct Camera: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let take: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let camera = UIImagePickerController()
        camera.sourceType = .camera // stills only, so it leaves the narration playing
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ camera: UIImagePickerController, context: Context) { context.coordinator.parent = self }
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: Camera
        init(_ parent: Camera) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.take(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

private extension View {
    func sendStyle() -> some View { labelStyle(.iconOnly).font(.system(size: 32)).frame(width: 44, height: 44).buttonStyle(.plain).foregroundStyle(.tint) }
}

private struct ExchangeView: View {
    let exchange: Conversation.Exchange
    let tour: Tour
    let canLookUp: Bool
    let lookUp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .trailing, spacing: 8) {
                if let photo = exchange.photo {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 220).clipShape(.rect(cornerRadius: 20)).accessibilityLabel("Your photo")
                }
                if !exchange.question.isEmpty {
                    Text(exchange.question).padding(.horizontal, 16).padding(.vertical, 10).background(.tint.opacity(0.14), in: .rect(cornerRadius: 20))
                }
            }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)
            switch exchange.state {
            case .working(let note):
                HStack(spacing: 10) {
                    ProgressView()
                    Text(note ?? "Thinking…").font(.subheadline).foregroundStyle(.secondary)
                }
            case .writing(let text): words(text)
            case .answered(let answer): answered(answer)
            case .failed(let message): Text(message).foregroundStyle(.secondary)
            }
        }
    }

    private func words(_ text: String) -> some View { Text(text.spoken).font(.title3).lineSpacing(4).textSelection(.enabled) }

    @ViewBuilder private func answered(_ answer: Assistant.Answer) -> some View {
        if answer.isKnown { words(answer.text) } else { Text(unknown(answer)) }
        if answer.isFromPhoto {
            Label("From your photo", systemImage: "camera").font(.subheadline).foregroundStyle(.secondary)
        } else if !answer.origins.isEmpty {
            VStack(alignment: .leading, spacing: 8) { ForEach(answer.origins, id: \.key) { origin($0) } }.font(.subheadline)
        } else if !answer.isKnown, !answer.opened.isEmpty {
            VStack(alignment: .leading, spacing: 8) { ForEach(answer.opened, id: \.url) { link($0) } }.font(.subheadline)
        }
        if answer.foundNoMore {
            Text(answer.isCutOff && answer.opened.isEmpty ? "The source pages couldn’t be opened." : "The source pages had nothing to add.").font(.footnote).foregroundStyle(.secondary)
        } else if answer.isKnown, !answer.isFromPhoto, answer.opened.isEmpty, canLookUp, hasSources {
            Button("Look it up", systemImage: "text.magnifyingglass", action: lookUp).font(.subheadline).buttonStyle(.bordered).buttonBorderShape(.capsule)
                .accessibilityHint("Checks the tour’s source pages")
        }
    }

    private var hasSources: Bool { !(exchange.stop.sources ?? []).isEmpty || !(tour.sources ?? []).isEmpty }

    private func unknown(_ answer: Assistant.Answer) -> LocalizedStringKey {
        if !exchange.isOnline { "The tour doesn’t say. You’re offline, so I couldn’t check its sources." }
        else if answer.isCutOff, answer.opened.isEmpty { "The tour doesn’t say, and its source pages couldn’t be opened." }
        else if !answer.opened.isEmpty { "I couldn’t find that in the tour or in these sources." }
        else { "The tour doesn’t say." }
    }

    @ViewBuilder private func origin(_ origin: Passage.Origin) -> some View {
        switch origin {
        case .tour(let title): Label(title, systemImage: "book").foregroundStyle(.secondary)
        case .stop(let id, let number, let title):
            Label(id == tour.id ? "Stop \(number), \(title)" : title, systemImage: "mappin.and.ellipse").foregroundStyle(.secondary)
        case .source(let source, _): link(source)
        }
    }

    private func link(_ source: Source) -> some View {
        Link(destination: source.url) { Label(source.title, systemImage: "link").multilineTextAlignment(.leading) }
    }
}
