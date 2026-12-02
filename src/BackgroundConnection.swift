import Foundation

enum CodexConnectionError: LocalizedError {
    case launchFailed
    case timedOut
    case quitFailed
    case quitTimedOut
    case applicationChanged

    var errorDescription: String? {
        switch self {
        case .launchFailed: return "无法打开 Codex，请检查应用是否仍在应用程序目录。"
        case .timedOut: return "Codex 已打开，但背景连接尚未准备好。请稍后在助手菜单中查看连接状态。"
        case .quitFailed: return "Codex 没有接受退出请求，请处理它的退出确认后重试连接。"
        case .quitTimedOut: return "Codex 还没有退出。请处理它的退出确认后重新应用背景；助手没有强制退出或打开新实例。"
        case .applicationChanged: return "Codex 的运行状态已改变，请在助手菜单中重试连接。"
        }
    }
}

struct CodexConnection {
    enum Readiness: Equatable { case ready, waiting }
    enum State: Equatable { case stopped, disconnected, ready }

    let isReady: () -> Bool
    let isRunning: () -> Bool
    // Return false if Codex started independently before the launch request.
    let launchIfNotRunning: () throws -> Bool
    var requestQuit: () throws -> Void = { throw CodexConnectionError.quitFailed }
    var timeout: TimeInterval = 35
    var quitTimeout: TimeInterval = 180
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    var pause: () -> Void = { Thread.sleep(forTimeInterval: 0.3) }

    var state: State {
        if isReady() { return .ready }
        return isRunning() ? .disconnected : .stopped
    }

    func ensureReady(allowRestart: Bool = false) throws -> Readiness {
        if isReady() { return .ready }
        if isRunning() {
            guard allowRestart else { return .waiting }
            try requestQuit()
            let deadline = now() + quitTimeout
            while isRunning() {
                guard now() < deadline else { throw CodexConnectionError.quitTimedOut }
                pause()
            }
        }
        if isReady() { return .ready }
        guard try launchIfNotRunning() else { return isReady() ? .ready : .waiting }
        let deadline = now() + timeout
        while now() < deadline {
            if isReady() { return .ready }
            pause()
        }
        throw CodexConnectionError.timedOut
    }
}

enum BackgroundRecoveryAction: String {
    case launch = "启动 Codex 并应用"
    case reconnect = "重启 Codex 以连接助手…"
    case reapply = "重新应用背景"

    static func available(connection: CodexConnection.State?, shouldRestore: Bool, backgroundNeedsApply: Bool) -> Self? {
        switch connection {
        case .disconnected: return .reconnect
        case .stopped: return shouldRestore ? .launch : nil
        case .ready: return shouldRestore && backgroundNeedsApply ? .reapply : nil
        case nil: return nil
        }
    }
}

final class BackgroundSelectionStore {
    struct Selection: Equatable {
        enum Source: String { case file, library }

        let mode: String
        let path: String?
        let source: Source?

        init(mode: String, path: String?, source: Source? = nil) {
            self.mode = mode
            self.path = path
            self.source = source
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults) { self.defaults = defaults }

    var selection: Selection? {
        guard let mode = defaults.string(forKey: "backgroundMode") else { return nil }
        let source = defaults.string(forKey: "backgroundSource").flatMap(Selection.Source.init(rawValue:))
        return Selection(mode: mode, path: defaults.string(forKey: "backgroundPath"), source: source)
    }

    var needsApply: Bool { defaults.bool(forKey: "backgroundNeedsApply") }

    var restorationEnabled: Bool {
        (defaults.object(forKey: "automaticRestoreEnabled") as? Bool) ?? (selection != nil)
    }

    func request(_ selection: Selection) {
        defaults.set(selection.mode, forKey: "backgroundMode")
        if let path = selection.path { defaults.set(path, forKey: "backgroundPath") }
        else { defaults.removeObject(forKey: "backgroundPath") }
        if let source = selection.source { defaults.set(source.rawValue, forKey: "backgroundSource") }
        else { defaults.removeObject(forKey: "backgroundSource") }
        defaults.set(true, forKey: "automaticRestoreEnabled")
        defaults.set(true, forKey: "backgroundNeedsApply")
    }

    func markApplied(_ selection: Selection) {
        // A stale completion must not consume a newer choice or undo cancellation.
        guard restorationEnabled, self.selection == selection else { return }
        defaults.set(false, forKey: "backgroundNeedsApply")
    }

    func disable() {
        defaults.set(false, forKey: "automaticRestoreEnabled")
        defaults.set(false, forKey: "backgroundNeedsApply")
    }
}
