import Darwin
import Foundation
import IOKit
import IOKit.ps

public final class NativeSystemMetricsCollector: @unchecked Sendable {
    private struct CPUTickSample {
        var user: UInt64
        var system: UInt64
        var idle: UInt64
        var nice: UInt64

        var total: UInt64 { user + system + idle + nice }
    }

    private let lock = NSLock()
    private var previousPerCoreTicks: [CPUTickSample] = []
    private var previousNetBytes: (rx: UInt64, tx: UInt64, timestamp: Date)?
    private var previousProcCPUTimes: [Int32: (ns: UInt64, timestamp: Date)] = [:]
    private let thermalReader = IOHIDThermalReader()
    private let timebaseNumer: Double
    private let timebaseDenom: Double
    private let totalPhysicalMemory: Double

    public init() {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        self.timebaseNumer = Double(tb.numer == 0 ? 1 : tb.numer)
        self.timebaseDenom = Double(tb.denom == 0 ? 1 : tb.denom)
        self.totalPhysicalMemory = Double(max(1, ProcessInfo.processInfo.physicalMemory))
    }

    public func collectSnapshot(includeProcesses: Bool = true) -> SystemMetricsSnapshot {
        let now = Date()
        let cpu = sampleCPU()
        let memory = sampleMemory()
        let disk = sampleDisk()
        let net = sampleNetwork(now: now)
        let battery = sampleBattery()
        let temperature = sampleTemperatureCelsius()
        let processes: (cpu: [ProcessMetric], mem: [ProcessMetric]) = includeProcesses ? sampleTopProcesses() : ([], [])

        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)

