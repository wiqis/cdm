// ChemicalDM — native UI model logic for the YouTube and Tools dialogs.
//
// OWNERSHIP: YtVideoInfo / YtPlaylistInfo own strings and vectors and have no
// copy(). They are parsed as LOCALS and immediately projected into the POD
// fields below (strings via .copy(), formats via YtFormat.copy(), entries into
// YtEntryView). Nothing here ever stores a parsed info struct in CdmUi, so the
// local's destructor can never free model-owned memory twice.

public namespace cdm {

using std::string;
using std::string_view;
using std::vector;
using std::ordered_map;
using std::Option;
using std::Result;

// One playlist entry, owned by the model (the parsed YtPlaylistEntry is not).
public struct YtEntryView {
    var index : int
    var title : string
    var url : string
    var duration : i64
    var selected : bool

    @constructor func constructor() {
        return YtEntryView { index : 0, title : string(), url : string(), duration : 0, selected : true }
    }
}

// One per-video row of a playlist download poll (owned by the model).
public struct YtPlVideoView {
    var index : int
    var title : string
    var state : string
    var progress : double
    var merge_status : string
    var merge_error : string
    var retry_count : int
    var output_path : string

    @constructor func constructor() {
        return YtPlVideoView {
            index : 0, title : string(), state : string(), progress : 0.0,
            merge_status : string(), merge_error : string(), retry_count : 0,
            output_path : string()
        }
    }
}

// ---- small JSON readers (poll payloads are small, so value copies are fine) ----

func yt_map_str(m : &ordered_map<string, JsonValue>, key : string_view) : string {
    var k = key.to_string()
    var vp = m.get(&k)
    if(vp is Option.Some) {
        var Some(v) = vp else unsafe { unreachable }
        if(v is JsonValue.String) {
            var String(s) = v else unsafe { unreachable }
            return s.copy()
        }
    }
    return string()
}

func yt_map_bool(m : &ordered_map<string, JsonValue>, key : string_view) : bool {
    var k = key.to_string()
    var vp = m.get(&k)
    if(vp is Option.Some) {
        var Some(v) = vp else unsafe { unreachable }
        if(v is JsonValue.Bool) {
            var Bool(flag) = v else unsafe { unreachable }
            return flag
        }
    }
    return false
}

func yt_map_double(m : &ordered_map<string, JsonValue>, key : string_view) : double {
    var k = key.to_string()
    var vp = m.get(&k)
    if(vp is Option.Some) {
        var Some(v) = vp else unsafe { unreachable }
        if(v is JsonValue.Number) {
            var Number(n) = v else unsafe { unreachable }
            return parse_double_view(n.to_view())
        }
    }
    return 0.0
}

func yt_map_int(m : &ordered_map<string, JsonValue>, key : string_view) : int {
    return yt_map_double(m, key) as int
}

// Parse a poll JSON object and hand its map to `body`. Keeps the parse in one
// place so each poll site does not repeat the variant dance.
// (Chemical has no closures over maps here, so callers inline the match.)

func yt_is_hls(protocol : string_view) : bool {
    if(protocol.find_or_npos(string_view::make("m3u8")) != std::NPOS) { return true }
    if(protocol.find_or_npos(string_view::make("hls")) != std::NPOS) { return true }
    return false
}

public func yt_quality_at(i : int) : int {
    if(i == 0) { return 0 }
    if(i == 1) { return 360 }
    if(i == 2) { return 480 }
    if(i == 3) { return 720 }
    if(i == 4) { return 1080 }
    if(i == 5) { return 1440 }
    return 2160
}

public func yt_retries_at(i : int) : int {
    if(i == 0) { return 1 }
    if(i == 1) { return 2 }
    if(i == 2) { return 3 }
    if(i == 3) { return 5 }
    return 10
}

func yt_quality_index(q : int) : int {
    var i = 0
    while(i < 7) {
        if(yt_quality_at(i) == q) { return i }
        i = i + 1
    }
    return 0
}

func yt_retries_index(n : int) : int {
    var i = 0
    while(i < 5) {
        if(yt_retries_at(i) == n) { return i }
        i = i + 1
    }
    return 2
}

// ---- YouTube dialog ----

func (app : &mut CdmUi) reset_yt_info_fields() {
    app.yt_has_info = false
    app.yt_is_playlist = false
    app.yt_title.clear()
    app.yt_duration.clear()
    app.yt_playlist_title.clear()
    app.yt_entry_count = 0
    app.yt_video_formats.clear()
    app.yt_audio_formats.clear()
    app.yt_entries.clear()
    app.yt_selected_video = -1
    app.yt_selected_audio = -1
}

public func (app : &mut CdmUi) open_yt(ctx : &mut UiCtx) {
    app.yt_open = true
    app.yt_url.clear()
    app.yt_error.clear()
    app.yt_loading = false
    app.yt_downloading = false
    app.yt_pl_mode = false
    app.yt_dl_progress = 0.0
    app.yt_dl_status.clear()
    app.yt_dl_error.clear()
    app.yt_pl_videos.clear()
    app.yt_pl_container_id.clear()
    app.yt_pl_expanded = false
    app.yt_format_mode = 0u8
    app.yt_min_quality = 0
    app.yt_max_quality = 0
    app.yt_auto_merge = true
    app.yt_delete_separate = true
    app.yt_max_retries = app.settings.max_retries
    if(app.yt_max_retries <= 0) { app.yt_max_retries = 3 }
    app.reset_yt_info_fields()
    var _ = ctx.begin_edit(text_input_edit_key(k_yt_url()), string_view(""), false, false, 0u32)
    ctx.request_view()
}

public func (app : &mut CdmUi) close_yt(ctx : &mut UiCtx) {
    if(app.yt_downloading) {
        ctx.request_view()
        return
    }
    if(app.yt_loading) {
        cancel_async_info()
        app.yt_loading = false
    }
    app.yt_open = false
    ctx.request_view()
}

public func (app : &mut CdmUi) fetch_yt_info(ctx : &mut UiCtx) {
    if(app.yt_url.size() == 0u) {
        app.yt_error = string::make("Enter a YouTube URL first")
        ctx.request_view()
        return
    }
    if(!ytdlp_is_available()) {
        app.yt_error = string::make("yt-dlp is not installed. Open Tools to install it.")
        ctx.request_view()
        return
    }
    app.reset_yt_info_fields()
    app.yt_error.clear()
    app.yt_loading = true
    var err = start_async_info(app.yt_url.to_view())
    if(err.size() > 0u) {
        app.yt_loading = false
        app.yt_error = err
    }
    ctx.request_view()
    if(app.yt_loading) { ctx.request_frame() }
}

public func (app : &mut CdmUi) cancel_yt_info(ctx : &mut UiCtx) {
    cancel_async_info()
    app.yt_loading = false
    app.show_toast(string_view::make("Info fetch cancelled"), ToastTone.Info, ctx)
}

public func (app : &mut CdmUi) sync_yt_fields(ctx : &mut UiCtx) {
    var _ = app.sync_text(ctx, k_yt_url(), &mut app.yt_url)
}

// Project a parsed YtVideoInfo/YtPlaylistInfo into model-owned fields. `raw`
// is the raw yt-dlp JSON; `info` never escapes this function.
public func (app : &mut CdmUi) apply_yt_info(raw : string_view, is_playlist : bool) {
    app.reset_yt_info_fields()
    app.yt_has_info = true
    app.yt_is_playlist = is_playlist
    if(is_playlist) {
        var info = parse_playlist_json(raw)
        app.yt_title = info.title.copy()
        app.yt_playlist_title = info.title.copy()
        app.yt_entry_count = info.entry_count()
        var i : size_t = 0u
        while(i < info.entries.size()) {
            var e = info.entries.at_ref(i)
            var ev = YtEntryView()
            ev.index = e.index
            ev.title = e.title.copy()
            ev.url = e.url.copy()
            ev.duration = e.duration
            ev.selected = true
            app.yt_entries.push_back(ev)
            i = i + 1u
        }
    } else {
        var info = parse_video_json(raw)
        app.yt_title = info.title.copy()
        app.yt_duration = format_duration_seconds(info.duration)
        app.yt_playlist_title = info.playlist_title.copy()
        var i : size_t = 0u
        while(i < info.formats.size()) {
            var f = info.formats.at_ref(i)
            if(!yt_is_hls(string_view::make_view(&f.protocol))) {
                if(f.has_video()) { app.yt_video_formats.push_back(f.copy()) }
                if(f.is_audio_only()) { app.yt_audio_formats.push_back(f.copy()) }
            }
            i = i + 1u
        }
    }
}

public func (app : &mut CdmUi) toggle_yt_entry(idx : int, ctx : &mut UiCtx) {
    if(idx >= 0) {
        var i = idx as size_t
        if(i < app.yt_entries.size()) {
            var e = app.yt_entries.get_ptr(i)
            unsafe { e.selected = !e.selected }
        }
    }
    ctx.request_view()
}

public func (app : &mut CdmUi) select_all_yt_entries(sel : bool, ctx : &mut UiCtx) {
    var i : size_t = 0u
    while(i < app.yt_entries.size()) {
        var e = app.yt_entries.get_ptr(i)
        unsafe { e.selected = sel }
        i = i + 1u
    }
    ctx.request_view()
}

public func (app : &CdmUi) selected_yt_entry_count() : int {
    var n = 0
    var i : size_t = 0u
    while(i < app.yt_entries.size()) {
        var e = app.yt_entries.get_ptr(i)
        if(unsafe(e.selected)) { n = n + 1 }
        i = i + 1u
    }
    return n
}

public func (app : &CdmUi) yt_format_selector() : string {
    if(app.yt_format_mode == 2u8) { return app.yt_audio_selector() }
    if(app.yt_selected_video >= 0) {
        var i = app.yt_selected_video as size_t
        if(i < app.yt_video_formats.size()) {
            return app.yt_video_formats.at_ref(i).format_id.copy()
        }
    }
    return string::make("best")
}

public func (app : &CdmUi) yt_audio_selector() : string {
    if(app.yt_selected_audio >= 0) {
        var i = app.yt_selected_audio as size_t
        if(i < app.yt_audio_formats.size()) {
            return app.yt_audio_formats.at_ref(i).format_id.copy()
        }
    }
    return string::make("best")
}

func (app : &CdmUi) yt_mode_name() : string {
    if(app.yt_format_mode == 1u8) { return string::make("video_only") }
    if(app.yt_format_mode == 2u8) { return string::make("audio_only") }
    return string::make("merged")
}

public func (app : &mut CdmUi) start_yt_download(ctx : &mut UiCtx) {
    if(!app.yt_has_info) { return }
    if(app.yt_downloading) { return }
    if(app.yt_is_playlist && app.selected_yt_entry_count() == 0) {
        app.yt_dl_error = string::make("Select at least one playlist entry")
        app.show_toast(string_view::make("Select at least one playlist entry"), ToastTone.Warning, ctx)
        ctx.request_view()
        return
    }
    var dir = app.settings.download_dir.copy()
    var fmt = app.yt_format_selector()
    var audio = app.yt_audio_selector()
    var mode = app.yt_mode_name()
    app.yt_downloading = true
    app.yt_dl_progress = 0.0
    app.yt_dl_status = string::make("Starting...")
    app.yt_dl_error.clear()
    var err = string()
    unsafe {
        if(app.yt_is_playlist) {
            var sel = vector<int>()
            var i : size_t = 0u
            while(i < app.yt_entries.size()) {
                var e = app.yt_entries.get_ptr(i)
                if(e.selected) { sel.push_back(i as int) }
                i = i + 1u
            }
            app.yt_pl_mode = true
            app.yt_pl_videos.clear()
            app.yt_pl_container_id.clear()
            app.yt_pl_expanded = false
            err = start_async_playlist_download(app.yt_url.to_view(), fmt.to_view(), mode.to_view(),
                audio.to_view(), dir.to_view(), app.yt_min_quality, app.yt_max_quality,
                app.yt_max_retries, app.dm, app.yt_auto_merge, app.yt_delete_separate, &sel)
        } else {
            app.yt_pl_mode = false
            err = start_async_download(app.yt_url.to_view(), fmt.to_view(), mode.to_view(),
                audio.to_view(), app.yt_min_quality, app.yt_max_quality, dir.to_view(),
                app.dm, app.yt_auto_merge, app.yt_delete_separate, app.yt_max_retries)
        }
    }
    if(err.size() > 0u) {
        app.yt_downloading = false
        app.yt_dl_error = err.copy()
        app.show_toast(string_view::make("Could not start download"), ToastTone.Warning, ctx)
    } else {
        app.poll()
        app.show_toast(string_view::make("YouTube download queued"), ToastTone.Success, ctx)
        ctx.request_frame()
    }
    ctx.request_view()
}

public func (app : &mut CdmUi) cancel_yt_download(ctx : &mut UiCtx) {
    if(app.yt_pl_mode) { cancel_async_playlist_download() } else { cancel_async_download() }
    app.yt_downloading = false
    app.show_toast(string_view::make("YouTube download cancelled"), ToastTone.Info, ctx)
    app.poll()
}

// Frame poll for the YouTube flow. Runs only while something is in flight.
public func (app : &mut CdmUi) poll_yt(ctx : &mut UiCtx) {
    if(app.yt_loading) {
        var js = poll_async_info()
        var parsed = json::parse_with_limit(js.to_view(), 1048576)
        if(parsed is Result.Err) { } else {
            var Ok(root) = parsed else unsafe { unreachable }
            if(root is JsonValue.Object) {
                var Object(m) = root else unsafe { unreachable }
                var done = yt_map_bool(&m, string_view::make("done"))
                var err = yt_map_str(&m, string_view::make("error"))
                var has = yt_map_bool(&m, string_view::make("has_info"))
                var ispl = yt_map_bool(&m, string_view::make("is_playlist"))
                if(done) {
                    app.yt_loading = false
                    if(err.size() > 0u) {
                        app.yt_error = err
                    } else if(has) {
                        var raw = get_async_info_raw()
                        app.apply_yt_info(raw.to_view(), ispl)
                    }
                }
            }
        }
        ctx.request_view()
    }
    if(app.yt_downloading) {
        if(app.yt_pl_mode) {
            app.poll_yt_playlist(ctx)
        } else {
            app.poll_yt_single(ctx)
        }
    }
}

func (app : &mut CdmUi) poll_yt_single(ctx : &mut UiCtx) {
    var js = poll_async_download()
    var finished = false
    var toast_msg = string()
    var ok_tone = ToastTone.Success
    var parsed = json::parse_with_limit(js.to_view(), 1048576)
    if(parsed is Result.Err) { } else {
        var Ok(root) = parsed else unsafe { unreachable }
        if(root is JsonValue.Object) {
            var Object(m) = root else unsafe { unreachable }
            app.yt_dl_progress = yt_map_double(&m, string_view::make("progress"))
            app.yt_dl_status = yt_map_str(&m, string_view::make("status"))
            var err = yt_map_str(&m, string_view::make("error"))
            var done = yt_map_bool(&m, string_view::make("done"))
            var needs = yt_map_bool(&m, string_view::make("needs_merge"))
            var ms = yt_map_str(&m, string_view::make("merge_status"))
            var me = yt_map_str(&m, string_view::make("merge_error"))
            if(ms.size() > 0u) { app.yt_dl_status = ms.copy() }
            if(err.size() > 0u) { app.yt_dl_error = err }
            finished = done
            if(needs && done) {
                if(!yt_merge_terminal(ms.to_view())) {
                    finished = false
                }
            }
            if(finished) {
                if(err.size() > 0u) { toast_msg = string::make("Download failed"); ok_tone = ToastTone.Warning }
                else if(me.size() > 0u) { toast_msg = string::make("Merge failed"); ok_tone = ToastTone.Warning }
                else if(ms.equals_view(string_view::make("merged"))) { toast_msg = string::make("Download merged") }
                else { toast_msg = string::make("Download complete") }
            }
        }
    }
    if(finished) {
        app.yt_downloading = false
        app.poll()
        app.show_toast(string_view::make_view(&toast_msg), ok_tone, ctx)
    }
    ctx.request_view()
}

func (app : &mut CdmUi) poll_yt_playlist(ctx : &mut UiCtx) {
    var js = poll_async_playlist_download()
    var finished = false
    var toast_msg = string()
    var ok_tone = ToastTone.Success
    var parsed = json::parse_with_limit(js.to_view(), 1048576)
    if(parsed is Result.Err) { } else {
        var Ok(root) = parsed else unsafe { unreachable }
        if(root is JsonValue.Object) {
            var Object(m) = root else unsafe { unreachable }
            app.yt_dl_progress = yt_map_double(&m, string_view::make("progress"))
            var err = yt_map_str(&m, string_view::make("error"))
            var done = yt_map_bool(&m, string_view::make("done"))
            var cid = yt_map_str(&m, string_view::make("container_id"))
            if(cid.size() > 0u) { app.yt_pl_container_id = cid }
            app.yt_pl_videos.clear()
            var vkey = string::make("videos")
            var vo = m.get(&vkey)
            if(vo is Option.Some) {
                var Some(vv) = vo else unsafe { unreachable }
                if(vv is JsonValue.Array) {
                    var Array(arr) = vv else unsafe { unreachable }
                    var i : size_t = 0u
                    while(i < arr.size()) {
                        var elem = arr.at_ref(i)
                        if(elem is JsonValue.Object) {
                            var Object(vm) = elem else unsafe { unreachable }
                            var pv = YtPlVideoView()
                            pv.index = yt_map_int(&vm, string_view::make("index"))
                            pv.title = yt_map_str(&vm, string_view::make("title"))
                            pv.state = yt_map_str(&vm, string_view::make("state"))
                            pv.progress = yt_map_double(&vm, string_view::make("progress"))
                            pv.merge_status = yt_map_str(&vm, string_view::make("merge_status"))
                            pv.merge_error = yt_map_str(&vm, string_view::make("merge_error"))
                            pv.retry_count = yt_map_int(&vm, string_view::make("retry_count"))
                            pv.output_path = yt_map_str(&vm, string_view::make("output_path"))
                            app.yt_pl_videos.push_back(pv)
                        }
                        i = i + 1u
                    }
                }
            }
            if(err.size() > 0u) { app.yt_dl_error = err }
            finished = done
            if(finished) {
                if(err.size() > 0u) { toast_msg = string::make("Playlist download failed"); ok_tone = ToastTone.Warning }
                else { toast_msg = string::make("Playlist complete") }
            }
        }
    }
    if(finished) {
        app.yt_downloading = false
        app.yt_pl_mode = false
        app.poll()
        app.show_toast(string_view::make_view(&toast_msg), ok_tone, ctx)
    }
    ctx.request_view()
}

public func (app : &mut CdmUi) retry_pl_item(index : int, ctx : &mut UiCtx) {
    var err = retry_playlist_item(index)
    if(err.size() > 0u) {
        app.show_toast(string_view::make("Could not retry playlist item"), ToastTone.Warning, ctx)
    } else {
        app.show_toast(string_view::make("Retrying playlist item"), ToastTone.Info, ctx)
    }
}

public func (app : &mut CdmUi) open_pl_item(index : int, ctx : &mut UiCtx) {
    var p = playlist_item_output_path(index)
    if(p.size() == 0u) {
        app.show_toast(string_view::make("No file for this item yet"), ToastTone.Warning, ctx)
        return
    }
    app.launch(p.to_view())
}

// ---- Tools dialog ----

public func (app : &mut CdmUi) open_tools(ctx : &mut UiCtx) {
    app.tools_open = true
    app.tools_error.clear()
    app.refresh_tools()
    // Version queries spawn a process; do them once on open, never per frame.
    if(app.tools_yt_status.equals_view(string_view::make("installed"))) {
        app.tools_yt_version = ytdlp_version()
    }
    if(app.tools_ff_status.equals_view(string_view::make("installed"))) {
        app.tools_ff_version = ffmpeg_version()
    }
    ctx.request_view()
}

public func (app : &mut CdmUi) refresh_tools() {
    var js = unsafe { check_tools_status_json(&mut *app.dm) }
    var parsed = json::parse_with_limit(js.to_view(), 1048576)
    if(parsed is Result.Err) { } else {
        var Ok(root) = parsed else unsafe { unreachable }
        if(root is JsonValue.Object) {
            var Object(m) = root else unsafe { unreachable }
            app.tools_both_ready = yt_map_bool(&m, string_view::make("both_ready"))
            var yk = string::make("yt_dlp")
            var yo = m.get(&yk)
            if(yo is Option.Some) {
                var Some(yv) = yo else unsafe { unreachable }
                if(yv is JsonValue.Object) {
                    var Object(ym) = yv else unsafe { unreachable }
                    app.tools_yt_status = yt_map_str(&ym, string_view::make("status"))
                    app.tools_yt_path = yt_map_str(&ym, string_view::make("path"))
                    app.tools_yt_error = yt_map_str(&ym, string_view::make("error"))
                    app.tools_yt_progress = yt_map_double(&ym, string_view::make("progress"))
                    var ver = yt_map_str(&ym, string_view::make("version"))
                    if(ver.size() > 0u) { app.tools_yt_version = ver }
                }
            }
            var fk = string::make("ffmpeg")
            var fo = m.get(&fk)
            if(fo is Option.Some) {
                var Some(fv) = fo else unsafe { unreachable }
                if(fv is JsonValue.Object) {
                    var Object(fm) = fv else unsafe { unreachable }
                    app.tools_ff_status = yt_map_str(&fm, string_view::make("status"))
                    app.tools_ff_path = yt_map_str(&fm, string_view::make("path"))
                    app.tools_ff_error = yt_map_str(&fm, string_view::make("error"))
                    app.tools_ff_progress = yt_map_double(&fm, string_view::make("progress"))
                    var fver = yt_map_str(&fm, string_view::make("version"))
                    if(fver.size() > 0u) { app.tools_ff_version = fver }
                }
            }
        }
    }
}

public func (app : &mut CdmUi) install_tool(which : int, ctx : &mut UiCtx) {
    if(app.tools_downloading) { return }
    var err = string()
    unsafe {
        if(which == 0) { err = ytdlp_download_async(&mut *app.dm) }
        else { err = ffmpeg_download_async(&mut *app.dm) }
    }
    if(err.size() > 0u) {
        app.tools_error = err
        app.show_toast(string_view::make("Could not start tool download"), ToastTone.Warning, ctx)
    } else {
        app.tools_downloading = true
        app.tools_installing = which
        app.tools_dl_progress = 0.0
        app.tools_error.clear()
        app.show_toast(string_view::make("Tool download started"), ToastTone.Info, ctx)
        ctx.request_frame()
    }
    ctx.request_view()
}

// Judge only the tool that was being installed: ffmpeg being present must not
// turn a failed yt-dlp update into "Tool ready".
public func tool_install_succeeded(which : int, yt_status : string_view, ff_status : string_view) : bool {
    if(which == 0) { return yt_status.equals_view(string_view::make("installed")) }
    if(which == 1) { return ff_status.equals_view(string_view::make("installed")) }
    return yt_status.equals_view(string_view::make("installed")) && ff_status.equals_view(string_view::make("installed"))
}

public func (app : &mut CdmUi) poll_tools(ctx : &mut UiCtx) {
    if(!app.tools_downloading) { return }
    app.refresh_tools()
    if(app.tools_yt_progress > app.tools_dl_progress) { app.tools_dl_progress = app.tools_yt_progress }
    if(app.tools_ff_progress > app.tools_dl_progress) { app.tools_dl_progress = app.tools_ff_progress }
    if(!tool_download_in_progress()) {
        app.tools_downloading = false
        var done = tool_install_succeeded(app.tools_installing, app.tools_yt_status.to_view(), app.tools_ff_status.to_view())
        if(done && app.tools_installing == 0) { app.tools_yt_version = ytdlp_version() }
        else if(done && app.tools_installing == 1) { app.tools_ff_version = ffmpeg_version() }
        // No stale 100% bar / progress after the download ends.
        app.tools_yt_progress = 0.0
        app.tools_ff_progress = 0.0
        app.tools_dl_progress = 0.0
        app.tools_installing = -1
        if(done) { app.show_toast(string_view::make("Tool ready"), ToastTone.Success, ctx) }
        else { app.show_toast(string_view::make("Tool download failed"), ToastTone.Warning, ctx) }
    }
    ctx.request_view()
}

} // end namespace cdm
