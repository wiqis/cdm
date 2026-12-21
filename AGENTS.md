# AGENTS.md — ChemicalDM (`cdm`) and `cdmlib`

Guidance for AI agents working on ChemicalDM, a download-manager desktop app written in
the Chemical programming language, living at `Desktop/cdm/` in the Wiqis workspace
(`/home/wakaztahir/work/wiqis/Desktop/cdm` on the primary machine). This directory is its
own git repo (nested in the workspace, not a submodule).

---

## The one rule that governs everything: library vs app boundary

`cdmlib/` is a **reusable download library**. Any app should be able to import it to get
segmented, resumable HTTP downloads — without inheriting a whole application.

| Belongs in `cdmlib/` | Belongs in the app (`src/`) |
|---|---|
| Queue management, task lifecycle states | Native UI (Chemical `ui` + `ui_kit`), dialogs, commands |
| Segmented + single-stream engine, threads | UI-facing serialization (`settings_json`, `item_to_json`) |
| HTTP probe / range requests / redirects | Settings persistence (`config.txt`, `queue.txt`) |
| Resume via Range + `.part` files | Category routing (extension → subfolder) |
| Filename sanitize/suggest from URL | yt-dlp / ffmpeg tooling & process execution |
| Retry policy, speed limiting, pause/cancel | CLI parsing, validation, error codes for users |
| Duplicate-name resolution (`name (N).ext`) | Clipboard/open-file/show-folder desktop actions |

**cdmlib dependency budget:** `cstd`, `std`, `core`, `net`, `http`, `tls`, `fs`, `path`, `uuid` only.
Never add `json`, `page`, `webview`, `process`, `environment`, or any CBI/UI module to
`cdmlib/chemical.mod`. If a feature needs those, it belongs in the app.
(`tls` is needed for direct HTTPS streams and `path` for cross-platform path handling in
the download engine; neither pulls in UI or app-level modules.)

The layering contract: **the app resolves everything user-visible (dirs, names, categories)
before calling the library; the library only sees URL → dir → filename → bytes on disk.**
See the category routing in `CdmUi.submit_add` (app resolves dir/category before calling the library).

**HTTP transport note:** cdmlib supports direct HTTP and HTTPS, and plain HTTP through an
HTTP proxy. **HTTPS through a proxy is not supported** — TLS wrapped over an already
established CONNECT tunnel is not exposed by the public TLS surface, so `CdHttp` returns a
clear error instead of silently bypassing the proxy. Direct HTTPS works.

---

## Skills (`.agents/skills/` — load by name when the topic matches)

| Skill | Load when… |
|---|---|
| `cdm_bridge_ui` | **LEGACY** — described the removed webview bridge. The bridge is gone; read it only to understand old UI features. Native UI work uses the Chemical UI docs (`lang/docs/ui/`) |
| `cdm_app_core` | Settings/config.txt, categories, validation, JsonBuild, Formatters |
| `cdm_cli` | CLI flags, headless mode, batch files, main() dispatch order |
| `cdm_containers` | Container/card_type items (YouTube job cards), parent/child nesting, card dispatch |
| `cdm_http_client` | CdHttp, HttpOptions, proxy/auth/cookie plumbing chain, enforcement gaps |
| `cdm_persistence` | queue.txt / progress.txt, save/restore ordering, crash recovery, atomic writes |
| `cdmlib_engine` | Anything under `cdmlib/` — engine, threads, segmentation, resume, retry |
| `cdm_testing` | Writing/running `@test` suites, TestEnv, loopback HTTP servers, isolation tricks |
| `cdm_yt_tools` | yt-dlp/ffmpeg install, fork-safety (`process::execute`), PATH scanning, status JSON |
| `yt_playlist` | YouTube single-video + playlist downloads, AsyncDlState, link refresh, container cards |

## Directory map

```
cdm/
├── chemical.mod            # application chemicaldm; imports ./cdmlib + full app dep set
├── run.sh                  # build/run/test helper (see below)
├── cdmlib/                 # THE LIBRARY — keep small
│   ├── chemical.mod        #   module cdmlib; minimal imports; "tests" only if test def
│   ├── src/
│   │   ├── Constants.ch    #   CDM_VERSION, STATE_* ints, RetryPolicy, defaults, expand_home
│   │   ├── Model.ch        #   DownloadItem POD (pure data, no sockets/threads)
│   │   ├── UrlUtil.ch      #   UrlInfo, parse_url, sanitize_filename, suggested_filename
│   │   ├── CdHttp.ch       #   request() w/ redirects+Range, probe(), open_download(_range),
│   │   │                   #   parse_content_length/_range_total/_disposition_name
│   │   ├── Engine.ch       #   TaskRuntime/SegmentState, worker threads, stream_body,
│   │   │                   #   segment .part files, assemble_segments, run_download_task
│   │   └── DownloadManager.ch # public queue API: add/retry/pause/resume/cancel/edit/remove,
│   │                       #   snapshot(), start_pending scheduler, shutdown
│   └── tests/              #   unit (pure fns), feature (queue ops), integration (loopback server)
├── src/
│   ├── Main.ch             # main(): --test dispatch → test_runner; GUI vs headless; run_gui()
│   ├── core/
│   │   ├── Cli.ch          # CliOptions, parse_cli, run_headless (batch URLs, prints progress)
│   │   ├── Categories.ch   # Category enum, extension→category, categorize_path
│   │   ├── Settings.ch     # CdmSettings, config.txt read/write, queue.txt save/restore,
│   │   │                   # apply_settings_to_dm, settings_json (app→lib bridge)
│   │   ├── Validation.ch   # ValidationError + validate_url/max_concurrent/… (single truth)
│   │   ├── ErrorCodes.ch   # CdmErrorCode enum + CdmError {code,message}
│   │   ├── JsonBuild.ch    # json_escape/json_string/item_to_json/state_json
│   │   ├── Formatters.ch   # format_bytes/speed/eta/state/category
│   │   ├── Storage.ch      # LEGACY json state file — superseded by Settings.ch queue.txt (dead)
│   │   ├── YtTools.ch      # yt-dlp/ffmpeg install/status/paths; tool downloads via own engine
│   │   ├── YtInfo.ch       # YtVideoInfo/YtPlaylistInfo/YtFormat; yt-dlp --dump-json parsing
│   │   └── YtDownloader.ch # YtDownload lifecycle tracker, yt-dlp progress parsing,
│   │                       #   build_ytdlp_playlist_args, ffmpeg_merge, URL detection
│   └── ui/
│       ├── CdmApp.ch       # CdmUi Application model: commands, update, add/settings/toast logic
│       ├── CdmViews.ch     # native view tree: sidebar, toolbar, queue rows, dialogs, toast
│       ├── CdmYtUi.ch      # YouTube + Tools dialog model logic (info projection, polling,
│       │                   #   playlist selection, tool install) and model-owned Yt*View PODs
│       └── CdmYtViews.ch   # YouTube/Tools dialogs and the collapsible playlist card
└── tests/                  # app-level @test suite (cli/format/json/http/persist/proc/queue/segments/settings/tools/yt/ui)
```

