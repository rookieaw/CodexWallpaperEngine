import AppKit
import Darwin
import Foundation
import UniformTypeIdentifiers

private let applicationName = "CodexWallpaperEngine"

private struct BackgroundAppError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private struct AppearancePreset: Decodable {
    let id: String
    let title: String
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let port: String
    private var chatGPTURL: URL {
        if let url = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
            .compactMap({ $0.bundleURL }).first { return url }
        for path in ["/Applications/ChatGPT.app", "/Applications/Codex.app"] {
            if FileManager.default.fileExists(atPath: path) { return URL(fileURLWithPath: path) }
        }
        return URL(fileURLWithPath: "/Applications/ChatGPT.app")
    }
    private let defaults: UserDefaults
    private let testSuiteName: String?
    private lazy var backgroundSelection = BackgroundSelectionStore(defaults: defaults)

    init(defaults: UserDefaults = .standard, testSuiteName: String? = nil, port: String = "9224") {
        self.defaults = defaults
        self.testSuiteName = testSuiteName
        self.port = port
        super.init()
    }

    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var statusMenuItem: NSMenuItem!
    private var toggleBackgroundItem: NSMenuItem!
    private var backgroundRecoveryItem: NSMenuItem!
    private var modeItems: [String: NSMenuItem] = [:]
    private var wallpaperLibraryItem: NSMenuItem!
    private var brightnessSlider: NSSlider!
    private let brightnessLabel = NSTextField(labelWithString: "")
    private var wallpaperMaskSlider: NSSlider!
    private let wallpaperMaskLabel = NSTextField(labelWithString: "")
    private var appearancePresetMenu: NSMenu!
    private lazy var appearancePresets: [AppearancePreset] = {
        guard let url = Bundle.main.url(forResource: "presets", withExtension: "json", subdirectory: "appearance-presets"),
              let manifest = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([AppearancePreset].self, from: manifest)) ?? []
    }()
    private lazy var appearanceUpdates = AppearanceUpdateCoordinator { [weak self] selection, completion in
        guard let self else { completion(); return }
        self.runHelper(["set-transparency", self.port] + selection.helperArguments) { _ in completion() }
    }
    private var isApplying = false
    private var statusCheckID: UUID?
    private var connectionState: CodexConnection.State?
    private var backgroundIsActive = false
    private var recoveryTimer: Timer?
    private var automaticRestoreAttempted = false
    private var hasRequestedRepairConfirmation = false

    private var automaticRestoreEnabled: Bool { backgroundSelection.restorationEnabled }
    private var canDisableBackground: Bool { automaticRestoreEnabled || backgroundIsActive }
    private var backgroundRecoveryAction: BackgroundRecoveryAction? {
        .available(connection: connectionState, shouldRestore: automaticRestoreEnabled,
                   backgroundNeedsApply: backgroundSelection.needsApply || !backgroundIsActive)
    }

    private var wallpaperLibraryDirectory: URL {
        WallpaperMachineLibrary.directoryURL(for: defaults.string(forKey: "wallpaperLibraryDirectory"))
    }

    private var codexIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").isEmpty
    }

    private var launchArguments: [String] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let profile = support.appendingPathComponent("Codex", isDirectory: true)
        return ["-a", chatGPTURL.path, "--args", "--user-data-dir=\(profile.path)",
                "--remote-debugging-address=127.0.0.1", "--remote-debugging-port=\(port)"]
    }

    private var helperURL: URL {
        Bundle.main.url(forResource: "helper", withExtension: "mjs")!
    }

    private var nodeURL: URL {
        chatGPTURL.appendingPathComponent("Contents/Resources/cua_node/bin/node")
    }

    private var transparency: Double {
        let saved = defaults.object(forKey: "backgroundTransparency") as? Double
        return min(1.00, max(0.10, saved ?? 0.70))
    }

    private let wallpaperBrightnessRange = 0.30...1.00

    private var wallpaperBrightness: Double {
        get {
            let saved = defaults.object(forKey: "wallpaperBrightness") as? Double
            return min(wallpaperBrightnessRange.upperBound, max(wallpaperBrightnessRange.lowerBound, saved ?? 0.68))
        }
        set {
            defaults.set(min(wallpaperBrightnessRange.upperBound, max(wallpaperBrightnessRange.lowerBound, newValue)),
                         forKey: "wallpaperBrightness")
        }
    }

    private var wallpaperMask: Double {
        get { min(1.00, max(0.00, defaults.double(forKey: "wallpaperMask"))) }
        set { defaults.set(min(1.00, max(0.00, newValue)), forKey: "wallpaperMask") }
    }

    private var selectedAppearancePreset: AppearancePreset? {
        let savedID = defaults.string(forKey: "appearancePreset")
        return appearancePresets.first { $0.id == savedID } ?? appearancePresets.first
    }

    private var appearance: AppearanceUpdateCoordinator.Selection {
        .init(amount: transparency, brightness: wallpaperBrightness, wallpaperMask: wallpaperMask,
              presetID: selectedAppearancePreset?.id)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard FileManager.default.fileExists(atPath: chatGPTURL.path) else {
            showError("没有找到 /Applications/ChatGPT.app，请先安装 Codex 桌面应用。")
            NSApp.terminate(nil)
            return
        }
        guard FileManager.default.isExecutableFile(atPath: nodeURL.path) else {
            showError("Codex 内置运行环境不可用，请更新或重新安装 ChatGPT.app。")
            NSApp.terminate(nil)
            return
        }

        configureStatusItem()
        if let testSuiteName {
            checkCancelledConnectionRepair(suiteName: testSuiteName)
            return
        }
        if CommandLine.arguments.contains("--self-test") {
            menu.update()
            precondition(menu.items.first === toggleBackgroundItem && toggleBackgroundItem.isEnabled)
            precondition(toggleBackgroundItem.title == (automaticRestoreEnabled ? "关闭动态背景" : "开启动态背景"))
            precondition(backgroundRecoveryItem.isHidden)
            connectionState = .disconnected
            updateBackgroundControls()
            precondition(!backgroundRecoveryItem.isHidden && backgroundRecoveryItem.isEnabled)
            precondition(backgroundRecoveryItem.title == "重启 Codex 以连接助手…")
            let sliderItems = menu.items.filter { $0.view != nil }
            precondition(sliderItems.count == 2 && sliderItems.allSatisfy(\.isEnabled))
            setBusy(true)
            precondition(!toggleBackgroundItem.isEnabled && !backgroundRecoveryItem.isEnabled)
            precondition(brightnessSlider.isEnabled)
            precondition(appearance.helperArguments[1] == "clear")
            precondition(menu.items.contains { $0.title == "外观预设" && $0.submenu === appearancePresetMenu })
            precondition(appearancePresetMenu.items.first?.title == "预设1(默认)")
            let selectedPresets = appearancePresetMenu.items.filter { $0.state == .on }
            precondition(selectedPresets.count == 1 && selectedPresets.first?.representedObject as? String == selectedAppearancePreset?.id)
            precondition(selectedAppearancePreset != nil && appearance.helperArguments.last == selectedAppearancePreset?.id)
            precondition(brightnessSlider.doubleValue == wallpaperBrightness)
            precondition(brightnessLabel.stringValue.hasPrefix("壁纸亮度"))
            precondition(wallpaperMaskSlider.isEnabled && wallpaperMaskSlider.isContinuous)
            precondition(wallpaperMaskSlider.minValue == 0 && wallpaperMaskSlider.maxValue == 1)
            precondition(wallpaperMaskSlider.doubleValue == wallpaperMask)
            precondition(wallpaperMaskLabel.stringValue.hasPrefix("壁纸遮罩强度"))
            precondition(modeItems.values.allSatisfy { !$0.isEnabled })
            precondition(!wallpaperLibraryItem.isEnabled)
            setBusy(false)
            precondition(toggleBackgroundItem.isEnabled && modeItems.values.allSatisfy(\.isEnabled))
            connectionState = .ready
            backgroundIsActive = true
            updateBackgroundControls()
            precondition(backgroundRecoveryItem.isHidden == !(automaticRestoreEnabled && backgroundSelection.needsApply))
            backgroundIsActive = false
            updateBackgroundControls()
            precondition(backgroundRecoveryItem.isHidden == !automaticRestoreEnabled)
            precondition(!automaticRestoreEnabled || backgroundRecoveryItem.title == "重新应用背景")
            connectionState = nil
            updateBackgroundControls()
            if let libraryMenu = wallpaperLibraryItem.submenu {
                menuNeedsUpdate(libraryMenu)
                precondition(libraryMenu.items.first?.action == #selector(selectWallpaperLibraryDirectory))
                precondition(libraryMenu.numberOfItems >= 3)
                print("wallpaperLibraryDirectory=\((wallpaperLibraryDirectory.path as NSString).abbreviatingWithTildeInPath)")
                print("wallpaperLibraryEntries=\(libraryMenu.items.filter { $0.representedObject != nil }.count)")
                let photo = modeItems["image"]?.state == .on
                let video = modeItems["video"]?.state == .on
                let library = wallpaperLibraryItem.state == .on
                let rows = libraryMenu.items.filter { $0.state == .on }.count
                precondition([photo, video, library].filter { $0 }.count <= 1)
                precondition(rows <= 1 && (library || rows == 0))
                print("wallpaperChecks=photo:\(photo),video:\(video),library:\(library),entries:\(rows)")
            }
            let titles = menu.items.filter { !$0.isHidden }.map(\.title).filter { !$0.isEmpty }
            precondition(Set(modeItems.keys) == ["image", "video"])
            precondition(Array(titles.dropFirst(2).prefix(3)) == ["选择照片…", "选择视频…", "WallpaperMachine 壁纸库"])
            precondition(!titles.contains("打开 Codex（启用背景连接）"))
            precondition(!titles.contains("背景始终清晰"))
            print("menu=\(titles.joined(separator: "|"))")
            print("appearancePresets=\(appearancePresetMenu.items.map(\.title).joined(separator: "|"))")
            print("selectedAppearancePreset=\(selectedAppearancePreset?.id ?? "")")
            print("brightnessSlider=\(brightnessSlider.minValue)-\(brightnessSlider.maxValue),value=\(brightnessSlider.doubleValue),enabled=\(brightnessSlider.isEnabled)")
            print("wallpaperMaskSlider=\(wallpaperMaskSlider.minValue)-\(wallpaperMaskSlider.maxValue),value=\(wallpaperMaskSlider.doubleValue)")
            print("automaticRestoreEnabled=\(automaticRestoreEnabled)")
            print("sliderInteractiveDuringBackgroundApply=true")
            precondition(!launchArguments.contains("-na") && !launchArguments.contains("-n"))
            print("opensNewInstance=false")
            print("launchArguments=\(launchArguments.joined(separator: "|"))")
            fflush(stdout)
            exit(0)
        }
        refreshStatus(restoreBackground: true)
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            self?.refreshStatus(restoreBackground: true)
        }
        recoveryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        let openMenuTimer = Timer(timeInterval: 0.35, repeats: false) { [weak self] _ in
            self?.statusItem.button?.performClick(nil)
        }
        RunLoop.main.add(openMenuTimer, forMode: .common)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusItem.button?.performClick(nil)
        return true
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === self.menu { refreshStatus() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === wallpaperLibraryItem?.submenu else { return }
        populateWallpaperLibraryMenu(menu)
    }

    private func populateWallpaperLibraryMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let directory = wallpaperLibraryDirectory
        let chooseDirectory = NSMenuItem(title: "选择壁纸目录…", action: #selector(selectWallpaperLibraryDirectory), keyEquivalent: "")
        chooseDirectory.target = self
        chooseDirectory.isEnabled = !isApplying
        chooseDirectory.toolTip = (directory.path as NSString).abbreviatingWithTildeInPath
        menu.addItem(chooseDirectory)
        menu.addItem(.separator())

        let wallpapers = try? WallpaperMachineLibrary.wallpapers(in: directory)
        guard let wallpapers, !wallpapers.isEmpty else {
            let title = wallpapers == nil ? "无法读取壁纸目录" : "目录里没有可用的视频或场景"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
            return
        }
        let selected = canDisableBackground
            ? backgroundSelection.selection.flatMap { isLibrarySelection($0) ? $0 : nil }
            : nil
        for wallpaper in wallpapers {
            let kind = wallpaper.kind == .scene ? "场景" : "视频"
            let item = NSMenuItem(title: "\(wallpaper.title) · \(kind)", action: #selector(selectLibraryWallpaper(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = wallpaper
            let isSelected = selected?.mode == wallpaper.kind.rawValue && selected?.path == wallpaper.file.path
            item.state = isSelected ? .on : .off
            item.isEnabled = !isApplying
            menu.addItem(item)
        }
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: applicationName)
        statusItem.button?.toolTip = applicationName

        menu = makeInteractiveMenu(title: applicationName)
        menu.delegate = self

        toggleBackgroundItem = NSMenuItem(title: "", action: #selector(toggleBackground), keyEquivalent: "")
        toggleBackgroundItem.target = self
        menu.addItem(toggleBackgroundItem)

        statusMenuItem = NSMenuItem(title: "状态：正在检查", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(.separator())

        addModeItem(title: "选择照片…", mode: "image", action: #selector(selectImage))
        addModeItem(title: "选择视频…", mode: "video", action: #selector(selectVideo))
        wallpaperLibraryItem = NSMenuItem(title: "WallpaperMachine 壁纸库", action: nil, keyEquivalent: "")
        let wallpaperLibraryMenu = makeInteractiveMenu(title: wallpaperLibraryItem.title)
        wallpaperLibraryMenu.delegate = self
        wallpaperLibraryMenu.addItem(withTitle: "正在读取壁纸库…", action: nil, keyEquivalent: "").isEnabled = false
        wallpaperLibraryItem.submenu = wallpaperLibraryMenu
        menu.addItem(wallpaperLibraryItem)

        menu.addItem(.separator())
        let appearancePresetItem = NSMenuItem(title: "外观预设", action: nil, keyEquivalent: "")
        appearancePresetMenu = makeInteractiveMenu(title: appearancePresetItem.title)
        for preset in appearancePresets {
            let item = NSMenuItem(title: preset.title, action: #selector(selectAppearancePreset(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.id
            appearancePresetMenu.addItem(item)
        }
        appearancePresetItem.submenu = appearancePresetMenu
        appearancePresetItem.isEnabled = !appearancePresets.isEmpty
        menu.addItem(appearancePresetItem)
        updateAppearancePresetChecks()

        brightnessSlider = NSSlider(value: wallpaperBrightness,
                                    minValue: wallpaperBrightnessRange.lowerBound, maxValue: wallpaperBrightnessRange.upperBound,
                                    target: self, action: #selector(appearanceSliderChanged(_:)))
        brightnessSlider.setAccessibilityLabel("壁纸亮度")
        brightnessSlider.toolTip = "数值越低，壁纸越暗"
        wallpaperMaskSlider = NSSlider(value: wallpaperMask, minValue: 0.00, maxValue: 1.00,
                                       target: self, action: #selector(appearanceSliderChanged(_:)))
        wallpaperMaskSlider.setAccessibilityLabel("壁纸遮罩强度")
        wallpaperMaskSlider.toolTip = "只压暗壁纸。0% 为透明，100% 为纯黑。"
        menu.addItem(makeSliderItem(label: brightnessLabel, slider: brightnessSlider))
        menu.addItem(makeSliderItem(label: wallpaperMaskLabel, slider: wallpaperMaskSlider))
        updateAppearancePresentation()

        backgroundRecoveryItem = NSMenuItem(title: "", action: #selector(performBackgroundRecovery), keyEquivalent: "")
        backgroundRecoveryItem.target = self
        menu.addItem(backgroundRecoveryItem)

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "退出菜单栏助手", action: #selector(quitApplication), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        updateBackgroundControls()
        updateModeChecks()
    }

    private func addModeItem(title: String, mode: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        modeItems[mode] = item
    }

    private func makeSliderItem(label: NSTextField, slider: NSSlider) -> NSMenuItem {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 60))
        label.frame = NSRect(x: 14, y: 36, width: 250, height: 18)
        label.font = .systemFont(ofSize: 12, weight: .medium)
        container.addSubview(label)
        slider.frame = NSRect(x: 14, y: 7, width: 250, height: 24)
        slider.isContinuous = true
        container.addSubview(slider)

        let item = NSMenuItem()
        item.view = container
        return item
    }

    private func updateAppearancePresentation() {
        brightnessLabel.stringValue = "壁纸亮度  \(Int((wallpaperBrightness * 100).rounded()))%"
        wallpaperMaskLabel.stringValue = "壁纸遮罩强度  \(Int((wallpaperMask * 100).rounded()))%"
    }

    private func updateModeChecks() {
        let selection = canDisableBackground ? backgroundSelection.selection : nil
        let librarySelected = selection.map(isLibrarySelection) ?? false
        wallpaperLibraryItem.state = librarySelected ? .on : .off
        let selectedMode = librarySelected ? nil : selection?.mode
        let isVideoFile = selection?.path.map { WallpaperMachineLibrary.isVideoFile(URL(fileURLWithPath: $0)) } ?? false
        for (mode, item) in modeItems {
            item.state = mode == selectedMode && (mode != "video" || isVideoFile) ? .on : .off
        }
    }

    private func isLibrarySelection(_ selection: BackgroundSelectionStore.Selection) -> Bool {
        if let source = selection.source { return source == .library }
        if selection.mode == "scene" { return true }
        guard selection.mode == "video", let path = selection.path else { return false }
        let file = URL(fileURLWithPath: path)
        let directory = wallpaperLibraryDirectory
        let defaultDirectory = WallpaperMachineLibrary.defaultURL
        return WallpaperMachineLibrary.containsVideo(file, in: directory)
            || (directory != defaultDirectory && WallpaperMachineLibrary.containsVideo(file, in: defaultDirectory))
    }

    private func updateBackgroundControls() {
        toggleBackgroundItem.title = canDisableBackground ? "关闭动态背景" : "开启动态背景"
        toggleBackgroundItem.isEnabled = !isApplying
        let recoveryAction = backgroundRecoveryAction
        backgroundRecoveryItem.title = recoveryAction?.rawValue ?? ""
        backgroundRecoveryItem.keyEquivalent = recoveryAction == .reapply ? "r" : ""
        backgroundRecoveryItem.isHidden = recoveryAction == nil
        backgroundRecoveryItem.isEnabled = !isApplying && recoveryAction != nil
    }

    private func setBusy(_ busy: Bool, text: String? = nil) {
        isApplying = busy
        if busy { statusCheckID = nil }
        updateBackgroundControls()
        for item in modeItems.values { item.isEnabled = !busy }
        wallpaperLibraryItem.isEnabled = !busy
        // Changes are saved immediately and sent after any background application.
        // Automatic recovery must not interrupt an active slider drag.
        appearanceUpdates.isApplyingBackground = busy
        if let text { statusMenuItem.title = "状态：\(text)" }
        statusItem.button?.image = NSImage(
            systemSymbolName: busy ? "sparkles.rectangle.stack" : "sparkles",
            accessibilityDescription: applicationName
        )
    }

    @objc private func selectImage() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "选择背景照片"
        panel.prompt = "设为背景"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = ["png", "jpg", "jpeg", "webp", "gif", "heic", "heif"]
            .compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            applyBackground(.init(mode: "image", path: try preparedImagePath(for: url), source: .file))
        } catch {
            showError(error.localizedDescription)
        }
    }

    @objc private func selectVideo() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "选择背景视频"
        panel.prompt = "设为背景"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = WallpaperMachineLibrary.videoExtensions
            .compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        applyBackground(.init(mode: "video", path: url.path, source: .file))
    }

    @objc private func selectLibraryWallpaper(_ sender: NSMenuItem) {
        guard let wallpaper = sender.representedObject as? WallpaperMachineLibrary.Wallpaper else { return }
        applyBackground(.init(mode: wallpaper.kind.rawValue, path: wallpaper.file.path, source: .library))
    }

    @objc private func selectWallpaperLibraryDirectory() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "选择壁纸库目录"
        panel.prompt = "使用此目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.directoryURL = [wallpaperLibraryDirectory, WallpaperMachineLibrary.defaultURL,
                              FileManager.default.homeDirectoryForCurrentUser].first { url in
            (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        defaults.set(directory.path, forKey: "wallpaperLibraryDirectory")
        updateModeChecks()

        performOnMainRunLoop { [weak self] in
            guard let self, let button = self.statusItem.button else { return }
            let library = makeInteractiveMenu(title: self.wallpaperLibraryItem.title)
            self.populateWallpaperLibraryMenu(library)
            let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
            library.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: bottom), in: button)
        }
    }

    @objc private func toggleBackground() {
        if canDisableBackground { disableBackground() }
        else { reapplyCurrentBackground() }
    }

    @objc private func performBackgroundRecovery() {
        guard !isApplying else { return }
        switch backgroundRecoveryAction {
        case .reconnect:
            withCodexReady(applyingBackground: false) {
                self.automaticRestoreAttempted = false
                self.refreshStatus(restoreBackground: true)
            }
        case .launch, .reapply:
            reapplyCurrentBackground()
        case nil:
            break
        }
    }

    private func reapplyCurrentBackground() {
        let selection = backgroundSelection.selection ?? .init(mode: "gradient", path: nil)
        if ["image", "video", "scene"].contains(selection.mode),
           selection.path.map({ FileManager.default.fileExists(atPath: $0) }) != true {
            showError("原来的背景文件已被移动或删除，请重新选择。")
            return
        }
        applyBackground(selection)
    }

    private func updateAppearancePresetChecks() {
        let selectedID = selectedAppearancePreset?.id
        for item in appearancePresetMenu.items {
            item.state = item.representedObject as? String == selectedID ? .on : .off
        }
    }

    @objc private func selectAppearancePreset(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        defaults.set(id, forKey: "appearancePreset")
        updateAppearancePresetChecks()
        appearanceUpdates.request(appearance)
    }

    @objc private func appearanceSliderChanged(_ slider: NSSlider) {
        if slider === brightnessSlider {
            wallpaperBrightness = slider.doubleValue
        } else {
            wallpaperMask = slider.doubleValue
        }
        updateAppearancePresentation()
        appearanceUpdates.request(appearance)
    }

    private func disableBackground() {
        guard !isApplying else { return }
        backgroundSelection.disable()
        automaticRestoreAttempted = false
        setBusy(true, text: "正在关闭")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = self.debugPortReady() ? self.runHelperSync(["remove", self.port]) : (exitCode: Int32(0), output: "")
            performOnMainRunLoop {
                self.backgroundIsActive = result.exitCode != 0
                self.setBusy(false)
                self.updateModeChecks()
                if result.exitCode == 0 {
                    self.statusMenuItem.title = "状态：背景已关闭"
                } else {
                    self.statusMenuItem.title = "状态：关闭失败 · 自动恢复已停用"
                    self.showError(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
    }

    @objc private func quitApplication() {
        NSApp.terminate(nil)
    }

    private func applyBackground(_ selection: BackgroundSelectionStore.Selection, automatic: Bool = false) {
        guard !isApplying else { return }
        let mode = selection.mode
        let path = selection.path
        if !automatic {
            backgroundSelection.request(selection)
            automaticRestoreAttempted = false
            updateModeChecks()
        }
        let apply: () -> Void = { [weak self] in
            guard let self else { return }
            self.setBusy(true, text: "正在应用")
            let arguments: [String]
            switch mode {
            case "image":
                arguments = ["apply-image", self.port, path ?? ""]
            case "video":
                arguments = ["apply-video", self.port, path ?? ""]
            case "scene":
                arguments = ["apply-scene", self.port, path ?? ""]
            default:
                arguments = ["apply-effect", self.port, mode]
            }

            self.runHelper(arguments + self.appearance.helperArguments) { [weak self] result in
                guard let self else { return }
                switch result {
                case .success:
                    self.backgroundSelection.markApplied(selection)
                    self.backgroundIsActive = true
                    self.setBusy(false)
                    self.updateModeChecks()
                    self.statusMenuItem.title = "状态：已启用 · \(self.title(for: mode))"
                case .failure(let error):
                    self.setBusy(false, text: "应用失败")
                    if !automatic { self.showError(error.localizedDescription) }
                }
            }
        }
        if automatic { apply() }
        else { withCodexReady(apply) }
    }

    private func title(for mode: String) -> String {
        switch mode {
        case "gradient": return "流动渐变"
        case "aurora": return "极光"
        case "bokeh": return "柔光光斑"
        case "meteors": return "流星雨"
        case "particles": return "动态粒子"
        case "image": return "照片"
        case "video": return "视频"
        case "scene": return "场景"
        default: return "宇宙星河"
        }
    }

    private func preparedImagePath(for url: URL) throws -> String {
        let extensionName = url.pathExtension.lowercased()
        guard extensionName == "heic" || extensionName == "heif" else { return url.path }

        guard
            let image = NSImage(contentsOf: url),
            let tiffData = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiffData),
            let jpegData = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        else {
            throw BackgroundAppError(message: "无法读取这张 HEIC/HEIF 照片")
        }

        let supportRoot = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let supportDirectory = supportRoot.appendingPathComponent("Codex Dynamic Background", isDirectory: true)
        try FileManager.default.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        let outputURL = supportDirectory.appendingPathComponent("converted-background.jpg")
        try jpegData.write(to: outputURL, options: .atomic)
        return outputURL.path
    }

    private func withCodexReady(applyingBackground: Bool = true, _ completion: @escaping () -> Void) {
        setBusy(true, text: "正在连接 Codex")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let connection = self.makeConnection()
            do {
                let readiness = try connection.ensureReady()
                performOnMainRunLoop {
                    self.connectionState = readiness == .ready ? .ready : .disconnected
                    self.setBusy(false)
                    if readiness == .ready { completion() }
                    else {
                        self.confirmConnectionRepair(applyingBackground: applyingBackground, completion)
                    }
                }
            } catch {
                performOnMainRunLoop {
                    self.setBusy(false, text: applyingBackground ? "已保存 · 连接尚未就绪" : "连接尚未就绪")
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    private func tryOpeningCodex() throws -> Bool {
        guard !codexIsRunning else { return false }
        let result = runSystemProcess(executable: URL(fileURLWithPath: "/usr/bin/open"), arguments: launchArguments)
        guard result.exitCode == 0 else { throw CodexConnectionError.launchFailed }
        return true
    }

    private func makeConnection(expectedPIDs: [pid_t]? = nil) -> CodexConnection {
        CodexConnection(
            isReady: { self.debugPortReady() },
            isRunning: { self.codexIsRunning },
            launchIfNotRunning: { try self.tryOpeningCodex() },
            requestQuit: {
                let applications = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
                guard let expectedPIDs,
                      applications.map(\.processIdentifier).sorted() == expectedPIDs,
                      applications.count == 1 else { throw CodexConnectionError.applicationChanged }
                guard applications[0].terminate() else { throw CodexConnectionError.quitFailed }
            }
        )
    }

    private func confirmConnectionRepair(applyingBackground: Bool, _ completion: @escaping () -> Void) {
        let expectedPIDs = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex")
            .map(\.processIdentifier).sorted()
        setBusy(true, text: "等待重启确认")
        hasRequestedRepairConfirmation = true
        let approved: Bool
        if testSuiteName != nil {
            approved = false
        } else {
            let alert = NSAlert()
            alert.messageText = "需要重新启动 Codex"
            alert.informativeText = "为连接背景助手，需要退出并重新打开 Codex。这会中断正在进行的聊天。壁纸和外观设置会保留。"
            alert.addButton(withTitle: applyingBackground ? "重新启动并应用" : "重启并连接")
            alert.addButton(withTitle: "取消")
            NSApp.activate(ignoringOtherApps: true)
            approved = alert.runModal() == .alertFirstButtonReturn
        }
        guard approved else {
            setBusy(false, text: applyingBackground ? "已保存 · 已取消重启" : "已取消重启")
            return
        }
        setBusy(true, text: "正在修复背景连接")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                let readiness = try self.makeConnection(expectedPIDs: expectedPIDs).ensureReady(allowRestart: true)
                performOnMainRunLoop {
                    self.connectionState = readiness == .ready ? .ready : .disconnected
                    self.setBusy(false)
                    if readiness == .ready { completion() }
                    else {
                        self.statusMenuItem.title = "状态：背景连接未开启"
                        self.showError("Codex 已从其他入口打开，背景连接仍未开启。请在助手菜单中重试连接。")
                    }
                }
            } catch {
                performOnMainRunLoop {
                    self.setBusy(false, text: applyingBackground ? "已保存 · 连接修复未完成" : "连接修复未完成")
                    self.showError(error.localizedDescription)
                }
            }
        }
    }

    private func checkCancelledConnectionRepair(suiteName: String) {
        let pids = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").map(\.processIdentifier).sorted()
        guard !pids.isEmpty, !debugPortReady() else {
            defaults.removePersistentDomain(forName: suiteName)
            fputs("此检查要求 Codex 正在运行且 \(port) 背景连接未开启。\n", stderr)
            exit(1)
        }
        connectionState = .disconnected
        updateBackgroundControls()
        precondition(!backgroundRecoveryItem.isHidden && backgroundRecoveryItem.title == "重启 Codex 以连接助手…")
        performBackgroundRecovery()
        let deadline = Date().addingTimeInterval(8)
        var checkedConnectionOnly = false
        var checkedWaiting = false
        let timer = Timer(timeInterval: 0.1, repeats: true) { [self] timer in
            if Date() > deadline {
                defaults.removePersistentDomain(forName: suiteName)
                fputs("FAIL: 未连接路径没有及时结束\n", stderr)
                exit(1)
            }
            guard !isApplying else { return }
            let current = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").map(\.processIdentifier).sorted()
            precondition(current == pids, "不能退出、重启或重复打开 Codex")
            if !checkedConnectionOnly {
                precondition(backgroundSelection.selection == nil && !automaticRestoreEnabled)
                precondition(hasRequestedRepairConfirmation, "连接助手必须先请求重启确认")
                precondition(statusMenuItem.title == "状态：已取消重启")
                checkedConnectionOnly = true
                hasRequestedRepairConfirmation = false
                applyBackground(.init(mode: "gradient", path: nil))
            } else if !checkedWaiting {
                precondition(backgroundSelection.needsApply && automaticRestoreEnabled)
                precondition(hasRequestedRepairConfirmation, "应用背景必须先请求重启确认")
                precondition(statusMenuItem.title == "状态：已保存 · 已取消重启")
                checkedWaiting = true
                disableBackground()
            } else {
                precondition(!backgroundSelection.needsApply && !automaticRestoreEnabled)
                precondition(backgroundSelection.selection?.mode == "gradient")
                precondition(statusMenuItem.title == "状态：背景已关闭")
                precondition(toggleBackgroundItem.title == "开启动态背景" && toggleBackgroundItem.isEnabled)
                precondition(!backgroundRecoveryItem.isHidden && backgroundRecoveryItem.title == "重启 Codex 以连接助手…")
                timer.invalidate()
                defaults.removePersistentDomain(forName: suiteName)
                print("PASS: 连接和应用先请求重启确认，取消后不退出或重复打开 Codex，关闭背景后仍可连接助手")
                fflush(stdout)
                exit(0)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func refreshStatus(restoreBackground: Bool = false) {
        guard !isApplying, statusCheckID == nil else { return }
        let checkID = UUID()
        statusCheckID = checkID
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let connectionState = self.makeConnection().state
            let result = connectionState == .ready ? self.runHelperSync(["status", self.port]) : nil
            performOnMainRunLoop {
                guard self.statusCheckID == checkID else { return }
                self.statusCheckID = nil
                self.connectionState = connectionState
                let statusAvailable = result?.exitCode == 0
                let active = statusAvailable && result?.output.trimmingCharacters(in: .whitespacesAndNewlines) == "active"
                let wasActive = self.backgroundIsActive
                self.backgroundIsActive = active
                self.updateBackgroundControls()
                if active != wasActive { self.updateModeChecks() }

                guard statusAvailable else {
                    self.automaticRestoreAttempted = false
                    let status: String
                    switch connectionState {
                    case .stopped: status = "Codex 未运行"
                    case .disconnected: status = "背景连接未开启"
                    case .ready: status = "无法确认背景状态"
                    }
                    self.statusMenuItem.title = self.backgroundSelection.needsApply
                        ? "状态：已保存 · \(status)" : "状态：\(status)"
                    return
                }

                if active && !self.backgroundSelection.needsApply {
                    if !wasActive && self.automaticRestoreEnabled {
                        self.appearanceUpdates.request(self.appearance)
                    }
                    self.automaticRestoreAttempted = false
                    let mode = self.defaults.string(forKey: "backgroundMode") ?? "背景"
                    self.statusMenuItem.title = "状态：已启用 · \(self.title(for: mode))"
                } else if !self.canDisableBackground {
                    self.statusMenuItem.title = "状态：背景已关闭"
                } else {
                    self.statusMenuItem.title = self.backgroundSelection.needsApply ? "状态：已保存 · 等待应用" : "状态：背景未启用"
                    if restoreBackground, self.automaticRestoreEnabled, !self.automaticRestoreAttempted {
                        self.automaticRestoreAttempted = true
                        let selection = self.backgroundSelection.selection ?? .init(mode: "gradient", path: nil)
                        if ["image", "video", "scene"].contains(selection.mode),
                           selection.path.map({ FileManager.default.fileExists(atPath: $0) }) != true {
                            self.statusMenuItem.title = "状态：背景文件已移动 · 请重新选择"
                            return
                        }
                        self.applyBackground(selection, automatic: true)
                    }
                }
            }
        }
    }

    private func debugPortReady() -> Bool {
        let result = runSystemProcess(
            executable: URL(fileURLWithPath: "/usr/bin/curl"),
            arguments: ["-fsS", "--max-time", "1", "http://127.0.0.1:\(port)/json/list"]
        )
        guard result.exitCode == 0,
              let data = result.output.data(using: .utf8),
              let targets = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { return false }
        return targets.contains { target in
            guard target["type"] as? String == "page",
                  let text = target["url"] as? String,
                  let url = URL(string: text)
            else { return false }
            let route = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "initialRoute" })?.value
            let mainRoute = route == nil || route == "/"
                || route?.range(of: "^/(threads?|new|home|codex)(/|$)", options: .regularExpression) != nil
            return mainRoute && url.scheme == "app" && url.host == "-" && url.path == "/index.html"
        }
    }

    private func runHelper(_ arguments: [String], completion: @escaping (Result<String, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = self.runHelperSync(arguments)
            performOnMainRunLoop {
                if result.exitCode == 0 {
                    completion(.success(result.output.trimmingCharacters(in: .whitespacesAndNewlines)))
                } else {
                    let message = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                    completion(.failure(BackgroundAppError(message: message.isEmpty ? "操作失败" : message)))
                }
            }
        }
    }

    private func runHelperSync(_ arguments: [String]) -> (exitCode: Int32, output: String) {
        runSystemProcess(executable: nodeURL, arguments: [helperURL.path] + arguments)
    }

    private func runSystemProcess(executable: URL, arguments: [String]) -> (exitCode: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        } catch {
            return (1, error.localizedDescription)
        }
    }

    private func showError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = applicationName
        alert.informativeText = message
        alert.alertStyle = .critical
        alert.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

@main
struct CodexWallpaperEngineApplication {
    static func main() {
        let application = NSApplication.shared
        let applicationDelegate: AppDelegate
        if CommandLine.arguments.contains("--cancel-repair-smoke-test") {
            let suite = "\(applicationName).CancelRepairSmoke.\(UUID().uuidString)"
            let environment = ProcessInfo.processInfo.environment
            let port = environment["CODEXWALLPAPERENGINE_SMOKE_TEST_PORT"]
                ?? environment["CODEXBACKDROP_SMOKE_TEST_PORT"] ?? "9224"
            applicationDelegate = AppDelegate(defaults: UserDefaults(suiteName: suite)!, testSuiteName: suite, port: port)
        } else {
            applicationDelegate = AppDelegate()
        }
        application.delegate = applicationDelegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(applicationDelegate) {
            application.run()
        }
    }
}
