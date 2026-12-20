// ChemicalDM — yt-dlp and ffmpeg tool management.
//
// Handles automatic downloading of yt-dlp and ffmpeg binaries from their
// official releases, version checking, and path resolution. Both tools
// are optional: yt-dlp enables YouTube/video downloads, ffmpeg enables
// merging separate video+audio streams.

public namespace cdm {

using std::string;
using std::string_view;
using std::Result;
using std::Option;
using std::vector;

    // ---- Tool status ----

    public enum ToolStatus {
        NotInstalled = 0,
        Installed = 1,
        Downloading = 2,
        Error = 3
    }

    // Note: ToolInfo has strings, so returning it by value triggers
    // TCC's compound-expression double-free. Callers must use
    // check_tools_status_json() or call primitives directly instead.
    public struct ToolInfo {
        var name : string
        var status : ToolStatus
        var version : string
        var path : string
        var error : string
        var download_progress : double    // 0.0 - 1.0
        var download_bytes : i64
        var download_total : i64

        @constructor func constructor(n : string) {
            return ToolInfo {
                name = n,
                status = ToolStatus.NotInstalled,
                version = string(),
                path = string(),
                error = string(),
                download_progress = 0.0,
                download_bytes = 0,
                download_total = 0
            }
        }

        public func is_available(&self) : bool {
            return self.status == ToolStatus.Installed
        }

        public func to_json(&self) : string {
            var out = string::make("{\"name\":")
            out.append_string(&json_string(string_view::make_view(&self.name)))
            out.append_string(&string::make(",\"status\":\""))
            var status_name = string()
            if(self.status == ToolStatus.Installed) { status_name = string::make("installed") }
            else if(self.status == ToolStatus.Downloading) { status_name = string::make("downloading") }
            else if(self.status == ToolStatus.Error) { status_name = string::make("error") }
            else { status_name = string::make("not_installed") }
            out.append_string(&status_name)
            out.append_string(&string::make("\",\"version\":\""))
            out.append_string(&json_string(string_view::make_view(&self.version)))
            out.append_string(&string::make("\",\"path\":\""))
            out.append_string(&json_string(string_view::make_view(&self.path)))
            out.append_string(&string::make("\",\"error\":\""))
            out.append_string(&json_string(string_view::make_view(&self.error)))
            out.append_string(&string::make("\",\"progress\":"))
            var pstr = string()
            pstr.append_double(self.download_progress * 100.0, 1)
            out.append_string(&pstr)
            out.append('}')
            return out
        }
    }

    // ---- Tool paths and directories ----

    // Base directory for tool binaries. Uses $CDM_TOOLS_DIR if set,
    // otherwise falls back to $HOME/.chemicaldm/tools/.
    func tools_dir() : string {
        var env_opt = std::get_env(string_view::make("CDM_TOOLS_DIR"))
        if(env_opt is Option.Some) {
            var Some(dir) = env_opt else unsafe { unreachable }
            return dir.copy()
        }
        var home = string()
        var home_opt = std::get_env(string_view::make("HOME"))
        if(home_opt is Option.Some) {
            var Some(h) = home_opt else unsafe { unreachable }
            home = h.copy()
        } else {
            home = string::make(".")
        }
        home.append_view(string_view::make("/.chemicaldm/tools"))
        return home
    }

    // Ensure the tools directory exists.
    func ensure_tools_dir() {
        var dir = tools_dir()
        cdm_mkdir_raw(dir.data())
    }

    // ---- yt-dlp ----

    public comptime const YTDLP_LINUX_URL : *char = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp"
    public comptime const YTDLP_MACOS_URL : *char = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos"
    public comptime const YTDLP_WIN_URL : *char = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe"

    func ytdlp_binary_name() : string {
        if(def.windows) {
            return string::make("yt-dlp.exe")
        }
        return string::make("yt-dlp")
    }

    // Get the full path to the bundled yt-dlp binary (inside tools dir).
    public func ytdlp_path() : string {
        var dir = tools_dir()
        var name = ytdlp_binary_name()
        var path = dir.copy()
        path.append('/')
        path.append_string(&name)
        return path
    }

    // Build a Command for a single command + args. The first element is the
    // program (argv[0]); the rest become arguments. stdout/stderr are captured
    // by Command's default piped stdio, matching the old ProcessConfig.
    public func make_exec_cfg(args_ : vector<string>) : process::Command {
        var first = string::make("")
        if(args_.size() > 0u) { first = args_.at_ref(0).copy() }
        var cfg = process::Command.new(std::str::make_string(&first))
        var i = 1u
        while(i < args_.size()) {
            cfg.arg(std::str::make_string(args_.at_ref(i)))
            i = i + 1u
        }
        return cfg
    }

    // Raw-path filesystem helpers. Paths in cdm are NUL-terminated *char
    // strings, so these keep the original semantics while confining the
    // raw-pointer boundary to one place.
    func cdm_path_exists_raw(p : *char) : bool {
        return unsafe(fs::raw::exists(p))
    }

