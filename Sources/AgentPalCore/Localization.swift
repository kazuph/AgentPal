import Foundation

public enum AppLanguage: String, CaseIterable, Sendable {
    case system = "system"
    case japanese = "ja"
    case english = "en"

    public enum Resolved: String, Equatable, Sendable {
        case japanese = "ja"
        case english = "en"
    }

    public func resolved(preferredLanguages: [String] = Locale.preferredLanguages) -> Resolved {
        switch self {
        case .japanese:
            return .japanese
        case .english:
            return .english
        case .system:
            guard let first = preferredLanguages.first?.lowercased() else {
                return .english
            }
            return first.hasPrefix("ja") ? .japanese : .english
        }
    }

    public func menuTitle(in resolved: Resolved) -> String {
        switch self {
        case .system:
            return resolved == .japanese ? "システム設定に従う" : "System Default"
        case .japanese:
            return "日本語"
        case .english:
            return "English"
        }
    }
}

public struct AppStrings: Sendable {
    public let language: AppLanguage.Resolved

    public init(language: AppLanguage.Resolved) {
        self.language = language
    }

    private var isJapanese: Bool { language == .japanese }

    // MARK: - Main Menu
    public var showOverlay: String { isJapanese ? "オーバーレイを表示" : "Show Overlay" }
    public var quitAgentPal: String { isJapanese ? "AgentPal を終了" : "Quit AgentPal" }

    // MARK: - Status Menu Section Headers
    public var sectionUsage: String { isJapanese ? "使用量" : "Usage" }
    public var sectionDesktop: String { isJapanese ? "デスクトップ表示" : "Desktop Overlay" }
    public var sectionPal: String { isJapanese ? "パル設定" : "Pal" }
    public var sectionPreferences: String { isJapanese ? "アプリ設定" : "Preferences" }

    // MARK: - Desktop Overlay Section
    public var hidePal: String { isJapanese ? "パルを隠す" : "Hide Pal" }
    public var showPal: String { isJapanese ? "パルを表示" : "Show Pal" }
    public var refreshNow: String { isJapanese ? "今すぐ更新" : "Refresh Now" }
    public var alwaysOnTop: String { isJapanese ? "常に最前面に表示" : "Always on Top" }
    public var usageDisplayStyle: String { isJapanese ? "使用量の表示スタイル" : "Usage Display Style" }

    // MARK: - Usage Display Modes
    public var usageModeBars: String { isJapanese ? "バー表示（メニューバーと同じ）" : "Bars (Menu Bar Style)" }
    public var usageModeLabeled: String { isJapanese ? "リング表示（ラベル付き）" : "Rings with Labels" }
    public var usageModeRings: String { isJapanese ? "リング表示のみ" : "Rings Only" }
    public var usageModeOff: String { isJapanese ? "非表示" : "Off" }

    // MARK: - Pal Section
    public var character: String { isJapanese ? "キャラクター" : "Character" }
    public var useDefaultPal: String { isJapanese ? "デフォルトに戻す" : "Use Default Pal" }
    public var chooseFromFile: String { isJapanese ? "ファイルから選択…" : "Choose from File…" }
    public var browsePetdex: String { isJapanese ? "パルを探す（Petdex）" : "Browse Petdex" }
    public var browseAwesomeCodexPet: String { isJapanese ? "パルを探す（awesome-codex-pet）" : "Browse awesome-codex-pet" }
    public var size: String { isJapanese ? "サイズ" : "Size" }
    public var sizeSmall: String { isJapanese ? "小" : "Small" }
    public var sizeMedium: String { isJapanese ? "中" : "Medium" }
    public var sizeLarge: String { isJapanese ? "大" : "Large" }

    // MARK: - Preferences Section
    public var languageMenuTitle: String { "言語 / Language" }
    public var launchAtLogin: String { isJapanese ? "ログイン時に起動" : "Launch at Login" }
    public var advancedAndTools: String { isJapanese ? "詳細設定・ツール" : "Advanced & Tools" }
    public var installTmuxHooks: String { isJapanese ? "tmux フックをインストール / 更新…" : "Install / Update tmux Hooks…" }
    public var removeTmuxHooks: String { isJapanese ? "tmux フックを削除…" : "Remove tmux Hooks…" }
    public var screenshotMode: String { isJapanese ? "スクリーンショットモード" : "Screenshot Mode" }
    public var exportPngSet: String { isJapanese ? "PNG セットを書き出し…" : "Export PNG Set…" }

    // MARK: - Usage Summaries
    public func remainingSummary(percent: Int, reset: String) -> String {
        if isJapanese {
            return "残り \(percent)%（リセット \(reset)）"
        }
        return "\(percent)% left · Reset \(reset)"
    }

    public var unavailableSummary: String {
        isJapanese ? "取得不可" : "Unavailable"
    }

    // MARK: - Panels & Alerts
    public var choosePalPanelTitle: String { isJapanese ? "キャラクターを選択" : "Choose Pal" }
    public var choosePalPanelMessage: String {
        isJapanese
            ? "pal.json を含むフォルダ、または pal.json を直接選択してください。"
            : "Choose a folder containing pal.json, or choose pal.json directly."
    }
    public var screenshotFolderTitle: String { isJapanese ? "スクリーンショット書き出し先" : "Screenshot Export Folder" }
    public var screenshotFolderMessage: String {
        isJapanese
            ? "透過 PNG の書き出し先フォルダを選択してください。"
            : "Choose a folder for transparent PNG exports."
    }

    public func tmuxInstallTitle(startup: Bool) -> String {
        if isJapanese {
            return startup ? "tmux フックをインストールしますか？" : "tmux フックをインストール / 更新しますか？"
        }
        return startup ? "Install tmux hooks?" : "Install or update tmux hooks?"
    }

    public func tmuxInstallMessage(explanation: String) -> String {
        if isJapanese {
            return """
            AgentPal はグローバルの tmux フックをインストールし、ペインの作成・選択・終了を即座に反映できます。

            \(explanation)

            これは任意です。あとから AgentPal のメニューでいつでも削除できます。
            """
        }
        return """
        AgentPal can install global tmux hooks to update pane lifecycle state
        immediately when panes are created, selected, or closed.

        \(explanation)

        This is optional. You can remove these hooks later from the AgentPal menu.
        """
    }

    public var tmuxInstallConfirm: String { isJapanese ? "フックをインストール" : "Install Hooks" }
    public var tmuxInstallCancel: String { isJapanese ? "あとで" : "Not Now" }

    public var tmuxRemoveTitle: String { isJapanese ? "tmux フックを削除しますか？" : "Remove tmux hooks?" }
    public func tmuxRemoveMessage(slot: String) -> String {
        if isJapanese {
            return """
            AgentPal がスロット \(slot) に登録した tmux フックのみを削除します。

            フックなしでもペイン検出は動作しますが、状態反映が少し遅れる場合があります。
            """
        }
        return """
        AgentPal will remove only its own tmux hooks from slot \(slot).

        Pane discovery still works without hooks, but lifecycle updates may be less immediate.
        """
    }

    public var tmuxRemoveConfirm: String { isJapanese ? "フックを削除" : "Remove Hooks" }
    public var tmuxRemoveCancel: String { isJapanese ? "キャンセル" : "Cancel" }

    // MARK: - Overlay Placeholder
    public var waitingForTmuxPanes: String {
        isJapanese ? "tmux の AI ペインを待機中" : "Waiting for tmux AI panes"
    }
}
