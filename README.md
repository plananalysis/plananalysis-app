# Plan Analysis

**AI Coding Plan ROI & Spend Audit** — a local-first macOS 14+ menu bar app and CLI built for [plananalysis.ai](https://plananalysis.ai).

Stop guessing whether you or your team are overpaying for Claude Max, ChatGPT Pro, or API pay-as-you-go. Plan Analysis scans your local subscription logins and coding-agent session logs, computes deduplicated API-equivalent spend with versioned pricing, and gives an honest **Keep / Downgrade / Upgrade / API Pay-As-You-Go** verdict — plus a **zero-PII redacted Team Audit export**.

## What it does (v0.3.0)

- **ROI & Plan Verdict**: Compares 30-day API-equivalent spend against your detected plan's monthly fee (`roiMultiplier`, `monthlySavingsUsd`, and a concrete recommendation).
- **Accurate, Versioned Math**: Deduplicates Claude streaming chunks, subtracts Codex cached input from billed input, tracks `cacheCreate` (including `ephemeral_1h`), tracks reasoning output separately, applies long-context tiers, and stamps every report with the active pricing table version (`2026-12-19`).
- **Honest Coverage & Unpriced Warnings**: Flags unpriced models, parse errors, partial data, and plan-only providers instead of silently reporting `$0.00`.
- **Zero-PII Team Audit Export**: Generate a redacted Markdown, JSON, or CSV audit bundle with no emails, no prompts, and no local paths — ready to share with a manager or send to `team@plananalysis.ai` for a spend audit.
- **Fast & Native**: Pure AppKit status item (no SwiftUI, no Dock icon), incremental byte-offset + inode JSONL cursors, compact 30-day delta store, and debounced recursive FSEvents.

## Provider Coverage

| Provider | Plan Detection | Token / Spend Measurement | Status |
|---|---|---|---|
| **Claude Code** | Local credentials (`~/.claude`) | Local JSONL transcripts × versioned list price (with message deduplication + 5m/1h cache writes) | **Measured** |
| **Codex** | `~/.codex/auth.json` JWT `chatgpt_plan_type` | Local JSONL logs × versioned list price (`cached` subtracted from billed input; `reasoning_output` tracked separately) | **Measured** |
| **Cursor** | Cursor.app `state.vscdb` `stripeMembershipType` | Plan detected; local token spend is not yet measured | **Plan-only (unmeasured)** |

Plan Analysis never fabricates `$0.00` spend for unmeasured providers, and never uploads plan-only or `$0` rows to the benchmark ladder.

## Privacy & Trust Guarantees

- **Local-first by default**: Scanning does not phone home. Automatic Claude OAuth network calls (`/api/oauth/usage`) and `/usr/bin/security` keychain CLI fallbacks are disabled by default.
- **No leaked emails**: `plananalysis export json` and the menu bar JSON export strip `subscriptionEmail` by default (use `--include-email` on the CLI only if you explicitly want it locally).
- **Zero-PII Team Audits**: `export audit` strips emails, handles, hostnames, and file paths.
- **Explicit opt-in uploads**: Nothing is sent unless you click **Upload Anonymized Sample…** or run `plananalysis upload --name HANDLE --yes`. There is no silent default to your real macOS name (`NSFullUserName()`).
- **No affiliate bias**: Recommendations compare detected plans and API pay-as-you-go rates transparently with versioned pricing metadata.

## Install

Requires macOS 14+.

### Prebuilt universal CLI (recommended)

Download the latest universal (`arm64` + `x86_64`) release tarball from [GitHub Releases](https://github.com/plananalysis/plananalysis-app/releases/latest):

```bash
VERSION=0.3.0
curl -fsSL "https://github.com/plananalysis/plananalysis-app/releases/download/v${VERSION}/plananalysis-${VERSION}-macos-universal.tar.gz" -o /tmp/plananalysis.tar.gz
tar -xzf /tmp/plananalysis.tar.gz -C /tmp plananalysis
install -d "$HOME/.local/bin" && install -m 755 /tmp/plananalysis "$HOME/.local/bin/plananalysis"
plananalysis --version
```

Each release also attaches a rendered `plananalysis.rb` Homebrew formula asset (`Formula/plananalysis.rb` template) ready for `plananalysis/homebrew-tap` (auto-updated when `HOMEBREW_TAP_TOKEN` is configured).

### Build from source

Requires Xcode / Swift 6.

```bash
make test         # run unit tests
make run          # build & launch dist/PlanAnalysis.app
make install-cli  # install to ~/.local/bin/plananalysis (override with PREFIX=/usr/local)
make release-cli  # package universal CLI tarball + .sha256 in dist/
```

Ensure `~/.local/bin` is on your `PATH`, or pass `PREFIX=/usr/local make install-cli`.

## CLI Reference

Progress messages go to `stderr`; structured output and tables go to `stdout`.

```bash
# Usage & ROI verdict
plananalysis                                # 30d ROI table & verdicts
plananalysis usage --window 7d              # focus on 5h | 7d | 30d window
plananalysis usage --provider claude        # filter to claude | codex | cursor
plananalysis usage --json                   # machine-readable JSON (schema 2.0, emails stripped)

# Diagnostics & coverage
plananalysis doctor                         # roots, coverage, parse errors, unpriced models, pricing version
plananalysis doctor --json                  # structured diagnostics JSON

# Exports (atomic writes)
plananalysis export json [-o usage.json] [--include-email]
plananalysis export csv  [-o usage.csv]     # RFC 4180 + spreadsheet formula-injection safe

# Zero-PII redacted Team Audit bundle
plananalysis export audit                   # Markdown report to stdout
plananalysis export audit -f json -o audit.json
plananalysis export audit -f csv  -o audit.csv
plananalysis export audit -f md   -o audit.md

# Opt-in anonymized benchmark upload (never defaults to real name)
plananalysis upload --dry-run
plananalysis upload --name yourhandle --yes

# Meta
plananalysis --version
plananalysis --help
```

### Environment Variables

| Variable | Purpose |
|---|---|
| `PLANANALYSIS_HOME` | Override home root for scanning (`~/.claude`, `~/.codex`, Cursor state) — ideal for fixtures/tests |
| `PLANANALYSIS_DATA_DIR` | Override state directory (`deltas.json`, `cursors.json`) |
| `CLAUDE_CONFIG_DIR` | Override Claude config/transcript directory |
| `CODEX_HOME` | Override Codex config/log directory |
| `PLANANALYSIS_NAME` | Default explicit handle for `plananalysis upload` |
| `PLANANALYSIS_LADDER_URL` | Override upload endpoint (must be `https://`, or `localhost`/`127.0.0.1` for local dev) |

## Team Spend Audits

For engineering teams paying for Claude Max / Team, ChatGPT Pro / Business, or Cursor seats:

1. Run `plananalysis export audit -f md -o audit.md` (or use **Save Team Audit Report…** from the menu bar).
2. Review the redacted report locally — confirm no emails, prompts, code, or paths are included.
3. Share internally to justify Keep / Downgrade / Upgrade decisions, or email `team@plananalysis.ai` for a team spend audit across seats.

## Menu Bar App

- **Meter bars**: Compact status bar visual for active providers (hollow dashed bar indicates plan-only / unmeasured instead of `$0`).
- **ROI breakdown**: Per-provider coverage badge, Keep/Downgrade/Upgrade verdict, monthly savings, `7d` / `30d` spend, cache hit rate, top models, and unpriced-model warnings.
- **Actions**: Refresh (`⌘R`), Copy ROI Summary (`⌘C`), Save Team Audit Report (`.md` / `.json`), Export JSON / CSV, Doctor & Coverage dialog, Upload Anonymized Sample (explicit handle field), and direct links to `plananalysis.ai` and `team@plananalysis.ai`.

## Contact

`hello@`, `support@`, `contact@`, and `team@plananalysis.ai` forward to the maintainer via Cloudflare Email Routing.

## License

MIT
