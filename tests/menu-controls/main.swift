import AppKit

func require(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

func trackMenuEvents(for duration: TimeInterval) {
    let deadline = Date().addingTimeInterval(duration)
    while Date() < deadline {
        RunLoop.main.run(mode: .eventTracking, before: deadline)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

let menu = makeInteractiveMenu(title: "透明度回归测试")
let slider = NSSlider(value: 0.1, minValue: 0.1, maxValue: 1, target: nil, action: nil)
let sliderItem = NSMenuItem()
sliderItem.view = slider
menu.addItem(sliderItem)
let disabledItem = NSMenuItem(title: "状态", action: nil, keyEquivalent: "")
disabledItem.isEnabled = false
menu.addItem(disabledItem)
menu.update()
require(sliderItem.isEnabled && slider.isEnabled, "自定义滑杆条目应保持可交互")
require(!disabledItem.isEnabled, "只读状态条目应保持禁用")

// Reproduce a menu opened from inside a main-queue callback. Its nested event
// loop must allow helper completion and continuous slider updates to finish.
DispatchQueue.main.async {
    var completedWhileTracking = false
    DispatchQueue.global().async {
        performOnMainRunLoop { completedWhileTracking = true }
    }
    trackMenuEvents(for: 0.2)
    require(completedWhileTracking, "完成回调不能等到菜单关闭才执行")

    var applied: [AppearanceUpdateCoordinator.Selection] = []
    var completions: [() -> Void] = []
    let updates = AppearanceUpdateCoordinator { selection, completion in
        applied.append(selection)
        completions.append(completion)
    }
    updates.request(.init(amount: 0.2, brightness: 0.68, wallpaperMask: 0))
    updates.request(.init(amount: 0.3, brightness: 0.64, wallpaperMask: 0.5))
    trackMenuEvents(for: 0.2)
    require(applied.count == 1 && applied[0].amount == 0.3, "菜单打开时应合并连续拖动并应用")
    require(applied[0].helperArguments == ["0.30", "clear", "0.64", "0.50"], "遮罩、亮度和透明度应分别传递")

    updates.request(.init(amount: 0.4, brightness: 0.64, wallpaperMask: 0.25))
    updates.request(.init(amount: 0.95, brightness: 0.64, wallpaperMask: 0.65))
    trackMenuEvents(for: 0.2)
    require(applied.count == 1, "上一笔应用完成前不能并发覆盖透明度")
    completions[0]()
    trackMenuEvents(for: 0.1)
    require(applied.count == 2 && applied[1].amount == 0.95, "慢应用完成后应采用最后一次拖动的数值")
    completions[1]()
    trackMenuEvents(for: 0.1)

    updates.isApplyingBackground = true
    updates.request(.init(amount: 0.8, brightness: 0.63, wallpaperMask: 0))
    updates.request(.init(amount: 0.1, brightness: 0.62, wallpaperMask: 1))
    trackMenuEvents(for: 0.2)
    require(applied.count == 2, "切换背景期间应保留数值并延后发送")
    updates.isApplyingBackground = false
    require(applied.count == 3 && applied[2].amount == 0.1, "后台恢复结束后应应用新选择的 10%")
    require(applied[2].brightness == 0.62, "后台恢复结束后应采用最新壁纸亮度")
    require(applied[2].wallpaperMask == 1, "后台恢复结束后应采用最新遮罩强度")

    // Completion represents either success or failure: neither may strand
    // the next slider change in a permanently busy state.
    completions[2]()
    trackMenuEvents(for: 0.1)
    for brightness in [0.65, 0.67, 0.68] {
        updates.request(.init(amount: 0.1, brightness: brightness, wallpaperMask: 1, presetID: "preset-1"))
        trackMenuEvents(for: 0.06)
    }
    require(applied.count == 4, "持续拖动时也应刷新预览")
    updates.request(.init(amount: 1, brightness: 0.7, wallpaperMask: 0, presetID: "test-alternate"))
    completions[3]()
    trackMenuEvents(for: 0.1)
    require(applied.count == 5 && applied[4].helperArguments == ["1.00", "clear", "0.70", "0.00", "test-alternate"], "应在清晰模式下应用最后一次外观调整和预设")
    completions[4]()
    trackMenuEvents(for: 0.1)
    print("PASS: 菜单跟踪期间预览透明度、亮度与遮罩强度，保留最新值，后台恢复和失败后继续调整")
    fflush(stdout)
    exit(0)
}
app.run()
