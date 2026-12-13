import Foundation
import IOKit
import IOKit.ps
import Network

// Battery, startup disk and network readings shared by the app and the widget extension.
// The extension reads these itself, so the macOS widgets stay current while CoreWidgets is closed.

enum PowerHardware {
    static func read() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let properties = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  properties[kIOPSTransportTypeKey] as? String == kIOPSInternalType else { continue }
            let current = properties[kIOPSCurrentCapacityKey] as? Int
            let max = properties[kIOPSMaxCapacityKey] as? Int
            let percent = max.flatMap { total in
                current.flatMap { amount in total > 0 && amount >= 0 ? Measures.percent(Double(amount) / Double(total)) : nil }
            }
            let charging = properties[kIOPSIsChargingKey] as? Bool == true
            let source = properties[kIOPSPowerSourceStateKey] as? String
            let state = charging ? "Charging" : source == kIOPSACPowerValue ? "On adapter" :
                source == kIOPSBatteryPowerValue ? "On battery" : "Source unknown"
            let timeKey = charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey
            let estimate = (properties[timeKey] as? Int).flatMap { $0 > 0 ? $0 : nil }
            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            defer { if service != 0 { IOObjectRelease(service) } }
            func registryNumber(_ key: String) -> Int? {
                guard service != 0 else { return nil }
                return (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? NSNumber)?.intValue
            }
            let design = properties[kIOPSDesignCapacityKey] as? Int ?? registryNumber("DesignCapacity")
            let nominal = properties[kIOPSNominalCapacityKey] as? Int ?? registryNumber("NominalChargeCapacity")
            let health = design.flatMap { design in
                nominal.flatMap { nominal in
                    design > 0 && nominal > 0 ? Measures.percent(Double(nominal) / Double(design)) : nil
                }
            }
            let cycles = registryNumber("CycleCount").flatMap { $0 >= 0 ? $0 : nil }
            let condition = (properties[kIOPSBatteryHealthConditionKey] as? String)
                ?? (properties[kIOPSBatteryHealthKey] as? String)
            return Battery(percent: percent, state: state, minutes: charging || source == kIOPSBatteryPowerValue ? estimate : nil,
                           cycles: cycles, health: health, condition: condition)
        }
        return nil
    }
}

struct Route: Equatable, Sendable {
    let status: String
    let online: Bool
    let transport: String
    let interface: String?
    let wifi: Bool

    init(_ path: NWPath) {
        online = path.status == .satisfied
        switch path.status {
        case .satisfied: status = "Connected"
        case .requiresConnection: status = "On demand"
        case .unsatisfied: status = "Offline"
        @unknown default: status = "Unknown"
        }
        let active = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
        // A dual-stack path can report the same interface more than once.
        interface = online ? Measures.uniqueInterface(active.map(\.name)) : nil
        wifi = online && path.usesInterfaceType(.wifi)
        let labels: [(NWInterface.InterfaceType, String)] = [
            (.wifi, "Wi-Fi"), (.wiredEthernet, "Ethernet"), (.cellular, "Cellular"), (.other, "Other")
        ]
        let names = labels.filter { path.usesInterfaceType($0.0) }.map(\.1)
        transport = names.isEmpty ? "No active interface" : names.joined(separator: " + ")
    }
}

enum StartupDisk {
    /// Capacity of the startup volume, as the app's first Storage volume reports it.
    static func read() -> (title: String, capacity: Capacity)? {
        let url = URL(fileURLWithPath: "/", isDirectory: true)
        guard let info = try? url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
              let total = info.volumeTotalCapacity, let free = info.volumeAvailableCapacity,
              let capacity = Capacity(total: Int64(total), free: Int64(free)) else { return nil }
        return (info.volumeName ?? "", capacity)
    }
}

enum NetworkRoute {
    /// One reading of the current path. Returns nil if Network.framework does not answer within the timeout.
    static func current(timeout: Duration = .milliseconds(800)) async -> Route? {
        let monitor = NWPathMonitor()
        defer { monitor.cancel() }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Route?, Never>) in
            let gate = OneShot(continuation)
            monitor.pathUpdateHandler = { gate.resume(Route($0)) }
            monitor.start(queue: DispatchQueue(label: "gr.ckesidis.core.route.once", qos: .utility))
            Task {
                try? await Task.sleep(for: timeout)
                gate.resume(nil)
            }
        }
    }

    private final class OneShot: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Route?, Never>?
        init(_ continuation: CheckedContinuation<Route?, Never>) { self.continuation = continuation }
        func resume(_ value: Route?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }
}

enum SystemReadings {
    static func power(_ battery: Battery?) -> InstrumentReading {
        .init(value: battery?.percent.map { "\($0)%" } ?? "—",
              detail: battery?.state ?? "No internal battery reading",
              fraction: battery?.percent.map { Double($0) / 100 },
              notes: [battery?.health.map { "Estimated health \($0)%" },
                      battery?.cycles.map { "\($0) charge cycles" }].compactMap { $0 })
    }

    static func storage(title: String?, capacity: Capacity?) -> InstrumentReading {
        .init(value: capacity.map { "\(Measures.percent($0.fraction))%" } ?? "—",
              detail: capacity.map { "\(Measures.bytes($0.free)) available" } ?? "Capacity unavailable",
              fraction: capacity?.fraction,
              notes: capacity.map { [(title ?? "").isEmpty ? "Startup volume" : title!, Measures.bytes($0.total) + " total"] } ?? [])
    }

    static func network(_ route: Route?, signal: Int? = nil) -> InstrumentReading {
        .init(value: route?.status ?? "—", detail: route?.transport ?? "Checking route",
              fraction: nil, notes: [signal.map { "Signal \($0) dBm" },
                                     route?.interface.map { "Interface \($0)" }].compactMap { $0 })
    }
}
