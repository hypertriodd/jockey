import SwiftUI

/// Settings ▸ AI chat: default provider, API keys and model names.
struct AISettings: View {
    @AppStorage(AIProvider.providerKey) private var defaultProvider = AIProvider.openAI.rawValue
    @State private var editing: AIProvider = .openAI
    @State private var key = ""
    @State private var model = ""
    @State private var saved: [AIProvider:Bool] = [:]
    @State private var note = ""

    var body: some View {
        Section("AI chat") {
            Picker("Provider in new tabs",selection:$defaultProvider) {
                ForEach(AIProvider.allCases,id:\.self) { p in Text(p.rawValue).tag(p.rawValue) }
            }
            Picker("Set up",selection:$editing) {
                ForEach(AIProvider.allCases,id:\.self) { p in Text(p.rawValue).tag(p) }
            }.pickerStyle(.segmented)
            LabeledContent("API key") {
                Text(saved[editing] == true ? "Saved in Keychain" : "Not set")
                    .foregroundColor(saved[editing] == true ? .secondary : .orange)
            }
            SecureField(saved[editing] == true ? "Replace key" : "New key",text:$key,
                        prompt:Text("Paste your " + editing.rawValue + " API key"))
                .onSubmit { saveKey() }
            HStack {
                Spacer()
                Button("Forget key") { forgetKey() }.disabled(saved[editing] != true)
                Button("Save key") { saveKey() }.disabled(key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            HStack {
                TextField("Model",text:$model,prompt:Text(editing.defaultModel + " (default)"))
                Button("Default") { model = ""; storeModel() }.disabled(model.isEmpty)
            }
            .onSubmit { storeModel() }
            Text(note.isEmpty ? "Keys stay in this Mac's Keychain and are sent only to " + editing.rawValue + ". Leave Model empty for " + editing.defaultModel + ". API charges may apply." : note)
                .font(.callout).foregroundColor(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        .onAppear {
            editing = AIProvider(rawValue:defaultProvider) ?? .openAI
            refresh()
        }
        .onChange(of:editing) { _ in key = ""; note = ""; loadModel() }
        .onChange(of:model) { _ in storeModel() }
        .onDisappear { key = "" }
    }

    private func refresh() {
        for p in AIProvider.allCases { saved[p] = p.secret.exists }
        loadModel()
    }
    private func loadModel() { model = UserDefaults.standard.string(forKey:editing.modelKey) ?? "" }
    private func storeModel() {
        let text = model.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.isEmpty {
            UserDefaults.standard.removeObject(forKey:editing.modelKey)
            note = ""
        } else if let valid = AIProvider.validModel(text) {
            UserDefaults.standard.set(valid,forKey:editing.modelKey)
            note = ""
        } else {
            note = "Model names use letters, digits and . _ : / - only. Jockey keeps using " + editing.model + "."
        }
    }
    private func saveKey() {
        let value = key.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { note = "Check the key for spaces."; return }
        do {
            try editing.secret.write(value)
            key = ""
            note = editing.rawValue + " key saved."
        } catch { note = "Keychain could not save the key." }
        refresh()
    }
    private func forgetKey() {
        do {
            try editing.secret.remove()
            note = editing.rawValue + " key removed."
        } catch { note = "Keychain could not remove the key." }
        refresh()
    }
}
