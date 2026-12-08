import Foundation
import JavaScriptCore
import WebKit

/// Runs the Regex tester's match/replace off the page, with a hard time limit.
/// WKWebView on a file:// page refuses Blob and data: workers, and a catastrophic pattern such as (a+)+$
/// run on the page would freeze the panel. A separate JSContext uses the same regex engine as the page
/// (same syntax and results), on a background queue, and JSC stops it once the limit is spent. JSC checks the
/// clock only now and then inside a regex, so a catastrophic pattern is cut after about 2–3 s, not 0.4 s.
enum RegexRunner {
    static let limit: Double = 0.4

    /// `JSContextGroupSetExecutionTimeLimit` is exported by JavaScriptCore but not in the public headers.
    private typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?) -> Void
    private static let setLimit: SetLimit? = {
        guard let h = dlopen(nil, RTLD_NOW), let f = dlsym(h, "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return unsafeBitCast(f, to: SetLimit.self)
    }()

    /// Same function as rxRun in index.html. Replies {list, out} | {err} | {timeout: true}.
    private static let script = """
    function rxRun(job) {
      try {
        const re = new RegExp(job.src, job.flags), list = [];
        for (const m of job.text.matchAll(re)) { list.push({ i: m.index, s: m[0], g: m.slice(1), n: m.groups || null }); if (list.length >= 1000) break }
        return JSON.stringify({ list, out: job.rep == null ? null : job.text.replace(re, job.rep) });
      } catch (err) { return JSON.stringify({ err: err.message }) }
    }
    """

    /// Concurrent: a slow pattern being cut off must not hold up the next keystroke (the page drops stale replies).
    private static let queue = DispatchQueue(label: "devtools.regex", qos: .userInitiated, attributes: .concurrent)

    static var available: Bool { setLimit != nil }

    static func run(_ job: [String: Any], done: @escaping (String) -> Void) {
        queue.async {
            guard let setLimit, let ctx = JSContext() else { return DispatchQueue.main.async { done(#"{"err":"no runner"}"#) } }
            setLimit(JSContextGetGroup(ctx.jsGlobalContextRef), limit, { _, _ in true }, nil)
            ctx.evaluateScript(script)
            let r = ctx.objectForKeyedSubscript("rxRun").call(withArguments: [job])
            let text = (r?.isString ?? false) ? r!.toString()! : #"{"timeout":true}"#
            DispatchQueue.main.async { done(text) }
        }
    }
}

/// Page → app: {src, flags, text, rep} → JSON string of the result.
final class RegexBridge: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let job = m.body as? [String: Any], job["src"] is String, job["text"] is String else {
            return replyHandler(nil, "unknown message")
        }
        RegexRunner.run(job) { replyHandler($0, nil) }
    }
}
