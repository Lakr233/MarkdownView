# AGENTS.md — MarkdownView

Downstream apps (including AirBuild) consume this package as a **released SPM tag**: a fix for a host app must land here, be tagged, and then bump the host's `Package.resolved`.

## Verify

- Run `Script/lint.sh`, `swift test`, and `Script/test.sh` (covers all shipping Apple platforms, Mac Catalyst test compilation, and watchOS).
- Back any performance claim with before/after `op_ms` output from `MarkdownViewBenchmark`, naming which case moved.

## Design judgment calls

- **Streaming is the hot path.** Keep per-token rebuild work proportional to what changed rather than whole-document size, and avoid introducing extra layout passes or state feedback loops.
- **Native readability over strict CommonMark edge cases.** Keep typography, layout, and appearance consistent across AppKit and UIKit/Mac Catalyst rather than chasing spec corners at the expense of rendering quality.
- **Prefer concrete types.** Avoid protocol-oriented abstractions unless a real extension seam requires one.