    func cdm_mkdir_raw(p : *char) : bool {
        var r = unsafe(fs::raw::create_dir_all(p))
        return r is Result.Ok
    }

    // Convert captured process bytes into a string, byte for byte.
    func proc_bytes_to_string(b : [u8]) : string {
        var out = string()
        out.append_with_len(b.data() as *char, b.size())
        return out
    }

    // Check if a binary exists at a given directory path.
    // Builds the full path without using vector<string>.get(i).copy()
    // to avoid the TCC compound-expression double-free bug where get()
    // returns a bitwise copy sharing heap pointers with the vector element,
    // and the temp cleanup frees the shared data, leaving the vector with
    // dangling pointers.
    func check_path(dir : string_view, name : string_view) : bool {
        var p = string()
        p.append_view(&dir)
        p.append_view(&name)
        return cdm_path_exists_raw(p.data())
    }

    // Check each directory in a vector of string_views for `name`.
    // string_view elements are value types (pointer+length, no heap), so using
    // .get(i) here is safe (no TCC compound-expression double-free).
    func find_binary_in_dirs(dirs : &vector<string_view>, name : string_view) : bool {
        for(var i = 0u; i < dirs.size(); i++) {
            var d = dirs.at(i)
            if(d.empty()) { continue }
            var full = string()
            full.append_view(&d)
            full.append('/')
            full.append_view(&name)
            if(cdm_path_exists_raw(full.data())) { return true }
        }
        return false
    }

    // Scan the $PATH environment variable for `name`. $PATH is the canonical
    // source of truth for "where is this installed binary", so scanning it
    // makes detection robust to installs that land in any PATH directory
    // (conda envs, /opt/homebrew/bin, custom ~/bin, /snap/bin, …) instead of
    // only the handful of hardcoded locations.
    func check_path_env(name : string_view) : bool {
        var path_opt = std::get_env(string_view::make("PATH"))
        if(path_opt is Option.None) { return false }
        var Some(p) = path_opt else unsafe { unreachable }
        comptime if(def.windows) {
            var dirs = p.split(';')
            return find_binary_in_dirs(&dirs, name)
        } else {
            var dirs = p.split(':')
            return find_binary_in_dirs(&dirs, name)
        }
    }

    // Check if a binary exists on common system paths.
    // This avoids process::execute() which can deadlock when fork() is called
    // from a multi-threaded process (e.g. WebKitGTK webview).
    // NOTE: Does NOT use vector<string>.get(i).copy() — that pattern triggers
    // a TCC compound-expression double-free.
    func find_binary(name : string_view) : bool {
        // Check /usr/bin/
        if(check_path(string_view::make("/usr/bin/"), name)) { return true }
        // Check /usr/local/bin/
        if(check_path(string_view::make("/usr/local/bin/"), name)) { return true }
        // Check /usr/bin/local/
        if(check_path(string_view::make("/usr/bin/local/"), name)) { return true }
        // Check ~/.local/bin/
        var home_opt = std::get_env(string_view::make("HOME"))
        if(home_opt is Option.Some) {
            var Some(home) = home_opt else unsafe { unreachable }
            var local_bin = home.copy()
            local_bin.append_view(string_view::make("/.local/bin/"))
            if(check_path(string_view::make_view(&local_bin), name)) { return true }
        } else {}
        // Check a couple of well-known macOS/homebrew + snap locations.
        comptime if(def.macos) {
            if(check_path(string_view::make("/opt/homebrew/bin/"), name)) { return true }
        } else {}
        if(check_path(string_view::make("/snap/bin/"), name)) { return true }
        // Check $CDM_TOOLS_DIR
        var tools = tools_dir()
        if(check_path(string_view::make_view(&tools), name)) { return true }
        // Finally, scan $PATH — the canonical source of truth for installed binaries.
        if(check_path_env(name)) { return true }
        return false
    }

    // Check if yt-dlp is available (bundled binary exists and is executable,
    // or system yt-dlp is on PATH).
    public func ytdlp_is_available() : bool {
        // Check bundled binary first.
        var bundled = ytdlp_path()
        if(cdm_path_exists_raw(bundled.data())) {
            return true
        }
        // Check common filesystem paths (avoids fork() in multi-threaded context).
        return find_binary(string_view::make("yt-dlp"))
    }

