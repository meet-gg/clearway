import Foundation
import Darwin
import IOKit

// MARK: - Memory

/// Page-count breakdown in the same spirit as Activity Monitor.
public struct MemoryBreakdown: Sendable, Equatable {
    public var total: Int64
    public var app: Int64
    public var wired: Int64
    public var compressed: Int64
    public var cached: Int64
    public var free: Int64

    /// "Memory used": app + wired + compressed.
    public var used: Int64 { app + wired + compressed }
    public var usedFraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }

    public static let zero = MemoryBreakdown(total: 0, app: 0, wired: 0, compressed: 0, cached: 0, free: 0)

    /// Pure math from vm_statistics64 page counts.
    public static func from(pageSize: Int64, total: Int64, internalPages: Int64, purgeablePages: Int64, externalPages: Int64,
                            wiredPages: Int64, compressorPages: Int64, freePages: Int64) -> MemoryBreakdown {
        let app = max(0, internalPages - purgeablePages) * pageSize
        let wired = wiredPages * pageSize
        let compressed = compressorPages * pageSize
        let cached = (externalPages + purgeablePages) * pageSize
        let free = freePages * pageSize
        return MemoryBreakdown(total: total, app: app, wired: wired, compressed: compressed, cached: cached, free: free)
    }
}

public enum MemoryPressure: Int, Sendable {
    case normal = 1, warning = 2, critical = 4
    public var label: String {
        switch self { case .normal: return "Normal"; case .warning: return "Elevated"; case .critical: return "High" }
    }
}

public struct SwapUsage: Sendable, Equatable {
    public var total: Int64
    public var used: Int64
    public init(total: Int64, used: Int64) { self.total = total; self.used = used }
}

public enum SystemMetrics {
    public static func sysctlInt<T: FixedWidthInteger>(_ name: String, as: T.Type = T.self) -> T? {
        var v: T = 0
        var size = MemoryLayout<T>.size
        guard sysctlbyname(name, &v, &size, nil, 0) == 0 else { return nil }
        return v
    }

    public static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    public static var physicalMemory: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    public static func memory() -> MemoryBreakdown {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return .zero }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        return MemoryBreakdown.from(pageSize: Int64(pageSize), total: physicalMemory,
                                    internalPages: Int64(stats.internal_page_count), purgeablePages: Int64(stats.purgeable_count),
                                    externalPages: Int64(stats.external_page_count), wiredPages: Int64(stats.wire_count),
                                    compressorPages: Int64(stats.compressor_page_count), freePages: Int64(stats.free_count))
    }

    public static func pressure() -> MemoryPressure {
        let v: Int32 = sysctlInt("kern.memorystatus_vm_pressure_level") ?? 1
        return MemoryPressure(rawValue: Int(v)) ?? .normal
    }

    public static func swap() -> SwapUsage {
        var x = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &x, &size, nil, 0) == 0 else { return SwapUsage(total: 0, used: 0) }
        return SwapUsage(total: Int64(x.xsu_total), used: Int64(x.xsu_used))
    }

    public static var chipName: String {
        sysctlString("machdep.cpu.brand_string") ?? "Unknown processor"
    }

    public static var bootTime: Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000)
    }

    /// "3 days, 4 hours" style.
    public static func uptimeText(since boot: Date?, now: Date = Date()) -> String {
        guard let boot else { return "—" }
        let s = Int(now.timeIntervalSince(boot))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }
}

// MARK: - CPU

/// Cumulative CPU ticks; take two samples and diff them for a percentage.
public struct CPUTicks: Sendable {
    public var busy: UInt64
    public var total: UInt64

    public static func sample() -> CPUTicks? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(cpuCount) {
            let base = i * Int(CPU_STATE_MAX)
            let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            let sys = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
            let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            busy += user + sys + nice
            total += user + sys + nice + idle
        }
        return CPUTicks(busy: busy, total: total)
    }

    /// 0…1 between two samples.
    public static func usage(from a: CPUTicks, to b: CPUTicks) -> Double {
        guard b.total > a.total else { return 0 }
        let busy = Double(b.busy &- a.busy), total = Double(b.total &- a.total)
        return max(0, min(1, busy / total))
    }
}

// MARK: - Temperature (SMC, best-effort)

public enum Thermal {
    /// "Normal" / "Fair" / "Serious" / "Critical" from ProcessInfo.
    public static var stateLabel: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Normal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    /// CPU temperature in °C from the SMC, or nil if no known key answers.
    /// Intel Macs expose TC0P; Apple silicon exposes several Tp** keys (we average those that read sanely).
    public static func cpuCelsius() -> Double? {
        SMC.shared.cpuTemperature()
    }
}

/// Tiny read-only AppleSMC client. Uses the 80-byte SMCKeyData layout via raw offsets.
final class SMC: @unchecked Sendable {
    static let shared = SMC()
    private var conn: io_connect_t = 0
    private let lock = NSLock()
    private var workingKeys: [String]?

