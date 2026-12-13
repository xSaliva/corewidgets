import Darwin
import Foundation
import IOKit

struct CPUTicks: Equatable, Sendable {
    let user: UInt32
    let system: UInt32
    let idle: UInt32
    let nice: UInt32

    func usage(since previous: Self) -> Double? {
        let busy = UInt64(user &- previous.user) + UInt64(system &- previous.system)
            + UInt64(nice &- previous.nice)
        let total = busy + UInt64(idle &- previous.idle)
        return total > 0 ? Double(busy) / Double(total) : nil
    }
}

enum PerformanceReadings {
    static func cpuTicks() -> CPUTicks? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let capacity = Int(count)
        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let (user, system, idle, nice) = load.cpu_ticks
        return CPUTicks(user: user, system: system, idle: idle, nice: nice)
    }

    static func usage(_ fraction: Double?, detail: String, unavailable: String) -> InstrumentReading {
        InstrumentReading(value: fraction.map { "\(Measures.percent($0))%" } ?? "—",
                          detail: fraction == nil ? unavailable : detail, fraction: fraction, notes: [])
    }

    static func cpu(since previous: CPUTicks?, current: CPUTicks?) -> InstrumentReading {
        let fraction = previous.flatMap { current?.usage(since: $0) }
        return usage(fraction, detail: "CPU activity", unavailable: "CPU reading unavailable")
    }

    static func gpu() -> InstrumentReading {
        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
        var percentages: [Double] = []
        if status == KERN_SUCCESS {
            defer { IOObjectRelease(iterator) }
            while case let service = IOIteratorNext(iterator), service != 0 {
                defer { IOObjectRelease(service) }
                // These optional counters are reported by the graphics driver and vary by Mac.
                guard let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString,
                    kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] else { continue }
                let value = (stats["Device Utilization %"] as? NSNumber ?? stats["GPU Activity(%)"] as? NSNumber)?.doubleValue
                if let value, (0...100).contains(value) { percentages.append(value / 100) }
            }
        }
        return usage(percentages.max(), detail: percentages.count > 1 ? "Busiest GPU" : "GPU activity",
                     unavailable: "GPU activity unavailable on this Mac")
    }

    static func sample(_ module: Module) async -> InstrumentReading? {
        switch module {
        case .cpu:
            let previous = cpuTicks()
            try? await Task.sleep(for: .milliseconds(240))
            return cpu(since: previous, current: cpuTicks())
        case .gpu:
            return gpu()
        default:
            return nil
        }
    }
}
