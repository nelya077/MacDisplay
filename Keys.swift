import AppKit
import IOKit.hidsystem

/// Create, start and release on the main thread. Return true to consume a brightness step.
final class BrightnessKeys {
    private let onStep: (Int) -> Bool
    private var consumed = Set<Int>()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init(onStep: @escaping (Int) -> Bool) {
        self.onStep = onStep
    }

    var active: Bool {
        guard let tap else { return false }
        return CGEvent.tapIsEnabled(tap: tap)
    }

    func start() {
        precondition(Thread.isMainThread)
        guard !active else { return }
        stop()
        guard AXIsProcessTrusted(),
              let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(NSEvent.EventTypeMask.systemDefined.rawValue),
                callback: { _, type, event, context in
                    guard let context else { return .passUnretained(event) }
                    let keys = Unmanaged<BrightnessKeys>.fromOpaque(context).takeUnretainedValue()
                    return keys.handle(type, event) ? nil : .passUnretained(event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
              ) else { return }
        guard let loopSource = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return
        }
        tap = port
        source = loopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), loopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func stop() {
        precondition(Thread.isMainThread)
        if let source { CFRunLoopSourceInvalidate(source) }
        if let tap { CFMachPortInvalidate(tap) }
        consumed.removeAll()
        source = nil
        tap = nil
    }

    deinit { stop() }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            consumed.removeAll()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let key = NSEvent(cgEvent: event),
              key.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS else { return false }

        let data = key.data1
        let code = (data >> 16) & 0xffff
        let step: Int
        switch code {
        case Int(NX_KEYTYPE_BRIGHTNESS_UP): step = 1
        case Int(NX_KEYTYPE_BRIGHTNESS_DOWN): step = -1
        default: return false
        }

        // Ignore the repeat flag in the low byte. Each key-down is a step.
        // Match the release to the last step without changing brightness again.
        switch (data >> 8) & 0xff {
        case Int(NX_KEYDOWN):
            let handled = onStep(step)
            if handled { consumed.insert(code) }
            else { consumed.remove(code) }
            return handled
        case Int(NX_KEYUP):
            return consumed.remove(code) != nil
        default: return false
        }
    }
}
