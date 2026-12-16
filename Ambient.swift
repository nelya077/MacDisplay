import Foundation
import IOKit

/// Call readLux() from the serial hardware queue.
final class AmbientSensor {
    func readLux() -> Double? {
        // Match only the internal ambient light sensor. Reconnect after sleep.
        guard let matching = IOServiceMatching("IOHIDEventService") as NSMutableDictionary? else { return nil }
        matching[kIOPropertyMatchKey] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 4, "Built-In": true] as NSDictionary
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard let number = IORegistryEntryCreateCFProperty(service, "CurrentLux" as CFString, nil, 0)?
            .takeRetainedValue() as? NSNumber else { return nil }
        let lux = number.doubleValue
        return lux.isFinite && lux >= 0 ? lux : nil
    }
}
