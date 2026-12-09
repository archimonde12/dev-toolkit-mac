import Foundation

/// The app's display language: English (default) or Vietnamese, picked in the right-click menu or the panel.
/// One value in UserDefaults drives the native text (`L`), the panel page (`window.APP_LANG`) and the NOW view
/// (`localStorage['now-lang']`). Wire values (enum raw values, message keys) never change with it.
enum Lang: String, CaseIterable {
    case en, vi

    static let key = "appLanguage"
    /// Tests set this to pin a language without touching UserDefaults.
    nonisolated(unsafe) static var override: Lang?

    static var current: Lang {
        get { override ?? UserDefaults.standard.string(forKey: key).flatMap(Lang.init(rawValue:)) ?? .en }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// Name shown in the language picker, always in its own language.
    var label: String { self == .en ? "English" : "Tiếng Việt" }
    /// Locale for numbers and dates (same choice as the NOW dashboard).
    var locale: Locale { Locale(identifier: self == .en ? "en_GB" : "vi_VN") }
}

/// Text in the current language: `L("Copied", "Đã chép")`.
func L(_ en: String, _ vi: String) -> String { Lang.current == .vi ? vi : en }
