import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum Key {
        static let acOnly = "acOnly"
        static let rightCommandSwitch = "rightCommandSwitch"
        static let reverseMouseScroll = "reverseMouseScroll"
        /// 우리가 disablesleep 을 켜 둔 상태인지. 정상 종료 시 false 로 돌아온다.
        /// 다음 실행 때 true 로 남아 있으면 비정상 종료였다는 뜻이다.
        static let didDisableSleep = "didDisableSleep"
    }

    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let statusLine = NSMenuItem()
    private let toggleItem = NSMenuItem()
    private let acOnlyItem = NSMenuItem()
    private let loginItem = NSMenuItem()
    private let languageItem = NSMenuItem()
    private let scrollItem = NSMenuItem()

    private let eye = EyeAnimator()
    private let power = PowerMonitor()
    private let scroll = ScrollReverser()
    private var hotKey: HotKey?
    private var languageKey: HotKey?
    private var signalSources: [DispatchSourceSignal] = []

    private var isActive = false
    private var onAC = PowerMonitor.isOnAC()

    private var acOnly: Bool {
        get { UserDefaults.standard.bool(forKey: Key.acOnly) }
        set { UserDefaults.standard.set(newValue, forKey: Key.acOnly) }
    }

    private var rightCommandSwitch: Bool {
        get { UserDefaults.standard.bool(forKey: Key.rightCommandSwitch) }
        set { UserDefaults.standard.set(newValue, forKey: Key.rightCommandSwitch) }
    }

    private var reverseMouseScroll: Bool {
        get { UserDefaults.standard.bool(forKey: Key.reverseMouseScroll) }
        set { UserDefaults.standard.set(newValue, forKey: Key.reverseMouseScroll) }
    }

    private var canActivate: Bool { !(acOnly && !onAC) }

    // MARK: - 생명주기

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        eye.onFrame = { [weak self] image in self?.statusItem.button?.image = image }

        buildMenu()
        recoverFromPreviousRun()

        power.onChange = { [weak self] onAC in self?.powerChanged(onAC: onAC) }
        power.start()

        hotKey = HotKey(keyCode: kVK_ANSI_E, modifiers: cmdKey | optionKey | controlKey) { [weak self] in
            self?.toggle()
        }
        UserDefaults.standard.register(defaults: [Key.rightCommandSwitch: true])
        applyLanguageKey()

        scroll.onStatusChange = { [weak self] in self?.updateMenu() }
        scroll.onPermissionGranted = { [weak self] in
            self?.notify("마우스 스크롤 권한을 확인했어요", "이제 마우스로 스크롤하면 반대로 움직여요. 트랙패드는 그대로예요.")
        }
        scroll.start()
        if reverseMouseScroll {
            scroll.setEnabled(true)
            if !ScrollReverser.hasPermission { ScrollReverser.requestPermission() }
        }

        // 잠에서 깨면 키 매핑이 풀려 있을 수 있어 다시 적용한다
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        installSignalHandlers()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        render(animated: false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        RightCommandRemap.setEnabled(false)
        // 앱이 꺼지면 반드시 원래대로. disablesleep 은 재부팅해도 남는 설정이다.
        if isActive {
            SleepController.setSleepDisabled(false)
            UserDefaults.standard.set(false, forKey: Key.didDisableSleep)
        }
    }

    private func recoverFromPreviousRun() {
        let systemDisabled = SleepController.isSleepDisabled()
        if UserDefaults.standard.bool(forKey: Key.didDisableSleep) {
            // 지난번에 정리하지 못하고 종료됨(크래시, 강제 종료 등) → 원래대로 돌려놓는다
            if systemDisabled { SleepController.setSleepDisabled(false) }
            UserDefaults.standard.set(false, forKey: Key.didDisableSleep)
            isActive = false
        } else {
            // 다른 경로로 이미 켜져 있었다면 실제 상태를 그대로 보여주고 관리를 넘겨받는다
            isActive = systemDisabled
            UserDefaults.standard.set(systemDisabled, forKey: Key.didDisableSleep)
        }
    }

    /// kill, Ctrl-C 같은 신호로 종료될 때도 applicationWillTerminate 를 거치게 한다.
    private func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - 켜기/끄기

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil // 다시 비워 둬야 왼쪽 클릭이 메뉴 대신 토글로 동작한다
        } else {
            toggle()
        }
    }

    @objc private func toggle() {
        setActive(!isActive)
    }

    private func setActive(_ on: Bool) {
        guard on != isActive else { return }

        if on {
            guard canActivate else {
                NSSound.beep()
                notify("충전기를 연결해 주세요", "'전원 연결 시에만'이 켜져 있어서 배터리로는 켤 수 없어요.")
                return
            }
            guard ensurePermission() else { return }
            guard SleepController.setSleepDisabled(true) else {
                showError("잠자기 방지를 켜지 못했습니다.", detail: "메뉴의 '잠자기 방지 권한 다시 등록…'을 눌러 보세요.")
                return
            }
        } else {
            guard SleepController.setSleepDisabled(false) else {
                showError("잠자기 방지를 끄지 못했습니다.", detail: "터미널에서 sudo pmset -a disablesleep 0 을 실행해 주세요.")
                return
            }
        }

        isActive = on
        UserDefaults.standard.set(on, forKey: Key.didDisableSleep)
        render(animated: true)
    }

    private func ensurePermission() -> Bool {
        if SleepController.isPermissionInstalled() { return true }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "처음 한 번만 관리자 권한이 필요해요"
        alert.informativeText = """
        뚜껑을 닫아도 잠들지 않게 하려면 시스템 설정(pmset disablesleep)을 바꿔야 해요.

        관리자 비밀번호를 한 번 입력하면, 이 앱이 그 명령 하나만 비밀번호 없이 실행할 수 있도록 규칙을 등록합니다. 다른 명령에는 영향이 없어요.
        """
        alert.addButton(withTitle: "계속")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        return installPermission()
    }

    @discardableResult
    private func installPermission() -> Bool {
        do {
            try SleepController.installPermission()
            return true
        } catch SleepController.SetupError.cancelled {
            return false
        } catch {
            showError("권한을 등록하지 못했습니다.", detail: error.localizedDescription)
            return false
        }
    }

    private func powerChanged(onAC: Bool) {
        self.onAC = onAC
        if !onAC && acOnly && isActive {
            setActive(false)
            notify("충전기가 분리되어 꺼졌어요", "이제 뚜껑을 닫으면 평소처럼 잠듭니다.")
        }
        render(animated: false)
    }

    // MARK: - 오른쪽 ⌘ 언어 전환

    /// 오른쪽 ⌘ → F18 로 바꾸고, F18 을 언어 전환 단축키로 쓴다.
    @discardableResult
    private func applyLanguageKey() -> Bool {
        languageKey = nil
        guard rightCommandSwitch else { return RightCommandRemap.setEnabled(false) }

        languageKey = HotKey(keyCode: kVK_F18, modifiers: 0) { InputSource.selectNext() }
        guard languageKey != nil, RightCommandRemap.setEnabled(true) else {
            languageKey = nil
            RightCommandRemap.setEnabled(false)
            return false
        }
        return true
    }

    @objc private func didWake() {
        if languageKey != nil { RightCommandRemap.setEnabled(true) }
        scroll.refresh()
    }

    @objc private func toggleLanguageKey() {
        rightCommandSwitch.toggle()
        if !applyLanguageKey() {
            rightCommandSwitch = false
            showError("오른쪽 ⌘ 설정을 바꾸지 못했습니다.", detail: "다른 키보드 설정 앱이 오른쪽 ⌘ 를 쓰고 있는지 확인해 주세요.")
        }
        updateMenu()
    }

    // MARK: - 마우스 스크롤 방향

    @objc private func toggleMouseScroll() {
        let turningOn = !reverseMouseScroll
        if scroll.status == .needsPermission || (turningOn && !ScrollReverser.hasPermission) {
            askScrollPermission()
        } else {
            setMouseScroll(turningOn)
        }
    }

    private func setMouseScroll(_ on: Bool) {
        reverseMouseScroll = on
        scroll.setEnabled(on)
    }

    private func askScrollPermission() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "마우스 스크롤 권한이 필요해요"
        alert.informativeText = """
        마우스 스크롤만 골라서 방향을 바꾸려면 '\(ScrollReverser.permissionName)' 권한이 있어야 해요.

        1. 아래 '시스템 설정 열기'를 누르세요.
        2. 목록에서 Lidless를 찾아 스위치를 켜세요.

        켜면 몇 초 안에 바로 적용돼요. 앱을 다시 열 필요는 없어요.
        """
        alert.addButton(withTitle: "시스템 설정 열기")
        alert.addButton(withTitle: reverseMouseScroll ? "기능 끄기" : "취소")
        guard alert.runModal() == .alertFirstButtonReturn else {
            setMouseScroll(false)
            return
        }
        ScrollReverser.requestPermission()
        setMouseScroll(true)
        ScrollReverser.openPermissionSettings()
    }

    // MARK: - 메뉴

    private func buildMenu() {
        menu.delegate = self
        statusLine.isEnabled = false

        toggleItem.title = "잠들지 않기"
        toggleItem.action = #selector(toggle)
        toggleItem.target = self
        toggleItem.keyEquivalent = "e"
        toggleItem.keyEquivalentModifierMask = [.control, .option, .command]

        acOnlyItem.title = "전원 연결 시에만"
        acOnlyItem.action = #selector(toggleACOnly)
        acOnlyItem.target = self

        loginItem.title = "로그인 시 자동 실행"
        loginItem.action = #selector(toggleLoginItem)
        loginItem.target = self

        languageItem.title = "오른쪽 ⌘ 로 언어 전환"
        languageItem.action = #selector(toggleLanguageKey)
        languageItem.target = self

        scrollItem.action = #selector(toggleMouseScroll)
        scrollItem.target = self

        let reinstall = NSMenuItem(title: "잠자기 방지 권한 다시 등록…", action: #selector(reinstallPermission), keyEquivalent: "")
        reinstall.target = self

        let quit = NSMenuItem(title: "Lidless 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        menu.items = [
            statusLine, toggleItem, .separator(),
            acOnlyItem, loginItem, .separator(),
            languageItem, scrollItem, .separator(),
            reinstall, quit,
        ]
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateMenu()
    }

    private func updateMenu() {
        if isActive {
            statusLine.title = "깨어 있음 — 뚜껑을 닫아도 안 잠들어요"
        } else if !canActivate {
            statusLine.title = "배터리 사용 중 — 충전기를 연결해야 켤 수 있어요"
        } else {
            statusLine.title = "꺼짐 — 평소처럼 잠들어요"
        }
        toggleItem.state = isActive ? .on : .off
        toggleItem.isEnabled = isActive || canActivate
        acOnlyItem.state = acOnly ? .on : .off
        languageItem.state = languageKey != nil ? .on : .off
        let scrollTitle = "마우스 스크롤 방향 반대로"
        switch scroll.status {
        case .off: (scrollItem.title, scrollItem.state) = (scrollTitle, .off)
        case .running: (scrollItem.title, scrollItem.state) = (scrollTitle, .on)
        case .noMouse: (scrollItem.title, scrollItem.state) = ("\(scrollTitle) (연결된 마우스 없음)", .on)
        case .needsPermission: (scrollItem.title, scrollItem.state) = ("\(scrollTitle) (권한 필요)", .mixed)
        }
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleACOnly() {
        acOnly.toggle()
        if acOnly && !onAC && isActive {
            setActive(false)
            notify("배터리 사용 중이라 꺼졌어요", "충전기를 연결한 뒤 다시 켜 주세요.")
        }
        render(animated: false)
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            showError("로그인 항목을 바꾸지 못했습니다.", detail: error.localizedDescription)
        }
        if service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    @objc private func reinstallPermission() {
        NSApp.activate(ignoringOtherApps: true)
        if installPermission() {
            notify("권한을 등록했어요", "이제 메뉴 막대에서 바로 켜고 끌 수 있습니다.")
        }
    }

    // MARK: - 표시

    private func render(animated: Bool) {
        eye.set(open: isActive, animated: animated)
        if let button = statusItem.button {
            button.appearsDisabled = !isActive && !canActivate
            button.toolTip = isActive
                ? "Lidless — 깨어 있음\n클릭: 끄기 · 우클릭: 메뉴 · ⌃⌥⌘E"
                : "Lidless — 꺼짐\n클릭: 켜기 · 우클릭: 메뉴 · ⌃⌥⌘E"
            button.setAccessibilityLabel(isActive ? "Lidless 켜짐" : "Lidless 꺼짐")
        }
        updateMenu()
    }

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func showError(_ message: String, detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }
}
