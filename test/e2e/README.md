# Inchwise Opaque-Box E2E Verification Suite

Zero-dependency Node `>=22.5` ESM end-to-end verification suite for Inchwise (`macos/` + `sidecar/`), structured across 4 tiers (`TEST_INFRA.md`).

## Usage

```bash
# Safe continuous mode (does not build or execute dist-next/Inchwise.app)
node test/e2e/run-e2e.mjs --mode static --tier all

# Full release acceptance gate (requires freshly built dist-next/Inchwise.app; 0 skips allowed)
node test/e2e/run-e2e.mjs --mode full --tier all

# Run a single tier with JSON output
node test/e2e/run-e2e.mjs --mode static --tier 1 --json
node test/e2e/run-e2e.mjs --mode full --tier 4
```

## Tiers

- **Tier 1 (`T1`, Features F1–F15)**: `macos/lint.sh`, isolated Sidecar `npm test`, opaque-box `hub.mjs` (`doctor`, `login`, `widget-preview`), legacy `CutLoom` config compatibility; plus in `--mode full`: bundle lint/codesign/lipo/otool, `--self-test`, `--self-test-integrations`, `macos/test-native.sh`, `--verify-ui`, and post-M4 structural/F5/TikTok contracts.
- **Tier 2 (`T2`, Boundary & Corner Cases)**: Runner CLI negative flags (`exit 2`), SHA-256 tamper-detector self-check, `resolveBudgetRoot` & `--self-test-integrations` quota boundaries (`T2-01`), missing `INCHWISE_BIN`, weak `widgetToken` rejection, corrupt config & comment path-traversal guards, occupied port `9335` `EADDRINUSE` + `ensureBrandProfile` `9335+` / `0o600` (`T2-04`), widget HTTP `401`/`405`/`410`/`404`; plus in `--mode full`: native isolation guards (omitted/real/lowercase/dangling & live symlinks), malformed/removed CLI flags (`exit 2`), `browser:<slug>` validation, and corrupt/pending-commit recovery.
- **Tier 3 (`T3`, 5 Cross-Feature Workflows `T3-01`–`T3-05`)**:
  - `T3-01`: Sidecar ↔ Inchwise CLI ↔ isolated Widget HTTP (`stub` & `live`) + read-only `state.json` SHA-256 invariance.
  - `T3-02`: Multi-brand login scoping & seeded `TikTok` + `视频号` `--export accounts`/`widget-summary` + `--verify-ui`.
  - `T3-03`: `--self-test` + seeded `schedule` & `benchmarks` VisualLanguage checks via `--verify-ui`.
  - `T3-04`: Isolated Sidecar `collectComments` bridge (`--export accounts`/`account-works`, `0o600`/`0o700` `inchwise-comments.v1`) + `--verify-ui` `insights` & `IntegrationToolsWindow` metrics.
  - `T3-05`: Multi-brand `--verify-ui` VisualLanguage invariants across all 15 workspace modes and `>= 10` light/dark `IntegrationToolsWindow` modes.
- **Tier 4 (`T4`, 8 Application Scenarios `T4-S1`–`T4-S8`)**: Continuous static/Sidecar gate, signed Universal app checks, native self-test pipeline, isolated cross-process Sidecar ↔ Native HTTP pipeline, multi-brand `TikTok`/`视频号` + `ensureBrandProfile` (`9335+`) onboarding, 4-appearance snapshot + `--verify-ui` regression, crash recovery & atomic `pending-commit.json` idempotency, and delivery hygiene / real-`state.json` SHA-256 audit.

## CLI Options

- `--mode static|full` (default: `static`)
  - `static`: Runs static lint (`macos/lint.sh`), Sidecar `npm test` (with `INCHWISE_BIN` disabled), Sidecar opaque-box CLI/HTTP sandbox tests, runner self-checks, and real `state.json` safety checks. Checks requiring a freshly built `dist-next/Inchwise.app` are explicitly reported as `SKIP` (`skipped_requires_full_mode`).
  - `full`: Runs all static checks plus `dist-next/Inchwise.app` bundle signing/lipo/otool checks, `--self-test`, `--self-test-integrations`, `macos/test-native.sh`, isolation guard tests, live Sidecar ↔ Native App HTTP pipeline, `--verify-ui`, `--dump-snapshots`, crash recovery, and post-M4 hygiene checks. **Zero skips are permitted in `--mode full`**.
- `--tier 1|2|3|4|all` (default: `all`)
- `--json`: Emit structured JSON report to stdout.
- `--help`, `-h`: Show usage and exit `0`.

## Exit Codes

- `0`: All active checks passed (and `0` skips in `--mode full`), temp workspace cleaned up, real user `state.json` unchanged.
- `1`: Any check failed, skipped check in `--mode full`, cleanup failure, or real user `state.json` modified.
- `2`: Invalid CLI arguments.
- `130`: Aborted on `SIGINT` (active child process groups terminated, run temp dir removed).
- `143`: Aborted on `SIGTERM` (active child process groups terminated, run temp dir removed).

## Data Safety & Isolation Guarantees

1. Captures `REAL_HOME` before scrubbing caller `^CUTLOOM_`, `^INCHWISE_`, `^SIDECAR_`, `^MEDIAWORKBENCH_`, and secret/webhook env vars, and setting child `HOME`, `TMPDIR`, `INCHWISE_SUPPORT`, `SIDECAR_CONFIG`, `SIDECAR_DB`, and `INCHWISE_ROOT` to an isolated `mktemp -d` (`inchwise-e2e-*`) directory.
2. Runs all Sidecar `startWidgetServer` / `collectComments` / `ensureBrandProfile` evaluations inside isolated Sidecar child processes (`HOME = sandbox.homeDir`).
3. Never reads, parses, logs, or modifies real `~/Library/Application Support/Inchwise/state.json` or real Keychain. Only computes read-only `shasum -a 256` + `stat` existence/size/mtime pre-run and post-run, failing (`exit 1`) on any change.
4. Never modifies repo `sidecar/config.json` or `sidecar/data/hub.db`; Sidecar sandboxes operate on temp copies.
5. Registers deterministic `try/finally` + async `SIGINT`/`SIGTERM` child-group kill + cleanup and verifies the run temp root is removed before exit.
