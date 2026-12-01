import Foundation

/// XPC contract between ClipStack (no network) and HaikuService.xpc (network: client only).
/// Only the text to translate and the API key cross this boundary — never the clipboard stack.
@objc protocol HaikuTranslating {
    /// Replies with (translation, nil) or (nil, error message).
    func translate(_ text: String, apiKey: String, reply: @escaping (String?, String?) -> Void)
}

enum HaikuService {
    static let bundleID = "local.clipstack.haiku"
}
