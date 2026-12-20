using std::string
using std::string_view
using std::vector

// Tool-install status verification: what gets checked (yt-dlp / ffmpeg presence
// on disk or PATH) and whether check_tools_status_json() reports it correctly.
// Mirrors the UI's "Tools" tab flow (refreshTools -> yt_status -> check_tools_status_json).

func tools_temp_dir() : string {
    var d = string("/tmp/cdm_tools_test_")
    var uuid_res = uuid::v4()
    if(uuid_res is std::Result.Ok) {
        var Ok(uid) = uuid_res else unsafe { unreachable }
        var uid_str = uid.to_string()
        d.append_string(&uid_str)
    } else {}
    return d
}

func tools_mkdir(dir : string_view) {
    var p = path::PathBuf.from_view(dir)
    var _r = fs::create_dir_all(&p.as_path())
}

func tools_rm(dir : string_view) {
    var p = path::PathBuf.from_view(dir)
    var _r = fs::remove_dir_all(&p.as_path())
}

func tools_exists(dir : string_view) : bool {
    var p = path::PathBuf.from_view(dir)
    return fs::exists(&p.as_path())
}

func tools_write_pattern(path : *char, size : i64) : bool {
    unsafe {
    var f = fopen(path, "wb")
    if(f == null) { return false }
    var buf : [1024u]u8
    var written : i64 = 0
    while(written < size) {
        var want : i64 = 1024
        if(size - written < want) { want = size - written }
        var n = fwrite(&raw mut buf[0], 1, want as usize, f)
        if(n == 0u) { fclose(f); return false }
        written = written + n as i64
    }
    fclose(f)
    return true
    }
}

// string.find() now returns an Option; this keeps the old "index or NPOS"
// shape the assertions below were written against.
func npos_of(hay : &string, needle : string_view) : size_t {
    return hay.find_or_npos(&needle)
}

func tools_write_file(path : *char) {
    unsafe {
    var f = fopen(path, "wb\0" as *char)
    if(f != null) {
        var b : u8 = 0x7f
        fwrite(&raw mut b as *mut void, 1u, 1u, f)
        fclose(f)
    }
    }
}

// Returns the JSON status for a fresh manager (no active download).
func tools_status_json() : string {
    var dm = cdm::DownloadManager()
    return cdm::check_tools_status_json(&mut dm)
}

// 1) tools_dir() honors CDM_TOOLS_DIR (used to resolve bundled tool paths).
@test
public func CDM_tools_dir_respects_env(env : &mut TestEnv) {
    var dir = tools_temp_dir()
    var set_res = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&dir)) }
    if(set_res is std::Result.Err) { env.error("setenv failed"); return }

    var p = cdm::ytdlp_path()
    if(!p.starts_with(string_view::make_view(&dir))) {
        env.error("ytdlp_path does not use CDM_TOOLS_DIR")
        env.error(`${p}`)
        return
    }
    if(npos_of(&p, string_view::make("yt-dlp")) == std::NPOS) {
        env.error("ytdlp_path missing binary name")
        return
    }
}

// 2) A bundled binary placed in the tools dir makes ytdlp_is_available() true and
//    is reported as "installed".
@test
public func CDM_tools_available_reported(env : &mut TestEnv) {
    var dir = tools_temp_dir()
    var set_res = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&dir)) }
    if(set_res is std::Result.Err) { env.error("setenv failed"); return }
    tools_mkdir(dir.to_view())

    var p = cdm::ytdlp_path()
    tools_write_file(p.data())
    if(!cdm::ytdlp_is_available()) { env.error("ytdlp not available after placing binary"); return }

    var json = tools_status_json()
    // The yt-dlp entry must report installed when the binary is present.
    var want = string::make("\"name\":\"yt-dlp\",\"status\":\"installed\"")
    if(npos_of(&json, string_view::make_view(&want)) == std::NPOS) {
        env.error("yt-dlp not reported installed despite binary present")
        env.error(`${json}`)
        return
    }
    tools_rm(dir.to_view())
}

