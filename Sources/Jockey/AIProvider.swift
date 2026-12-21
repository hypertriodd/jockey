import Foundation

enum AIProvider: String, CaseIterable {
    case openAI = "OpenAI"
    case deepSeek = "DeepSeek"
    case claude = "Claude"

    var model: String {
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