    private init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        if IOServiceOpen(service, mach_task_self_, 0, &conn) != KERN_SUCCESS { conn = 0 }
    }

    deinit { if conn != 0 { IOServiceClose(conn) } }

    private static func fourCC(_ s: String) -> UInt32 {
        s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var inp = input
        var out = [UInt8](repeating: 0, count: 80)
        var outSize = 80
        let kr = inp.withUnsafeMutableBytes { ip in
            out.withUnsafeMutableBytes { op in
                IOConnectCallStructMethod(conn, 2, ip.baseAddress, 80, op.baseAddress, &outSize)
            }
        }
        guard kr == KERN_SUCCESS, out[40] == 0 else { return nil }
        return out
    }

    private func put32(_ v: UInt32, _ buf: inout [UInt8], at o: Int) {
        withUnsafeBytes(of: v) { for (i, b) in $0.enumerated() { buf[o + i] = b } }
    }
    private func get32(_ buf: [UInt8], at o: Int) -> UInt32 {
        buf[o..<o + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }

    /// Reads a key and decodes common temperature types (flt, sp78).
    func readTemperature(_ key: String) -> Double? {
        guard conn != 0 else { return nil }
        var req = [UInt8](repeating: 0, count: 80)
        put32(Self.fourCC(key), &req, at: 0)
        req[42] = 9 // read key info
        guard let info = call(req) else { return nil }
        let size = get32(info, at: 28)
        let type = get32(info, at: 32)
        guard size > 0, size <= 32 else { return nil }
        put32(size, &req, at: 28)
        req[42] = 5 // read bytes
        guard let res = call(req) else { return nil }
        let bytes = Array(res[48..<48 + Int(size)])
        var value: Double?
        if type == Self.fourCC("flt "), size == 4 {
            value = Double(bytes.withUnsafeBytes { $0.loadUnaligned(as: Float32.self) })
        } else if type == Self.fourCC("sp78"), size == 2 {
            value = Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256.0
        }
        guard let v = value, v > 5, v < 130 else { return nil }
        return v
    }

    func cpuTemperature() -> Double? {
        lock.lock(); defer { lock.unlock() }
        guard conn != 0 else { return nil }
        if workingKeys == nil {
            let candidates = ["TC0P", "TC0D", "TC0E", "TC0F", "Tp09", "Tp0T", "Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P",
                              "Tp0X", "Tp0b", "Tp0f", "Tp0j", "Tp0n", "Te05", "Te0L", "Te0P", "Te0S", "Tf04", "Tf09", "Tf0A",
                              "Tf0B", "Tf0D", "Tf0E", "Tf44", "Tf49", "Tf4A", "Tf4B", "Tf4D", "Tf4E"]
            workingKeys = candidates.filter { readTemperature($0) != nil }
        }
        let vals = (workingKeys ?? []).compactMap { readTemperature($0) }
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }
}

// MARK: - Battery

public struct BatteryInfo: Sendable {
    public var cycleCount: Int
    public var healthFraction: Double?     // full-charge capacity / design capacity
    public var charge: Int?               // current %
    public var isCharging: Bool

    public var condition: String {
        guard let h = healthFraction else { return "Unknown" }
        return h >= 0.8 ? "Normal" : "Service recommended"
    }

    public static func read() -> BatteryInfo? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { return nil }
        guard (dict["BatteryInstalled"] as? Bool) ?? true else { return nil }
        let cycles = dict["CycleCount"] as? Int ?? 0
        let design = dict["DesignCapacity"] as? Int
        // On Apple silicon MaxCapacity is a percentage; the raw mAh value is AppleRawMaxCapacity.
        let maxCap = (dict["AppleRawMaxCapacity"] as? Int) ?? (dict["MaxCapacity"] as? Int)
        var health: Double?
        if let design, design > 0, let maxCap, maxCap > 100 { health = min(1.0, Double(maxCap) / Double(design)) }
        else if let maxCap, maxCap <= 100 { health = Double(maxCap) / 100 }
        let current = dict["CurrentCapacity"] as? Int
        var charge: Int? = current
        if let current, let maxCap, maxCap > 100, current > 100 { charge = Int(Double(current) / Double(maxCap) * 100) }
        return BatteryInfo(cycleCount: cycles, healthFraction: health, charge: charge, isCharging: dict["IsCharging"] as? Bool ?? false)
    }
}

// MARK: - Per-process memory

public struct ProcessSample: Sendable {
    public var pid: pid_t
    public var path: String
    public var footprint: Int64
    public var responsible: pid_t
}

public enum ProcessMemory {
    private typealias RespFn = @convention(c) (pid_t) -> pid_t
    private static let responsibleFn: RespFn? = {
        guard let h = dlopen(nil, RTLD_NOW), let s = dlsym(h, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(s, to: RespFn.self)
    }()

    /// All processes we're allowed to inspect (normally the current user's), with physical footprint.
    public static func all() -> [ProcessSample] {
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let got = pids.withUnsafeMutableBufferPointer { proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size)) }
        guard got > 0 else { return [] }
        var out: [ProcessSample] = []
        out.reserveCapacity(Int(got))
        var pathBuf = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(got)) where pid > 0 {
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) { p -> Int32 in
                p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            guard ok == 0 else { continue }
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            let path = len > 0 ? String(cString: pathBuf) : ""
            let resp = responsibleFn?(pid) ?? pid
            out.append(ProcessSample(pid: pid, path: path, footprint: Int64(info.ri_phys_footprint), responsible: resp))
        }
        return out
    }
}