        return SystemMetricsSnapshot(
            timestamp: now,
            cpuTotalPercent: cpu.total,
            cpuUserPercent: cpu.user,
            cpuSystemPercent: cpu.system,
            cpuIdlePercent: cpu.idle,
            perCorePercents: cpu.perCore,
            memoryTotalBytes: memory.total,
            memoryUsedBytes: memory.used,
            memoryActiveBytes: memory.active,
            memoryWiredBytes: memory.wired,
            memoryCompressedBytes: memory.compressed,
            memoryFreeBytes: memory.free,
            memoryUsedPercent: memory.total > 0 ? (Double(memory.used) / Double(memory.total)) * 100.0 : 0,
            diskTotalBytes: disk.total,
            diskUsedBytes: disk.used,
            diskFreeBytes: disk.free,
            diskUsedPercent: disk.total > 0 ? (Double(disk.used) / Double(disk.total)) * 100.0 : 0,
            networkRxBytesPerSec: net.rxPerSec,
            networkTxBytesPerSec: net.txPerSec,
            batteryPresent: battery.present,
            batteryPercent: battery.percent,
            isCharging: battery.isCharging,
            powerSource: battery.source,
            temperatureCelsius: temperature,
            thermalState: ProcessInfo.processInfo.thermalState,
            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
            loadAverages: (loads[0], loads[1], loads[2]),
            topCPUProcesses: processes.cpu,
            topMemoryProcesses: processes.mem
        )
    }

    // MARK: - CPU

    private func sampleCPU() -> (total: Double, user: Double, system: Double, idle: Double, perCore: [Double]) {
        var cpuCount: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCpuInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &cpuCount,
            &cpuInfo,
            &numCpuInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else {
            return (0, 0, 0, 100, [])
        }
        defer {
            let size = vm_size_t(numCpuInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let count = Int(cpuCount)
        var current: [CPUTickSample] = []
        current.reserveCapacity(count)

        for core in 0..<count {
            let base = core * Int(CPU_STATE_MAX)
            let user = UInt64(max(0, info[base + Int(CPU_STATE_USER)]))
            let system = UInt64(max(0, info[base + Int(CPU_STATE_SYSTEM)]))
            let idle = UInt64(max(0, info[base + Int(CPU_STATE_IDLE)]))
            let nice = UInt64(max(0, info[base + Int(CPU_STATE_NICE)]))
            current.append(CPUTickSample(user: user, system: system, idle: idle, nice: nice))
        }

        lock.lock()
        let previous = previousPerCoreTicks
        previousPerCoreTicks = current
        lock.unlock()

        if previous.count != current.count {
            // First sample: compute lifetime average so initial render is non-empty,
            // subsequent ticks use 1s deltas.
            var perCore: [Double] = []
            var sumUser: UInt64 = 0
            var sumSys: UInt64 = 0
            var sumIdle: UInt64 = 0
            var sumAll: UInt64 = 0
            for c in current {
                let total = max(1, c.total)
                let busy = c.user + c.system + c.nice
                perCore.append((Double(busy) / Double(total)) * 100.0)
                sumUser += c.user + c.nice
                sumSys += c.system
                sumIdle += c.idle
                sumAll += c.total
            }
            let denom = Double(max(1, sumAll))
            let userPct = (Double(sumUser) / denom) * 100.0
            let sysPct = (Double(sumSys) / denom) * 100.0
            let idlePct = (Double(sumIdle) / denom) * 100.0
            return (min(100, userPct + sysPct), userPct, sysPct, idlePct, perCore)
        }

        var perCore: [Double] = []
        var totalUserDelta: UInt64 = 0
        var totalSysDelta: UInt64 = 0
        var totalIdleDelta: UInt64 = 0
        var totalAllDelta: UInt64 = 0

        for idx in 0..<current.count {
            let cur = current[idx]
            let prev = previous[idx]
            let dUser = cur.user >= prev.user ? cur.user - prev.user : 0
            let dNice = cur.nice >= prev.nice ? cur.nice - prev.nice : 0
            let dSys = cur.system >= prev.system ? cur.system - prev.system : 0
            let dIdle = cur.idle >= prev.idle ? cur.idle - prev.idle : 0
            let dTotal = dUser + dNice + dSys + dIdle

            if dTotal > 0 {
                let busy = Double(dUser + dNice + dSys)
                perCore.append(min(100.0, (busy / Double(dTotal)) * 100.0))
            } else {
                perCore.append(0)
            }

            totalUserDelta += dUser + dNice
            totalSysDelta += dSys
            totalIdleDelta += dIdle
            totalAllDelta += dTotal
        }

        guard totalAllDelta > 0 else {
            return (0, 0, 0, 100, perCore)
        }
        let denom = Double(totalAllDelta)
        let userPct = (Double(totalUserDelta) / denom) * 100.0
        let sysPct = (Double(totalSysDelta) / denom) * 100.0
        let idlePct = (Double(totalIdleDelta) / denom) * 100.0
        let totalPct = min(100.0, userPct + sysPct)
        return (totalPct, userPct, sysPct, idlePct, perCore)
    }

    // MARK: - Memory

    private func sampleMemory() -> (total: Int64, used: Int64, active: Int64, wired: Int64, compressed: Int64, free: Int64) {
        let totalBytes = Int64(ProcessInfo.processInfo.physicalMemory)
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let pSize = Int64(pageSize > 0 ? pageSize : 16_384)

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kerr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kerr == KERN_SUCCESS else {
            return (totalBytes, 0, 0, 0, 0, totalBytes)
        }

        let active = Int64(stats.active_count) * pSize
        let wired = Int64(stats.wire_count) * pSize
        let compressed = Int64(stats.compressor_page_count) * pSize
        let internalPages = Int64(stats.internal_page_count) * pSize
        let purgeable = Int64(stats.purgeable_count) * pSize
        let appMemory = max(0, internalPages - purgeable)
        let used = min(totalBytes, appMemory + wired + compressed)
        let free = max(0, totalBytes - used)

        return (totalBytes, used, active, wired, compressed, free)
    }

    // MARK: - Disk

    private func sampleDisk() -> (total: Int64, used: Int64, free: Int64) {
        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        if let values = try? rootURL.resourceValues(forKeys: keys),
           let total = values.volumeTotalCapacity {
            let total64 = Int64(total)
            let important = values.volumeAvailableCapacityForImportantUsage ?? 0
            let regular = Int64(values.volumeAvailableCapacity ?? 0)
            let free64 = max(important, regular)
            if free64 > 0 {
                return (total64, max(0, total64 - free64), free64)
            }
        }

        var fs = statfs()
        if statfs("/", &fs) == 0 {
            let blockSize = Int64(fs.f_bsize)
            let total64 = Int64(fs.f_blocks) * blockSize
            let free64 = Int64(fs.f_bavail) * blockSize
            let used64 = max(0, total64 - free64)
            return (total64, used64, free64)
        }
        return (0, 0, 0)
    }

    // MARK: - Network

    private func sampleNetwork(now: Date) -> (rxPerSec: Double, txPerSec: Double) {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return (0, 0)
        }
        defer { freeifaddrs(ifaddrPointer) }

        var rxTotal: UInt64 = 0
        var txTotal: UInt64 = 0

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let addr = cursor {
            defer { cursor = addr.pointee.ifa_next }
            let flags = Int32(addr.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let sa = addr.pointee.ifa_addr,
                  sa.pointee.sa_family == UInt8(AF_LINK),
                  let data = addr.pointee.ifa_data else {
                continue
            }
            let name = String(cString: addr.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            let ifData = data.assumingMemoryBound(to: if_data.self).pointee
            rxTotal &+= UInt64(ifData.ifi_ibytes)
            txTotal &+= UInt64(ifData.ifi_obytes)
        }

        lock.lock()
        let prev = previousNetBytes
        previousNetBytes = (rxTotal, txTotal, now)
        lock.unlock()

        guard let prev else { return (0, 0) }
        let dt = now.timeIntervalSince(prev.timestamp)
        guard dt > 0.1 else { return (0, 0) }
        let dRx = rxTotal >= prev.rx ? Double(rxTotal - prev.rx) : 0
        let dTx = txTotal >= prev.tx ? Double(txTotal - prev.tx) : 0
        return (dRx / dt, dTx / dt)
    }

    // MARK: - Battery

    private func sampleBattery() -> (present: Bool, percent: Double, isCharging: Bool, source: String) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return (false, 100, false, "AC Power")
        }

        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let isPresent = (desc[kIOPSIsPresentKey as String] as? Bool) ?? true
            let currentCap = desc[kIOPSCurrentCapacityKey as String] as? Double ?? 0
            let maxCap = desc[kIOPSMaxCapacityKey as String] as? Double ?? 100
            let isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
            let source = (desc[kIOPSPowerSourceStateKey as String] as? String) ?? "Battery Power"
            let pct = maxCap > 0 ? min(100, (currentCap / maxCap) * 100.0) : currentCap
            return (isPresent, pct, isCharging, source)
        }
        return (false, 100, false, "AC Power")
    }

    // MARK: - Top Processes (100% Native Darwin libproc — zero subprocesses)

    private func sampleTopProcesses() -> (cpu: [ProcessMetric], mem: [ProcessMetric]) {
        let now = Date()
        let estimatedCount = proc_listallpids(nil, 0)
        guard estimatedCount > 0 else { return ([], []) }

        let capacity = Int(estimatedCount) + 64
        var pids = [Int32](repeating: 0, count: capacity)
        let pidCount = pids.withUnsafeMutableBufferPointer { buf -> Int32 in
            proc_listallpids(buf.baseAddress, Int32(buf.count * MemoryLayout<Int32>.stride))
        }
        guard pidCount > 0 else { return ([], []) }
        let actualCount = min(Int(pidCount), pids.count)

        var newProcTimes: [Int32: (ns: UInt64, timestamp: Date)] = [:]
        newProcTimes.reserveCapacity(actualCount)

        lock.lock()
        let prevTimes = previousProcCPUTimes
        lock.unlock()

        let taskInfoSize = Int32(MemoryLayout<proc_taskinfo>.size)
        var metrics: [ProcessMetric] = []
        metrics.reserveCapacity(actualCount)
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        var nameBuffer = [CChar](repeating: 0, count: 256)

        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }

            var taskInfo = proc_taskinfo()
            let ret = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &taskInfo, taskInfoSize)
            guard ret == taskInfoSize else { continue }

            let totalMachTicks = taskInfo.pti_total_user &+ taskInfo.pti_total_system
            let totalNS = UInt64((Double(totalMachTicks) * timebaseNumer / timebaseDenom).rounded())
            newProcTimes[pid] = (ns: totalNS, timestamp: now)

            var cpuPercent: Double = 0
            if let prev = prevTimes[pid] {
                let dt = now.timeIntervalSince(prev.timestamp)
                if dt > 0.1 && totalNS >= prev.ns {
                    let deltaNS = Double(totalNS - prev.ns)
                    cpuPercent = max(0, (deltaNS / (dt * 1_000_000_000.0)) * 100.0)
                }
            }

            let rssBytes = Int64(taskInfo.pti_resident_size)
            let memPercent = (Double(rssBytes) / totalPhysicalMemory) * 100.0

            let procName: String
            let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            if pathLen > 0 {
                let fullPath = String(cString: pathBuffer)
                let last = URL(fileURLWithPath: fullPath).lastPathComponent
                procName = last.isEmpty ? fullPath : last
            } else {
                let nameLen = proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
                if nameLen > 0 {
                    procName = String(cString: nameBuffer)
                } else {
                    procName = "PID \(pid)"
                }
            }

            metrics.append(ProcessMetric(
                pid: pid,
                name: procName,
                cpuPercent: cpuPercent,
                memoryPercent: memPercent,
                residentBytes: rssBytes
            ))
        }

        lock.lock()
        previousProcCPUTimes = newProcTimes
        lock.unlock()

        let topCPU = Array(metrics.sorted {
            if $0.cpuPercent != $1.cpuPercent { return $0.cpuPercent > $1.cpuPercent }
            return $0.residentBytes > $1.residentBytes
        }.prefix(12))
        let topMem = Array(metrics.sorted { $0.residentBytes > $1.residentBytes }.prefix(12))
        return (topCPU, topMem)
    }

    // MARK: - Temperature (Cached IOHID Thermal Reader + AppleSmartBattery Fallback)

    private func sampleTemperatureCelsius() -> Double? {
        if let hidTemp = thermalReader.readTemperatureCelsius() {
            return hidTemp
        }
        return sampleBatteryTemperatureCelsius()
    }

    private func sampleBatteryTemperatureCelsius() -> Double? {
        guard let matching = IOServiceMatching("AppleSmartBattery") else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        for key in ["VirtualTemperature", "Temperature"] {
            if let prop = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber {
                let raw = prop.doubleValue
                // AppleSmartBattery reports centi-degrees Celsius (e.g. 3120 -> 31.2°C)
                let celsius = raw > 200 ? raw / 100.0 : raw
                if celsius >= 10.0 && celsius <= 110.0 {
                    return celsius
                }
            }
        }
        return nil
    }
}