// 3) Removing OUR binary flips availability back to the baseline (which is
//    "not installed" on a clean machine, but may be "installed" if a system
//    yt-dlp exists on PATH). The test asserts the flip, not an absolute value,
//    so it stays valid whether or not the host already has yt-dlp installed.
@test
public func CDM_tools_not_installed_reported(env : &mut TestEnv) {
    var dir = tools_temp_dir()
    var set_res = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&dir)) }
    if(set_res is std::Result.Err) { env.error("setenv failed"); return }
    tools_mkdir(dir.to_view())

    // Baseline = availability WITHOUT our binary present (only a possible system install).
    var baseline_avail = cdm::ytdlp_is_available()

    // Place our binary, confirm it makes yt-dlp available.
    var p = cdm::ytdlp_path()
    tools_write_file(p.data())
    if(!cdm::ytdlp_is_available()) { env.error("ytdlp not available after placing binary"); return }

    // Remove our binary; availability must return to the baseline.
    unsafe { remove(p.data()) }
    if(cdm::ytdlp_is_available() != baseline_avail) {
        env.error("ytdlp availability did not return to baseline after removal")
        return
    }

    var json = tools_status_json()
    var want = string::make("\"name\":\"yt-dlp\",\"status\":\"")
    if(baseline_avail) { want.append_view(string_view::make("installed\"")) }
    else { want.append_view(string_view::make("not_installed\"")) }
    if(npos_of(&json, string_view::make_view(&want)) == std::NPOS) {
        env.error("yt-dlp status json does not match baseline availability")
        env.error(`${json}`)
        return
    }
    tools_rm(dir.to_view())
}

// 4) Status JSON always carries both tool entries + both_ready flag (structure).
@test
public func CDM_tools_status_structure(env : &mut TestEnv) {
    var dir = tools_temp_dir()
    var set_res = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&dir)) }
    if(set_res is std::Result.Err) { env.error("setenv failed"); return }
    tools_mkdir(dir.to_view())

    var json = tools_status_json()
    if(npos_of(&json, string_view::make("\"yt_dlp\"")) == std::NPOS) { env.error("missing yt_dlp key"); return }
    if(npos_of(&json, string_view::make("\"ffmpeg\"")) == std::NPOS) { env.error("missing ffmpeg key"); return }
    if(npos_of(&json, string_view::make("\"both_ready\"")) == std::NPOS) { env.error("missing both_ready key"); return }
    if(npos_of(&json, string_view::make("\"status\"")) == std::NPOS) { env.error("missing status field"); return }
    tools_rm(dir.to_view())
}

// 5) The reported status must MATCH actual availability (correctness, not just presence).
@test
public func CDM_tools_status_matches_availability(env : &mut TestEnv) {
    var dir = tools_temp_dir()
    var set_res = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&dir)) }
    if(set_res is std::Result.Err) { env.error("setenv failed"); return }
    tools_mkdir(dir.to_view())

    var json = tools_status_json()
    var yt_avail = cdm::ytdlp_is_available()
    var ff_avail = cdm::ffmpeg_is_available()

    var ytw = string::make("\"name\":\"yt-dlp\",\"status\":\"")
    if(yt_avail) { ytw.append_view("installed\"") } else { ytw.append_view("not_installed\"") }
    if(npos_of(&json, string_view::make_view(&ytw)) == std::NPOS) {
        env.error("yt-dlp reported status does not match availability")
        env.error(`${json}`)
        return
    }
    var ftw = string::make("\"name\":\"ffmpeg\",\"status\":\"")
    if(ff_avail) { ftw.append_view("installed\"") } else { ftw.append_view("not_installed\"") }
    if(npos_of(&json, string_view::make_view(&ftw)) == std::NPOS) {
        env.error("ffmpeg reported status does not match availability")
        env.error(`${json}`)
        return
    }
    tools_rm(dir.to_view())
}

