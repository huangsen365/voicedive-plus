import Foundation
import DiveCore

/// Whose models do the thinking. Each has its own key; changing over keeps both.
enum Provider: String, CaseIterable, Identifiable {
    case deepseek, openrouter
    var id: String { rawValue }
    var name: String { self == .deepseek ? "DeepSeek" : "OpenRouter" }
    static var current: Provider {
        get { UserDefaults.standard.string(forKey: "provider").flatMap(Provider.init) ?? .deepseek }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "provider") }
    }
    /// Flash or Pro; only matters with DeepSeek.
    static var deepseekModel: String {
        get { UserDefaults.standard.string(forKey: "deepseekModel") == DeepSeek.pro ? DeepSeek.pro : DeepSeek.flash }
        set { UserDefaults.standard.set(newValue, forKey: "deepseekModel") }
    }
    var base: URL {
        #if DEBUG
        if self == .deepseek, let s = ProcessInfo.processInfo.environment["VOICEDIVE_DEEPSEEK_BASE"], let u = URL(string: s) { return u }   // a stand-in on this Mac, for tests
        #endif
        return URL(string: self == .deepseek ? "https://api.deepseek.com/" : "https://openrouter.ai/api/v1/")!
    }
    /// An address that answers 200 to a good key and costs nothing.
    var check: String { self == .deepseek ? "models" : "key" }
    var keyHint: String { self == .deepseek ? L("粘贴 DeepSeek 密钥，sk-…", "Paste a DeepSeek key, sk-…") : L("粘贴密钥，sk-or-…", "Paste a key, sk-or-…") }
}
