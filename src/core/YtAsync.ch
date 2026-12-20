// ChemicalDM — Async YouTube operations.
//
// All yt-dlp operations run in background threads via process::execute (fork-safe)
// to keep the webview UI responsive. The download flow extracts direct URLs with
// yt-dlp --get-url, feeds them to the segmented downloader, and auto-merges
// separate video+audio streams with ffmpeg.

public namespace cdm {

using std::string;
using std::string_view;
using std::vector;
using std::Result;
using std::Option;
using std::mutex;

    // ---- Async info fetch state ----

    public struct AsyncInfoState {
        var running : bool
        var done : bool
        var error : string
        var result_json : string
        var is_playlist : bool
        var url : string
        var mu : mutex
        var worker_alive : bool

        @constructor func constructor() {
            return AsyncInfoState {
                running = false, done = false,
                error = string(), result_json = string(),
                is_playlist = false, url = string(),
                mu = mutex(), worker_alive = false
            }
        }
    }

    unsafe impl Zeroable for AsyncInfoState { }
    @never_destructed public var g_async_info = zeroed<AsyncInfoState>()

    // ---- Async download state ----

    public struct AsyncDlState {
        var running : bool
        var done : bool
        var error : string
        var progress : double
        var speed : string
        var eta : string
        var status_line : string
        var title : string
        var dm_task_id : string       // video task ID in the DM
        var audio_task_id : string    // audio task ID (when 2 URLs)
        var needs_merge : bool
        var auto_merge : bool
        var delete_separate : bool
        var merge_status : string     // "idle" | "waiting" | "merging" | "merged" | "failed"
        var merge_error : string
        var url : string
        var format : string
        var mode : string
        var audio_format : string
        var min_quality : int
        var max_quality : int
        var retry_count : int
        var max_retries : int
        var output_dir : string
        var dm : *mut DownloadManager
        var mu : mutex
        var container_id : string     // id of the YT_SINGLE DM item that owns this download
        // Lifecycle flags. A cancel only flips `running`; the worker and the
        // merge monitor can still be using the global afterwards, so a new
        // start must refuse while either is alive (otherwise it overwrites the
        // globals under the old worker's feet).
        var cancelled : bool
        var is_playlist_item : bool
        var worker_alive : bool
        var merge_monitor_alive : bool

        @constructor func constructor() {
            return AsyncDlState {
                running = false, done = false,
                error = string(), progress = 0.0,
                speed = string(), eta = string(),
                status_line = string(), title = string(),
                dm_task_id = string(), audio_task_id = string(),
                needs_merge = false, auto_merge = true, delete_separate = true,
                merge_status = string(), merge_error = string(),
                url = string(), format = string(),
                mode = string(), audio_format = string(),
                min_quality = 0, max_quality = 0,
                retry_count = 0, max_retries = 0,
                output_dir = string(),
                dm = null,
                mu = mutex(),
                container_id = string(),
                cancelled = false, is_playlist_item = false,
                worker_alive = false, merge_monitor_alive = false
            }
        }
    }

    unsafe impl Zeroable for AsyncDlState { }
    @never_destructed public var g_async_dl = zeroed<AsyncDlState>()

    // ---- Per-playlist-item state ----
    // Each playlist entry gets its own AsyncDlState so video+audio+merge run
    // independently (and can be retried/link-refreshed) like a single download.
    public struct YtPlItem {
        var index : int
        var entry_url : string       // original YouTube watch URL (used for link refresh)
        var title : string
        var dl : AsyncDlState        // embedded per-item download/merge state
        var retry_count : int
        var max_retries : int

        @constructor func constructor() {
            return YtPlItem {
                index = 0, entry_url = string(), title = string(),
                dl = AsyncDlState(),
                retry_count = 0, max_retries = 0
            }
        }
    }

    // ---- Persisted yt link record (for cross-session link refresh) ----
    public struct YtLinkRecord {
        var video_id : string
        var audio_id : string
        var youtube_url : string
        var format : string
        var mode : string
        var audio_format : string
        var min_q : int
        var max_q : int
        var output_dir : string

        @constructor func constructor() {
            return YtLinkRecord {
                video_id = string(), audio_id = string(), youtube_url = string(),
                format = string(), mode = string(), audio_format = string(),
                min_q = 0, max_q = 0, output_dir = string()
            }
        }
    }

    public var g_yt_links : *mut vector<YtLinkRecord> = null
    // Guards g_yt_links: download threads append records while the UI thread
    // saves/loads/refreshes them. Wrapped in a Zeroable struct so it can live in
    // a @never_destructed global (a bare mutex is not Zeroable).
    public struct YtLinksLock { var m : mutex
        @constructor func constructor() { return YtLinksLock { m : mutex() } }
    }
    unsafe impl Zeroable for YtLinksLock { }
    @never_destructed public var g_yt_links_mu = zeroed<YtLinksLock>()
    public var g_repro_disable_merge : bool = false
    public func set_repro_disable_merge(v : bool) {
      unsafe { g_repro_disable_merge = v 
      }
    }

    public const YT_DEFAULT_MAX_RETRIES : int = 3

    // ---- Async playlist download state ----

    public struct AsyncPlState {
        var running : bool
        var done : bool
        var error : string
        var progress : double
        var speed : string
        var eta : string
        var status_line : string
        var items_done : int
        var items_total : int
        var current_title : string
        var url : string
        var format : string
        var output_dir : string
        var min_quality : int
        var max_quality : int
        var max_retries : int
        var items : *mut vector<*mut YtPlItem>   // stable heap vector of item pointers
        var dm : *mut DownloadManager
        var mu : mutex
        var container_id : string     // id of the PLAYLIST DM item that owns this playlist
        // 0-based positions of the playlist entries to download. Empty = all.
        var selection : vector<int>
        var auto_merge : bool
        var delete_separate : bool
        var mode : string
        var audio_format : string
        // Threads still touching `items`: the playlist worker and the per-item
        // merge monitors. `items` may only be freed when both are at zero.
        var thread_alive : bool
        var monitors_alive : int

        @constructor func constructor() {
            return AsyncPlState {
                running = false, done = false,
                error = string(), progress = 0.0,
                speed = string(), eta = string(),
                status_line = string(), items_done = 0,
                items_total = 0, current_title = string(),
                url = string(), format = string(), output_dir = string(),
                min_quality = 0, max_quality = 0, max_retries = YT_DEFAULT_MAX_RETRIES,
                items = null, dm = null,
                mu = mutex(),
                container_id = string(),
                selection = vector<int>(),
                auto_merge = true,
                delete_separate = true,
                mode = string::make("merged"),
                audio_format = string::make("best"),
                thread_alive = false,
                monitors_alive = 0
            }
        }
    }

    unsafe impl Zeroable for AsyncPlState { }
    @never_destructed public var g_async_pl = zeroed<AsyncPlState>()

    // ---- Quality/format helpers ----

    // yt-dlp protocol filter that EXCLUDES HLS manifests (m3u8). The app's own
    // segmented HTTP engine cannot download HLS playlists (it would save the
    // playlist text as the "video file", which ffmpeg then fails to read). We
    // force progressive / DASH streams that the engine can fetch directly, and
    // that ffmpeg can mux with -c copy.
    public func no_hls_filter() : string {
        return string::make("[protocol!=m3u8][protocol!=m3u8_native][protocol!=http_hls][protocol!=https_hls]")
    }

    public func quality_to_format(height : int) : string {
        var proto = no_hls_filter()
        if(height <= 0) {
            var fmt = string::make("bestvideo[ext=mp4]")
            fmt.append_string(&proto)
            fmt.append_view(string_view::make("+bestaudio[ext=m4a]"))
            fmt.append_string(&proto)
            fmt.append_view(string_view::make("/best[ext=mp4]"))
            fmt.append_string(&proto)
            fmt.append_view(string_view::make("/best"))
            fmt.append_string(&proto)
            return fmt
        }
        var hs = string()
        hs.append_integer(height as bigint)
        var fmt = string::make("bestvideo[height<=")
        fmt.append_string(&hs)
        fmt.append_view(string_view::make("][ext=mp4]"))
        fmt.append_string(&proto)
        fmt.append_view(string_view::make("+bestaudio[ext=m4a]"))
        fmt.append_string(&proto)
        fmt.append_view(string_view::make("/best[height<="))
        fmt.append_string(&hs)
        fmt.append_view(string_view::make("][ext=mp4]"))
        fmt.append_string(&proto)
        fmt.append_view(string_view::make("/best"))
        fmt.append_string(&proto)
        return fmt
    }

    public func resolve_yt_format(ui_format : string_view, min_q : int, max_q : int) : string {
        var is_best = (ui_format.size() == 0u)
        if(!is_best && ui_format.size() == 4u) {
            is_best = (ui_format.at(0) == 'b' && ui_format.at(1) == 'e' && ui_format.at(2) == 's' && ui_format.at(3) == 't')
        }
        if(is_best) {
            if(max_q > 0) { return quality_to_format(max_q) }
            if(min_q > 0) { return quality_to_format(min_q) }
            return quality_to_format(0)
        }
        return ui_format.to_string()
    }

    // ---- Merge/terminal state helpers ----
    //
    // `merge_status` is the cross-thread ticket for one item's video+audio
    // lifecycle. A terminal value means nothing else will touch the item, so
    // the UI may stop polling and the playlist wait loop may count it as done.
    public func yt_merge_terminal(ms : string_view) : bool {
        if(ms.equals_view(string_view::make("merged"))) { return true }
        if(ms.equals_view(string_view::make("failed"))) { return true }
        if(ms.equals_view(string_view::make("skipped"))) { return true }
        if(ms.equals_view(string_view::make("cancelled"))) { return true }
        return false
    }

    // Initial merge status after the DM tasks are queued. `has_audio_task` is
    // false for progressive/single-URL downloads and for a duplicate-skipped
    // audio task; `auto_merge` false means the user wants the separate files.
    // Both cases are terminal: no merge monitor will ever run for them.
    public func yt_merge_status_for_queue(auto_merge : bool, has_audio_task : bool) : string {
        if(!has_audio_task) { return string::make("skipped") }
        if(!auto_merge) { return string::make("skipped") }
        return string::make("waiting")
    }

