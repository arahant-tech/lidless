import AppKit
import ApplicationServices
import IOKit

/// 마우스로 스크롤할 때만 방향을 뒤집는다. 트랙패드 스크롤은 그대로 통과시킨다.
/// 시스템의 '자연스러운 스크롤'은 마우스와 트랙패드에 함께 적용되므로, 이벤트 탭으로 마우스 이벤트만 고친다.
final class ScrollReverser {
    enum Status { case off, needsPermission, noMouse, running }

    /// 권한이 사라지거나 마우스가 연결/분리되어 상태가 바뀌면 불린다.
    var onStatusChange: (() -> Void)?
    /// 기다리던 권한을 사용자가 허용하면 불린다.
    var onPermissionGranted: (() -> Void)?

    private let mouse = MouseMonitor()
    private let classifier = ScrollClassifier()
    private var isEnabled = false
    private var tap: CFMachPort?
    private var permissionTimer: Timer?

    /// 이벤트 탭은 전용 스레드에서 돌린다. 메인 스레드가 암호 입력 창 등으로 멈춰도 스크롤이 끊기지 않게 하기 위해서다.
    private lazy var tapRunLoop: CFRunLoop = {
        var runLoop: CFRunLoop!
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            runLoop = CFRunLoopGetCurrent()
            RunLoop.current.add(NSMachPort(), forMode: .common) // 탭이 없을 때도 런루프가 끝나지 않게 한다
            ready.signal()
            while true { CFRunLoopRun() }
        }
        thread.name = "Lidless.ScrollReverser"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        return runLoop
    }()

    var status: Status {
        if !isEnabled { return .off }
        if !ScrollReverser.hasPermission { return .needsPermission }
        if !mouse.isConnected { return .noMouse }
        return tap != nil ? .running : .needsPermission
    }

    func start() {
        mouse.onChange = { [weak self] _ in self?.refresh() }
        mouse.start()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        refresh()
    }

    /// 설정·권한·마우스 연결 상태에 맞춰 이벤트 탭을 켜거나 끈다.
    func refresh() {
        let trusted = ScrollReverser.hasPermission
        waitForPermission(isEnabled && !trusted)

        if isEnabled && trusted && mouse.isConnected {
            if tap == nil { tap = makeTap() }
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        } else if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
            self.tap = nil
        }
        onStatusChange?()
    }

    // MARK: - 권한

    static var hasPermission: Bool { AXIsProcessTrusted() }

    /// 시스템 설정에 보이는 권한 이름. macOS 27.3 에서 바뀌었다.
    static var permissionName: String {
        if #available(macOS 27.3, *) { return "시스템 및 앱 보호 기능 오버라이드" }
        return "손쉬운 사용"
    }

    private static var didResetPermission = false

    /// 앱이 정식 서명되어 있지 않아 업데이트하면 예전 권한이 무효가 된다.
    /// 그런데도 시스템 설정에는 켜진 것처럼 남으므로, Lidless 항목만 지운 뒤 새로 요청한다.
    /// 사용자가 허용하는 도중에 다시 지우지 않도록 실행할 때마다 한 번만 지운다.
    static func requestPermission() {
        if !didResetPermission, let bundleID = Bundle.main.bundleIdentifier {
            didResetPermission = true
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", bundleID]
            reset.standardOutput = FileHandle.nullDevice
            reset.standardError = FileHandle.nullDevice
            if (try? reset.run()) != nil { reset.waitUntilExit() }
        }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
    }

    static func openPermissionSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    /// 권한을 허용하면 앱을 다시 켜지 않아도 바로 동작하도록 기다린다.
    private func waitForPermission(_ waiting: Bool) {
        guard waiting else {
            permissionTimer?.invalidate()
            permissionTimer = nil
            return
        }
        guard permissionTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, ScrollReverser.hasPermission else { return }
            self.refresh()
            self.onPermissionGranted?()
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    // MARK: - 이벤트 탭

    private func makeTap() -> CFMachPort? {
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let reverser = Unmanaged<ScrollReverser>.fromOpaque(context).takeUnretainedValue()
                switch type {
                case .scrollWheel:
                    if reverser.classifier.isFromMouse(event) { ScrollReverser.reverse(event) }
                case .tapDisabledByTimeout, .tapDisabledByUserInput:
                    // 시스템이 탭을 껐다. 권한이 남아 있을 때만 다시 켠다.
                    DispatchQueue.main.async { reverser.refresh() }
                default:
                    break
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return nil }
        CFRunLoopAddSource(tapRunLoop, CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        CFRunLoopWakeUp(tapRunLoop)
        return tap
    }

    /// 줄 단위 값을 쓰면 나머지 값이 다시 계산되므로, 모두 읽어 둔 뒤 줄 단위부터 쓴다.
    static func reverse(_ event: CGEvent) {
        let lineFields: [CGEventField] = [.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2]
        let preciseFields: [CGEventField] = [
            .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
            .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
            .scrollWheelEventAcceleratedDeltaAxis1, .scrollWheelEventAcceleratedDeltaAxis2,
            .scrollWheelEventRawDeltaAxis1, .scrollWheelEventRawDeltaAxis2,
        ]
        let lines = lineFields.map { event.getIntegerValueField($0) }
        let precise = preciseFields.map { event.getDoubleValueField($0) }
        for (field, value) in zip(lineFields, lines) { event.setIntegerValueField(field, value: -value) }
        for (field, value) in zip(preciseFields, precise) { event.setDoubleValueField(field, value: -value) }
    }
}

/// 스크롤 이벤트가 마우스에서 왔는지 판별한다. 이벤트 탭 스레드에서만 쓴다.
final class ScrollClassifier {
    /// 이벤트를 만든 HID 장치의 registry ID. 공개되지 않은 필드라서, 값이 없으면 트랙패드로 본다.
    private static let senderField = CGEventField(rawValue: 87)!

    private let isMagicMouse: (UInt64) -> Bool
    private var knownSenders: [UInt64: Bool] = [:]
    private var gestureIsFromMouse = false

    init(isMagicMouse: @escaping (UInt64) -> Bool = ScrollClassifier.lookUpMagicMouse) {
        self.isMagicMouse = isMagicMouse
    }

    func isFromMouse(_ event: CGEvent) -> Bool {
        // 원격 제어나 자동화 앱이 만든 스크롤은 이미 의도한 방향이므로 건드리지 않는다
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == 0 else { return false }

        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        // 휠 마우스에는 제스처 단계가 없다. 단계가 있으면 트랙패드 아니면 Magic Mouse 다.
        if phase == 0 && momentum == 0 { return true }

        // 손을 뗀 뒤의 관성 스크롤은 직전 제스처의 판정을 그대로 따른다
        if phase != 0 {
            let sender = UInt64(bitPattern: event.getIntegerValueField(ScrollClassifier.senderField))
            gestureIsFromMouse = sender != 0 && cachedIsMagicMouse(sender)
        }
        return gestureIsFromMouse
    }

    private func cachedIsMagicMouse(_ sender: UInt64) -> Bool {
        if let known = knownSenders[sender] { return known }
        let result = isMagicMouse(sender)
        knownSenders[sender] = result
        return result
    }

    static func lookUpMagicMouse(registryID: UInt64) -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(registryID))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        func number(_ key: String) -> Int {
            let options = IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)
            let value = IORegistryEntrySearchCFProperty(service, kIOServicePlane, key as CFString, nil, options)
            return (value as? NSNumber)?.intValue ?? 0
        }
        return AppleDevice.isMagicMouse(vendor: number("VendorID"), product: number("ProductID"))
    }
}