/// Caches the dlopen handle, symbol pointers, and IOHIDEventSystemClient across polling ticks.
private final class IOHIDThermalReader: @unchecked Sendable {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
    private typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Void
    private typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> Unmanaged<CFArray>?
    private typealias CopyPropFn = @convention(c) (UnsafeMutableRawPointer, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (UnsafeMutableRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
    private typealias GetFloatFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Double

    private let lock = NSLock()
    private var initialized = false
    private var dlHandle: UnsafeMutableRawPointer?
    private var clientRef: CFTypeRef?
    private var copyServices: CopyServicesFn?
    private var copyProperty: CopyPropFn?
    private var copyEvent: CopyEventFn?
    private var getFloatValue: GetFloatFn?

    deinit {
        clientRef = nil
        if let dlHandle {
            dlclose(dlHandle)
        }
    }

    private func initializeIfNeededLocked() -> Bool {
        if initialized {
            return clientRef != nil
        }
        initialized = true

        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else {
            return false
        }
        guard let createSym = dlsym(handle, "IOHIDEventSystemClientCreate"),
              let setMatchSym = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
              let copyServicesSym = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
              let copyPropSym = dlsym(handle, "IOHIDServiceClientCopyProperty"),
              let copyEventSym = dlsym(handle, "IOHIDServiceClientCopyEvent"),
              let getFloatSym = dlsym(handle, "IOHIDEventGetFloatValue") else {
            dlclose(handle)
            return false
        }

        let createClient = unsafeBitCast(createSym, to: CreateFn.self)
        let setMatching = unsafeBitCast(setMatchSym, to: SetMatchingFn.self)
        guard let clientRaw = createClient(kCFAllocatorDefault) else {
            dlclose(handle)
            return false
        }

        let ref = Unmanaged<CFTypeRef>.fromOpaque(clientRaw).takeRetainedValue()
        let clientPtr = Unmanaged.passUnretained(ref).toOpaque()
        let matching: [String: Any] = [
            "PrimaryUsagePage": 0xFF00,
            "PrimaryUsage": 5
        ]
        setMatching(clientPtr, matching as CFDictionary)

        self.dlHandle = handle
        self.clientRef = ref
        self.copyServices = unsafeBitCast(copyServicesSym, to: CopyServicesFn.self)
        self.copyProperty = unsafeBitCast(copyPropSym, to: CopyPropFn.self)
        self.copyEvent = unsafeBitCast(copyEventSym, to: CopyEventFn.self)
        self.getFloatValue = unsafeBitCast(getFloatSym, to: GetFloatFn.self)
        return true
    }

    func readTemperatureCelsius() -> Double? {
        lock.lock()
        defer { lock.unlock() }

        guard initializeIfNeededLocked(),
              let clientRef,
              let copyServices,
              let copyProperty,
              let copyEvent,
              let getFloatValue else {
            return nil
        }

        let clientPtr = Unmanaged.passUnretained(clientRef).toOpaque()
        guard let services = copyServices(clientPtr)?.takeRetainedValue() as? [AnyObject], !services.isEmpty else {
            return nil
        }

        let kIOHIDEventTypeTemperature: Int64 = 15
        let kIOHIDEventFieldTemperatureLevel: Int32 = 15 << 16

        var cpuReadings: [Double] = []
        var allReadings: [Double] = []

        for serviceObj in services {
            let servicePtr = Unmanaged.passUnretained(serviceObj).toOpaque()
            guard let eventRaw = copyEvent(servicePtr, kIOHIDEventTypeTemperature, 0, 0) else {
                continue
            }
            let eventRef = Unmanaged<CFTypeRef>.fromOpaque(eventRaw).takeRetainedValue()
            let eventPtr = Unmanaged.passUnretained(eventRef).toOpaque()
            let temp = getFloatValue(eventPtr, kIOHIDEventFieldTemperatureLevel)
            guard temp.isFinite, temp >= 10.0, temp <= 120.0 else { continue }

            allReadings.append(temp)
            if let prodRef = copyProperty(servicePtr, "Product" as CFString)?.takeRetainedValue() as? String {
                let upper = prodRef.uppercased()
                if upper.contains("PMU TDIE") ||
                    upper.contains("PACC MTR") ||
                    upper.contains("EACC MTR") ||
                    upper.contains("SOC MTR") ||
                    upper.contains("CPU") {
                    cpuReadings.append(temp)
                }
            }
        }

        if !cpuReadings.isEmpty {
            return cpuReadings.reduce(0, +) / Double(cpuReadings.count)
        }
        if !allReadings.isEmpty {
            return allReadings.reduce(0, +) / Double(allReadings.count)
        }
        return nil
    }
}