// 6) both_ready is true only when BOTH tools are actually available.
@test
public func CDM_tools_both_ready(env : &mut TestEnv) {
    var dir = tools_temp_dir()
    var set_res = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&dir)) }
    if(set_res is std::Result.Err) { env.error("setenv failed"); return }
    tools_mkdir(dir.to_view())

    // No binaries -> both_ready must be false.
    var json = tools_status_json()
    if(cdm::ytdlp_is_available() && cdm::ffmpeg_is_available()) {
        // Both happen to be present system-wide; both_ready should be true.
        if(npos_of(&json, string_view::make("\"both_ready\":true")) == std::NPOS) {
            env.error("both_ready should be true when both available")
            return
        }
    } else {
        if(npos_of(&json, string_view::make("\"both_ready\":false")) == std::NPOS) {
            env.error("both_ready should be false when a tool is missing")
            env.error(`${json}`)
            return
        }
    }
    tools_rm(dir.to_view())
}

// 7) A tool binary already on disk at the canonical path must be reported as
//    installed (status "installed" + ytdlp_is_available()). Reproduces "downloaded
//    but the app says not installed".
@test
@test.timeout(30000)
public func CDM_tools_detect_after_install(env : &mut TestEnv) {
    // A tool binary already present on disk at the canonical path must be reported
    // as installed (status "installed" + ytdlp_is_available()). This is the exact
    // "downloaded but the app says not installed" complaint: the status reporting
    // must read the binary from disk rather than lose track of it.
    var tools = tools_temp_dir()
    tools_mkdir(tools.to_view())
    var setr = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&tools)) }
    if(setr is std::Result.Err) { env.error("setenv failed"); return }

    // Simulate a completed install: place the binary at the canonical path.
    var yp = cdm::ytdlp_path()
    if(!tools_write_pattern(yp.data(), 256 * 1024)) { env.error("write binary"); return }

    if(!cdm::ytdlp_is_available()) {
        env.error("ytdlp_is_available() false after binary placed on disk"); return
    }
    var dm = cdm::DownloadManager()
    var json = cdm::check_tools_status_json(&mut dm)
    var want = string::make("\"name\":\"yt-dlp\",\"status\":\"installed\"")
    if(npos_of(&json, string_view::make_view(&want)) == std::NPOS) {
        env.error("status json not 'installed' after binary placed on disk")
        env.error(`${json}`)
        return
    }
}

// 8) Queueing the install must target the canonical binary name ("yt-dlp") even
//    when a stale binary already occupies that path. Previously the duplicate-name
//    policy renamed the completed download to "yt-dlp (1)", so ytdlp_path() pointed
//    at a missing file and the app reported "not installed".
@test
@test.timeout(30000)
public func CDM_tools_install_uses_canonical_name(env : &mut TestEnv) {
    // Queueing the install must target the canonical binary name ("yt-dlp"), even
    // when a stale binary already exists there. Previously the duplicate-name
    // policy renamed the completed download to "yt-dlp (1)", so ytdlp_path()
    // pointed at a missing file and the app reported "not installed".
    var tools = tools_temp_dir()
    tools_mkdir(tools.to_view())
    var setr = unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&tools)) }
    if(setr is std::Result.Err) { env.error("setenv failed"); return }

    // Pre-place a STALE partial yt-dlp — this previously triggered the rename.
    var stale = tools.copy()
    stale.append_view(string_view::make("/yt-dlp"))
    if(!tools_write_pattern(stale.data(), 1024)) { env.error("stale write"); return }

    var dl = tools_temp_dir()
    tools_mkdir(dl.to_view())
    var dm = cdm::DownloadManager()
    dm.download_dir = dl.copy()

    // Queue the install. The worker runs asynchronously (and fails with no
    // network here); we only inspect the queued task name, captured synchronously.
    var inst_err = cdm::ytdlp_download_async(&mut dm)
    if(!inst_err.empty()) { env.error("ytdlp_download_async: "); env.error(`${inst_err}`); return }

    var snap = cdm::snapshot(&mut dm)
    if(snap.size() == 0u) { env.error("no task was queued"); return }
    var fn = string()
    unsafe { fn = snap.get_ptr(0u).filename.copy() }
    if(npos_of(&fn, string_view::make(" (1)")) != std::NPOS) {
        env.error("tool queued under a renamed path (duplicate-name bug)"); return
    }
    var want = string::make("yt-dlp")
    if(!fn.equals(&want)) {
        env.error("tool not queued under canonical name 'yt-dlp'"); return
    }
}

