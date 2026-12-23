import Foundation
import IOKit.hid

/// 외장 마우스가 연결되어 있는지 감시한다.
/// 장치를 열지 않고 목록만 보므로 입력 모니터링 권한이 필요 없다.
final class MouseMonitor {
    var onChange: ((Bool) -> Void)?
    private(set) var isConnected = false

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private var mice: Set<IOHIDDevice> = []

    func start() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerSetDeviceMatching(manager, [
            kIOHIDDeviceUsagePageKey: kHIDPage_GenericDesktop,
            kIOHIDDeviceUsageKey: kHIDUsage_GD_Mouse,
        ] as CFDictionary)
        // 이미 연결된 장치도 시작 직후 한 번씩 알려 준다
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let monitor = Unmanaged<MouseMonitor>.fromOpaque(context).takeUnretainedValue()
            if MouseMonitor.isExternalMouse(device) { monitor.mice.insert(device) }
            monitor.check()
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let monitor = Unmanaged<MouseMonitor>.fromOpaque(context).takeUnretainedValue()
            monitor.mice.remove(device)
            monitor.check()
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    private func check() {
        guard mice.isEmpty == isConnected else { return }
        isConnected = !mice.isEmpty
        onChange?(isConnected)
    }

    /// 트랙패드도 시스템에는 '마우스'로 잡히므로 내장 트랙패드와 Magic Trackpad 를 걸러낸다.
    private static func isExternalMouse(_ device: IOHIDDevice) -> Bool {
        func number(_ key: String) -> Int {
            (IOHIDDeviceGetProperty(device, key as CFString) as? NSNumber)?.intValue ?? 0
        }
        return number(kIOHIDBuiltInKey) == 0
            && !AppleDevice.isTrackpad(vendor: number(kIOHIDVendorIDKey), product: number(kIOHIDProductIDKey))
    }
}

/// 터치 표면이 있는 Apple 외장 장치. 이벤트 모양이 서로 같아서 제품 번호로 구분한다.
enum AppleDevice {
    private static let vendors: Set<Int> = [0x05AC, 0x004C] // USB, 블루투스
    private static let magicMice: Set<Int> = [0x030D, 0x0269, 0x0323]
    private static let magicTrackpads: Set<Int> = [0x030E, 0x0265, 0x0324]

    static func isMagicMouse(vendor: Int, product: Int) -> Bool {
        vendors.contains(vendor) && magicMice.contains(product)
    }

    static func isTrackpad(vendor: Int, product: Int) -> Bool {
        vendors.contains(vendor) && magicTrackpads.contains(product)
    }
}
