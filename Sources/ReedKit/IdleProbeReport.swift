import Foundation

/// Honest resident-memory gate for the idle probe. Footprint is recorded separately and never gates.
public struct IdleProbeReport: Sendable {
    public static let residentLimitMB = 50.0
    public static let residentGateMetric = "resident_size < 50 MB (task_vm_info.resident_size, RSS)"

    public var limitMB: Double { Self.residentLimitMB }
    public var gateMetric: String { Self.residentGateMetric }

    public let metrics: ReedMemoryMetrics?
    public let idleSeconds: Double
    public let statusItemCreated: Bool
    public let windowCreated: Bool
    public let watcherStarted: Bool
    public let watcherRunning: Bool
    public let accessibilityTrusted: Bool
    public let axAttachmentIsolated: Bool

    public init(
        metrics: ReedMemoryMetrics?,
        idleSeconds: Double,
        statusItemCreated: Bool,
        windowCreated: Bool,
        watcherStarted: Bool,
        watcherRunning: Bool,
        accessibilityTrusted: Bool,
        axAttachmentIsolated: Bool
    ) {
        self.metrics = metrics
        self.idleSeconds = idleSeconds
        self.statusItemCreated = statusItemCreated
        self.windowCreated = windowCreated
        self.watcherStarted = watcherStarted
        self.watcherRunning = watcherRunning
        self.accessibilityTrusted = accessibilityTrusted
        self.axAttachmentIsolated = axAttachmentIsolated
    }

    public var passed: Bool {
        guard let metrics else { return false }
        guard metrics.residentSizeBytes > 0, metrics.physFootprintBytes > 0 else { return false }
        return metrics.residentSizeMB < Self.residentLimitMB
    }

    public func payload(pid: Int32 = ProcessInfo.processInfo.processIdentifier) -> [String: Any] {
        let residentBytes = metrics?.residentSizeBytes ?? 0
        let footprintBytes = metrics?.physFootprintBytes ?? 0
        var result: [String: Any] = [
            "pid": Int(pid),
            "idle_seconds": idleSeconds,
            "gate_metric": Self.residentGateMetric,
            "limit_mb": Self.residentLimitMB,
            "passed": passed,
            "resident_size_bytes": residentBytes,
            "resident_size_mb": Self.roundMB(Double(residentBytes) / 1_048_576.0),
            "resident_note": "resident_size / RSS includes shared macOS frameworks mapped into the process",
            "phys_footprint_bytes": footprintBytes,
            "phys_footprint_mb": Self.roundMB(Double(footprintBytes) / 1_048_576.0),
            "footprint_gate": "observed only; resident_size is the gate",
            "status_item_created": statusItemCreated,
            "window_created": windowCreated,
            "watcher_started": watcherStarted,
            "watcher_running": watcherRunning,
            "accessibility_trusted": accessibilityTrusted,
            "ax_attachment_isolated": axAttachmentIsolated,
        ]
        if metrics == nil {
            result["sample_error"] = "task_vm_info failed"
        }
        return result
    }

    private static func roundMB(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}
