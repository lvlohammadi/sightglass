# SightglassAI

Local model servers, coding-tool usage and provider status (PRD 7.6, DESIGN 7.9). Nothing runs until
something watches `AIMonitor.snapshots()`; the last stream to end stops every reader.

## Public API

| Type | What it does |
|---|---|
| `AIMonitor` | Actor. `snapshots()` → `AsyncStream<AISnapshot>` (models every 5 s, coding-tool files every 60 s, status on its own 5-minute timer). `poll()` reads once. |
| `ModelServerMonitor` | Actor. `poll()` → `ModelServersReport`: servers, their models, the server process's footprint, CPU and energy, and system GPU load as a correlation. |
| `SpeedTest` | `run(endpoint, model:)` → `SpeedTestResult`: tokens per second and per watt-hour. Only on demand. |
| `CodingToolUsageReader` | Actor. `read(now:timeZone:agents:)` → `[ToolUsage]`, one per tool, each adapter isolated with a timeout. A tool is read only when `consent` allows it (default: the owner's answer under `AIUsageSettings.localFilesKey`, absent = no); otherwise it gets `ToolUsage.notAllowed`, with installation judged by folder existence alone. |
| `ClaudeCodeAdapter`, `CodexAdapter`, `CursorAdapter` | One adapter per tool (`CodingToolAdapter`). |
| `SignInOptIn`, `SignInGate`, `SignInLimitSource` | The hook for exact limits through a tool's stored sign-in. Off for every tool; no implementation ships. |
| `ProviderStatusMonitor` | Actor. Statuspage `summary.json` for the providers the user enabled (none by default), only while watched. |
| `AICLI` | `sightglass ai`, `ai models`, `ai usage`, `ai status`, each with `--json`. |

Every figure is a `Reading` (measured, estimated, unavailable). Coding-tool limits are `Aged`: `current`
holds the figure only while it is fresh; once it is older than 15 minutes, a read failed, or its window
ended, `current` is unavailable, `staleSince` says when it was last true, and the old number moves to
`lastKnown` (never for a window that has ended).

## Plan limits: each tool's own source

| Tool | Source | Default |
|---|---|---|
| Codex | `codex app-server` (stdio JSON-RPC): `account/rateLimits/read`, `account/usage/read`. Every 5 min at most, background priority, 20 s timeout, only while the AI view is open and `codex` is installed. Codex makes the request with its own sign-in. | off ("Live limits") |
| Claude Code | The status-line payload (`rate_limits.five_hour` / `.seven_day`): "Live limits" adds `sightglass ai statusline` as Claude Code's status line (never over an existing one), which keeps only the two windows in `~/Library/Application Support/Sightglass/claude-rate-limits.json`. | off |
| Cursor | None exists; the limit is a dash with the reason. | |

Windows that have ended are never shown; a tool with no current limit shows a dash and the reason, never "no limit".

## What is read

| Tool | Files | Fields | Never read |
|---|---|---|---|
| Claude Code | `~/.claude.json` | `cachedUsageUtilization` only (cut out of the file before decoding) | account fields, projects; the sign-in is in the keychain |
| Claude Code | `~/.claude/projects/**/*.jsonl`, `~/.config/claude/projects`, `$CLAUDE_CONFIG_DIR/projects` | assistant lines: `message.usage`, `message.id`, `requestId`, `model`, `timestamp` | message content |
| Codex | `$CODEX_HOME/sessions/**/*.jsonl`, `archived_sessions/*.jsonl` | `token_count` events: `info.total_token_usage`, `rate_limits` | `auth.json` |
| Cursor | `…/Cursor/User/globalStorage/state.vscdb` | the row `cursorAuth/stripeMembershipType` (exact-key query) | every other row, including the sign-in |
| Cursor | `~/.cursor/ai-tracking/ai-code-tracking.db` | `ai_code_hashes`: distinct `requestId` per `model` by `createdAt` | code, file names |

Model servers: only `localhost`, `127.0.0.1` and `::1` are contacted (`RestrictedHTTPClient` refuses other
hosts before connecting). Default ports: Ollama 11434, LM Studio 1234, OpenAI-compatible 8080; port 5000
is left out because the AirPlay Receiver listens there. A default port counts only if it answers with the
right JSON shape.

## Definitions

| Figure | Unit and base | Source and state |
|---|---|---|
| Limit used | fraction of the tool's limit, 0–1 | the tool's own percentage ÷ 100; measured, with `asOf` = the tool's timestamp (`fetchedAtMs`, the event time) |
| Countdown to reset | seconds | the tool's own `resets_at` − now; measured while ahead, unavailable after |
| 5-hour block (estimate) | tokens, messages | from the first message at or after the previous block's end, for 5 h; estimated, no reset or countdown |
| Today | tokens, messages | local midnight in the injected time zone to now; estimated |
| Last 7 days | tokens, messages | now − 7 × 24 h to now; estimated |
| Claude Code message | one API response | assistant lines deduplicated by `message.id` + `requestId` (Claude Code writes one line per content block, each repeating the usage); `<synthetic>` dropped |
| Codex turn | one growth of the session total | per session file, `total_token_usage` minus the previous event's; input excludes cached and cache-written tokens (OpenAI counts them inside `input_tokens`); a total that went down counts nothing |
| Cursor requests that wrote code | requests | distinct `requestId` in `ai_code_hashes`; estimated; tokens unavailable |
| Model in memory | bytes, binary | Ollama `size` from `/api/ps` (the SIZE of `ollama ps`); others unavailable |
| Model on disk | bytes, binary | Ollama `/api/tags` `size`; llama.cpp `meta.size`; others unavailable |
| Server footprint | bytes, binary | sum of physical footprints of the server's processes: the engine's model-server owner, or the listening process and its descendants |
| Server CPU, energy | share of one core; watts | the engine's per-process counters over the poll window (CPU energy only; macOS charges no GPU energy to processes) |
| System GPU | fraction of the GPU | IOAccelerator utilisation; a correlation, not per server |
| Tokens per second | tokens/s | server-timed where reported (Ollama `eval_duration`, LM Studio `stats`, llama.cpp `timings`): measured; otherwise tokens ÷ wall time: estimated |
| Tokens per watt-hour | tokens/Wh | tokens ÷ (mean SMC system power × wall time); estimated; also above the idle draw sampled for 1 s before |

## Cost (M3 Pro, release build, 2026-11-29)

| Poll | Cost |
|---|---|
| Usage, first read (480 MB of transcripts touched in 7 days, 188 files of 2,165) | 1.1–1.3 s wall, once per launch of the view; peak footprint of the whole CLI 18.8 MB |
| Usage, steady (every 60 s): Claude Code / Codex / Cursor | 4.8 ms / 1.5 ms / 0.5 ms median |
| Model servers, steady, nothing installed (every 5 s) | 1.8 ms (a process sweep; three refused loopback connects once a minute) |
| Provider status | nothing unless enabled; then one HTTPS GET per provider every 5 minutes |

`SIGHTGLASS_LIVE=1 swift test -c release -Xswiftc -enable-testing --filter LiveAI` prints these.