    // Get the yt-dlp version string (empty if not available).
    public func ytdlp_version() : string {
        var path = ytdlp_path()
        var args = vector<string>()
        if(cdm_path_exists_raw(path.data())) {
            args.push_back(path.copy())
        } else {
            args.push_back(string::make("yt-dlp"))
        }
        args.push_back(string::make("--version"))
        var cfg = make_exec_cfg(args)
        var res = cfg.output()
        if(res is Result.Err) {
            return string()
        }
        var Ok(pr) = res else unsafe { unreachable }
        if(!pr.success()) { return string() }
        // stdout contains the version on the first line.
        var out = string()
        var stdout_bytes = pr.stdout_bytes()
        for(var i = 0u; i < stdout_bytes.size(); i++) {
            var c = unsafe(stdout_bytes.data()[i])
            if(c == '\n' as u8 || c == '\r' as u8) { break }
            out.append(c as char)
        }
        return out
    }

    // Find the full path to an installed binary: bundled tools dir first, then
    // common system directories, then $PATH. Falls back to the bare command name
    // (e.g. "yt-dlp") when nothing is found, so callers can still rely on the OS
    // to resolve it at execution time. Returning the concrete path (instead of
    // always the bare name) makes the Tools tab report the real location and
    // lets yt-dlp/ffmpeg be executed without depending on $PATH at exec time.
    func find_binary_path(name : string_view) : string {
        // Bundled tools dir first.
        var bundled = tools_dir()
        bundled.append('/')
        bundled.append_view(&name)
        if(cdm_path_exists_raw(bundled.data())) {
            return bundled
        }
        // Common system directories.
        if(check_path(string_view::make("/usr/bin/"), name)) {
            var p = string::make("/usr/bin/")
            p.append_view(&name)
            return p
        }
        if(check_path(string_view::make("/usr/local/bin/"), name)) {
            var p = string::make("/usr/local/bin/")
            p.append_view(&name)
            return p
        }
        if(check_path(string_view::make("/usr/bin/local/"), name)) {
            var p = string::make("/usr/bin/local/")
            p.append_view(&name)
            return p
        }
        var home_opt = std::get_env(string_view::make("HOME"))
        if(home_opt is Option.Some) {
            var Some(home) = home_opt else unsafe { unreachable }
            var lb = home.copy()
            lb.append_view(string_view::make("/.local/bin/"))
            if(check_path(string_view::make_view(&lb), name)) {
                lb.append_view(&name)
                return lb
            }
        } else {}
        comptime if(def.macos) {
            if(check_path(string_view::make("/opt/homebrew/bin/"), name)) {
                var p = string::make("/opt/homebrew/bin/")
                p.append_view(&name)
                return p
            }
        } else {}
        if(check_path(string_view::make("/snap/bin/"), name)) {
            var p = string::make("/snap/bin/")
            p.append_view(&name)
            return p
        }
        // $PATH scan.
        var path_opt = std::get_env(string_view::make("PATH"))
        if(path_opt is Option.Some) {
            var Some(pp) = path_opt else unsafe { unreachable }
            comptime if(def.windows) {
                var dirs = pp.split(';')
                for(var i = 0u; i < dirs.size(); i++) {
                    var d = string_view::make_view(dirs.at_ref(i))
                    if(d.empty()) { continue }
                    var full = string()
                    full.append_view(&d)
                    full.append('/')
                    full.append_view(&name)
                    if(cdm_path_exists_raw(full.data())) { return full }
                }
            } else {
                var dirs = pp.split(':')
                for(var i = 0u; i < dirs.size(); i++) {
                    var d = string_view::make_view(dirs.at_ref(i))
                    if(d.empty()) { continue }
                    var full = string()
                    full.append_view(&d)
                    full.append('/')
                    full.append_view(&name)
                    if(cdm_path_exists_raw(full.data())) { return full }
                }
            }
        } else {}
        // Fall back to the bare command name.
        var bare = string()
        bare.append_view(&name)
        return bare
    }

    // Get the resolved path to use for yt-dlp execution.
    public func ytdlp_resolved_path() : string {
        return find_binary_path(string_view::make("yt-dlp"))
    }

    // Get the full ToolInfo for yt-dlp.
    // WARNING: Returns by value — may trigger TCC compound-expression double-free.
    // Prefer check_tools_status_json() or calling primitives directly.
    public func ytdlp_tool_info() : ToolInfo {
        var info = ToolInfo(string::make("yt-dlp"))
        info.path = ytdlp_resolved_path()
        if(ytdlp_is_available()) {
            info.status = ToolStatus.Installed
            info.version = ytdlp_version()
        }
        return info
    }

    // ---- Tool download via DownloadManager ----
    // Uses the app's own segmented downloader instead of curl.
    // Task IDs are stored in fixed-size char buffers (no string constructors at module level).

    public var g_tool_dl_progress : double = 0.0
    public var g_tool_dl_status : int = 0  // 0=idle, 1=downloading(yt-dlp), 2=downloading(ffmpeg), 10=done, 11=error
    public var g_tool_dl_task_id = zeroed<[128]char>()
    public var g_tool_dl_task_id_len : int = 0

    public func tool_download_in_progress() : bool {
      unsafe {
        return g_tool_dl_status == 1 || g_tool_dl_status == 2
    
      }
    }

