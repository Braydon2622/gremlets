import Foundation
import IOKit
import IOKit.ps
import GremletsCore

/// How this Mac is doing, for the phone's Computers screen: heat, CPU, memory, battery, uptime and today's AI work.
/// Everything here is readable without admin rights. macOS doesn't give the CPU temperature without them, so heat is
/// the system's thermal state (the same thing that slows the Mac down) plus the battery's temperature on laptops.
enum ComputerStats {
    /// A stable id for this Mac (made once, kept in the app's defaults).
    static var id: String {
        if let s = UserDefaults.standard.string(forKey: "computer.id") { return s }
        let s = UUID().uuidString
        UserDefaults.standard.set(s, forKey: "computer.id")
        return s
    }

    static func snapshot(book: AIUsageBook, now: Date = Date()) -> ComputerStat {
        let today = book.day(AIUsageBook.dayKey(now))
        let battery = Self.battery()
        return ComputerStat(id: id, name: Host.current().localizedName ?? "Mac", model: sysctl("hw.model") ?? "Mac",
                            thermal: thermal(), batteryC: batteryTemperature(), cpu: cpuBusy(), memory: memoryUsed(),
                            batteryPercent: battery?.percent, charging: battery?.charging,
                            uptimeHours: ProcessInfo.processInfo.systemUptime / 3600,
                            aiTokensToday: today.tokens, aiWorkingMinutesToday: Int(today.workingSeconds / 60), at: now)
    }

    static func thermal() -> Int {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        @unknown default: return 0
        }
    }

    /// One-minute load average over the number of cores, 0...1.
    static func cpuBusy() -> Double {
        var load = [Double](repeating: 0, count: 3)
        guard getloadavg(&load, 3) > 0 else { return 0 }
        return min(1, load[0] / Double(max(1, ProcessInfo.processInfo.activeProcessorCount)))
    }

    /// Memory in use (active + wired + compressed) over physical memory, 0...1.
    static func memoryUsed() -> Double {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let r = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard r == KERN_SUCCESS else { return 0 }
        let page = Double(vm_kernel_page_size)
        let used = Double(stats.active_count + stats.wire_count + stats.compressor_page_count) * page
        return min(1, used / Double(ProcessInfo.processInfo.physicalMemory))
    }

    static func battery() -> (percent: Int, charging: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (cur * 100 / max, d[kIOPSIsChargingKey] as? Bool ?? false)
        }
        return nil
    }

    /// The battery's temperature in °C (laptops only; the smart battery reports it in hundredths of a degree).
    static func batteryTemperature() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let v = IORegistryEntryCreateCFProperty(service, "Temperature" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Int, v > 0 else { return nil }
        return Double(v) / 100
    }

    static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }
}
