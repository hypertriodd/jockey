import SwiftUI
import AppKit

struct ChatExchange: Identifiable {
    let id = UUID()
    let question: String
    let answer: String

    static func prompt(_ question: String, history: [ChatExchange]) -> String {
        let previous = history.suffix(4).map { "User: " + $0.question + "\nAssistant: " + $0.answer }.joined(separator:"\n")
        guard !previous.isEmpty else { return question }
        return "Previous conversation (context only):\n" + String(previous.suffix(12000)) + "\nCurrent question:\n" + question
    }
}

@MainActor
final class SessionChat: ObservableObject {
    @Published var provider = AIProvider(rawValue:UserDefaults.standard.string(forKey:"ai.provider") ?? "") ?? .openAI
    @Published var draft = ""
    @Published var visible = false
    @Published var review: AIReview?
    func ask(selection: String) {
        guard !selection.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            open()
            return
        }
        open(AIReview(selection:selection))
    }
    func open(_ attachment: AIReview? = nil) {
        visible = true
        if let attachment {
            if sending { notice = "Wait for the current answer, then select the text again."; return }
            notice = ""
            review = attachment
        }
    }
    @Published var exchanges: [AIProvider:[ChatExchange]] = [:]
    @Published var notice = ""
    @Published var sending = false
    @Published var settings = false
    private var task: Task<Void,Never>?
    var messages: [ChatExchange] { exchanges[provider] ?? [] }
    var ready: Bool { !sending && !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && draft.utf8.count <= 4000 }
    func cancel() { task?.cancel() }
    func send(text: String = "", image: Data? = nil, instruction: String? = nil) {
        let question = instruction ?? draft
        guard !sending, !question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              question.utf8.count <= 4000, text.utf8.count <= 64000 else { return }
        let destination = provider
        guard let data = try? destination.secret.read(), let token = String(data:data,encoding:.utf8) else {
            notice = "Save a \(destination.rawValue) API key or allow Keychain access."
            settings = true
            return
        }
        let prompt = ChatExchange.prompt(question,history:messages)
        sending = true
        notice = ""
        task = Task { [weak self] in
            defer { self?.sending = false; self?.task = nil }
            do {
                let reply = try await AIClient.ask(provider:destination,question:prompt,text:text,image:image,key:token)
                try Task.checkCancellation()
                guard let self else { return }
                self.exchanges[destination,default:[]].append(ChatExchange(question:question,answer:reply))
                if instruction == nil { self.draft = "" }
                self.review = nil
            } catch {
                self?.notice = Task.isCancelled ? "Canceled. The provider may have received this request." : error.localizedDescription
            }
        }
    }
}

@MainActor
struct ChatDock: View {
    @ObservedObject var chat: SessionChat
    let onClose: () -> Void
    var body: some View {
        if chat.visible {
            AssistantPanel(onClose:onClose,chat:chat)
        }
    }
}

@MainActor
struct AssistantPanel: View {
    let onClose: () -> Void
    @ObservedObject var chat: SessionChat
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing:8) {
            HStack {
                Label("AI Chat",systemImage:"sparkles").foregroundColor(palette.accent).bold()
                Picker("Provider",selection:$chat.provider) {
                    ForEach(AIProvider.allCases,id:\.self) { p in Text(p.rawValue).tag(p) }
                }.labelsHidden().fixedSize().disabled(chat.sending)
                    .onChange(of:chat.provider) { value in
                        UserDefaults.standard.set(value.rawValue,forKey:"ai.provider")
                        chat.draft = ""
                        chat.notice = ""
                    }
                Spacer()
                Button { chat.settings = true } label: { Image(systemName:"key") }
                    .help("Manage API key").disabled(chat.sending)
                Button("Clear") {
                    chat.exchanges[chat.provider] = []
                    chat.draft = ""
                    chat.notice = ""
                }.disabled(chat.sending)
                Button {
                    chat.cancel()
                    chat.visible = false
                    onClose()
                } label: { Image(systemName:"xmark") }.help("Close AI chat")
            }
            if !chat.messages.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:10) {
                            ForEach(chat.messages) { turn in
                                VStack(alignment:.leading,spacing:5) {
                                    Text("You   " + turn.question).foregroundColor(palette.secondary)
                                    Text(verbatim:chat.provider.rawValue + "   " + turn.answer).textSelection(.enabled)
                                }.frame(maxWidth:.infinity,alignment:.leading).id(turn.id)
                            }
                        }
                    }.frame(height:112)
                    .onChange(of:chat.messages.last?.id) { id in
                        if let id { proxy.scrollTo(id,anchor:.top) }
                    }
                    .onAppear { if let id = chat.messages.last?.id { proxy.scrollTo(id,anchor:.top) } }
                }
            }
            if !chat.notice.isEmpty { Text(chat.notice).font(.caption).foregroundColor(palette.warning) }
            HStack {
                TextField("Ask a question…",text:$chat.draft).focused($focused)
                    .textFieldStyle(.roundedBorder).disabled(chat.sending)
                    .onSubmit { chat.send() }
                if chat.sending {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { chat.cancel() }
                } else {
                    Button { chat.send() } label: { Label("Send",systemImage:"paperplane") }
                        .buttonStyle(PaletteButton(palette:palette)).disabled(!chat.ready)
                        .help("Send to " + chat.provider.rawValue + " with up to four recent exchanges. API fees may apply.")
                }
            }
        }.padding(12).background(palette.sidebar)
        .onAppear { focused = chat.review == nil }
        .sheet(item:$chat.review) { review in
            ChatPreview(chat:chat,review:review)
        }
        .sheet(isPresented:Binding(get:{ chat.settings && chat.review == nil },set:{ chat.settings = $0 })) {
            APIKeyEditor(chat:chat)
        }
    }

}

