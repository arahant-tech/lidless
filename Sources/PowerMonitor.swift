import Foundation
import IOKit.ps

/// 충전기 연결/분리를 감시한다. IOKit 알림은 배터리 % 변화에도 오므로 실제로 바뀔 때만 전달한다.
final class PowerMonitor {
    var onChange: ((Bool) -> Void)?
    private var source: CFRunLoopSource?
    private var lastOnAC = PowerMonitor.isOnAC()

    static func isOnAC() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue()
        else { return true } // 배터리가 없는 맥은 항상 전원 연결로 본다
        return (type as String) == kIOPSACPowerValue
    }

    func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.check()
        }, context)?.takeRetainedValue()
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    private func check() {
        let onAC = PowerMonitor.isOnAC()
        guard onAC != lastOnAC else { return }
        lastOnAC = onAC
        onChange?(onAC)
    }
}