    // Remove any stale "name (N)" duplicate artifacts left by installs that ran
    // before the canonical-name (overwrite) policy was in place. The tools dir
    // only ever holds our two tool binaries, so removing "yt-dlp (1)" /
    // "ffmpeg (2)" etc. is safe and prevents a confusing leftover sitting next
    // to the canonical file.
    func clear_stale_tool_duplicates(base_name : string_view) {
      unsafe {
        var n = 1
        while(n < 100) {
            var cand = string()
            cand.append_view(&base_name)
            cand.append_view(string_view::make(" ("))
            var ns = string()
            ns.append_integer(n as bigint)
            cand.append_string(&ns)
            cand.append(')')
            var with_part = cand.copy()
            with_part.append_view(string_view::make(".part"))
            if(!cdm_path_exists_raw(cand.data()) && !cdm_path_exists_raw(with_part.data())) { break }
            remove(cand.data())
            remove(with_part.data())
            n = n + 1
        }
    
      }
    }

    // Ensure a tool binary at the given path is executable (Unix). A file placed
    // in the tools dir without the +x bit (e.g. a manually downloaded yt-dlp
    // script) would be detected as "present" but fail to run; chmod'ing it here
    // keeps it usable. Idempotent and fork-free (no deadlock risk).
    func ensure_tool_executable(path : string_view) {
        comptime if(!def.windows) {
            if(cdm_path_exists_raw(path.data())) {
                unsafe { fs::raw::set_permissions(path.data(), 0o755) }
            }
        }
    }

    // Store a task ID string into the fixed-size global buffer.
    func store_task_id(id : &string) {
        var len = id.size()
        if(len > 127u) { len = 127u }
        unsafe {
            for(var i = 0u; i < len; i++) {
                g_tool_dl_task_id[i] = id.at(i) as char
            }
            g_tool_dl_task_id[len] = '\0' as char
            g_tool_dl_task_id_len = len as int
        }
    }

    func get_task_id() : string {
      unsafe {
        if(g_tool_dl_task_id_len <= 0) { return string() }
        return unsafe(string(g_tool_dl_task_id, g_tool_dl_task_id_len as usize))
    
      }
    }

    // Start downloading yt-dlp via the DownloadManager. Returns error or empty on success.
    //
    // Test hook: setting CDM_TOOL_URL_OVERRIDE redirects the download to a
    // local server so the install flow can be exercised hermetically.
    // Remove any stale canonical binary / partial so the install lands exactly
    // at `tools_dir()/<name>` (never `name (N)`). A renamed binary would leave
    // ytdlp_path()/ffmpeg_path() pointing at a missing file and the app would
    // report "not installed" even though the tool is on disk.
    func clear_existing_tool_file(path : string_view) {
      unsafe {
        var p = string()
        p.append_view(&path)
        remove(p.data())
        p.append_view(string_view::make(".part"))
        remove(p.data())
    
      }
    }

    public func ytdlp_download_async(dm : &mut DownloadManager) : string {
      unsafe {
        if(tool_download_in_progress()) { return string::make("download already in progress") }
        ensure_tools_dir()
        g_tool_dl_status = 1
        g_tool_dl_progress = 0.0

        var url : string_view
        var fname : string_view
        var override_opt = std::get_env(string_view::make("CDM_TOOL_URL_OVERRIDE"))
        if(override_opt is Option.Some) {
            var Some(tu) = override_opt else unsafe { unreachable }
            url = string_view::make_view(&tu)
            fname = string_view::make("yt-dlp")
        } else if(def.windows) {
            url = string_view::make_no_len(YTDLP_WIN_URL)
            fname = string_view::make("yt-dlp.exe")
        } else if(def.macos) {
            url = string_view::make_no_len(YTDLP_MACOS_URL)
            fname = string_view::make("yt-dlp")
        } else {
            url = string_view::make_no_len(YTDLP_LINUX_URL)
            fname = string_view::make("yt-dlp")
        }
        var tdir = tools_dir()
        var canon_path = tdir.copy()
        canon_path.append('/')
        canon_path.append_view(&fname)
        clear_existing_tool_file(string_view::make_view(&canon_path))
        clear_stale_tool_duplicates(string_view::make_view(&canon_path))
        // Force the canonical name: overwrite any existing file instead of
        // letting the duplicate-name policy rename the completed binary.
        var prev_da = dm.duplicate_action
        dm.duplicate_action = 1
        var id = add_task_ex(dm, url, string_view::make_view(&tdir), fname, 100, 0)
        dm.duplicate_action = prev_da
        if(id.size() == 0u) {
            g_tool_dl_status = 0
            return string::make("failed to queue download")
        }
        store_task_id(&id)
        return string()
    
      }
    }