@MainActor
struct APIKeyEditor: View {
    @ObservedObject var chat: SessionChat
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    @State private var key = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text(chat.provider.rawValue + " API key").font(.headline)
            SecureField("API key",text:$key)
            Text("Saved in this Mac’s Keychain. API charges may apply.")
            if !note.isEmpty { Text(note) }
            HStack {
                Button("Forget") { manage(remove:true) }
                Spacer()
                Button("Close") { chat.settings = false }
                Button("Save") { manage(remove:false) }.disabled(key.isEmpty)
            }
        }.padding(20).frame(width:420).paletteSheet(palette)
            .onDisappear { key = ""; note = "" }
    }
    func manage(remove: Bool) {
        do {
            if remove {
                try chat.provider.secret.remove()
                note = "Key removed."
            } else {
                let value = key.trimmingCharacters(in:.whitespacesAndNewlines)
                guard !value.isEmpty, value.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else {
                    note = "Check your API key for spaces."
                    return
                }
                try chat.provider.secret.write(value)
                chat.settings = false
            }
            key = ""
            chat.notice = ""
        } catch { note = "Keychain access failed." }
    }
}

@MainActor
struct ChatPreview: View {
    @ObservedObject var chat: SessionChat
    let review: AIReview
    @State private var text: String
    @State private var instruction: String
    @AppStorage("appearance.palette") private var palette: WorkPalette = .blueGrey
    init(chat:SessionChat,review:AIReview) {
        self.chat = chat
        self.review = review
        _text = State(initialValue:review.selection)
        _instruction = State(initialValue:review.image == nil ? "Check this and analyze:" : "Analyze this console snapshot.")
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Review before sending to " + chat.provider.rawValue).font(.headline)
            TextField("Question",text:$instruction).disabled(chat.sending)
            if let data = review.image, let image = NSImage(data:data) {
                Image(nsImage:image).resizable().scaledToFit().frame(height:230)
            } else {
                TextEditor(text:$text).font(.body.monospaced()).frame(height:170).disabled(chat.sending)
                Text("\(text.utf8.count) / 64000 bytes")
            }
            Text("Remove sensitive data. This preview and question are sent with up to four recent exchanges from this chat. API charges may apply.")
            if !chat.notice.isEmpty { Text(chat.notice).foregroundColor(palette.warning) }
            HStack {
                Button("Close") { chat.review = nil }.disabled(chat.sending)
                Spacer()
                if chat.sending {
                    ProgressView().controlSize(.small)
                    Button("Cancel request") { chat.cancel() }
                } else {
                    Button("Send to " + chat.provider.rawValue) { chat.send(text:text,image:review.image,instruction:instruction) }
                        .disabled(instruction.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || instruction.utf8.count > 4000 || (review.image == nil && (text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || text.utf8.count > 64000)))
                }
            }
        }.padding(20).frame(width:610).paletteSheet(palette)
        .interactiveDismissDisabled(chat.sending)
        .sheet(isPresented:$chat.settings) { APIKeyEditor(chat:chat) }
    }
}
