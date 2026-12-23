import Darwin
import Foundation

public struct ReedMemoryMetrics: Sendable {
    public let physFootprintBytes: UInt64
    public let residentSizeBytes: UInt64

    public init(physFootprintBytes: UInt64, residentSizeBytes: UInt64) {
        self.physFootprintBytes = physFootprintBytes
        self.residentSizeBytes = residentSizeBytes
    }

    public var physFootprintMB: Double {
        Double(physFootprintBytes) / 1_048_576.0
    }

    public var residentSizeMB: Double {
        Double(residentSizeBytes) / 1_048_576.0
    }

    public static func sample() -> ReedMemoryMetrics {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size
        )
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(
                    mach_task_self_,
                    task_flavor_t(TASK_VM_INFO),
                    rebound,
                    &count
                )
            }
        }
        guard result == KERN_SUCCESS else {
            return ReedMemoryMetrics(physFootprintBytes: 0, residentSizeBytes: 0)
        }
        return ReedMemoryMetrics(
            physFootprintBytes: UInt64(info.phys_footprint),
            residentSizeBytes: UInt64(info.resident_size)
        )
    }
}