    // Whether one playlist entry is finished. Items that need a merge wait for
    // the merge monitor's terminal status; items with no merge (single URL,
    // auto-merge off, duplicate audio) finish when their DM task does.
    public func yt_pl_item_terminal(needs_merge : bool, ms : string_view,
                                   vid_state : int, aud_state : int) : bool {
        if(ms.equals_view(string_view::make("merged"))) { return true }
        if(ms.equals_view(string_view::make("failed"))) { return true }
        if(ms.equals_view(string_view::make("cancelled"))) { return true }
        if(needs_merge) { return false }
        // No merge: the DM task state decides. State 0 means "no such task"
        // (duplicate-skip or a not-yet-published id), which is already finished.
        var vid_done = (vid_state == 0 || vid_state == STATE_DONE || vid_state == STATE_FAILED || vid_state == STATE_CANCELLED)
        var aud_done = (aud_state == 0 || aud_state == STATE_DONE || aud_state == STATE_FAILED || aud_state == STATE_CANCELLED)
        return vid_done && aud_done
    }

    // Build the yt-dlp -f expression for one download.
    //
    // mode: "merged" (video+audio), "video_only", "audio_only".
    // format: the selected video format id, or "best"/"" for auto.
    // audio_fmt: the selected audio format id, or "best"/"" for auto.
    public func build_yt_format(user_fmt : string_view, mode : string_view,
                                audio_fmt : string_view, min_q : int, max_q : int) : string {
        var proto = no_hls_filter()
        var is_audio_only = mode.equals_view(string_view::make("audio_only"))
        var is_video_only = mode.equals_view(string_view::make("video_only"))
        var is_best = (user_fmt.size() == 0u)
        if(!is_best && user_fmt.size() == 4u) {
            is_best = (user_fmt.at(0) == 'b' && user_fmt.at(1) == 'e' && user_fmt.at(2) == 's' && user_fmt.at(3) == 't')
        }
        if(is_audio_only) {
            var out = string()
            if(audio_fmt.size() == 0u || audio_fmt.equals_view(string_view::make("best"))) { out.append_view(string_view::make("bestaudio")) }
            else { out.append_view(&audio_fmt) }
            out.append_string(&proto)
            return out
        }
        if(is_video_only) {
            // Never append an audio selector: "video only" must produce one URL.
            var out = string()
            if(is_best) {
                out.append_view(string_view::make("bestvideo[ext=mp4]"))
                out.append_string(&proto)
                out.append_view(string_view::make("/bestvideo"))
                out.append_string(&proto)
            } else {
                out.append_view(&user_fmt)
                out.append_string(&proto)
            }
            return out
        }
        var height = 0
        if(max_q > 0) { height = max_q }
        else if(min_q > 0) { height = min_q }
        var audio_sel = string_view::make("bestaudio[ext=m4a]")
        if(audio_fmt.size() > 0u && !audio_fmt.equals_view(string_view::make("best"))) { audio_sel = audio_fmt }
        var out = string()
        if(is_best) {
            out.append_view(string_view::make("bestvideo[ext=mp4]"))
            if(height > 0) {
                out.append_view(string_view::make("[height<="))
                var hs = string(); hs.append_integer(height as bigint)
                out.append_string(&hs); out.append(']')
            }
            out.append_string(&proto)
            out.append('+'); out.append_view(&audio_sel); out.append_string(&proto)
            out.append_view(string_view::make("/best[ext=mp4]")); out.append_string(&proto)
            out.append_view(string_view::make("/best")); out.append_string(&proto)
        } else {
            out.append_view(&user_fmt); out.append_string(&proto)
            out.append('+'); out.append_view(&audio_sel); out.append_string(&proto)
            out.append_view(string_view::make("/best")); out.append_string(&proto)
        }
        return out
    }

    // Run a yt-dlp/ffmpeg command and capture its output.
    //
    // Uses the `process` library (fork-safe execve in the child: no malloc/getenv
    // after fork) so it is safe to call from a background thread inside the
    // multithreaded WebKitGTK GUI. Raw popen()/fork() here would deadlock the
    // child whenever another thread holds a lock at fork time, leaving the info
    // fetch (or download) stuck forever.
    func run_yt_command(args : vector<string>, want_stderr : bool,
                        out_stdout : *mut string, out_stderr : *mut string, out_exit : *mut int) : bool {
      unsafe {
        var cfg = make_exec_cfg(args)
        if(!want_stderr) { cfg.stderr(process::Stdio.Inherit()) }
        var res = cfg.output()
        if(res is Result.Err) { return false }
        var Ok(pr) = res else unsafe { unreachable }
        *out_stdout = proc_bytes_to_string(pr.stdout_bytes())
        *out_stderr = proc_bytes_to_string(pr.stderr_bytes())
        *out_exit = pr.exit_code()
        return true
    
      }
    }

    // ---- Info fetch ----

    func info_thread_entry(arg : *void) : *void {
        info_thread_body(arg)
        unsafe {
            g_async_info.mu.lock()
            g_async_info.worker_alive = false
            g_async_info.mu.unlock()
        }
        return null
    }

    func info_thread_body(arg : *void) {
      unsafe {
        std::concurrent.sleep_ms(10u)
    g_async_info.mu.lock()
    var is_pl = g_async_info.is_playlist
    var target_url = g_async_info.url.copy()
    g_async_info.mu.unlock()
    var args = vector<string>()
    args.push_back(ytdlp_resolved_path())
    args.push_back(string::make("--dump-json"))
    args.push_back(string::make("--no-warnings"))
    if(is_pl) { args.push_back(string::make("--flat-playlist")) }
    else { args.push_back(string::make("--no-playlist")) }
    args.push_back(target_url)
    var json_out = string()
    var err_out = string()
    var exit_code = 0
    var spawned = run_yt_command(args, true, &raw mut json_out, &raw mut err_out, &raw mut exit_code)
    if(!spawned) {
        g_async_info.mu.lock()
        g_async_info.error = string::make("failed to start yt-dlp")
        g_async_info.done = true; g_async_info.running = false
        g_async_info.mu.unlock(); return
    }
    g_async_info.mu.lock()
    if(exit_code != 0 && json_out.size() == 0u) {
        g_async_info.error = string::make("yt-dlp failed (exit ")
        var ecs = string(); ecs.append_integer(exit_code as bigint)
        g_async_info.error.append_string(&ecs); g_async_info.error.append(')')
        if(err_out.size() > 0u) { g_async_info.error.append(' '); g_async_info.error.append_string(&err_out) }
        g_async_info.done = true; g_async_info.running = false
        g_async_info.mu.unlock(); return
    }
    if(json_out.size() > 0u && json_out.at(0) != '{') {
        g_async_info.error = json_out.copy()
        g_async_info.done = true; g_async_info.running = false
        g_async_info.mu.unlock(); return
    }
    g_async_info.result_json = json_out.copy()
    g_async_info.done = true; g_async_info.running = false
    g_async_info.mu.unlock()
      }
    }

    public func start_async_info(url : string_view) : string {
      unsafe {
        g_async_info.mu.lock()
        if(g_async_info.running || g_async_info.worker_alive) { g_async_info.mu.unlock(); return string::make("info fetch already in progress") }
        g_async_info.running = true; g_async_info.done = false
        g_async_info.worker_alive = true
        g_async_info.error = string(); g_async_info.result_json = string()
        g_async_info.is_playlist = is_youtube_playlist_url(url)
        g_async_info.url = url.to_string()
        g_async_info.mu.unlock()
        std::concurrent.spawn(info_thread_entry, null)
        return string()
    
      }
    }