Build outputs land in `build/` and `bin/` (gitignored).

---

## Build, run, test

```bash
./run.sh                # fast build (LLVM, release_fast) then launch GUI → bin/cdm
./run.sh --build        # build only → bin/cdm
./run.sh --test         # test build (TCC, debug_quick) and run the @test suite → bin/cdm-test
./run.sh --debug        # quick development build (TCC, debug_quick) → bin/cdm-debug
./run.sh --tcc          # TCC backend instead of LLVM
./run.sh --release      # force release_fast (the app default)
./run.sh --debug_quick | --debug_complete
./run.sh --clean
```

The app is built for speed by default (LLVM `release_fast`): measured frame time
is ~14 ms versus ~86 ms for the TCC debug build, which is what makes typing and
scrolling feel immediate. The first LLVM build is slow; run.sh reuses the binary
until a source file changes (a `bin/.build-*` stamp records backend + mode).

Direct compile (what run.sh does):

```bash
<chemical>/cmake-build-debug/Compiler chemical.mod -o bin/cdm --mode release_fast --no-cache
# add --test to enable the test build (defines `test`, pulls tests/ into both modules)
./bin/cdm-test --test   # run the suite as the runner's child processes expect
```

Compiler discovery (run.sh): `$CHEMICAL_ROOT` when set, else the historical
`../../../cmake-build-debug`, `../../../Chemical/chemical`, `$HOME/work/Chemical/chemical`
or `/home/wakaztahir/work/Chemical/chemical`, each falling back to `out/build`.
Rebuild the compiler first if you changed C++ sources (`./scripts/build.sh --tcc`).

CLI surface of the built app: `cdm <url>...`, `--file batch.txt`, `-d dir -o name`,
`-p segments -j concurrent --speed-limit kb --priority n`, `--gui/-g`, `-q`, `-v`, `-h`.
No args → GUI. Anything non-URL → headless mode.

---

## cdmlib architecture

### Download lifecycle (single item)

1. **Queue**: `add_task_ex(dm, url, dir_hint, filename_hint, priority[, category])` creates a
   `DownloadItem` (uuid id), resolves dir/filename, applies duplicate policy
   (`duplicate_action`: 0=rename `(N)`, 1=overwrite, 2=skip), pushes, calls `start_pending`.
2. **Scheduling**: `start_pending` picks QUEUED items by lowest priority value first
   (queue order as tiebreak), up to `max_concurrent`. Per-item overrides fall back to
   manager defaults (segments, speed limit).
3. **Worker thread**: `start_task` spawns `download_entry` → `run_download_task`
   (`Engine.ch`). One OS thread per active task.
4. **Probe** (only when no known size): GET with `Range: bytes=0-0`.
   206 → resume supported + total from Content-Range; 200 → no resume, total from
   Content-Length; 416 → total from Content-Range.
5. **Segment decision**: segmented iff resume supported AND `allow_segments` AND
   `compute_segment_count(total, max_segments, min_segment_size) > 1`
   (min segment size default 256 KiB; too-small/unknown files are never split).
6. **Segmented path**: `[0,total)` split into N contiguous ranges; each segment gets its
   own thread (`segment_entry`) doing a **bounded** range request
   (`open_download_range(url, start+copied, end)`) streamed into `<dir>/<filename>.<i>.part`.
   When all segments report done, `assemble_segments` concatenates parts into the final
   file (1 MiB buffer) and removes the `.part` files.
7. **Non-segmented path**: `open_download(url, resume_from)` streams to the output file;
   `fopen("r+b") + fseek` when resuming, truncate-and-reset if the server ignores Range
   (200 while resuming).
8. **Retry loop**: `RetryPolicy{max_retries (-1 = infinite), delay_ms}`. Connection loss /
   failed segments retry with backoff; permanent 4xx (except 429) fail immediately.
9. **Pause/cancel**: flags polled inside `stream_body` every read; cancel wins over pause.
   Pause closes the socket, flushes, returns code 2; the loop reconnects after resume.

### Threading & state model

- `TaskRuntime` (heap, owned by manager, in `runtimes` ordered_map keyed by item id):
  holds `progress : TaskProgress`, pause/cancel flags, thread handle, `segments` vector,
  per-task limits. All reads/writes under `rt.info_mutex`.
- The manager's `items : vector<DownloadItem>` is the persistent record; worker threads
  NEVER touch it. `snapshot(dm)` merges live progress (deep copies) out of the runtimes —
  that copy is what crosses into JSON/UI territory.
- Cross-thread API: `request_pause/request_cancel/resume_runtime/snapshot_progress/
  snapshot_segments_json` (Engine.ch). Segment completion publishes back under the mutex.
- Shutdown: `shutdown(dm)` cancels + joins all workers, marks DOWNLOADING items
  `STATE_FAILED` + `was_interrupted = true`; next launch `poll_auto_resume` re-queues them
  (failed downloads are NOT auto-resumed unless `auto_resume_failed` is set).
- Resume data source is the filesystem: part-file sizes (`segment_copied_from_disk`) and
  downloaded_bytes preserved across restarts.

### Library public API (stable contract)

States: `STATE_QUEUED/DOWNLOADING/PAUSED/DONE/FAILED/CANCELLED` (plain ints, mirror XDM).
Key functions (namespace `cdm`): `DownloadManager()`, `add_task`, `add_task_ex`,
`edit_item`, `retry_task`, `restart_task`, `pause_task`, `resume_task`, `cancel_task`,
`remove_task(_file)`, `change_url`, `clear_finished`, `snapshot`, `poll_auto_resume`,
`shutdown`, `find_item_index`, `resolve_duplicate_filename`, plus Engine helpers
`compute_segment_count`, `build_segments`.

---

## App architecture

### Native UI (`ui` + `ui_kit`, hosted by `ui_host`)

