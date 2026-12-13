import CoreWLAN
import Darwin
import Foundation
import IOKit
import IOKit.ps
import Network

struct WiFiReading: Equatable, Sendable {
    let rssi: Int?
    let noise: Int?
    let channel: Int?
    let linkRate: Double?
}

enum NetworkHardware {
    /// Signal quality only. The network name needs Location Services, which CoreWidgets does not request.
    static func wifi(on name: String?) -> WiFiReading? {
        let client = CWWiFiClient.shared()
        guard let interface = name.flatMap({ client.interface(withName: $0) }) ?? client.interface() else {
            return nil
        }
        let signal = interface.rssiValue()
        let noise = interface.noiseMeasurement()
        let rate = interface.transmitRate()
        return WiFiReading(rssi: signal < 0 ? signal : nil, noise: noise < 0 ? noise : nil,
                           channel: interface.wlanChannel().map { $0.channelNumber },
                           linkRate: rate.isFinite && rate > 0 ? rate : nil)
    }

    static func counters(on interface: String) -> TrafficCounter? {
        if let counter = wideCounters(on: interface) { return counter }
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let first else { return nil }
        defer { freeifaddrs(first) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let node = pointer {
            let value = node.pointee
            pointer = value.ifa_next
            guard let address = value.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK),
                  let name = value.ifa_name, String(cString: name) == interface,
                  let data = value.ifa_data?.assumingMemoryBound(to: if_data.self) else { continue }
            return TrafficCounter(received: UInt64(data.pointee.ifi_ibytes), sent: UInt64(data.pointee.ifi_obytes))
        }
        return nil
    }

    private static func wideCounters(on interface: String) -> TrafficCounter? {
        let index = if_nametoindex(interface)
        guard index > 0, index <= UInt16.max else { return nil }
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, Int32(index)]
        var length = 0
        let query = mib.withUnsafeMutableBufferPointer {
            sysctl($0.baseAddress, UInt32($0.count), nil, &length, nil, 0)
        }
        guard query == 0,
              length >= MemoryLayout<if_msghdr2>.size, length <= 1_048_576 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        let status = buffer.withUnsafeMutableBytes { bytes in
            mib.withUnsafeMutableBufferPointer {
                sysctl($0.baseAddress, UInt32($0.count), bytes.baseAddress, &length, nil, 0)
            }
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { bytes in
            var offset = 0
            while offset + 4 <= length {
                let size = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
                guard size >= 4, offset + size <= length else { break }
                if bytes[offset + 2] == RTM_VERSION, bytes[offset + 3] == RTM_IFINFO2,
                   size >= MemoryLayout<if_msghdr2>.size {
                    let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if UInt32(header.ifm_index) == index {
                        return TrafficCounter(received: header.ifm_data.ifi_ibytes, sent: header.ifm_data.ifi_obytes)
                    }
                }
                offset += size
            }
            return nil
        }
    }
}