    // Start downloading ffmpeg via the DownloadManager. Returns error or empty on success.
    public func ffmpeg_download_async(dm : &mut DownloadManager) : string {
      unsafe {
        if(tool_download_in_progress()) { return string::make("download already in progress") }
        ensure_tools_dir()
        g_tool_dl_status = 2
        g_tool_dl_progress = 0.0

        var url : string_view
        var fname : string_view
        if(def.windows) {
            url = string_view::make_no_len(FFMPEG_WIN_URL)
            fname = string_view::make("ffmpeg.exe")
        } else if(def.macos) {
            url = string_view::make_no_len(FFMPEG_MACOS_URL)
            fname = string_view::make("ffmpeg")
        } else {
            url = string_view::make_no_len(FFMPEG_LINUX_URL)
            fname = string_view::make("ffmpeg")
        }
        var tdir = tools_dir()
        var canon_path = tdir.copy()
        canon_path.append('/')
        canon_path.append_view(&fname)
        clear_existing_tool_file(string_view::make_view(&canon_path))
        clear_stale_tool_duplicates(string_view::make_view(&canon_path))
        // Force the canonical name: overwrite any existing file instead of
        // letting the duplicate-name policy rename the completed binary.
        var prev_da = dm.duplicate_action
        dm.duplicate_action = 1
        var id = add_task_ex(dm, url, string_view::make_view(&tdir), fname, 100, 0)
        dm.duplicate_action = prev_da
        if(id.size() == 0u) {
            g_tool_dl_status = 0
            return string::make("failed to queue download")
        }
        store_task_id(&id)
        return string()
    
      }
    }

    // Download yt-dlp binary. This blocks until complete. Returns an error
    // message on failure, empty string on success.
    public func ytdlp_download() : string {
      unsafe {
        ensure_tools_dir()
        var url = string::make_no_len(YTDLP_LINUX_URL)
        if(def.macos) {
            url = string::make_no_len(YTDLP_MACOS_URL)
        }
        if(def.windows) {
            url = string::make_no_len(YTDLP_WIN_URL)
        }
        var target = ytdlp_path()

        // Use curl to download the binary.
        var curl_args = vector<string>()
        curl_args.push_back(string::make("curl"))
        curl_args.push_back(string::make("-L"))
        curl_args.push_back(string::make("-o"))
        curl_args.push_back(target.copy())
        curl_args.push_back(string::make("--fail"))
        curl_args.push_back(string::make("--silent"))
        curl_args.push_back(string::make("--show-error"))
        curl_args.push_back(url.copy())
        var cfg = make_exec_cfg(curl_args)
        var res = cfg.output()
        if(res is Result.Err) {
            var Err(e) = res else unsafe { unreachable }
            return e.message()
        }
        var Ok(pr) = res else unsafe { unreachable }
        if(!pr.success()) {
            var err_out = string()
            var stderr_bytes = pr.stderr_bytes()
            for(var i = 0u; i < stderr_bytes.size(); i++) {
                err_out.append(unsafe(stderr_bytes.data()[i]) as char)
            }
            return err_out
        }

        // Make executable on Unix.
        if(!def.windows) {
            unsafe { fs::raw::set_permissions(target.data(), 0o755) }
        }

        // Verify the downloaded binary works.
        var ver = ytdlp_version()
        if(ver.empty()) {
            return string::make("downloaded binary is not functional")
        }
        return string()
    
      }
    }

    // ---- ffmpeg ----

    public comptime const FFMPEG_LINUX_URL : *char = "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.0/ffmpeg-linux-x64"
    public comptime const FFMPEG_MACOS_URL : *char = "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.0/ffmpeg-darwin-x64"
    public comptime const FFMPEG_WIN_URL : *char = "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.0/ffmpeg-win32-x64"

    func ffmpeg_binary_name() : string {
        if(def.windows) {
            return string::make("ffmpeg.exe")
        }
        return string::make("ffmpeg")
    }

    // Get the full path to the bundled ffmpeg binary.
    public func ffmpeg_path() : string {
        var dir = tools_dir()
        var name = ffmpeg_binary_name()
        var path = dir.copy()
        path.append('/')
        path.append_string(&name)
        return path
    }

    // Check if ffmpeg is available (bundled or system).
    public func ffmpeg_is_available() : bool {
        var bundled = ffmpeg_path()
        if(cdm_path_exists_raw(bundled.data())) {
            return true
        }
        // Check common filesystem paths (avoids fork() in multi-threaded context).
        return find_binary(string_view::make("ffmpeg"))
    }