    public func poll_async_info() : string {
      unsafe {
        g_async_info.mu.lock()
        var running = g_async_info.running; var done = g_async_info.done
        var error = g_async_info.error.copy()
        var is_pl = g_async_info.is_playlist
        g_async_info.mu.unlock()
        var out = string::make("{\"running\":")
        if(running) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"done\":"))
        if(done) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"error\":"))
        out.append_string(&json_string(string_view::make_view(&error)))
        out.append_string(&string::make(",\"is_playlist\":"))
        if(is_pl) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"has_info\":"))
        if(done && error.size() == 0u) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append('}')
        return out
    
      }
    }

    // Retrieve info by parsing the raw yt-dlp JSON into YtVideoInfo,
    // then serializing only the compact fields the UI needs.
    public func get_async_info() : string {
      unsafe {
        g_async_info.mu.lock()
        var raw = g_async_info.result_json.copy()
        var is_pl = g_async_info.is_playlist
        g_async_info.mu.unlock()
        if(raw.size() == 0u) { return string::make("{}") }
        // Parse with the existing JSON parser from YtInfo.ch
        var result = string()
        if(is_pl) {
            var pinfo = parse_playlist_json(std::string_view(raw.data(), raw.size()))
            pinfo.is_playlist = true
            result = pinfo.to_json()
        } else {
            var info = parse_video_json(std::string_view(raw.data(), raw.size()))
            result = info.to_json()
        }
        return result
    
      }
    }

    // Raw yt-dlp JSON captured by the info thread. The native UI parses this
    // with parse_video_json/parse_playlist_json (the same parsers used above)
    // so it can copy only the fields it owns into its model instead of holding
    // a YtVideoInfo/YtPlaylistInfo (which have no copy()).
    public func get_async_info_raw() : string {
      unsafe {
        g_async_info.mu.lock()
        var raw = g_async_info.result_json.copy()
        g_async_info.mu.unlock()
        return raw
    
      }
    }

    public func cancel_async_info() {
      unsafe {
        g_async_info.mu.lock()
        g_async_info.running = false; g_async_info.done = true
        g_async_info.error = string::make("cancelled")
        g_async_info.mu.unlock()
    
      }
    }

    // ---- URL extraction ----

    func extract_urls(url : string_view, format : string_view) : string {
        var args = vector<string>()
        args.push_back(ytdlp_resolved_path())
        args.push_back(string::make("--get-url"))
        args.push_back(string::make("--no-warnings"))
        args.push_back(string::make("--no-playlist"))
        args.push_back(string::make("-f"))
        args.push_back(format.to_string())
    args.push_back(url.to_string())
    var urls = string()
    var err_out = string()
    var exit_code = 0
    if(!run_yt_command(args, false, &raw mut urls, &raw mut err_out, &raw mut exit_code)) { return string() }
    return urls
}

    func trim_view(s : string_view) : string_view {
        var start : usize = 0
        while(start < s.size() && (s.at(start) == ' ' || s.at(start) == '\n' || s.at(start) == '\r' || s.at(start) == '\t')) { start = start + 1u }
        var end = s.size()
        while(end > start && (s.at(end - 1u) == ' ' || s.at(end - 1u) == '\n' || s.at(end - 1u) == '\r' || s.at(end - 1u) == '\t')) { end = end - 1u }
        if(end <= start) { return string_view::make("") }
        return s.subview(start, end)
    }

    func split_urls(raw : string_view) : vector<string> {
        var urls = vector<string>()
        var line_start : usize = 0; var i : usize = 0
        while(i < raw.size()) {
            var c = raw.at(i)
            if(c == '\n' || c == '\r') {
                var trimmed = trim_view(raw.subview(line_start, i))
                if(trimmed.size() > 0u) { urls.push_back(trimmed.to_string()) }
                line_start = i + 1u
                if(c == '\r' && i + 1u < raw.size() && raw.at(i + 1u) == '\n') { i = i + 1u; line_start = line_start + 1u }
            }
            i = i + 1u
        }
        if(line_start < raw.size()) {
            var trimmed = trim_view(raw.subview(line_start, raw.size()))
            if(trimmed.size() > 0u) { urls.push_back(trimmed.to_string()) }
        }
        return urls
    }

    func suggest_yt_filename(title : string_view, ext : string_view) : string {
        if(title.size() > 0u) {
            var fname = title.to_string()
            for(var i = 0u; i < fname.size(); i++) {
                var c = fname.at(i)
                if(c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' || c == '>' || c == '|') { fname.set(i, '_' as char) }
            }
            fname.append('.'); fname.append_view(&ext)
            return fname
        }
        return string::make("video.mp4")
    }

    public func start_async_download(url : string_view, format : string_view,
                                        mode : string_view, audio_fmt : string_view,
                                        min_q : int, max_q : int,
                                        dir : string_view, dm : *mut DownloadManager,
                                        auto_merge : bool, delete_separate : bool,
                                        max_retries : int) : string {
      unsafe {
        g_async_dl.mu.lock()
        if(g_async_dl.running || g_async_dl.worker_alive || g_async_dl.merge_monitor_alive) { g_async_dl.mu.unlock(); return string::make("previous download is still finishing") }
        g_async_dl.running = true; g_async_dl.done = false; g_async_dl.error = string()
        g_async_dl.worker_alive = true; g_async_dl.cancelled = false
        g_async_dl.progress = 0.0; g_async_dl.speed = string(); g_async_dl.eta = string()
        g_async_dl.status_line = string(); g_async_dl.title = string()
        g_async_dl.dm_task_id = string(); g_async_dl.audio_task_id = string()
        g_async_dl.needs_merge = false; g_async_dl.merge_status = string::make("idle")
        g_async_dl.merge_error = string()
        g_async_dl.url = url.to_string()
        g_async_dl.format = format.to_string()
        g_async_dl.mode = mode.to_string()
        g_async_dl.audio_format = audio_fmt.to_string()
        g_async_dl.min_quality = min_q; g_async_dl.max_quality = max_q
        g_async_dl.auto_merge = auto_merge
        g_async_dl.delete_separate = delete_separate
        g_async_dl.is_playlist_item = false
        if(max_retries <= 0) { g_async_dl.max_retries = YT_DEFAULT_MAX_RETRIES } else { g_async_dl.max_retries = max_retries }
        g_async_dl.output_dir = dir.to_string()
        g_async_dl.dm = dm
        g_async_dl.container_id = string()
        // Create the YT_SINGLE container card up front so it shows in the queue.
        if(dm != null) {
            g_async_dl.container_id = create_container_item(&mut *dm, ITEM_TYPE_YT_SINGLE,
                url, dir, url)
        }
        g_async_dl.mu.unlock()
        std::concurrent.spawn(download_thread_entry, null)
        return string()
    
      }
    }


    // Merge separate video+audio files using ffmpeg via process::execute (fork-safe).
    // Writes to a temp file first, then renames to avoid overwriting the input.
    // On failure, `err` is filled with the ffmpeg stderr / a diagnostic message so
    // the UI can surface the real reason (e.g. missing ffmpeg or a codec mismatch).
    func ffmpeg_merge_files(video_path : string_view, audio_path : string_view,
                            output_path : string_view, err : &mut string) : bool {
      unsafe {
        var ffmpeg = ffmpeg_resolved_path()
        if(ffmpeg.size() == 0u || !cdm_path_exists_raw(ffmpeg.data())) {
            err.append_string(&string::make("ffmpeg not found ("))
            err.append_string(&ffmpeg)
            err.append_string(&string::make(") - install ffmpeg to merge"))
            fprintf(stderr, "[CDM-MERGE] %s\n", err.data())
            return false
        }
        // Temp output path: output_path + ".merge_tmp.mp4"
        var tmp_path = output_path.to_string()
        tmp_path.append_view(string_view::make(".merge_tmp.mp4"))
        var args = vector<string>()
        args.push_back(ffmpeg)
        args.push_back(string::make("-i"))
        args.push_back(video_path.to_string())
        args.push_back(string::make("-i"))
        args.push_back(audio_path.to_string())
        // `-strict experimental` lets ffmpeg mux codecs like VP9/Opus into an MP4
        // container (older ffmpeg rejects them without it). Comes before -c copy.
        args.push_back(string::make("-strict"))
        args.push_back(string::make("experimental"))
        args.push_back(string::make("-c"))
        args.push_back(string::make("copy"))
        args.push_back(string::make("-y"))
        args.push_back(tmp_path.copy())
        var cfg = make_exec_cfg(args)
        cfg.stdout(process::Stdio.Inherit())
        var res = cfg.output()
        if(res is Result.Err) {
            err.append_string(&string::make("ffmpeg could not be started"))
            remove(tmp_path.data())
            return false
        }
        var Ok(pr) = res else unsafe { unreachable }
        var exit_code = pr.exit_code()
        if(exit_code != 0) {
            // Capture ffmpeg's own diagnostics so the failure is explainable.
            var sv = string_view::make("")
            var sv_opt = pr.stderr_str()
            if(sv_opt is Option.Some) {
                var Some(svv) = sv_opt else unsafe { unreachable }
                sv = svv.to_view()
            }
            err.append_view(&sv)
            fprintf(stderr, "[CDM-MERGE] ffmpeg exited %d: %s\n", exit_code, sv.data())
            // Clean up temp file on failure.
            remove(tmp_path.data())
            return false
        }
        // Rename temp to final output.
        var rename_res = rename(tmp_path.data(), output_path.data())
        if(rename_res != 0) {
            remove(tmp_path.data())
            err.append_string(&string::make("rename of merged file failed"))
            return false
        }
        return cdm_path_exists_raw(output_path.data())
    
      }
    }

    // ---- Download thread (NON-BLOCKING) ----
    // Extracts URLs, adds to DM, returns immediately.

    // ---- Per-item download (reused by single + playlist) ----
    // Extracts URLs, adds video/audio to DM, starts merge monitor. Returns true
    // if queued. Does NOT set the caller's done/running flags.
    func do_item_download(dl : *mut AsyncDlState) : bool {
      unsafe {
        var dm = dl.dm
        dl.mu.lock()
        var user_fmt = dl.format.copy()
        var dl_mode = dl.mode.copy()
        var audio_fmt = dl.audio_format.copy()
        var min_q = dl.min_quality
        var max_q = dl.max_quality
        var auto_merge = dl.auto_merge
        var cancelled = dl.cancelled
        var target_url = dl.url.copy()
        dl.mu.unlock()
        if(cancelled) { return false }

        var fmt = build_yt_format(string_view::make_view(&user_fmt), string_view::make_view(&dl_mode),
                                 string_view::make_view(&audio_fmt), min_q, max_q)

        dl.mu.lock()
        dl.status_line = string::make("Extracting download URLs...")
        dl.retry_count = 0
        dl.mu.unlock()

        var raw_urls = extract_urls(string_view::make_view(&target_url), string_view::make_view(&fmt))
        var urls = split_urls(string_view::make_view(&raw_urls))

        dl.mu.lock()
        var cancelled_now = dl.cancelled
        dl.mu.unlock()
        if(cancelled_now) { return false }

        if(urls.size() == 0u) {
            dl.mu.lock()
            dl.error = string::make("Failed to extract download URLs from yt-dlp")
            dl.merge_status = string::make("failed")
            dl.mu.unlock()
            return false
        }

        // Remember the resolved format so a later link-refresh reuses the same quality.
        dl.mu.lock()
        dl.format = fmt.copy()
        dl.mu.unlock()

        // Get the video title for filename.
        var title_args = vector<string>()
        title_args.push_back(ytdlp_resolved_path())
        title_args.push_back(string::make("--get-title"))
        title_args.push_back(string::make("--no-warnings"))
        title_args.push_back(string::make("--no-playlist"))
        title_args.push_back(target_url.copy())
        var title_out = string()
        var title_err = string()
        var title_exit = 0
        var video_title = string()
        if(run_yt_command(title_args, false, &raw mut title_out, &raw mut title_err, &raw mut title_exit)) {
            var ti = 0u
            while(ti < title_out.size() && title_out.at(ti) != '\n' && title_out.at(ti) != '\r') { video_title.append(title_out.at(ti)); ti = ti + 1u }
        }
        dl.mu.lock()
        dl.title = video_title.copy()
        dl.mu.unlock()

        if(dm != null) {
            var fname = suggest_yt_filename(string_view::make_view(&video_title), string_view::make("mp4"))
            dl.mu.lock()
            dl.status_line = string::make("Queued in download manager")
            dl.mu.unlock()

            var url0s = urls.get_ptr(0).size()
            var url0d = urls.get_ptr(0).data()
            var id = add_task_ex(&mut *dm, string_view(url0d, url0s),
                                 string_view::make_view(&dl.output_dir),
                                 string_view::make_view(&fname), 0, 0)

            if(id.size() == 0u) {
                // Duplicate-skip: there is no DM task to track, so a merge
                // monitor would wait on a nonexistent id until its timeout.
                dl.mu.lock()
                dl.needs_merge = false
                dl.merge_status = string::make("skipped")
                dl.status_line = string::make("Already exists - skipped")
                dl.mu.unlock()
                return true
            }
            dl.mu.lock()
            dl.dm_task_id = id.copy()
            dl.mu.unlock()
            // Tag as a nested child of its container card.
            set_item_card_type(&mut *dm, string_view::make_view(&id), ITEM_TYPE_YT_CHILD,
                string_view::make_view(&dl.container_id))

            var audio_id = string()
            if(urls.size() >= 2u) {
                var audio_name = string::make("audio_")
                audio_name.append_string(&video_title)
                audio_name.append_view(string_view::make(".m4a"))
                var a_url_d = urls.get_ptr(1).data()
                var a_url_s = urls.get_ptr(1).size()
                audio_id = add_task_ex(&mut *dm, string_view(a_url_d, a_url_s),
                            string_view::make_view(&dl.output_dir),
                            string_view::make_view(&audio_name), 0, 0)
                if(audio_id.size() > 0u) {
                    set_item_card_type(&mut *dm, string_view::make_view(&audio_id), ITEM_TYPE_YT_CHILD,
                        string_view::make_view(&dl.container_id))
                }
            }
            dl.mu.lock()
            dl.audio_task_id = audio_id.copy()
            var has_audio_task = (audio_id.size() > 0u)
            dl.needs_merge = has_audio_task && auto_merge
            dl.merge_status = yt_merge_status_for_queue(auto_merge, has_audio_task)
            if(urls.size() >= 2u && !has_audio_task) { dl.status_line = string::make("Audio already exists - not merging") }
            var was_cancelled = dl.cancelled
            dl.mu.unlock()
            if(was_cancelled) {
                // The cancel landed after the tasks were added but before the
                // ids were published; cancel them here so they do not keep
                // running behind a cancelled dialog.
                cancel_task(&mut *dm, &id)
                if(audio_id.size() > 0u) { cancel_task(&mut *dm, &audio_id) }
                dl.mu.lock(); dl.merge_status = string::make("cancelled"); dl.mu.unlock()
                return false
            }
            record_yt_link(dl)
        }

        dl.mu.lock()
        dl.status_line = string::make("Download started")
        dl.mu.unlock()

        maybe_start_merge_monitor(dl)
        return true
    
      }
    }

    // Single-download thread wrapper (sets the global's done/running flags).
    func download_thread_entry(arg : *void) : *void {
      unsafe {
        std::concurrent.sleep_ms(10u)
        do_item_download(&raw mut g_async_dl)
        g_async_dl.mu.lock()
        g_async_dl.done = true
        g_async_dl.running = false
        g_async_dl.worker_alive = false
        g_async_dl.mu.unlock()
        return null
    
      }
    }


    // Re-queue a failed item with freshly extracted (auto-refreshed) links, using
    // the same quality settings. change_url() resets the task and re-queues it.
    func requeue_item(dl : *mut AsyncDlState) : bool {
      unsafe {
        var dm = dl.dm
        if(dm == null) { return false }
        dl.mu.lock()
        var cancelled = dl.cancelled
        dl.mu.unlock()
        // A user cancel must never be resurrected by the merge monitor.
        if(cancelled) { return false }
        var raw_urls = extract_urls(string_view::make_view(&dl.url), string_view::make_view(&dl.format))
        var urls = split_urls(string_view::make_view(&raw_urls))
        if(urls.size() == 0u) { return false }
        if(dl.dm_task_id.size() > 0u) {
            change_url(&mut *dm, &dl.dm_task_id, string_view(urls.get_ptr(0).data(), urls.get_ptr(0).size()))
        }
        if(urls.size() >= 2u && dl.audio_task_id.size() > 0u) {
            change_url(&mut *dm, &dl.audio_task_id, string_view(urls.get_ptr(1).data(), urls.get_ptr(1).size()))
        }
        dl.mu.lock()
        dl.merge_status = string::make("waiting")
        dl.merge_error = string()
        dl.error = string()
        dl.mu.unlock()
        return true
    
      }
    }

    func parse_int_tsv(s : string_view) : int {
        var v = parse_double_view(s)
        return v as int
    }

    // Persist a mapping from a DM task to its original YouTube URL + settings so
    // links can be refreshed after the app is restarted (media URLs expire).
    func record_yt_link(dl : *mut AsyncDlState) {
      unsafe {
        g_yt_links_mu.m.lock()
        if(g_yt_links == null) {
            g_yt_links = new vector<YtLinkRecord>()
        }
        var rec = YtLinkRecord()
        rec.video_id = dl.dm_task_id.copy()
        rec.audio_id = dl.audio_task_id.copy()
        rec.youtube_url = dl.url.copy()
        rec.format = dl.format.copy()
        rec.mode = dl.mode.copy()
        rec.audio_format = dl.audio_format.copy()
        rec.min_q = dl.min_quality
        rec.max_q = dl.max_quality
        rec.output_dir = dl.output_dir.copy()
        g_yt_links.push_back(rec)
        g_yt_links_mu.m.unlock()
        save_yt_links()
    
      }
    }

    public func yt_links_file() : string {
        var dir = settings_dir()
        var path = dir.copy()
        path.append('/')
        path.append_string(&string::make("yt_links.txt"))
        return path
    }

    public func save_yt_links() {
      unsafe {
        g_yt_links_mu.m.lock()
        if(g_yt_links == null) { g_yt_links_mu.m.unlock(); return }
        var path = yt_links_file()
        // Ensure parent directory exists before writing.
        var last_sep : usize = 0
        for(var i = 0u; i < path.size(); i++) {
            if(path.at(i) == '/') { last_sep = i }
        }
        if(last_sep > 0u) { cdm_mkdir_raw(path.substring(0u, last_sep).data()) }
        // Atomic write: tmp → rename so a crash never corrupts the file.
        var tmp_path = path.copy()
        tmp_path.append_view(string_view::make(".tmp"))
        var f = fopen(tmp_path.data(), "w")
        if(f == null) { g_yt_links_mu.m.unlock(); return }
        for(var i = 0u; i < g_yt_links.size(); i++) {
            var r = g_yt_links.get_ptr(i)
            var line = string()
            line.append_string(&r.video_id)
            line.append('\t'); line.append_string(&r.audio_id)
            line.append('\t'); line.append_string(&r.youtube_url)
            line.append('\t'); line.append_string(&r.format)
            line.append('\t'); line.append_string(&r.mode)
            line.append('\t'); line.append_string(&r.audio_format)
            var mqs = string(); mqs.append_integer(r.min_q as bigint)
            line.append('\t'); line.append_string(&mqs)
            var mxs = string(); mxs.append_integer(r.max_q as bigint)
            line.append('\t'); line.append_string(&mxs)
            line.append('\t'); line.append_string(&r.output_dir)
            line.append('\n')
            fprintf(f, "%s", line.data())
        }
        fclose(f)
        rename(tmp_path.data(), path.data())
        g_yt_links_mu.m.unlock()
    
      }
    }

    // Ensure the persisted-link vector exists and return it. The global is
    // owned by this module; callers outside it (tests) cannot assign to it, so
    // this is the supported way to get a mutable handle. The handle is only
    // safe for single-threaded callers (tests): production code locks
    // g_yt_links_mu around every access.
    public func yt_links_ensure() : *mut vector<YtLinkRecord> {
        unsafe {
            g_yt_links_mu.m.lock()
            if(g_yt_links == null) { g_yt_links = new vector<YtLinkRecord>() }
            var p = g_yt_links
            g_yt_links_mu.m.unlock()
            return p
        }
    }

    public func load_yt_links() {
      unsafe {
        var path = yt_links_file()
        var f = fopen(path.data(), "rb")
        if(f == null) { return }
        g_yt_links_mu.m.lock()
        if(g_yt_links == null) {
            g_yt_links = new vector<YtLinkRecord>()
        }
        g_yt_links.clear()
        var chunk : [8192u]u8
        var content = string()
        while(true) {
            var n = fread(&raw mut chunk[0], 1, 8192u, f)
            if(n == 0u) { break }
            content.append_with_len(&raw mut chunk[0] as *char, n)
        }
        fclose(f)
        // Split into lines, then tab-separated fields.
        var line = string()
        var line_started = false
        for(var i = 0u; i < content.size(); i++) {
            var c = content.at(i)
            if(c == '\n' || c == '\r') {
                if(line_started) {
                    var rec = YtLinkRecord()
                    var parts = vector<string>()
                    var start : usize = 0
                    for(var k = 0u; k <= line.size(); k++) {
                        if(k == line.size() || line.at(k) == '\t') {
                            var lv = string_view::make_view(&line)
                            parts.push_back(string(lv.subview(start, k).data(), lv.subview(start, k).size()))
                            start = k + 1u
                        }
                    }
                    if(parts.size() >= 9u) {
                        rec.video_id = parts.get_ptr(0).copy()
                        rec.audio_id = parts.get_ptr(1).copy()
                        rec.youtube_url = parts.get_ptr(2).copy()
                        rec.format = parts.get_ptr(3).copy()
                        rec.mode = parts.get_ptr(4).copy()
                        rec.audio_format = parts.get_ptr(5).copy()
                        rec.min_q = parse_int_tsv(string_view::make_view(parts.at_ref(6)))
                        rec.max_q = parse_int_tsv(string_view::make_view(parts.at_ref(7)))
                        rec.output_dir = parts.get_ptr(8).copy()
                        g_yt_links.push_back(rec)
                    }
                    line = string()
                    line_started = false
                }
            } else {
                line.append(c)
                line_started = true
            }
        }
        g_yt_links_mu.m.unlock()
    
      }
    }

    // At launch, refresh any incomplete yt tasks whose stored media URL may have
    // expired, so a half-finished download resumes cleanly after a long break.
    public func refresh_stale_yt_links(dm : *mut DownloadManager) {
      unsafe {
        load_yt_links()
        var snap = vector<DownloadItem>()
        snapshot_into(&mut *dm, &mut snap)
        var i : usize = 0u
        while(true) {
            // Copy one record's fields under the lock, then do the network work
            // unlocked: a concurrent record_yt_link may push_back (reallocating
            // the vector), so no pointer may outlive the lock.
            g_yt_links_mu.m.lock()
            if(g_yt_links == null) { g_yt_links_mu.m.unlock(); return }
            if(i >= g_yt_links.size()) { g_yt_links_mu.m.unlock(); return }
            var rp = g_yt_links.get_ptr(i)
            var r_video_id = rp.video_id.copy()
            var r_audio_id = rp.audio_id.copy()
            var r_youtube_url = rp.youtube_url.copy()
            g_yt_links_mu.m.unlock()
            i = i + 1u
            var found = false
            var state = 0
            for(var s = 0u; s < snap.size(); s++) {
                var it = snap.get_ptr(s)
                if(it.id.equals(&r_video_id)) { found = true; state = it.state; break }
            }
            if(!found) { continue }
            if(state == STATE_DONE || state == STATE_DOWNLOADING) { continue }
            var raw_urls = extract_urls(string_view::make_view(&r_youtube_url), string_view::make("bestvideo[ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best"))
            var urls = split_urls(string_view::make_view(&raw_urls))
            if(urls.size() == 0u) { continue }
            if(r_video_id.size() > 0u) {
                change_url(&mut *dm, &r_video_id, string_view(urls.get_ptr(0).data(), urls.get_ptr(0).size()))
            }
            if(urls.size() >= 2u && r_audio_id.size() > 0u) {
                change_url(&mut *dm, &r_audio_id, string_view(urls.get_ptr(1).data(), urls.get_ptr(1).size()))
            }
            fprintf(stderr, "[CDM-LINK] refreshed stale link for %s\n", r_video_id.data())
        }
    
      }
    }

    // ---- Merge monitor thread ----
    // Waits for both video+audio tasks to finish, then merges with ffmpeg. On a
    // download or merge failure it refreshes the (possibly expired) links and
    // retries up to dl.max_retries times before giving up.

    func merge_monitor_entry(arg : *void) : *void {
      unsafe {
        var dl = arg as *mut AsyncDlState
        merge_monitor_body(dl)
        dl.mu.lock()
        dl.merge_monitor_alive = false
        var is_pl = dl.is_playlist_item
        dl.mu.unlock()
        if(is_pl) {
            g_async_pl.mu.lock()
            if(g_async_pl.monitors_alive > 0) { g_async_pl.monitors_alive = g_async_pl.monitors_alive - 1 }
            g_async_pl.mu.unlock()
        }
        return null
    
      }
    }

    func merge_monitor_body(dl : *mut AsyncDlState) {
      unsafe {
        var dm = dl.dm
        if(dm == null) { return }
        var vid_id = string()
        var aud_id = string()
        var vid_dir = string()
        var vid_fname = string()
        var aud_fname = string()
        var title = string()
        var del_separate = false

        dl.mu.lock()
        vid_id = dl.dm_task_id.copy()
        aud_id = dl.audio_task_id.copy()
        vid_dir = dl.output_dir.copy()
        title = dl.title.copy()
        del_separate = dl.delete_separate
        dl.mu.unlock()

        vid_fname = suggest_yt_filename(string_view::make_view(&title), string_view::make("mp4"))
        aud_fname = string::make("audio_")
        aud_fname.append_string(&title)
        aud_fname.append_view(string_view::make(".m4a"))

        var snap = vector<DownloadItem>()
        var attempt = 0
        while(true) {
            var vid_done = false
            var aud_done = false
            var vid_failed = false
            var aud_failed = false
            var vid_cancelled = false
            var aud_cancelled = false
            var wait_loops = 0
            while(!vid_done || !aud_done) {
                std::concurrent.sleep_ms(2000u)
                wait_loops = wait_loops + 1
                // A cancel (dialog or queue row) must stop the monitor instead
                // of being interpreted as a link failure and retried forever.
                dl.mu.lock()
                var cancelled = dl.cancelled
                var is_pl = dl.is_playlist_item
                dl.mu.unlock()
                if(is_pl) {
                    g_async_pl.mu.lock(); var pl_running = g_async_pl.running; g_async_pl.mu.unlock()
                    if(!pl_running) { cancelled = true }
                }
                if(cancelled) {
                    dl.mu.lock()
                    dl.merge_status = string::make("cancelled")
                    dl.status_line = string::make("Cancelled")
                    dl.mu.unlock()
                    fprintf(stderr, "[CDM-MERGE] cancelled vid=%s\n", vid_id.data())
                    return
                }
                if(wait_loops > 3600) {
                    dl.mu.lock()
                    dl.error = string::make("download timeout")
                    dl.merge_status = string::make("failed")
                    dl.merge_error = string::make("download timeout")
                    dl.mu.unlock()
                    fprintf(stderr, "[CDM-MERGE] timeout vid=%s aud=%s\n", vid_id.data(), aud_id.data())
                    return
                }
                snapshot_into(&mut *dm, &mut snap)
                vid_done = false; aud_done = false; vid_failed = false; aud_failed = false
                vid_cancelled = false; aud_cancelled = false
                for(var i = 0u; i < snap.size(); i++) {
                    var it = snap.get_ptr(i)
                    if(vid_id.size() > 0u && it.id.equals(&vid_id)) {
                        if(it.state == STATE_DONE) { vid_done = true }
                        if(it.state == STATE_FAILED) { vid_failed = true }
                        if(it.state == STATE_CANCELLED) { vid_cancelled = true }
                    }
                    if(aud_id.size() > 0u && it.id.equals(&aud_id)) {
                        if(it.state == STATE_DONE) { aud_done = true }
                        if(it.state == STATE_FAILED) { aud_failed = true }
                        if(it.state == STATE_CANCELLED) { aud_cancelled = true }
                    }
                }
                if(vid_cancelled || aud_cancelled) {
                    dl.mu.lock()
                    dl.merge_status = string::make("cancelled")
                    dl.status_line = string::make("Cancelled")
                    dl.mu.unlock()
                    fprintf(stderr, "[CDM-MERGE] task cancelled vid=%s aud=%s\n", vid_id.data(), aud_id.data())
                    return
                }
                if(vid_failed || aud_failed) {
                    if(attempt < dl.max_retries) {
                        attempt = attempt + 1
                        dl.mu.lock()
                        dl.status_line = string::make("Link error - refreshing download URL and retrying...")
                        dl.retry_count = attempt
                        dl.mu.unlock()
                        fprintf(stderr, "[CDM-MERGE] link error, refresh+retry %d/%d vid=%s\n", attempt, dl.max_retries, vid_id.data())
                        var requeued = requeue_item(dl)
                        if(!requeued) {
                            dl.mu.lock()
                            dl.merge_status = string::make("cancelled")
                            dl.status_line = string::make("Cancelled")
                            dl.mu.unlock()
                            return
                        }
                        vid_done = false; aud_done = false; vid_failed = false; aud_failed = false
                    } else {
                        dl.mu.lock()
                        if(vid_failed) { dl.error = string::make("video download failed"); dl.merge_error = string::make("video download failed") }
                        else { dl.error = string::make("audio download failed"); dl.merge_error = string::make("audio download failed") }
                        dl.merge_status = string::make("failed")
                        dl.mu.unlock()
                        fprintf(stderr, "[CDM-MERGE] failed (no retries left) vid=%s aud=%s\n", vid_id.data(), aud_id.data())
                        return
                    }
                } else if(vid_done && !aud_done) {
                    dl.mu.lock(); dl.status_line = string::make("Waiting for audio download..."); dl.mu.unlock()
                } else if(!vid_done && aud_done) {
                    dl.mu.lock(); dl.status_line = string::make("Waiting for video download..."); dl.mu.unlock()
                }
            }

            dl.mu.lock()
            dl.status_line = string::make("Merging video + audio...")
            dl.merge_status = string::make("merging")
            dl.mu.unlock()

            // Use the real on-disk paths from the DM snapshot: duplicate-name
            // resolution may have renamed the files ("Title (1).mp4"), so a
            // title-derived path can point at the wrong file (or nothing).
            var video_path = string()
            video_path.append_string(&vid_dir); video_path.append('/'); video_path.append_string(&vid_fname)
            var audio_path = string()
            audio_path.append_string(&vid_dir); audio_path.append('/'); audio_path.append_string(&aud_fname)
            for(var i = 0u; i < snap.size(); i++) {
                var it = snap.get_ptr(i)
                if(vid_id.size() > 0u && it.id.equals(&vid_id)) { video_path = it.local_path() }
                if(aud_id.size() > 0u && it.id.equals(&aud_id)) { audio_path = it.local_path() }
            }
            var output_path = video_path.copy()

            var merge_err_s = string()
            var merged = ffmpeg_merge_files(string_view::make_view(&video_path), string_view::make_view(&audio_path), string_view::make_view(&output_path), &mut merge_err_s)
            if(merged) {
                dl.mu.lock()
                dl.status_line = string::make("Merged successfully")
                dl.merge_status = string::make("merged")
                dl.mu.unlock()
                fprintf(stderr, "[CDM-MERGE] merge succeeded vid=%s\n", vid_id.data())
                if(del_separate) { remove(audio_path.data()); fprintf(stderr, "[CDM-MERGE] deleted separate audio file\n") }
                return
            }
            if(attempt < dl.max_retries) {
                attempt = attempt + 1
                dl.mu.lock()
                dl.status_line = string::make("Merge failed - refreshing links and retrying...")
                dl.retry_count = attempt
                dl.mu.unlock()
                fprintf(stderr, "[CDM-MERGE] merge failed, refresh+retry %d/%d vid=%s\n", attempt, dl.max_retries, vid_id.data())
                var requeued2 = requeue_item(dl)
                if(!requeued2) {
                    dl.mu.lock()
                    dl.merge_status = string::make("cancelled")
                    dl.status_line = string::make("Cancelled")
                    dl.mu.unlock()
                    return
                }
                continue
            }
            dl.mu.lock()
            dl.status_line = string::make("ffmpeg merge failed")
            dl.error = string::make("ffmpeg merge failed - files kept separately")
            dl.merge_status = string::make("failed")
            if(merge_err_s.size() > 0u) { dl.merge_error = merge_err_s.copy() } else { dl.merge_error = string::make("ffmpeg merge failed") }
            dl.mu.unlock()
            fprintf(stderr, "[CDM-MERGE] merge failed after retries: %s\n", dl.merge_error.data())
            return
        }
    
      }
    }

    // Start merge monitor after adding both video+audio to DM.
    func maybe_start_merge_monitor(dl : *mut AsyncDlState) {
      unsafe {
        dl.mu.lock()
        var needs = dl.needs_merge
        var auto = dl.auto_merge
        var is_pl = dl.is_playlist_item
        var alive = dl.merge_monitor_alive
        if(needs && auto && !g_repro_disable_merge && !alive) {
            // Claim the monitor slot under the same lock that serializes
            // writers, so a UI retry and the playlist thread cannot spawn two
            // monitors for one item.
            dl.merge_monitor_alive = true
            dl.mu.unlock()
            if(is_pl) {
                g_async_pl.mu.lock()
                g_async_pl.monitors_alive = g_async_pl.monitors_alive + 1
                g_async_pl.mu.unlock()
            }
            std::concurrent::spawn(merge_monitor_entry, dl as *void)
        } else {
            if(needs) {
                // No monitor will run (auto-merge off or repro hook): make the
                // state terminal so the UI and playlist loop do not wait forever.
                dl.merge_status = string::make("skipped")
                dl.needs_merge = false
            }
            dl.mu.unlock()
        }
    
      }
    }

    // Poll async download status. Includes merge info so the UI can group items.
    public func poll_async_download() : string {
      unsafe {
        g_async_dl.mu.lock()
        var running = g_async_dl.running
        var done = g_async_dl.done
        var error = g_async_dl.error.copy()
        var progress = g_async_dl.progress
        var speed = g_async_dl.speed.copy()
        var status = g_async_dl.status_line.copy()
        var title = g_async_dl.title.copy()
        var vid_id = g_async_dl.dm_task_id.copy()
        var aud_id = g_async_dl.audio_task_id.copy()
        var merge_st = g_async_dl.merge_status.copy()
        var merge_err = g_async_dl.merge_error.copy()
        var needs_merge = g_async_dl.needs_merge
        var container_id = g_async_dl.container_id.copy()
        var dm = g_async_dl.dm
        g_async_dl.mu.unlock()

        // Derive progress from the DM snapshot (the engine owns byte counts;
        // the yt layer never sees them). Video/audio average, like the playlist
        // card. Persisted back so every poll caller sees the same value.
        if(dm != null && (vid_id.size() > 0u || aud_id.size() > 0u)) {
            var snap = vector<DownloadItem>()
            snapshot_into(&mut *dm, &mut snap)
            var vstate = 0
            var astate = 0
            var vpct = pl_task_percent(&snap, string_view::make_view(&vid_id), &raw mut vstate)
            var apct = pl_task_percent(&snap, string_view::make_view(&aud_id), &raw mut astate)
            if(aud_id.size() > 0u) { progress = (vpct + apct) / 2.0 } else { progress = vpct }
            g_async_dl.mu.lock()
            g_async_dl.progress = progress
            g_async_dl.mu.unlock()
        }

        var out = string::make("{\"running\":")
        if(running) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"done\":"))
        if(done) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"error\":"))
        out.append_string(&json_string(string_view::make_view(&error)))
        out.append_string(&string::make(",\"progress\":"))
        var ps = string(); ps.append_double(progress, 1); out.append_string(&ps)
        out.append_string(&string::make(",\"speed\":"))
        out.append_string(&json_string(string_view::make_view(&speed)))
        out.append_string(&string::make(",\"status\":"))
        out.append_string(&json_string(string_view::make_view(&status)))
        out.append_string(&string::make(",\"title\":"))
        out.append_string(&json_string(string_view::make_view(&title)))
        out.append_string(&string::make(",\"video_task_id\":"))
        out.append_string(&json_string(string_view::make_view(&vid_id)))
        out.append_string(&string::make(",\"audio_task_id\":"))
        out.append_string(&json_string(string_view::make_view(&aud_id)))
        out.append_string(&string::make(",\"merge_status\":"))
        out.append_string(&json_string(string_view::make_view(&merge_st)))
        out.append_string(&string::make(",\"merge_error\":"))
        out.append_string(&json_string(string_view::make_view(&merge_err)))
        out.append_string(&string::make(",\"needs_merge\":"))
        if(needs_merge) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"container_id\":"))
        out.append_string(&json_string(string_view::make_view(&container_id)))
        out.append('}')

        // Drive the YT_SINGLE container card's lifecycle + progress.
        var cstate = STATE_DOWNLOADING
        if(done && merge_st.equals_view(string_view::make("merged"))) { cstate = STATE_DONE }
        else if(done && merge_st.equals_view(string_view::make("failed"))) { cstate = STATE_FAILED }
        else if(done && merge_st.equals_view(string_view::make("skipped"))) { cstate = STATE_DONE }
        else if(error.size() > 0u) { cstate = STATE_FAILED }
        else if(done) { cstate = STATE_DONE }
        if(container_id.size() > 0u && dm != null) {
            var total = 100i64
            var down = (progress as i64)
            if(down < 0) { down = 0 } if(down > 100) { down = 100 }
            set_item_state_progress(&mut *dm, string_view::make_view(&container_id), cstate, down, total)
        }
        return out
    
      }
    }

    public func cancel_async_download() {
      unsafe {
        g_async_dl.mu.lock()
        g_async_dl.running = false; g_async_dl.done = true
        g_async_dl.cancelled = true
        g_async_dl.error = string::make("cancelled")
        var dm = g_async_dl.dm
        var vid_id = g_async_dl.dm_task_id.copy()
        var aud_id = g_async_dl.audio_task_id.copy()
        g_async_dl.mu.unlock()
        // Actually cancel the DM tasks so they stop downloading.
        if(dm != null) {
            if(vid_id.size() > 0u) { cancel_task(&mut *dm, &vid_id) }
            if(aud_id.size() > 0u) { cancel_task(&mut *dm, &aud_id) }
        }
    
      }
    }

    // TEMP DEBUG REPRO accessors.
    public func async_download_done() : bool {
      unsafe { return g_async_dl.done 
      }
    }
    public func async_playlist_done() : bool {
      unsafe { return g_async_pl.done 
      }
    }
    public func async_dl_for_test(url : string_view, dir : string_view, dm : *mut DownloadManager) : *mut AsyncDlState {
      unsafe {
        g_async_dl.mu.lock()
        g_async_dl.running = true; g_async_dl.done = false; g_async_dl.error = string()
        g_async_dl.url = url.to_string()
        g_async_dl.format = string::make("best")
        g_async_dl.mode = string::make("video_and_audio")
        g_async_dl.output_dir = dir.to_string()
        g_async_dl.dm = dm
        g_async_dl.container_id = create_container_item(&mut *dm, ITEM_TYPE_YT_SINGLE, url, dir, url)
        g_async_dl.mu.unlock()
        return &raw mut g_async_dl
    
      }
    }

    // ---- Playlist download ----

    func pl_push_item(it : *mut YtPlItem) {
      unsafe {
        g_async_pl.mu.lock()
        if(g_async_pl.items == null) {
            g_async_pl.items = new vector<*mut YtPlItem>()
        }
        g_async_pl.items.push_back(it)
        g_async_pl.mu.unlock()
    
      }
    }

    func playlist_thread_entry(arg : *void) : *void {
      unsafe {
        var r = playlist_thread_body(arg)
        g_async_pl.mu.lock()
        g_async_pl.thread_alive = false
        g_async_pl.mu.unlock()
        return r
      }
    }

    func playlist_thread_body(arg : *void) : *void {
      unsafe {
        std::concurrent.sleep_ms(10u)
        var dm = g_async_pl.dm
        var fmt = resolve_yt_format(string_view::make_view(&g_async_pl.format), g_async_pl.min_quality, g_async_pl.max_quality)
        g_async_pl.mu.lock()
        var pl_mode = g_async_pl.mode.copy()
        var pl_audio = g_async_pl.audio_format.copy()
        g_async_pl.mu.unlock()

        // Extract playlist entries.
        var args = vector<string>()
        args.push_back(ytdlp_resolved_path())
        args.push_back(string::make("--flat-playlist"))
        args.push_back(string::make("--print"))
        args.push_back(string::make("%(url)s|||%(title)s|||%(duration)s"))
        args.push_back(string::make("--no-warnings"))
        args.push_back(g_async_pl.url.copy())
        var entries_raw = string()
        var pl_err = string()
        var pl_exit = 0
        var spawned = run_yt_command(args, false, &raw mut entries_raw, &raw mut pl_err, &raw mut pl_exit)
        if(!spawned) {
            g_async_pl.mu.lock()
            g_async_pl.error = string::make("failed to start yt-dlp")
            g_async_pl.done = true; g_async_pl.running = false
            g_async_pl.mu.unlock(); return null
        }

        var entries = vector<string>()
        var line_start : usize = 0; var k : usize = 0
        while(k < entries_raw.size()) {
            if(entries_raw.at(k) == '\n') {
                var trimmed = trim_view(string_view::make_view(&entries_raw).subview(line_start, k))
                if(trimmed.size() > 0u) { entries.push_back(trimmed.to_string()) }
                line_start = k + 1u
            }
            k = k + 1u
        }
        if(line_start < entries_raw.size()) {
            var trimmed = trim_view(string_view::make_view(&entries_raw).subview(line_start, entries_raw.size()))
            if(trimmed.size() > 0u) { entries.push_back(trimmed.to_string()) }
        }

        if(entries.size() == 0u) {
            g_async_pl.mu.lock()
            g_async_pl.error = string::make("no playlist entries found")
            g_async_pl.done = true; g_async_pl.running = false
            g_async_pl.mu.unlock(); return null
        }

        // Apply the dialog's per-entry selection. Empty selection = all.
        var chosen = vector<string>()
        var chosen_idx = vector<int>()
        var selection_size = g_async_pl.selection.size()
        for(var idx = 0u; idx < entries.size(); idx++) {
            var take = (selection_size == 0u)
            if(!take) {
                for(var s = 0u; s < g_async_pl.selection.size(); s++) {
                    if(g_async_pl.selection.at(s) == (idx as int)) { take = true; break }
                }
            }
            if(take) {
                chosen.push_back(entries.get_ptr(idx).copy())
                chosen_idx.push_back(idx as int)
            }
        }
        if(chosen.size() == 0u) {
            g_async_pl.mu.lock()
            g_async_pl.error = string::make("no playlist entries selected")
            g_async_pl.done = true; g_async_pl.running = false
            g_async_pl.mu.unlock(); return null
        }

        g_async_pl.mu.lock()
        g_async_pl.items_total = chosen.size() as int
        g_async_pl.items_done = 0
        g_async_pl.mu.unlock()

        var total_entries = chosen.size() as int
        for(var ci = 0u; ci < chosen.size(); ci++) {
            var idx = chosen_idx.at(ci) as u32
            g_async_pl.mu.lock()
            var cancelled = !g_async_pl.running
            g_async_pl.mu.unlock()
            if(cancelled) { break }

            var entry_d = chosen.get_ptr(ci).data()
            var entry_s = chosen.get_ptr(ci).size()
            var entry_v = string_view(entry_d, entry_s)
            var sep = string_view::make("|||")
            var sep_idx = entry_v.find_or_npos(&sep)
            var entry_url : string_view
            var entry_title : string_view
            if(sep_idx != std::NPOS) {
                entry_url = entry_v.subview(0, sep_idx)
                var rest = entry_v.subview(sep_idx + 3u, entry_s)
                var sep2_idx = rest.find_or_npos(&sep)
                if(sep2_idx != std::NPOS) { entry_title = rest.subview(0, sep2_idx) } else { entry_title = rest }
            } else {
                entry_url = entry_v
                entry_title = string_view::make("")
            }

            g_async_pl.mu.lock()
            g_async_pl.current_title = entry_title.to_string()
            g_async_pl.status_line = string::make("Queuing: ")
            g_async_pl.status_line.append_view(&entry_title)
            g_async_pl.mu.unlock()

            // Allocate a per-item record (heap; lives in g_async_pl.items).
            // Use `new` (not malloc + assignment) so the embedded mutex is
            // constructed in place and not destroyed by a temporary's dtor.
            var item = new YtPlItem()
            item.index = idx as int
            item.entry_url = entry_url.to_string()
            item.title = entry_title.to_string()
            item.max_retries = g_async_pl.max_retries
            item.dl.dm = dm
            item.dl.url = item.entry_url.copy()
            item.dl.format = g_async_pl.format.copy()
            item.dl.mode = pl_mode.copy()
            item.dl.audio_format = pl_audio.copy()
            item.dl.min_quality = g_async_pl.min_quality
            item.dl.max_quality = g_async_pl.max_quality
            item.dl.output_dir = g_async_pl.output_dir.copy()
            item.dl.auto_merge = g_async_pl.auto_merge
            item.dl.delete_separate = g_async_pl.delete_separate
            item.dl.is_playlist_item = true
            item.dl.cancelled = false
            item.dl.needs_merge = false
            item.dl.retry_count = 0
            item.dl.max_retries = g_async_pl.max_retries
            item.dl.container_id = g_async_pl.container_id.copy()
            pl_push_item(item)

            // Start this item's download + merge monitor. Blocks only on the
            // yt-dlp URL extraction; the actual download+merge run via the DM
            // and the per-item merge monitor thread.
            var ok = do_item_download(&raw mut item.dl)
            if(!ok) {
                item.dl.mu.lock()
                if(!item.dl.cancelled) { item.dl.merge_status = string::make("failed") }
                item.dl.mu.unlock()
                fprintf(stderr, "[CDM-PL] item %d failed to extract: %s\n", idx as int, item.title.data())
            }
            g_async_pl.mu.lock()
            g_async_pl.items_done = g_async_pl.items_done + 1
            g_async_pl.mu.unlock()
        }

        // Monitor until every item is terminal or the user cancels.
        var finished = false
        while(!finished) {
            std::concurrent.sleep_ms(1000u)
            g_async_pl.mu.lock()
            var pl_running = g_async_pl.running
            var items = vector<*mut YtPlItem>()
            if(g_async_pl.items != null) {
                for(var ii = 0u; ii < g_async_pl.items.size(); ii++) {
                    items.push_back(*(g_async_pl.items.get_ptr(ii)))
                }
            }
            g_async_pl.mu.unlock()
            if(!pl_running) { break }
            finished = true
            var done_count = 0
            var snap = vector<DownloadItem>()
            if(dm != null) { snapshot_into(&mut *dm, &mut snap) }
            for(var i = 0u; i < items.size(); i++) {
                var it = *(items.get_ptr(i))
                it.dl.mu.lock()
                var ms = it.dl.merge_status.copy()
                var needs = it.dl.needs_merge
                var vid = it.dl.dm_task_id.copy()
                var aud = it.dl.audio_task_id.copy()
                it.dl.mu.unlock()
                var vs = 0; var as_ = 0
                var vp = pl_task_percent(&snap, string_view::make_view(&vid), &raw mut vs)
                var ap = pl_task_percent(&snap, string_view::make_view(&aud), &raw mut as_)
                if(aud.size() == 0u) { as_ = STATE_DONE }
                if(yt_pl_item_terminal(needs, ms.to_view(), vs, as_)) {
                    done_count = done_count + 1
                } else {
                    finished = false
                }
            }
            g_async_pl.mu.lock()
            g_async_pl.items_done = done_count
            if(total_entries > 0) {
                g_async_pl.progress = (done_count as double) * 100.0 / (total_entries as double)
            } else {
                g_async_pl.progress = 100.0
            }
            g_async_pl.mu.unlock()
        }
        g_async_pl.mu.lock()
        g_async_pl.done = true; g_async_pl.running = false
        if(g_async_pl.error.size() == 0u && g_async_pl.progress < 100.0) { g_async_pl.progress = 100.0 }
        g_async_pl.mu.unlock()
        return null
    
      }
    }

    public func start_async_playlist_download(url : string_view, format : string_view,
                                              mode : string_view, audio_fmt : string_view,
                                              dir : string_view, min_quality : int,
                                              max_quality : int, max_retries : int,
                                              dm : *mut DownloadManager,
                                              auto_merge : bool, delete_separate : bool,
                                              selected_indices : &vector<int>) : string {
      unsafe {
        g_async_pl.mu.lock()
        if(g_async_pl.running || g_async_pl.thread_alive || g_async_pl.monitors_alive > 0) { g_async_pl.mu.unlock(); return string::make("previous playlist download is still finishing") }
        // All threads that could hold item pointers are gone: safe to free the
        // previous run's items (this used to be a straight leak).
        if(g_async_pl.items != null) {
            for(var fi = 0u; fi < g_async_pl.items.size(); fi++) {
                var fp = *(g_async_pl.items.get_ptr(fi))
                delete fp
            }
            delete g_async_pl.items
            g_async_pl.items = null
        }
        g_async_pl.monitors_alive = 0
        g_async_pl.thread_alive = true
        g_async_pl.running = true; g_async_pl.done = false; g_async_pl.error = string()
        g_async_pl.progress = 0.0; g_async_pl.speed = string(); g_async_pl.eta = string()
        g_async_pl.status_line = string(); g_async_pl.items_done = 0; g_async_pl.items_total = 0
        g_async_pl.current_title = string()
        g_async_pl.url = url.to_string()
        g_async_pl.format = format.to_string()
        g_async_pl.mode = mode.to_string()
        g_async_pl.audio_format = audio_fmt.to_string()
        g_async_pl.output_dir = dir.to_string()
        g_async_pl.min_quality = min_quality; g_async_pl.max_quality = max_quality
        if(max_retries <= 0) { g_async_pl.max_retries = YT_DEFAULT_MAX_RETRIES } else { g_async_pl.max_retries = max_retries }
        g_async_pl.dm = dm
        g_async_pl.container_id = string()
        g_async_pl.selection = vector<int>()
        for(var si = 0u; si < selected_indices.size(); si++) {
            g_async_pl.selection.push_back(selected_indices.at(si))
        }
        g_async_pl.auto_merge = auto_merge
        g_async_pl.delete_separate = delete_separate
        // Create the PLAYLIST container card up front so it shows in the queue.
        if(dm != null) {
            g_async_pl.container_id = create_container_item(&mut *dm, ITEM_TYPE_PLAYLIST,
                url, dir, url)
        }
        g_async_pl.mu.unlock()
        std::concurrent.spawn(playlist_thread_entry, null)
        return string()
    
      }
    }

    // Retry a single playlist item by index: refresh its (possibly expired) links
    // with the same quality settings, re-queue the DM tasks, and restart the merge
    // monitor. Returns "" on success or an error message.
    public func retry_playlist_item(index : int) : string {
      unsafe {
        var items = vector<*mut YtPlItem>()
        g_async_pl.mu.lock()
        var dm = g_async_pl.dm
        if(g_async_pl.items != null) {
            for(var ii = 0u; ii < g_async_pl.items.size(); ii++) {
                items.push_back(*(g_async_pl.items.get_ptr(ii)))
            }
        }
        g_async_pl.mu.unlock()
        var found : *mut YtPlItem = null
        for(var i = 0u; i < items.size(); i++) {
            var it = *(items.get_ptr(i))
            if(it.index == index) { found = it; break }
        }
        if(found == null) { return string::make("playlist item not found") }
        if(dm == null) { return string::make("download manager unavailable") }
        // Reset merge state and re-queue with refreshed links.
        found.dl.mu.lock()
        found.dl.cancelled = false
        found.dl.merge_status = string::make("waiting")
        found.dl.merge_error = string()
        found.dl.error = string()
        found.dl.mu.unlock()
        var ok = requeue_item(&raw mut found.dl)
        if(!ok) { return string::make("failed to refresh download URLs") }
        maybe_start_merge_monitor(&raw mut found.dl)
        return string()
    
      }
    }

    // Open the merged file for a finished playlist item (best-effort path string).
    public func playlist_item_output_path(index : int) : string {
      unsafe {
        var items = vector<*mut YtPlItem>()
        g_async_pl.mu.lock()
        if(g_async_pl.items != null) {
            for(var ii = 0u; ii < g_async_pl.items.size(); ii++) {
                items.push_back(*(g_async_pl.items.get_ptr(ii)))
            }
        }
        g_async_pl.mu.unlock()
        for(var i = 0u; i < items.size(); i++) {
            var it = *(items.get_ptr(i))
            if(it.index != index) { continue }
            it.dl.mu.lock()
            var title = it.dl.title.copy()
            if(title.size() == 0u) { title = it.title.copy() }
            var od = it.dl.output_dir.copy()
            it.dl.mu.unlock()
            var p = string()
            p.append_string(&od)
            p.append('/')
            p.append_string(&suggest_yt_filename(string_view::make_view(&title), string_view::make("mp4")))
            return p
        }
        return string()
    
      }
    }

    // Compute a 0..100 combined progress for one DM task id from a snapshot.
    func pl_task_percent(snap : &vector<DownloadItem>, id : string_view, out_state : *mut int) : double {
      unsafe {
        if(id.size() == 0u) { *out_state = 0; return 0.0 }
        for(var s = 0u; s < snap.size(); s++) {
            var si = snap.get_ptr(s)
            if(si.id.equals_view(&id)) {
                *out_state = si.state
                if(si.state == STATE_DONE || si.state == STATE_FAILED || si.state == STATE_CANCELLED) { return 100.0 }
                if(si.total_bytes > 0) {
                    return (si.downloaded_bytes as double) * 100.0 / (si.total_bytes as double)
                }
                return 0.0
            }
        }
        *out_state = 0
        return 0.0
    
      }
    }

    public func poll_async_playlist_download() : string {
      unsafe {
        g_async_pl.mu.lock()
        var running = g_async_pl.running; var done = g_async_pl.done
        var error = g_async_pl.error.copy(); var progress = g_async_pl.progress
        var items_done = g_async_pl.items_done; var items_total = g_async_pl.items_total
        var current_title = g_async_pl.current_title.copy(); var status = g_async_pl.status_line.copy()
        var container_id = g_async_pl.container_id.copy()
        var items = vector<*mut YtPlItem>()
        if(g_async_pl.items != null) {
            for(var ii = 0u; ii < g_async_pl.items.size(); ii++) {
                items.push_back(*(g_async_pl.items.get_ptr(ii)))
            }
        }
        var dm = g_async_pl.dm
        g_async_pl.mu.unlock()

        var snap = vector<DownloadItem>()
        if(dm != null) { snapshot_into(&mut *dm, &mut snap) }

        var out = string::make("{\"running\":")
        if(running) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"done\":"))
        if(done) { out.append_string(&string::make("true")) } else { out.append_string(&string::make("false")) }
        out.append_string(&string::make(",\"error\":"))
        out.append_string(&json_string(string_view::make_view(&error)))
        out.append_string(&string::make(",\"progress\":"))
        var ps = string(); ps.append_double(progress, 1); out.append_string(&ps)
        out.append_string(&string::make(",\"items_done\":"))
        var ds = string(); ds.append_integer(items_done as bigint); out.append_string(&ds)
        out.append_string(&string::make(",\"items_total\":"))
        var ts = string(); ts.append_integer(items_total as bigint); out.append_string(&ts)
        out.append_string(&string::make(",\"current_title\":"))
        out.append_string(&json_string(string_view::make_view(&current_title)))
        out.append_string(&string::make(",\"status\":"))
        out.append_string(&json_string(string_view::make_view(&status)))
        out.append_string(&string::make(",\"videos\":["))
        if(items.size() > 0u) {
            for(var i = 0u; i < items.size(); i++) {
                var it = *(items.get_ptr(i))
                it.dl.mu.lock()
                var title = it.dl.title.copy()
                if(title.size() == 0u) { title = it.title.copy() }
                var vid_id = it.dl.dm_task_id.copy()
                var aud_id = it.dl.audio_task_id.copy()
                var merge_st = it.dl.merge_status.copy()
                var merge_err = it.dl.merge_error.copy()
                var rc = it.dl.retry_count
                var mstatus = it.dl.status_line.copy()
                var od = it.dl.output_dir.copy()
                it.dl.mu.unlock()

                var vid_state = 0; var aud_state = 0
                var vid_pct = pl_task_percent(&snap, string_view::make_view(&vid_id), &raw mut vid_state)
                var aud_pct = pl_task_percent(&snap, string_view::make_view(&aud_id), &raw mut aud_state)

                var combined = 0.0
                var state_str = string::make("queued")
                if(merge_st.equals_view(string_view::make("merged"))) {
                    state_str = string::make("done"); combined = 100.0
                } else if(merge_st.equals_view(string_view::make("failed"))) {
                    state_str = string::make("failed"); combined = 100.0
                } else if(merge_st.equals_view(string_view::make("cancelled"))) {
                    state_str = string::make("failed"); combined = 100.0
                } else if(merge_st.equals_view(string_view::make("skipped"))) {
                    // No merge will happen (single URL, auto-merge off or
                    // duplicate audio): done when the DM tasks are done.
                    if(vid_state == STATE_DONE && (aud_id.size() == 0u || aud_state == STATE_DONE)) {
                        state_str = string::make("done"); combined = 100.0
                    } else if(vid_state == STATE_DOWNLOADING || aud_state == STATE_DOWNLOADING) {
                        state_str = string::make("downloading")
                        if(aud_id.size() > 0u) { combined = (vid_pct + aud_pct) / 2.0 } else { combined = vid_pct }
                    } else {
                        state_str = string::make("queued")
                        if(aud_id.size() > 0u) { combined = (vid_pct + aud_pct) / 2.0 } else { combined = vid_pct }
                    }
                } else if(merge_st.equals_view(string_view::make("merging"))) {
                    state_str = string::make("merging")
                    if(aud_id.size() > 0u) { combined = (vid_pct + aud_pct) / 2.0 } else { combined = vid_pct }
                } else {
                    if(vid_id.size() == 0u) {
                        state_str = string::make("queued")
                    } else if(vid_state == STATE_DOWNLOADING || aud_state == STATE_DOWNLOADING) {
                        state_str = string::make("downloading")
                        if(aud_id.size() > 0u) { combined = (vid_pct + aud_pct) / 2.0 } else { combined = vid_pct }
                    } else if(vid_state == STATE_DONE && (aud_id.size() == 0u || aud_state == STATE_DONE)) {
                        state_str = string::make("merging"); combined = 100.0
                    } else {
                        state_str = string::make("queued")
                        if(aud_id.size() > 0u) { combined = (vid_pct + aud_pct) / 2.0 } else { combined = vid_pct }
                    }
                }

                var out_path = string()
                out_path.append_string(&od)
                out_path.append('/')
                out_path.append_string(&suggest_yt_filename(string_view::make_view(&title), string_view::make("mp4")))

                if(i > 0u) { out.append(',') }
                out.append('{')
                out.append_string(&string::make("\"index\":"))
                var is = string(); is.append_integer(it.index as bigint); out.append_string(&is)
                out.append_string(&string::make(",\"title\":"))
                out.append_string(&json_string(string_view::make_view(&title)))
                out.append_string(&string::make(",\"state\":"))
                out.append_string(&json_string(string_view::make_view(&state_str)))
                out.append_string(&string::make(",\"progress\":"))
                var cps = string(); cps.append_double(combined, 1); out.append_string(&cps)
                out.append_string(&string::make(",\"video_task_id\":"))
                out.append_string(&json_string(string_view::make_view(&vid_id)))
                out.append_string(&string::make(",\"audio_task_id\":"))
                out.append_string(&json_string(string_view::make_view(&aud_id)))
                out.append_string(&string::make(",\"merge_status\":"))
                out.append_string(&json_string(string_view::make_view(&merge_st)))
                out.append_string(&string::make(",\"merge_error\":"))
                out.append_string(&json_string(string_view::make_view(&merge_err)))
                out.append_string(&string::make(",\"status\":"))
                out.append_string(&json_string(string_view::make_view(&mstatus)))
                out.append_string(&string::make(",\"retry_count\":"))
                var rcs = string(); rcs.append_integer(rc as bigint); out.append_string(&rcs)
                out.append_string(&string::make(",\"output_path\":"))
                out.append_string(&json_string(string_view::make_view(&out_path)))
                out.append('}')
            }
        }
        out.append(']')
        out.append_string(&string::make(",\"container_id\":"))
        out.append_string(&json_string(string_view::make_view(&container_id)))

        // Drive the PLAYLIST container card's lifecycle + progress.
        var cstate = STATE_DOWNLOADING
        if(done) { cstate = STATE_DONE }
        else if(error.size() > 0u) { cstate = STATE_FAILED }
        if(container_id.size() > 0u && dm != null) {
            var total = items_total as i64
            var down = items_done as i64
            set_item_state_progress(&mut *dm, string_view::make_view(&container_id), cstate, down, total)
        }
        out.append('}'); return out
    
      }
    }

    public func cancel_async_playlist_download() {
      unsafe {
        g_async_pl.mu.lock()
        g_async_pl.running = false; g_async_pl.done = true
        g_async_pl.error = string::make("cancelled")
        var dm = g_async_pl.dm
        var items = vector<*mut YtPlItem>()
        if(g_async_pl.items != null) {
            for(var ii = 0u; ii < g_async_pl.items.size(); ii++) {
                items.push_back(*(g_async_pl.items.get_ptr(ii)))
            }
        }
        g_async_pl.mu.unlock()
        // Cancel all individual playlist item DM tasks. Mark each item
        // cancelled first so its merge monitor cannot requeue it.
        if(dm != null) {
            for(var i = 0u; i < items.size(); i++) {
                var it = *(items.get_ptr(i))
                it.dl.mu.lock()
                it.dl.cancelled = true
                var vid_id = it.dl.dm_task_id.copy()
                var aud_id = it.dl.audio_task_id.copy()
                it.dl.mu.unlock()
                if(vid_id.size() > 0u) { cancel_task(&mut *dm, &vid_id) }
                if(aud_id.size() > 0u) { cancel_task(&mut *dm, &aud_id) }
            }
        }
    
      }
    }

} // end namespace cdm