// 9) A yt-dlp binary located in a $PATH directory that is NOT one of the
//    hardcoded locations must still be detected as installed. This reproduces
//    the "I downloaded yt-dlp but the app says not installed" bug where the
//    tool lived in a custom PATH directory (e.g. a conda env, ~/bin, or
//    /opt/homebrew/bin) that the old hardcoded check never scanned.
@test
public func CDM_tools_detect_via_path(env : &mut TestEnv) {
    // Isolate from any bundled/system install: empty tools dir + empty PATH,
    // so the only thing that can flip availability is our PATH directory.
    var td = tools_temp_dir()
    if(unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&td)) } is std::Result.Err) {
        env.error("setenv CDM_TOOLS_DIR"); return
    }
    if(unsafe { environment::set(string_view::make("PATH"), string_view::make("")) } is std::Result.Err) {
        env.error("setenv PATH"); return
    }
    // Baseline with empty PATH + empty tools dir = only hardcoded system dirs.
    var sys_baseline = cdm::ytdlp_is_available()

    // Place a fake yt-dlp ONLY in a temp dir and expose that dir via $PATH.
    var pdir = tools_temp_dir()
    tools_mkdir(pdir.to_view())
    var fake = pdir.copy()
    fake.append_view(string_view::make("/yt-dlp"))
    tools_write_file(fake.data())
    if(unsafe { environment::set(string_view::make("PATH"), string_view::make_view(&pdir)) } is std::Result.Err) {
        env.error("setenv PATH pdir"); return
    }

    if(!cdm::ytdlp_is_available()) {
        env.error("ytdlp not detected via $PATH directory"); return
    }

    // Removing it must drop availability back to the system baseline.
    unsafe { remove(fake.data()) }
    if(cdm::ytdlp_is_available() != sys_baseline) {
        env.error("availability did not return to system baseline after removing PATH binary")
        return
    }
    tools_rm(pdir.to_view())
    tools_rm(td.to_view())
}

// 10) ytdlp_resolved_path() should return the actual discovered location
//     (including a $PATH directory) rather than always the bare "yt-dlp", so
//     the Tools tab shows the real path and execution does not depend on $PATH
//     at exec time. When no binary is found it falls back to the bare name.
@test
public func CDM_tools_resolved_path_uses_discovered(env : &mut TestEnv) {
    var td = tools_temp_dir()
    if(unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&td)) } is std::Result.Err) {
        env.error("setenv CDM_TOOLS_DIR"); return
    }
    // Isolate HOME too: find_binary_path checks ~/.local/bin before $PATH, and
    // a real yt-dlp there would otherwise mask the PATH discovery under test.
    var fake_home = tools_temp_dir()
    tools_mkdir(fake_home.to_view())
    if(unsafe { environment::set(string_view::make("HOME"), string_view::make_view(&fake_home)) } is std::Result.Err) {
        env.error("setenv HOME"); return
    }
    var pdir = tools_temp_dir()
    tools_mkdir(pdir.to_view())
    var fake = pdir.copy()
    fake.append_view(string_view::make("/yt-dlp"))
    tools_write_file(fake.data())
    if(unsafe { environment::set(string_view::make("PATH"), string_view::make_view(&pdir)) } is std::Result.Err) {
        env.error("setenv PATH"); return
    }

    var resolved = cdm::ytdlp_resolved_path()
    var expected = pdir.copy()
    expected.append_view(string_view::make("/yt-dlp"))
    if(!resolved.equals(&expected)) {
        env.error("ytdlp_resolved_path did not return the discovered PATH location")
        env.error(`${resolved}`)
        return
    }

    // Without the binary, fall back to the bare command name.
    unsafe { remove(fake.data()) }
    var fallback = cdm::ytdlp_resolved_path()
    var bare = string::make("yt-dlp")
    if(!fallback.equals(&bare)) {
        env.error("ytdlp_resolved_path should fall back to bare name when not found")
        env.error(`${fallback}`)
        return
    }
    tools_rm(pdir.to_view())
    tools_rm(td.to_view())
    tools_rm(fake_home.to_view())
}