    // Get the ffmpeg version string.
    public func ffmpeg_version() : string {
        var path = ffmpeg_path()
        var args = vector<string>()
        if(cdm_path_exists_raw(path.data())) {
            args.push_back(path.copy())
        } else {
            args.push_back(string::make("ffmpeg"))
        }
        args.push_back(string::make("-version"))
        var cfg = make_exec_cfg(args)
        var res = cfg.output()
        if(res is Result.Err) {
            return string()
        }
        var Ok(pr) = res else unsafe { unreachable }
        if(!pr.success()) { return string() }
        // First line: "ffmpeg version 6.0 Copyright ..."
        var out = string()
        var started_version = false
        var stdout_bytes = pr.stdout_bytes()
        for(var i = 0u; i < stdout_bytes.size(); i++) {
            var c = unsafe(stdout_bytes.data()[i]) as char
            if(c == '\n' || c == '\r') { break }
            // Extract "version X.Y" prefix.
            if(!started_version) {
                // Skip "ffmpeg version "
                var sub = string()
                var j = i
                while(j < stdout_bytes.size() && j < i + 20u) {
                    sub.append(unsafe(stdout_bytes.data()[j]) as char)
                    j = j + 1u
                }
                var sv = string_view::make_view(&sub)
                var idx = sv.find_or_npos(string_view::make("version "))
                if(idx != std::NPOS) {
                    started_version = true
                    // Skip past "version "
                    i = i + idx + 7u
                    continue
                }
                // If no "version" found on this line, just take the whole line.
                out.append(c)
            } else {
                if(c == ' ') { break }
                out.append(c)
            }
        }
        return out
    }

    // Get the resolved path for ffmpeg execution.
    public func ffmpeg_resolved_path() : string {
        return find_binary_path(string_view::make("ffmpeg"))
    }

    // Get the full ToolInfo for ffmpeg.
    // WARNING: Returns by value — may trigger TCC compound-expression double-free.
    // Prefer check_tools_status_json() or calling primitives directly.
    public func ffmpeg_tool_info() : ToolInfo {
        var info = ToolInfo(string::make("ffmpeg"))
        info.path = ffmpeg_resolved_path()
        if(ffmpeg_is_available()) {
            info.status = ToolStatus.Installed
            info.version = ffmpeg_version()
        }
        return info
    }

    // Download ffmpeg binary. Returns error message on success.
    public func ffmpeg_download() : string {
      unsafe {
        ensure_tools_dir()
        var url = string::make_no_len(FFMPEG_LINUX_URL)
        if(def.macos) {
            url = string::make_no_len(FFMPEG_MACOS_URL)
        }
        if(def.windows) {
            url = string::make_no_len(FFMPEG_WIN_URL)
        }
        var target = ffmpeg_path()

        var curl_args = vector<string>()
        curl_args.push_back(string::make("curl"))
        curl_args.push_back(string::make("-L"))
        curl_args.push_back(string::make("-o"))
        curl_args.push_back(target.copy())
        curl_args.push_back(string::make("--fail"))
        curl_args.push_back(string::make("--silent"))
        curl_args.push_back(string::make("--show-error"))
        curl_args.push_back(url.copy())
        var cfg = make_exec_cfg(curl_args)
        var res = cfg.output()
        if(res is Result.Err) {
            var Err(e) = res else unsafe { unreachable }
            return e.message()
        }
        var Ok(pr) = res else unsafe { unreachable }
        if(!pr.success()) {
            var err_out = string()
            var stderr_bytes = pr.stderr_bytes()
            for(var i = 0u; i < stderr_bytes.size(); i++) {
                err_out.append(unsafe(stderr_bytes.data()[i]) as char)
            }
            return err_out
        }

        // Make executable.
        if(!def.windows) {
            unsafe { fs::raw::set_permissions(target.data(), 0o755) }
        }

        var ver = ffmpeg_version()
        if(ver.empty()) {
            return string::make("downloaded binary is not functional")
        }
        return string()
    
      }
    }

    // ---- Combined status ----

    public struct ToolsStatus {
        var yt_info : ToolInfo
        var ff_info : ToolInfo

        @constructor func constructor() {
            return ToolsStatus {
                yt_info = ToolInfo(string::make("yt-dlp")),
                ff_info = ToolInfo(string::make("ffmpeg"))
            }
        }

        public func both_available(&self) : bool {
            return self.yt_info.is_available() && self.ff_info.is_available()
        }

        public func yt_dlp_available(&self) : bool {
            return self.yt_info.is_available()
        }

        public func to_json(&self) : string {
            var out = string::make("{\"yt_dlp\":")
            out.append_string(&self.yt_info.to_json())
            out.append_string(&string::make(",\"ffmpeg\":"))
            out.append_string(&self.ff_info.to_json())
            out.append_string(&string::make(",\"both_ready\":"))
            if(self.both_available()) {
                out.append_string(&string::make("true"))
            } else {
                out.append_string(&string::make("false"))
            }
            out.append('}')
            return out
        }
    }

