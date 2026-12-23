import Foundation
import ReedCore

struct PlannedCase: Equatable, Sendable {
    let fixture: FixtureCase
    let gate: GateDecision
    let requestsModel: Bool
}

struct BenchmarkPlan {
    let entries: [PlannedCase]
    let wrongRejections: [PlannedCase]
    let excludedAllowedByGate: [PlannedCase]

    var requestEntries: [PlannedCase] {
        entries.filter { $0.requestsModel }
    }

    var skippedExcluded: [PlannedCase] {
        entries.filter { $0.fixture.excluded }
    }
}

enum BenchmarkPlanner {
    static func plan(
        cases: [FixtureCase],
        evaluate: (FixtureCase) -> GateDecision = { LanguageGate.evaluate($0.input) }
    ) -> BenchmarkPlan {
        let entries = cases.map { fixture in
            let gate = evaluate(fixture)
            return PlannedCase(
                fixture: fixture,
                gate: gate,
                requestsModel: !fixture.excluded && gate.isAllowed
            )
        }
        return BenchmarkPlan(
            entries: entries,
            wrongRejections: entries.filter { !$0.fixture.excluded && !$0.gate.isAllowed },
            excludedAllowedByGate: entries.filter { $0.fixture.excluded && $0.gate.isAllowed }
        )
    }
}

enum BenchmarkSummary {
    static func lines(plan: BenchmarkPlan, live: Bool) -> [String] {
        var lines = [
            "Polish benchmark cases: \(plan.entries.count)",
            "planned model requests: \(plan.requestEntries.count)",
            "excluded cases skipped before client: \(plan.skippedExcluded.count)",
            "wrongly rejected: \(plan.wrongRejections.count)",
        ]
        for entry in plan.wrongRejections {
            lines.append("  WRONGLY REJECTED \(entry.fixture.id): \(describe(entry.gate))")
        }
        if !plan.excludedAllowedByGate.isEmpty {
            lines.append(
                "gate allowed excluded cases (still skipped): \(plan.excludedAllowedByGate.count)"
            )
            for entry in plan.excludedAllowedByGate {
                lines.append(
                    "  EXCLUDED ALLOWED BY GATE \(entry.fixture.id): \(describe(entry.gate))"
                )
            }
        }
        lines.append(
            live ? "mode: live" : "mode: dry-run (no network; pass --live to send model requests)"
        )
        return lines
    }

    private static func describe(_ gate: GateDecision) -> String {
        switch gate {
        case .allow(let kind):
            return "allow(\(kind.rawValue))"
        case .suppress(let reason):
            return "suppress(\(reason.rawValue))"
        }
    }
}