// 11) Installing (or checking) a tool cleans up stale "name (N)" duplicates
//     left by older installs, so only the canonical binary remains. Regression
//     for a confusing leftover `yt-dlp (1)` sitting next to the real binary.
@test
public func CDM_tools_stale_duplicate_cleaned(env : &mut TestEnv) {
    var tools = tools_temp_dir()
    if(unsafe { environment::set(string_view::make("CDM_TOOLS_DIR"), string_view::make_view(&tools)) } is std::Result.Err) {
        env.error("setenv CDM_TOOLS_DIR"); return
    }
    tools_mkdir(tools.to_view())
    // Stale duplicate artifact from an older install.
    var stale = tools.copy()
    stale.append_view(string_view::make("/yt-dlp (1)"))
    if(!tools_write_pattern(stale.data(), 1024)) { env.error("stale write"); return }
    // A canonical file so the dir looks real.
    var canon = tools.copy()
    canon.append_view(string_view::make("/yt-dlp"))
    tools_write_file(canon.data())

    var dm = cdm::DownloadManager()
    var inst_err = cdm::ytdlp_download_async(&mut dm)
    if(!inst_err.empty()) { env.error("ytdlp_download_async: "); env.error(`${inst_err}`); return }

    if(tools_exists(stale.to_view())) {
        env.error("stale 'yt-dlp (1)' was not cleaned up")
        return
    }
    tools_rm(tools.to_view())
}

// 12) check_tools_status_json() MUST emit VALID JSON. A prior bug double-wrapped
//     string values (json_string already adds quotes, but the builder also added
//     a leading quote), producing ""yt-dlp"" — invalid JSON that the webview
//     bridge failed to parse, leaving the Tools tab stuck on "Not Installed".
@test
public func CDM_tools_status_json_parseable(env : &mut TestEnv) {
    var dm = cdm::DownloadManager()
    var json_str = cdm::check_tools_status_json(&mut dm)

    var parsed = json::parse_with_limit(json_str.to_view(), 1048576)
    if(parsed is std::Result.Err) {
        env.error("check_tools_status_json produced INVALID JSON")
        return
    }
    var Ok(root) = parsed else unsafe { unreachable }
    if(root is JsonValue.Null) {
        env.error("check_tools_status_json parsed to a null root")
        return
    }
    if(root is JsonValue.Object) {
        var Object(m) = root else unsafe { unreachable }
        var k_yt = string("yt_dlp")
        var k_ff = string("ffmpeg")
        var k_ready = string("both_ready")
        if(m.get(&k_yt) is std::Option.None) { env.error("status JSON missing yt_dlp"); return }
        if(m.get(&k_ff) is std::Option.None) { env.error("status JSON missing ffmpeg"); return }
        if(m.get(&k_ready) is std::Option.None) { env.error("status JSON missing both_ready"); return }
        var ytp = m.get(&k_yt)
        if(ytp is std::Option.Some) {
            var Some(yv) = ytp else unsafe { unreachable }
            if(yv is JsonValue.Object) {
                var Object(ym) = yv else unsafe { unreachable }
                var k_status = string("status")
                var k_name = string("name")
                if(ym.get(&k_status) is std::Option.None) { env.error("yt_dlp missing status"); return }
                if(ym.get(&k_name) is std::Option.None) { env.error("yt_dlp missing name"); return }
            } else {
                env.error("yt_dlp is not an object")
                return
            }
        } else {
            env.error("yt_dlp is not an object")
            return
        }
    } else {
        env.error("status JSON root is not an object")
        return
    }
}