    // Build a ToolInfo JSON object string from individual fields.
    // Avoids returning ToolInfo by value (TCC double-free issue).
    func tool_info_json(name : string_view, available : bool, ver : string_view, path_ : string_view) : string {
        var out = string::make("{\"name\":")
        out.append_string(&json_string(name))
        out.append_string(&string::make(",\"status\":\""))
        if(available) {
            out.append_string(&string::make("installed"))
        } else {
            out.append_string(&string::make("not_installed"))
        }
        out.append_string(&string::make("\",\"version\":\""))
        out.append_string(&json_string(ver))
        out.append_string(&string::make("\",\"path\":\""))
        out.append_string(&json_string(path_))
        out.append_string(&string::make("\",\"error\":\"\",\"progress\":0}"))
        return out
    }

    // Check status of both tools.
    // Polls the DownloadManager snapshot for active tool downloads,
    // reports progress, and cleans up completed downloads.
    public func check_tools_status_json(dm : &mut DownloadManager) : string {
      unsafe {
        // A tool binary already on disk (e.g. placed manually or by a prior
        // install) may lack the executable bit, in which case it is "present"
        // but cannot actually run. Ensure the bundled binaries are executable
        // so availability reflects what the app can really use.
        ensure_tool_executable(string_view::make_view(&ytdlp_path()))
        ensure_tool_executable(string_view::make_view(&ffmpeg_path()))
        var yt_avail = ytdlp_is_available()
        var ff_avail = ffmpeg_is_available()
        var yt_ver = string()
        var ff_ver = string()
        var yt_p = ytdlp_resolved_path()
        var ff_p = ffmpeg_resolved_path()
        // NOTE: We intentionally skip ytdlp_version()/ffmpeg_version() here.
        // Those call process::execute() which blocks the UI thread and can
        // deadlock in WebKitGTK (fork in multi-threaded process). Version
        // strings are empty — the UI shows "installed" without a version.

        var dl_active = tool_download_in_progress()
        var dl_is_yt = (g_tool_dl_status == 1)
        var dl_is_ff = (g_tool_dl_status == 2)

        fprintf(stderr, "[CDM-POLL] dl_active=%d dl_is_yt=%d dl_is_ff=%d status=%d tid_len=%d\n", dl_active, dl_is_yt, dl_is_ff, g_tool_dl_status, g_tool_dl_task_id_len)

        // Poll the DownloadManager snapshot for tool download progress.
        var dl_pct = 0.0
        var dl_done = (g_tool_dl_status == 10)
        var dl_err = (g_tool_dl_status == 11)
        var dl_error_msg = string()
        if(dl_active) {
            var tid = get_task_id()
            fprintf(stderr, "[CDM-POLL] looking for task in snapshot\n")
            if(tid.size() > 0u) {
                var snap = vector<DownloadItem>()
                snapshot_into(dm, &mut snap)
                fprintf(stderr, "[CDM-POLL] snapshot has items\n")
                for(var i = 0u; i < snap.size(); i++) {
                    var it = snap.get_ptr(i)
                    fprintf(stderr, "[CDM-POLL] item state=%d total=%lld downloaded=%lld\n", it.state, it.total_bytes, it.downloaded_bytes)
                    if(!it.id.equals(&tid)) { continue }
                    fprintf(stderr, "[CDM-POLL] MATCHED task! state=%d total=%lld downloaded=%lld\n", it.state, it.total_bytes, it.downloaded_bytes)
                    // Found the task in the DM snapshot.
                    if(it.total_bytes > 0) {
                        dl_pct = (it.downloaded_bytes as double) / (it.total_bytes as double)
                    }
                    g_tool_dl_progress = dl_pct
                    if(it.state == STATE_DONE) {
                        dl_done = true
                        dl_active = false
                        g_tool_dl_status = 10
                        g_tool_dl_progress = 1.0
                        dl_pct = 1.0
                        // Build the tool file path for verification.
                        var fpath = tools_dir()
                        fpath.append('/')
                        if(dl_is_yt) { fpath.append_view(string_view::make("yt-dlp")) }
                        else { fpath.append_view(string_view::make("ffmpeg")) }
                        // Make executable on Unix after download completes.
                        // NOTE: use fs::set_permissions (a direct chmod syscall) — NOT
                        // process::execute("chmod"), because fork() inside the
                        // multi-threaded WebKitGTK/webview process (or while the
                        // download worker thread is alive) deadlocks and would hang
                        // the whole status poll, leaving the Tools tab stuck.
                        if(!def.windows) {
                            fs::raw::set_permissions(fpath.data(), 0o755)
                        }
                        // Verify the tool file exists on disk (non-blocking).
                        if(!cdm_path_exists_raw(fpath.data())) {
                            dl_error_msg = string::make("downloaded binary not found on disk")
                            dl_done = false
                            dl_err = true
                            g_tool_dl_status = 11
                        }
                        // Remove from download queue so it doesn't clutter the UI.
                        if(!dl_err) { remove_task(dm, &tid) }
                    } else if(it.state == STATE_FAILED) {
                        dl_err = true
                        dl_active = false
                        g_tool_dl_status = 11
                        dl_error_msg = it.error.copy()
                        remove_task(dm, &tid)
                    } else if(it.state == STATE_CANCELLED) {
                        dl_err = true
                        dl_active = false
                        g_tool_dl_status = 11
                        dl_error_msg = string::make("cancelled")
                        remove_task(dm, &tid)
                    }
                    break
                }
            }
        }

        // Re-check availability after a successful download.
        if(dl_done) {
            yt_avail = ytdlp_is_available()
            ff_avail = ffmpeg_is_available()
        }

        // Build yt_dlp entry. Every string field is emitted via json_string()
        // (which wraps the value in quotes); do NOT add extra quotes around it.
        var yt_status_str = string_view::make("not_installed")
        if(dl_is_yt && (dl_active || dl_done || dl_err)) {
            if(dl_active) { yt_status_str = string_view::make("downloading") }
            else if(dl_done) { yt_status_str = string_view::make("installed") }
            else { yt_status_str = string_view::make("error") }
        } else if(yt_avail) { yt_status_str = string_view::make("installed") }

        var pstr_yt = string()
        if(dl_is_yt && (dl_active || dl_done)) { pstr_yt.append_double(g_tool_dl_progress * 100.0, 1) }
        else { pstr_yt.append_double(0.0, 1) }

        var yt_json = string()
        yt_json.append('{')
        yt_json.append_view(string_view::make("\"name\":"))
        yt_json.append_string(&json_string(string_view::make("yt-dlp")))
        yt_json.append(',')
        yt_json.append_view(string_view::make("\"status\":"))
        yt_json.append_string(&json_string(yt_status_str))
        yt_json.append(',')
        yt_json.append_view(string_view::make("\"version\":"))
        yt_json.append_string(&json_string(string_view::make_view(&yt_ver)))
        yt_json.append(',')
        yt_json.append_view(string_view::make("\"path\":"))
        yt_json.append_string(&json_string(string_view::make_view(&yt_p)))
        yt_json.append(',')
        yt_json.append_view(string_view::make("\"error\":"))
        if(dl_is_yt && dl_err) { yt_json.append_string(&json_string(string_view::make_view(&dl_error_msg))) }
        else { yt_json.append_string(&json_string(string_view::make(""))) }
        yt_json.append(',')
        yt_json.append_view(string_view::make("\"progress\":"))
        yt_json.append_string(&pstr_yt)
        yt_json.append(',')
        yt_json.append_view(string_view::make("\"speed\":"))
        yt_json.append_string(&json_string(string_view::make("")))
        yt_json.append('}')

        // Build ffmpeg entry.
        var ff_status_str = string_view::make("not_installed")
        if(dl_is_ff && (dl_active || dl_done || dl_err)) {
            if(dl_active) { ff_status_str = string_view::make("downloading") }
            else if(dl_done) { ff_status_str = string_view::make("installed") }
            else { ff_status_str = string_view::make("error") }
        } else if(ff_avail) { ff_status_str = string_view::make("installed") }

        var pstr_ff = string()
        if(dl_is_ff && (dl_active || dl_done)) { pstr_ff.append_double(g_tool_dl_progress * 100.0, 1) }
        else { pstr_ff.append_double(0.0, 1) }

        var ff_json = string()
        ff_json.append('{')
        ff_json.append_view(string_view::make("\"name\":"))
        ff_json.append_string(&json_string(string_view::make("ffmpeg")))
        ff_json.append(',')
        ff_json.append_view(string_view::make("\"status\":"))
        ff_json.append_string(&json_string(ff_status_str))
        ff_json.append(',')
        ff_json.append_view(string_view::make("\"version\":"))
        ff_json.append_string(&json_string(string_view::make_view(&ff_ver)))
        ff_json.append(',')
        ff_json.append_view(string_view::make("\"path\":"))
        ff_json.append_string(&json_string(string_view::make_view(&ff_p)))
        ff_json.append(',')
        ff_json.append_view(string_view::make("\"error\":"))
        if(dl_is_ff && dl_err) { ff_json.append_string(&json_string(string_view::make_view(&dl_error_msg))) }
        else { ff_json.append_string(&json_string(string_view::make(""))) }
        ff_json.append(',')
        ff_json.append_view(string_view::make("\"progress\":"))
        ff_json.append_string(&pstr_ff)
        ff_json.append(',')
        ff_json.append_view(string_view::make("\"speed\":"))
        ff_json.append_string(&json_string(string_view::make("")))
        ff_json.append('}')

        var out = string()
        out.append_view(string_view::make("{\"yt_dlp\":"))
        out.append_string(&yt_json)
        out.append_view(string_view::make(",\"ffmpeg\":"))
        out.append_string(&ff_json)
        out.append_view(string_view::make(",\"both_ready\":"))
        if(yt_avail && ff_avail && !dl_active) {
            out.append_view(string_view::make("true"))
        } else {
            out.append_view(string_view::make("false"))
        }
        out.append('}')
        return out
      }
    }



} // end namespace cdm