The GUI is a Chemical `Application` rendered by the native GTK host
(`ui_host::run_with` → `ui_native`, with the window fitted to the monitor in
`Main.ch gui_options`). There is **no webview, no HTML, no CSS and no JS bridge**. The app
talks to the download engine directly.

- `src/ui/CdmApp.ch` defines `CdmUi` (`@direct_init`, `@make func make(dm, settings)`),
  holding `dm : *mut DownloadManager`, a `CdmSettings` copy, the queue snapshot
  (`items`), the permanent item-id → slot table, filter/search/sort state, dialog form
  fields, the toast, and the theme flag. It implements `ui::Application`
  (`on_start`/`view`/`update`/`paint`/`on_close`).
- `src/ui/CdmViews.ch` builds the view tree from `CdmUi` with `ui_kit` components only
  (no raw hex/px in chrome): header toolbar, `sidebar` filters + category counts,
  `search_field` + sort `segmented_control`, scrollable queue list of cards, status bar,
  Add/Settings dialogs, and a toast host.
- **Commands, not callbacks:** interactive nodes carry `CommandId`s. `update` dispatches
  them through `handle_command`. Per-item actions are encoded as
  `CMD_ITEM_BASE + slot * ACTION_STRIDE + action`, where the slot is a permanent
  per-item-id number, so a command stays valid when the queue reorders and can never
  hit a different item (slots are never reused). Actions: pause/resume/cancel/retry/
  restart/remove/open/folder/edit/change-url/menu (stride 16). Filters, sort, category,
  dialog open/submit/cancel and theme have fixed `CMD_*` constants.
- **Controlled text fields:** dialog inputs are driven by the model. On `Focus` the app
  calls `ctx.begin_edit(text_input_edit_key(key), value, …)`; on `TextInput`/`KeyDown` it
  reads the value back with `ctx.text_state(text_input_edit_key(key))`.
- **Thread safety:** the manager is only ever read through `snapshot_into` (which locks
  `items_mutex`); mutations go through the same public queue API the CLI uses.
- **Polling / liveness:** `update` polls on `EventKind.Frame` (`ctx.now_ms`-throttled:
  queue 1 s, YouTube/Tools 250 ms) and after every action. The host is event-driven and
  emits `EventKind.Frame` only when a frame is requested: while async work is in flight
  the app calls **`ctx.request_frame()`** (one-shot wake, coalesced) on every frame and
  stops requesting once idle. `ctx.request_view()` only invalidates the view and does
  NOT schedule another frame. While a download is active the view takes one fresh
  `snapshot_into` per redraw (active rows render an animated spinner); when idle it
  reuses the polled snapshot instead of deep-copying the queue on every draw.

Blocking yt-dlp work still runs in background threads (`src/core/YtAsync.ch`) via
`process::execute` (fork-safe), never on the UI thread.

### GUI flow (`Main.ch run_gui`)

`main` detects `--ui-*` host flags (`--ui-headless`, `--ui-debug-port=`, `--ui-width=`,
`--ui-height=`) and routes straight to `run_gui` (otherwise `parse_cli` decides GUI vs
headless). `run_gui` loads settings → applies them to the manager → creates dirs → sets
`progress_file_path` → `restore_queue` → `restore_progress` → `poll_auto_resume` →
`start_pending` → `refresh_stale_yt_links` → constructs `CdmUi` → `run_with` (options from
`gui_options`, clamped to the monitor) → `shutdown` → `save_queue`.

### Persistence (all app-side, `$HOME/.chemicaldm/`)

- `config.txt` — line-based `key:value` (`downloadFolder:`, `parallelDownloads:`,
  `maxSegments:`, `speedLimit:`, `enableResume:`, `allowSegments:`, `duplicateAction:`,
  `autoResumeFailed:`, `maxRetries:`, `retryDelayMs:`, `category*:` overrides, …).
  Parsed/written manually in Settings.ch; keys matched via fnv1 hash switch.
- `queue.txt` — header `#cdm-queue-v1`, tab-separated rows:
  `url\tid\tdir\tcategory\tdownloaded\ttotal\tinterrupted\tstate`.
  Older rows without the progress fields (e.g. `url\tid\tdir`) are still accepted.
  `restore_queue` inserts items directly (bypassing `add_task_ex_id`) to preserve the
  saved state and avoid triggering `start_pending` per item.
  Written atomically (tmp + rename) on clean shutdown only.
- `progress.txt` — header `#cdm-progress-v1`, tab-separated: `id\tdownloaded\ttotal\tinterrupted`.
  Written periodically (every 30s) by the download engine for crash recovery.
  Atomic write (tmp + rename). On restart, overlays latest progress onto restored items.
- Env overrides: `CDM_CONFIG_DIR` (settings root — used by tests), `CDM_TOOLS_DIR`
  (yt-dlp/ffmpeg install root), `HOME`.
- `~` prefix expanded via `expand_home`.

### YouTube support (app-side, optional tools)

- Tools auto-install through the app's own downloader: `yt_install` queues yt-dlp/ffmpeg
  as regular tasks (priority 100, target `$CDM_TOOLS_DIR`), tracked via globals
  `g_tool_dl_status/g_tool_dl_task_id` in YtTools.ch; `yt_status` polls the manager
  snapshot, chmod +x on completion, removes the task from the queue afterwards.
- Availability checks deliberately avoid spawning a process (`fork()`/`exec` in the
  multi-threaded GTK UI process can deadlock) — `find_binary` stats fixed paths
  instead. Version queries also skipped in status polling for this reason.
- **Actual yt-dlp/ffmpeg execution (`src/core/YtAsync.ch`) MUST use `process::execute`,
  never raw `popen()`.** `process::execute` is fork-safe (the child does only
  async-signal-safe ops — close/dup2/chdir/`execve` — no `malloc`/`getenv`/`execvp`),
  so it cannot deadlock the multithreaded GUI. Raw `popen()`/`fork()` here was the root
  cause of the "stuck at fetching the info" bug: the info thread forked while another
  thread held a lock, the child blocked forever, `done` never became true, and the
  spinner never cleared. The native UI's Open/Folder actions also use `process::execute`
  for the same reason.
- **`find_binary` scans `$PATH`** (split on `:` POSIX / `;` Windows) *in addition to* a
  short hardcoded list (`/usr/bin`, `/usr/local/bin`, `/usr/bin/local`, `~/.local/bin`,
  `/opt/homebrew/bin` on macOS, `/snap/bin`, `$CDM_TOOLS_DIR`). A tool installed in any
  `$PATH` directory the hardcoded list misses (conda envs, custom `~/bin`, etc.) must
  still be detected — this was the "I downloaded yt-dlp but the app says not installed"
  bug. `find_binary_path(name)` returns the concrete discovered path (or the bare command
   name as a fallback) and backs `ytdlp_resolved_path()`/`ffmpeg_resolved_path()`, so the
   Tools tab shows the real location and execution does not depend on `$PATH` at exec time.
