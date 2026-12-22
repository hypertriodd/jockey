import Foundation

enum AIProvider: String, CaseIterable {
    case openAI = "OpenAI"
    case deepSeek = "DeepSeek"
    case claude = "Claude"

    /// The model in Settings ▸ AI chat, or the built-in default.
    var model: String {
        Self.validModel(UserDefaults.standard.string(forKey:modelKey) ?? "") ?? defaultModel
    }
    var modelKey: String { "ai.model." + rawValue }
    static let providerKey = "ai.provider"
    /// A model name as the provider spells it: letters, digits and . _ : / - only.
    static func validModel(_ text: String) -> String? {
        let name = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return name.range(of:#"^[A-Za-z0-9._:/-]{1,100}\z"#,options:.regularExpression) == nil ? nil : name
    }
    var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4.1-mini"
        case .deepSeek: return "deepseek-flash"
        case .claude: return "claude-haiku-5-5"
        }
    }
    var endpoint: URL {
        switch self {
        case .openAI: return URL(string:"https://api.openai.com/v1/responses")!
        case .deepSeek: return URL(string:"https://api.deepseek.com/chat/completions")!
        case .claude: return URL(string:"https://api.anthropic.com/v1/messages")!
        }
    }
    var secret: LocalSecret {
        if self == .openAI { return .ai }
        return LocalSecret(service:"local.jockey." + rawValue.lowercased(),account:"personal",label:"Jockey · " + rawValue + " API key")
    }
}

final class NoAIRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
