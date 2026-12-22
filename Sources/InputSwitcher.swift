import Carbon.HIToolbox
import IOKit.hidsystem

/// 켜져 있는 입력 소스(예: ABC ↔ 두벌식)를 차례로 바꾼다.
enum InputSource {
    static func selectNext() {
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
        ] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource],
              sources.count > 1,
              let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        else { return }
        let index = sources.firstIndex { id(of: $0) == id(of: current) } ?? -1
        TISSelectInputSource(sources[(index + 1) % sources.count])
    }

    static func id(of source: TISInputSource) -> String? {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }
}

/// 오른쪽 ⌘ 를 F18 로 바꾼다 (`hidutil property --set UserKeyMapping` 과 같은 방식).
/// 손쉬운 사용 권한이 필요 없고, 재부팅하면 사라진다. 다른 키 매핑은 건드리지 않는다.
enum RightCommandRemap {
    private static let property = "UserKeyMapping" as CFString
    private static let srcKey = "HIDKeyboardModifierMappingSrc"
    private static let dstKey = "HIDKeyboardModifierMappingDst"
    private static let rightCommand: UInt64 = 0x7_0000_00E7
    private static let f18: UInt64 = 0x7_0000_006D

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
        let existing = IOHIDEventSystemClientCopyProperty(client, property) as? [[String: NSNumber]] ?? []

        var mappings = existing.filter {
            !($0[srcKey]?.uint64Value == rightCommand && $0[dstKey]?.uint64Value == f18)
        }
        if enabled {
            // 다른 프로그램이 오른쪽 ⌘ 를 이미 바꿔 두었다면 덮어쓰지 않는다
            guard !mappings.contains(where: { $0[srcKey]?.uint64Value == rightCommand }) else { return false }
            mappings.append([srcKey: NSNumber(value: rightCommand), dstKey: NSNumber(value: f18)])
        } else if mappings.count == existing.count {
            return true
        }
        return IOHIDEventSystemClientSetProperty(client, property, mappings as CFArray)
    }
}