- **`yt-dlp` is a Python script, not an ELF binary** — `file`/`head` showing `#!/usr/bin/env
   python3` + a Zip payload is normal. Availability only checks that the canonical file exists
   in `$CDM_TOOLS_DIR` (or `$PATH`); it does NOT require the file to be an ELF/binary. Never
   "fix" this by requiring a binary magic header — that would break the legit yt-dlp download.
- **Install hardening** (`src/core/YtTools.ch`): `clear_stale_tool_duplicates(base_name)`
   removes leftover `name (N)` / `name (N).part` artifacts (older installs left a stray
   `yt-dlp (1)` directly next to the real `yt-dlp`, which is harmless but confusing). After
   clearing the existing canonical file, `ensure_tool_executable(path)` runs
   `fs::set_permissions(path, 0o755)` on Unix so a downloaded tool is always runnable, and the
   status poll does the same for bundled paths that exist.
- Info extraction shells out to `yt-dlp --dump-json [--flat-playlist]`; results parsed
  with the json module into YtVideoInfo/YtPlaylistInfo; NDJSON playlists handled too.
- Downloads shell out to `yt-dlp -f <fmt> -o "<dir>/%(title)s.%(ext)s"`; ffmpeg presence
  adds `--merge-output-format mp4`.

### UI files (`src/ui/`)

- `CdmApp.ch` (1917 lines): the `CdmUi` model and `Application` impl. Commands,
  `update` (focus/edit sync, keyboard shortcuts, command dispatch, Frame polling),
  `poll`/`assign_slots`/`compute_order`, add/edit/change-url/settings dialog logic,
  per-item actions, destructive-action confirmations
  (`confirm_open`/`confirm_kind`/`confirm_slot`; Remove, Restart, Remove file from
  disk and Clear finished only execute from `perform_confirm`), toast, theme toggle.
  It also owns the non-blocking native `ui_native::GtkFileDialog` used by the
  Settings folder/export/import buttons (`begin_file_pick` → polled on Frame →
  `apply_picked_path`), with the file I/O split into `export_settings_to` /
  `import_settings_from` so tests can round-trip temp paths without GTK.
  Each item id gets a permanent numeric
  **slot**; commands are `CMD_ITEM_BASE + slot * ACTION_STRIDE + action` and row
  keys use the slot, so identities never collide and slots are never reused.
