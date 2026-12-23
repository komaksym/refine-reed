# Fast three-layer verification pyramid

We verify the app through a zero-bottleneck three-layer pyramid: a fast Swift Testing unit and state/integration suite, an automated local live-UI fixture end-to-end harness backed by a mock OpenRouter server, and a `<3 min` GitHub Actions `macos-15` CI pipeline. This keeps verification fast and deterministic without relying on live network calls or manual QA loops.

## Considered Options

- **Unit tests only plus manual UI checks**: Rejected because **Floating Suggestion Card** placement, focus retention, and Accessibility replacement fail in live windowing scenarios that unit tests cannot cover.
- **Live OpenRouter calls in automated E2E and CI**: Rejected because live API dependencies introduce flakiness, latency, and secret management into routine test runs.
- **GUI Accessibility automation inside GitHub Actions**: Rejected because headless CI runners cannot reliably grant macOS Accessibility permissions and would push CI over the `<3 min` budget.

## Consequences

- Swift Testing suites and CI run deterministically with no secrets, while live Accessibility and **Floating Suggestion Card** behavior is verified locally through the fixture harness against mock OpenRouter.
- Mock OpenRouter fixtures must stay aligned with real OpenRouter response and error contracts so local E2E runs catch integration drift.
