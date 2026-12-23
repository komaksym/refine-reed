import Foundation
import Testing

@testable import ReedKit

@Suite("Idle memory probe gate")
struct IdleMemoryProbeTests {
    private func bytes(_ mb: Double) -> UInt64 {
        UInt64((mb * 1_048_576.0).rounded())
    }

    private func makeReport(
        footprintMB: Double,
        residentMB: Double,
        metrics: ReedMemoryMetrics? = nil
    ) -> IdleProbeReport {
        IdleProbeReport(
            metrics: metrics
                ?? ReedMemoryMetrics(
                    physFootprintBytes: bytes(footprintMB),
                    residentSizeBytes: bytes(residentMB)
                ),
            idleSeconds: 1.5,
            statusItemCreated: true,
            windowCreated: false,
            watcherStarted: true,
            watcherRunning: true,
            accessibilityTrusted: false,
            axAttachmentIsolated: true
        )
    }

    @Test("Gate uses honest resident size instead of footprint")
    func gateUsesResidentSize() {
        let report = makeReport(footprintMB: 12.75, residentMB: 70.42)
        let payload = report.payload(pid: 123)

        #expect(report.gateMetric.contains("resident_size"))
        #expect(report.limitMB == 50)
        #expect(!report.passed)
        #expect(payload["gate_metric"] as? String == report.gateMetric)
        #expect(payload["limit_mb"] as? Double == 50)
        #expect(payload["passed"] as? Bool == false)
        #expect(payload["resident_size_mb"] as? Double == 70.42)
        #expect(payload["phys_footprint_mb"] as? Double == 12.75)
        #expect(payload["watcher_started"] as? Bool == true)
        #expect(payload["watcher_running"] as? Bool == true)
        #expect(payload["status_item_created"] as? Bool == true)
        #expect(payload["window_created"] as? Bool == false)
        #expect(payload["ax_attachment_isolated"] as? Bool == true)
    }

    @Test("Resident threshold is strictly below 50 MB and keeps footprint separate")
    func thresholdIsStrictAndFootprintIsSeparate() {
        let passing = makeReport(footprintMB: 80, residentMB: 49.99)
        #expect(passing.passed)
        #expect(passing.payload(pid: 1)["phys_footprint_mb"] as? Double == 80)

        let boundary = makeReport(footprintMB: 1, residentMB: 50)
        #expect(!boundary.passed)
    }

    @Test("Failed task_info sample fails closed instead of passing at zero")
    func failedSampleFailsClosed() {
        let failed = IdleProbeReport(
            metrics: nil,
            idleSeconds: 1.5,
            statusItemCreated: true,
            windowCreated: false,
            watcherStarted: true,
            watcherRunning: true,
            accessibilityTrusted: false,
            axAttachmentIsolated: true
        )
        let payload = failed.payload(pid: 1)

        #expect(!failed.passed)
        #expect(payload["passed"] as? Bool == false)
        #expect(payload["resident_size_bytes"] as? UInt64 == 0)
        #expect(payload["phys_footprint_bytes"] as? UInt64 == 0)
        #expect(payload["sample_error"] as? String != nil)
    }

    @Test("Live task_vm_info sample returns positive resident and footprint bytes")
    func liveSampleIsPositive() throws {
        let metrics = try #require(ReedMemoryMetrics.sample())
        #expect(metrics.residentSizeBytes > 0)
        #expect(metrics.physFootprintBytes > 0)
        #expect(metrics.residentSizeMB > 0)
        #expect(metrics.physFootprintMB > 0)
    }
}