- `CdmViews.ch` (968 lines): the view tree. `build_view` reuses the ~1 s polled
  snapshot when idle and takes a live snapshot per frame only while a download is
  active (so progress stays live while the spinner animation redraws). Rows use
  `progress_bar`, `badge`, `spinner`, action buttons and a per-row `menu` (anchored
  to the row's ⋮ button, including "Remove file from disk" for stopped items)
  plus one thin bar per engine segment when
  `segments_json` holds more than one range; the search bar carries a
  "Clear finished" bulk action. Dialogs use `dialog`/`confirm_dialog`/
  `form_field`/`form_section` components (Add, Edit, Change URL, a
  destructive-action confirmation, and Settings with General / Categories /
  Network / Limits / Files / Automation / Post-processing / YouTube / Backup
  sections). On Linux the download-folder, temporary-folder and move-completed
  fields render `field_browse_view` (field + native "Browse…" button); the
  Backup section offers Export…/Import… and an inline notice/error line.
  The sidebar is composed locally
  (`side_row`/`side_heading`) instead of using ui_kit's `sidebar`, because that
  component only scrolls when text scale > 1.25 or host scale > 1; the local
  list is always inside a vertical scroll so every filter/category stays
  reachable at any scale and window height.
- `CdmYtUi.ch` / `CdmYtViews.ch`: the YouTube dialog (URL + Fetch info, spinner,
  cancel, title/duration/playlist meta, selectable video/audio format rows,
  min/max quality chips, playlist entries with per-entry selection and
  Select/Deselect all, retries, auto-merge/delete-separate switches, start/cancel
  download with progress) and the Tools dialog (yt-dlp/ffmpeg availability,
  resolved path, version, install/update with progress, `both_ready`). The
  YouTube dialog polls `poll_async_info` / `poll_async_download` /
  `poll_async_playlist_download` on Frame (250 ms throttle) while busy and keeps
  calling `ctx.request_frame()` until the operation finishes; `CMD_YT_INFO`/`CMD_TOOLS_INFO` open the dialogs. The queue renders
  `ITEM_TYPE_PLAYLIST` items as a collapsible playlist card backed by
  `poll_async_playlist_download` (per-video title/state/progress/merge status,
  retry + open-file), with a card-level ⋮ menu (Open folder / Restart / Remove;
  the destructive entries use the same confirmation flow as rows).
  **Ownership:** `YtVideoInfo`/`YtPlaylistInfo` have no
  `copy()`, so they are parsed as locals and immediately projected into
  model-owned fields (`YtEntryView`, `YtPlVideoView`, `vector<YtFormat>` via
  `YtFormat.copy()`, strings via `.copy()`); no parsed info struct is ever stored
  in `CdmUi`.
- **Design reference:** `design/cdm-main.html` is the self-contained visual spec
  for the main window (light/dark at 1280x800 and 734x397); `design/cdm-main.png`
  (plus `-light`/`-dark` renders) is the matching screenshot set. The
  `CDM_UI_design_tour_734x397` test renders the native UI at the same size in both
  themes into `design/screenshots/` (main, empty, Add, Settings, YouTube, Tools,
  and an overflowing queue that proves the overlay scrollbar). Keep the HTML and
  the native view in step when changing the Ledger metrics.
- **Frame-driven redraw model:** the GTK host is event-driven and emits
  `EventKind.Frame` only when something requested a frame. `update` polls the
  queue at most once per second on Frame events, and `view` must stay correct on
  every redraw even without a preceding update. Animation (spinner, toast
  fade-out) is what keeps the host drawing; anything time-based (toast expiry)
  is therefore evaluated in `view` as well as retired in `update`.

State names shown to the user come from `format_state` (e.g. "Downloading"); the UI
matches on the integer `STATE_*` constants for logic. Theming comes from the `ui`
`Theme` (Light/Dark/HighContrast via `ctx.set_theme_mode`), not app CSS.

### Settings coverage

Every `CdmSettings` field that is meaningful in the GUI has a native control, and
each control's value is validated in `submit_settings`, saved by `save_settings`
and applied by `apply_settings_to_dm`. Deliberately not exposed (CLI/config only):
`categories` (the CLI `--categories` list), `auto_start`, `quiet`, and the legacy
`network_timeout` (the engine only reads `connect_timeout`). `load_settings`
parses every key `save_settings` writes, so a value changed in the UI survives a
restart instead of silently reverting to its default.

---

## Testing

Framework: `@test`-annotated functions taking `&mut TestEnv` (from `test_env`); each runs
in its own forked process; failures via `env.error("msg")`. Entry: `main()` detects
`--test/--test-id/--comm-id/...` argv and dispatches to `test_runner(argc, argv)`
BEFORE any other handling (Main.ch). Build with `--test` (activates `import test if test`
and `source "tests" if test` in both modules).

```bash
./run.sh --test                                  # build + run everything
```

Suites (232 tests total as of 2026-12-20; the runner prints the live count):
- cdmlib (48): `cdmlib/tests/unit_tests.ch` (11) pure parsers/formatters, no network;
  `feature_tests.ch` (9) queue ops against a real DownloadManager, including add-time
  segment/speed overrides applied before scheduling; `integration_tests.ch` (13) an
  in-process threaded HTTP server with Range support exercising real downloads,
  segmentation, resume, throttling, chunked framing, read-retry promptness and trailer
  truncation; `behavior_tests.ch` (15) end-to-end user flows (pause/resume, cancel,
  shutdown+auto-resume, redirects, dropped connections, segmented assembly, stress).
- app-level (184): `tests/cli_tests.ch` (5), `format_tests.ch` (6), `json_tests.ch` (6),
  `persist_tests.ch` (23 queue/progress/yt_links roundtrips), `proc_test.ch` (1),
  `queue_tests.ch` (15), `segment_tests.ch` (11), `settings_tests.ch` (14),
  `tools_tests.ch` (12 yt-dlp/ffmpeg availability + status-JSON reporting, PATH
  scanning, stale-duplicate cleanup), `yt_tests.ch` (55 mostly-offline yt-dlp
  args/parsing, format building, merge-terminal state), `http_tests.ch` (3 real
  downloads against the python Range server),
  and `ui_tests.ch` (33 native UI tests through the `ui_test` harness).
- `tests/ui_tests.ch` drives the real `CdmUi` Application through the production
  view → reconcile → layout → semantics pipeline (`make_harness`, `h.click`,
  `h.type_text`, `h.command`, `h.assert_semantics`, `h.audit`, `h.screenshot`): add
  dialog validation/submit, per-item pause/resume/cancel/retry/remove, sidebar
  filter/category/search, settings open/validate/save, theme toggle, toast expiry,
  queue rows tracking the manager snapshot, the row overflow menu, edit and
  change-URL dialogs, per-segment bars, and the advanced settings sections,
  destructive-action confirmations (cancel keeps the item, confirm executes) for
  Remove, Restart and Remove file from disk, the Clear finished bulk action, a
  full settings save that checks every newly exposed field against both the
  model and a `load_settings` disk round-trip, and switch clicks, the playlist
  card's overflow menu (remove/restart confirmations), a settings
  export→import round-trip through temp paths (no real dialog), and the
  in-memory settings serializer's scheduler fields, plus pure-model tests for
  `compute_order` (filter/search/sort) and slot assignment. Requires
  `import ui_test if test` in `chemical.mod`.
- The old `tests/bridge_tests.ch` (webview JS bridge) is gone with the bridge; its
  behaviours are re-covered natively by `ui_tests.ch`, `persist_tests.ch` and
  `tools_tests.ch`.

 Tool-status reporting tests (10 of the 12 in `tests/tools_tests.ch`): these verify that the
 "checking whether yt-dlp/ffmpeg is installed" logic reports correctly and never lies:
 - `CDM_tools_dir_respects_env` — `CDM_TOOLS_DIR` (or `HOME`) redirects where the binary is
   looked up; availability flips when a fake binary is placed/removed at that path.
 - `CDM_tools_available_reported` / `CDM_tools_not_installed_reported` — `check_tools_status_json`
   emits `status:"installed"` vs `status:"not_installed"` matching reality. The negative test
   asserts the flip back to a captured *baseline* (not an absolute `false`), so it stays valid
   on a host that already has a system yt-dlp/ffmpeg installed.
 - `CDM_tools_status_structure` — every tool object has `name` (machine id `yt-dlp`/`ffmpeg`),
   `status`, `version`, `path` and the top-level object has `yt_dlp`+`ffmpeg`+`both_ready`.
 - `CDM_tools_status_matches_availability` — `yt_dlp.status`/`ffmpeg.status` agree with
   `ytdlp_is_available()`/`ffmpeg_is_available()`.
 - `CDM_tools_both_ready` — `both_ready` is true only when BOTH tools are available.
 - `CDM_tools_detect_after_install` — a binary already on disk at the canonical path is
   reported `installed` (regression for "downloaded but app says not installed").
 - `CDM_tools_install_uses_canonical_name` — installing (queueing) the tool targets the
   canonical name `yt-dlp` even when a stale binary occupied that path (regression for the
   duplicate-name rename to `yt-dlp (1)`).
 - `CDM_tools_detect_via_path` — a binary placed ONLY in a `$PATH` directory that is NOT in the
   hardcoded list must still be detected (regression for the `$PATH`-scanning fix). Isolates by
   pointing `CDM_TOOLS_DIR` at an empty temp dir and `PATH` at a temp dir holding the fake binary.
 - `CDM_tools_resolved_path_uses_discovered` — `ytdlp_resolved_path()` returns the discovered
   `$PATH` location (not just the bare `"yt-dlp"`), and falls back to the bare name when absent.
 The live "downloading"/"error" progress-reporting path is exercised by the
 http/download suites; the old bridge-driven install test was removed with the bridge.


Persistence tests (`tests/persist_tests.ch`, 23): these verify that queue state,
progress, and the queue/progress file interaction survive save/restore roundtrips:
- `CDM_persist_state_queued_survives` / `paused_survives` / `interrupted_survives` —
  each state (QUEUED, PAUSED, FAILED+interrupted) roundtrips through save_queue→restore_queue.
- `CDM_persist_progress_file_roundtrip` — DOWNLOADING item progress preserved via save_queue.
- `CDM_persist_progress_overlay` — progress.txt with higher progress overrides stale queue.txt data.
- `CDM_persist_done_items_skipped` — DONE items are not saved to queue.txt.
- `CDM_persist_mixed_states` — multiple items with different states all survive roundtrip.
- `CDM_persist_v1_backward_compat` — v1-format queue.txt (no progress fields) still parses.
- `CDM_persist_progress_does_not_corrupt_queue` — writing progress.txt does not alter queue.txt.
- `CDM_persist_retry_preserves_progress` — retry_task preserves downloaded/total bytes.
- `CDM_persist_save_queue_atomic` — no leftover .tmp file after atomic save.
- `CDM_persist_retry_save_roundtrip` — retry→save→restore preserves progress.
- `CDM_parse_i64_leading_minus_only` — parse_i64 stops at non-digit chars.

Settings tests isolate themselves with `CDM_CONFIG_DIR`.

Real-world download verification: `tests/http_tests.ch` spawns `tests/http_server.py`
(a small `ThreadingHTTPServer` with full `Range`/206 + `Accept-Ranges` support, like a
real host) on `127.0.0.1`, drives the actual `cdm::DownloadManager` engine against it
(1 MiB segmented, 50 KiB single-stream, 5 MiB large), and byte-compares the downloaded
file against the served payload. Each test forks its own server + temp dirs and cleans
them up (`fuser -k PORT/tcp`, `remove_dir_all_recursive`). Needs `python3` + `fuser` on
the host. These are the closest thing to an end-to-end "does the app really download?"
check.

When adding features: unit-testable logic goes in cdmlib with tests there; UI-facing
serialization in JsonBuild tests; keep integration tests hermetic (loopback only).

---

## Current state: builds clean, all suites pass (232/232)

The "opaque category tag" refactor is **done** (Option A). `DownloadItem.category` is a plain
`int` (0=Other, 1=Documents, 2=Programs, 3=Video, 4=Music, 5=Compressed). `add_task_ex` and
`add_task_ex_id` take an `int category`; the app routes categories (CdmApp → `categorize_path`
/`category_dir`; CLI `--category`/`--categories` → `cli_route`), and `Settings.save_queue` /
`restore_queue` persist + restore `id`, `dir`, and `category` on disk. `cdmlib` stays minimal
(no `Category` enum, no `resolve_destination_dir`).

Build & verify:

```bash
./run.sh --build   # whole app (TCC backend)
./run.sh --test    # builds + runs all suites (232 tests)
```

Also note these intentional-but-dead leftovers (candidates for cleanup, don't "fix"
blindly): `Storage.ch` (superseded by Settings.ch queue persistence — now contains only a
reference comment).

---

## Conventions & gotchas specific to this codebase

Chemical language rules live in the repo-root `AGENTS.md` + `.agents/skills/chemical_source`.
Project-specific ones:

- Everything is in `namespace cdm` on both sides; the app and lib share the namespace but
  NOT symbols — cross-module visibility needs `public` and follows import direction only.
- Manual JSON building everywhere (`string.append_*` chains + `json_escape`). Don't
  introduce the json emitter into hot paths; parsing uses `JsonParser + ASTJsonHandler`
  with top-level `JsonValue` variants (`Null/Boolean/Integer/Double/String/Array/Object`).
  Access maps via `get_ptr(string("key"))` and pattern-match `var String(s) = *vp`.
- `vector<T>`: use `.get_ptr(i)` (never `.get(i)` for destructible T — bitwise-copy temps
  double-free under TCC; see warnings in YtTools.ch). No `operator[]`. `.size()` not
  `.length()`.
- Returning struct-by-value with string members can trigger TCC compound-expression
  double-free — hence `check_tools_status_json` builds JSON directly instead of returning
  `ToolInfo` (documented inline in YtTools.ch).
- **Manual JSON building: wrap every string value with `json_string()` EXACTLY ONCE.**
  `json_string()` (in `JsonBuild.ch`) already adds the surrounding quotes, so the field
  prefix must be `"\"key\":"` (NO trailing `\"`) and you append `json_string(value)`
  directly. Use the `json_kv`/`json_kv_raw` helpers instead of hand-concatenating quotes.
  Regression test: `CDM_tools_status_json_parseable`.
- Uninitialized locals need `unsafe var x : T` (e.g. stream buffers, argv arrays).
- Strings: no `+`; use `append_view/append_string(&s)/append(char)`. Never append a moved
  string; copy explicitly with `.copy()` when both sides stay alive.
- Debug tracing is deliberate: `fprintf(stderr, "[CDM] ...")` throughout Engine/
  DownloadManager/YtTools. Keep prefixes consistent (`[CDM]`, `[CDM-UI]`, `[CDM-POLL]`)
  when adding logs.
- `comptime_fnv1_hash("literal")` + `fnv1_hash(arg)` switch is the idiomatic
  string-dispatch pattern here (CLI flags, settings keys, UI commands).
- Windows/macOS paths exist as `comptime if(def.windows/macos)` branches (tool URLs,
  binary names); Linux is the primary dev/test platform (GTK native UI, xdg-open).
- `if` requires `else`; no bare ifs. No `defer`. Every `switch` on variants must cover all
  cases or provide `default`.

### YouTube playlist architecture (design decisions)

A playlist download is one logical job, but it fans out into N independent video+audio
downloads + ffmpeg merges. Decisions that are easy to break:

- **Per-item `AsyncDlState`**: each playlist entry gets its own `YtPlItem` (heap) embedding
  an `AsyncDlState` (`src/core/YtAsync.ch`). The video+audio+merge run exactly like a
  single YouTube download, so retry/link-refresh/merge logic is shared with `do_item_download`
  / `merge_monitor_entry`. Do NOT try to drive the whole playlist through one global
  `AsyncDlState` — that loses per-video retry and per-video merge error reporting.
- **`g_async_pl` global** (`@never_destructed`) holds `items : *mut vector<*mut YtPlItem>`,
  `dm : *mut DownloadManager`, `items_total/items_done`, `max_retries`, etc. The background
  thread `playlist_thread_entry` extracts entries with `yt-dlp --flat-playlist --print
  "%(url)s|||%(title)s|||%(duration)s"`, pushes a `YtPlItem` per line, and calls
  `do_item_download(&raw mut item.dl)` for each. After queuing, it loops until every item is
  terminal (`merge_status` in `merged`/`failed`/`skipped`/`cancelled`, or the DM task is
  terminal when no merge is needed) and exits promptly when `g_async_pl.running` goes false
  (cancel). The item pointer list is copied under `g_async_pl.mu` on every read.
- **One monitor thread per item**: `maybe_start_merge_monitor(dl)` spawns `merge_monitor_entry`
  which `snapshot(dm)`-polls the video+audio task ids, runs `ffmpeg_merge_files`, and on
  link/merge failure calls `requeue_item(dl)` (which `change_url` re-queues the DM tasks with
  refreshed URLs) and restarts the monitor, up to `dl.max_retries`. `retry_playlist_item(index)`
  does the same on demand from the UI.
- **Poll shape**: `yt_download_playlist_poll` returns a flat `videos` array — one object per
  item with `index,title,state,progress,video_task_id,audio_task_id,merge_status,merge_error,
  status,retry_count,output_path`. The UI renders the collapsible playlist card from this array
  and matches the per-video/audio segmented bars by `video_task_id`/`audio_task_id` against the
  DM `state` (`items`).
- **Cross-session link refresh**: resolved direct URLs expire. `g_yt_links : *mut vector<YtLinkRecord>`
  (heap, allocated with `new`, NOT a constructor call) is used directly
  (`g_yt_links.size()`, `.push_back`) **under `g_yt_links_mu`** (a `@never_destructed`
  zeroed lock wrapper): download threads append records while the UI thread
  saves/loads/refreshes them, and `refresh_stale_yt_links` copies one record's fields
  under the lock before doing network work. The old local-alias workaround for the
  TCC global-pointer-receiver bug is gone now that Chemical 27d138026 is fixed.
  `yt_links_ensure()` stays as the test-facing handle (single-threaded callers only).
  It persists `video_id/audio_id/youtube_url/format/...`
  to `~/.chemicaldm/yt_links.txt`. `refresh_stale_yt_links(&raw mut dm)` is called at launch
  (in `src/Main.ch` after `restore_queue`) and re-queues any stale links. Keep this call.
- **UI hides the child items**: the playlist's individual video/audio `DownloadItem`s are real
  DM tasks, but the main queue list must NOT show them as separate cards (the playlist card is
  enough). Children are tagged `card_type = ITEM_TYPE_YT_CHILD` + `parent_id`, and the UI filters
  `mainItems = items.filter((u) => u.card_type !== CARD_YT_CHILD)` before rendering (see the
  `cdm_containers` skill). Keep
  `ytDownloading = true` for the whole playlist (clear it only in `pollYtPlaylist` when `d.done`)
  so the "No downloads yet" empty state stays suppressed while the playlist downloads.
- **Open file**: `yt_download_playlist_open` resolves `playlist_item_output_path(index)` then
  launches the merged file with `process::execute("xdg-open", path, ...)`. There is NO
  `open_file` symbol in this module — use `process::execute` (fork-safe; see the yt-dlp rule).

### Persistence & crash recovery (critical for reliability)

The persistence layer has two files — `queue.txt` (the queue) and `progress.txt` (crash
recovery) — both written atomically (tmp + rename) to survive crashes mid-write.

**`queue.txt`** (app-side, `Settings.ch`):
- Header `#cdm-queue-v1` (older rows without the progress fields are still accepted).
- Tab-separated: `url \t id \t dir \t category \t downloaded \t total \t interrupted \t state`.
- Only saved on **clean shutdown** (`save_queue` in `Main.ch` run_gui cleanup).
- DONE items are skipped (nothing to resume).
- `save_queue` uses atomic write: `queue.txt.tmp` → `rename()` → `queue.txt`.
- `restore_queue` inserts items directly (bypasses `add_task_ex_id`) to avoid triggering
  `start_pending` per item. **Caller must call `start_pending` once after both
  `restore_queue` and `restore_progress` complete** so workers don't start before progress
  is applied.
- Restored items preserve their saved state (QUEUED, PAUSED, FAILED).
  Interrupted items become FAILED + `was_interrupted = true`.

**`progress.txt`** (cdmlib-side, `DownloadManager.ch`):
- Header `#cdm-progress-v1`.
- Tab-separated: `id \t downloaded \t total \t interrupted`.
- Written **periodically** (every 30s) by `periodic_save_progress()` from `start_pending()`
  via atomic write (tmp + rename).
- Also written on clean shutdown by `save_queue` for a fresh baseline.
- `restore_progress` overlays onto restored items: takes higher `downloaded_bytes`, sets
  `was_interrupted = true` + `STATE_FAILED` for interrupted items.
- **`dm.progress_file_path`** must be set before `start_pending` is called (set in Main.ch).

**Startup sequence** (Main.ch):
```
dm.progress_file_path = cdm::progress_file()   // must be before start_pending
restore_queue(&mut dm)                          // load items from queue.txt
restore_progress(&mut dm, progress_file())      // overlay crash recovery data
poll_auto_resume(&mut dm)                        // re-queue interrupted items (also starts pending)
start_pending(&mut dm)                          // kick off QUEUED items
```

`restore_progress` leaves interrupted items FAILED + `was_interrupted`; without
`poll_auto_resume` they would sit Failed forever instead of resuming.

**Key design rule:** `restore_queue` does NOT call `start_pending` per item. This is
intentional — workers must not start until all progress is applied, otherwise a download
might start from byte 0 while its saved progress says 50%.

### Retry vs restart (distinct operations)

- **`retry_task(id)`**: re-queues a FAILED/CANCELLED item, **preserving downloaded/total
  bytes** so the worker resumes from disk. Increments `retry_count`. Clears `was_interrupted`.
  Use this for "try again" after a transient error.
- **`restart_task(id)`**: deletes the output file and all `.part` files, resets progress to 0,
  re-queues. Use this for "start completely from scratch".
- **`resume_task(id)`**: for PAUSED/QUEUED items, sets state to QUEUED. For FAILED/CANCELLED
  items, re-queues with preserved progress (same as retry_task but without incrementing
  retry_count).
- **`poll_auto_resume(dm)`**: called at startup, re-queues items with `was_interrupted = true`
  (preserves progress) and optionally FAILED items if `auto_resume_failed` is set.

### Concurrency model (two mutexes, strict ordering)

- **`dm.items_mutex`** (in `DownloadManager`): protects `items` vector and `runtimes` map.
  Never held while calling `join_task()` (would deadlock on worker re-entering
  `start_pending`).
- **`rt.info_mutex`** (in `TaskRuntime`): protects `progress`, pause/cancel flags, segments.
  Worker threads and UI snapshot readers both acquire it.
- **Lock ordering**: `items_mutex` → `info_mutex` (never reverse).
- **`detach_runtime(dm, id)`** acquires+releases `items_mutex` internally. Call it OUTSIDE
  any `items_mutex` hold to avoid nested-lock deadlock. This is why `cancel_task`,
  `retry_task`, and `shutdown` all call `detach_runtime` before taking `items_mutex`.
- **`start_pending` acquires `items_mutex`** while scanning for QUEUED items and creating
  runtimes, then releases it before calling `start_task` (which spawns the thread).
  It is called from `download_entry` (worker thread), `add_task_ex_id`, `resume_task`,
  `cancel_task`, `retry_task`, and `poll_auto_resume`.

### Lessons learned (Chemical / cdm gotchas)

These bit us and cost real debugging time — honor them:

1. **`malloc` + assignment is a heap-corruption bug for structs with a `mutex`/destructor.**
   `var p = malloc(sizeof(T)) as *mut T; *p = T()` constructs a temporary, move/copies it into
   the malloc'd region, then the **temporary's destructor runs** and destroys the embedded
   `mutex` (or runs the dtor) — leaving the heap struct's mutex invalid. A later `mu.lock()`
   in a worker thread then corrupts the heap → `free(): invalid pointer` / `abort()`.
   **Always use `new T()` to construct in place.** (Fixed in `playlist_thread_entry`.)
2. **The test module can only call `public` functions.** A `tests/*.ch` test calling an internal
   `func foo(...)` fails symbol resolution and the build aborts with
   `[lab] error: failure during symbol resolution in the module chemicaldm` — the actual cause
   is an unresolved symbol, NOT the pointer-deref *warnings* (those are tolerated). Make the
   function `public` (as with `parse_playlist_json`).
3. **`TestEnv` error API**: `env.error(msg : *char)` only. There is **no** `error_int`. Build the
   message into a `string` (e.g. `env.error("expected 2 entries")`).
4. **No `==`/`!=` overload for `string`.** Comparing strings with `!=`/`==` fails with
   "expected the value to have primitive type or have operator overloaded". Use
   `s.equals_view(&other)` / `s.equals(&other)` / `s.find(...)`.
5. **Playlist info MUST be parsed with `parse_playlist_json`, not `parse_video_json`.**
   `yt-dlp --dump-json --flat-playlist` emits **NDJSON** (one JSON object per line). The old
   `get_async_info` used `parse_video_json`, which only sees the first line → dialog showed a
   single video's title and "0 videos". `parse_playlist_json` tries NDJSON line-splitting FIRST,
   then falls back to a single object with an `entries` array. `YtPlaylistInfo` carries
   `is_playlist` (set `true` inside the parser) and emits it in `to_json()` so the UI branches
   correctly.
6. **Pointer deref in safe context** (`&mut *dm`, `*(vec.get_ptr(i))`) is only a *warning* in
   `--build` but trips the stricter `--test` symres path in some configs. Prefer keeping such
   expressions valid in both; if unavoidable, wrap in `unsafe { }`.
7. **`if` requires `else`; no bare `if`; no `defer`; every `switch` on a variant needs all cases
   or `default`.** Ternary `? :` is NOT supported — use `if/else`.
8. **`parse_i64_from_view` / `parse_i64`: only a leading `-` is a negative sign.**
   A `-` in the middle of digits stops parsing (e.g. `"12-34"` → `12`, not `-1234`).
   The parser breaks on the first non-digit character after digits start. Always use
   `parse_i64_from_view(string_view::make_view(&local_string))` with the substring stored
   in a named variable (not a temporary) so the view stays valid during the call.
9. **An `edit_item` caller must not hardcode defaults that overwrite existing values.**
   Read the current category from the item first and only override it when the caller
   explicitly provides the field. Hardcoding `0` for category silently reset it on every
   edit. Pattern: read the current value, then merge with incoming values.
10. **`save_queue` and `progress_file` writes MUST be atomic.** Use `fopen(tmp, "wb")` →
    `fwrite` → `fflush` → `fclose` → `rename(tmp, final)`. A crash during a non-atomic
    write corrupts the file, and on next restart `restore_queue` silently parses garbage,
    losing all items. The `.tmp` file must not exist after `rename()` succeeds.
11. **Settings values may contain `:`.** `config.txt` is `key:value`, and the
    value can be a URL, a proxy spec (`socks5://host:port`), an auth header or a
    post-download command. Split the line on the FIRST colon, never the last
    (the last-colon split silently truncated `ytProxy:socks5://x:1` to `1`).
12. **Worker thread `download_entry` must NOT dereference `job.rt` after
    `run_download_task` returns.** The manager may detach+delete the runtime the moment
    the download finishes. Capture `job.rt.manager` before the call and use only that
    pointer afterward.

### Where to change what (cheat sheet)

| Task | File(s) |
|---|---|
| New UI action | `src/ui/CdmApp.ch` (`CMD_*` constant + `handle_command`) + control in `src/ui/CdmViews.ch` |
| New queue operation | `cdmlib/src/DownloadManager.ch` (+ test in `cdmlib/tests/feature_tests.ch`) |
| Engine/download behavior | `cdmlib/src/Engine.ch` (+ integration test) |
| Setting persisted to disk | `src/core/Settings.ch` (struct + writer + loader) → expose in `apply_settings_to_dm`, `settings_json`, UI control in `src/ui/CdmViews.ch`, dialog logic in `src/ui/CdmApp.ch` |
| New category/folder mapping | `src/core/Categories.ch` (+ `validate_category_name` in Validation.ch) |
| Human-readable text | `src/core/Formatters.ch` |
| yt-dlp invocation / progress parsing / ffmpeg merge | `src/core/YtDownloader.ch` (+ `YtInfo.ch` for metadata, `YtTools.ch` for install/status) |
| YouTube playlist (async fan-out, per-item `AsyncDlState`, poll `videos` array, retry/link-refresh, hide child cards) | `src/core/YtAsync.ch` (`g_async_pl`, `playlist_thread_entry`, `do_item_download`, `merge_monitor_entry`, `requeue_item`, `retry_playlist_item`, `playlist_item_output_path`, `poll_async_playlist_download`) + native UI wiring in `src/ui/CdmApp.ch`/`CdmViews.ch` (playlist card / `card_type !== CARD_YT_CHILD` filter) |
| YouTube info parsing (playlist NDJSON vs single video) | `src/core/YtInfo.ch` (`parse_playlist_json` NDJSON-first, `YtPlaylistInfo.is_playlist`) + `get_async_info` playlist dispatch in `src/core/YtAsync.ch` |
