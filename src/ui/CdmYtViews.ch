// ChemicalDM — native views for the YouTube and Tools dialogs, plus the
// playlist card in the queue. Pure view code: interactive nodes only carry
// CommandIds, and nothing here mutates the CdmUi model.

public namespace cdm {

using std::string;
using std::string_view;
using std::vector;
using std::Option;
using std::Result;

// ---- shared bits ---------------------------------------------------------

func (app : &CdmUi) yt_choice_row(b : &mut ViewBuilder, parent : NodeId, key_id : u64,
                                  label : string_view, selected : bool, cmd : CommandId,
                                  tid : string_view) {
    var bg = ColorToken.Transparent
    if(selected) { bg = ColorToken.Selection }
    var row = b.row(key_of("cdm_yt_choice", key_id), Style.new().width(Dim.Fill()).height(Dim.Px(30.0f)).padding_all(Space.XS).gap(Space.XS).align_items(Align.Center).background(bg).radius(Radius.SM))
    var t = b.text(key_of("cdm_yt_choice_t", key_id), label, Style.new().width(Dim.Fill()).height(Dim.Px(20.0f)).text(TextRole.Body).foreground(ColorToken.OnSurface).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(row, t)
    b.focusable(row, 0i32)
    if(cmd.is_valid()) { b.command(row, cmd) }
    if(tid.size() > 0u) { b.test_id(row, tid) }
    b.semantics(row, control_sem(Role.ListItem, label, false, false, selected))
    b.child(parent, row)
}

func (app : &CdmUi) yt_label(b : &mut ViewBuilder, parent : NodeId, key_id : u64, text : string_view) {
    var t = b.text(key_of("cdm_yt_label", key_id), text, Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
    b.child(parent, t)
}

func (app : &CdmUi) yt_status_line(b : &mut ViewBuilder, parent : NodeId, key_id : u64, text : string_view) {
    var t = b.text(key_of("cdm_yt_status", key_id), text, Style.new().width(Dim.Fill()).text(TextRole.Body).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap))
    b.child(parent, t)
}

func (app : &CdmUi) yt_entry_row(b : &mut ViewBuilder, parent : NodeId, key_id : u64,
                                 label : string_view, checked : bool, cmd : CommandId, tid : string_view) {
    var text = string()
    if(checked) { text.append_view("[x] ") } else { text.append_view("[ ] ") }
    text.append_view(&label)
    var bg = ColorToken.SurfaceRaised
    var row = b.row(key_of("cdm_yt_entry_row", key_id), Style.new().width(Dim.Fill()).height(Dim.Px(30.0f)).padding_all(Space.XS).gap(Space.XS).align_items(Align.Center).background(bg).radius(Radius.SM))
    var t = b.text(key_of("cdm_yt_entry_label", key_id), text.to_view(), Style.new().width(Dim.Fill()).height(Dim.Px(20.0f)).text(TextRole.Body).foreground(ColorToken.OnSurface).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(row, t)
    b.focusable(row, 0i32)
    if(cmd.is_valid()) { b.command(row, cmd) }
    if(tid.size() > 0u) { b.test_id(row, tid) }
    b.semantics(row, control_sem(Role.Checkbox, label, false, checked, false))
    b.child(parent, row)
}

// ---- YouTube dialog ------------------------------------------------------

func (app : &CdmUi) yt_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    acts.push(DialogAction.make("Close", CommandId.make(CMD_YT_CLOSE), ButtonVariant.Ghost, false, "cdm_yt_close"))
    if(app.yt_downloading) {
        acts.push(DialogAction.make("Cancel download", CommandId.make(CMD_YT_DOWNLOAD_CANCEL), ButtonVariant.Danger, false, "cdm_yt_dl_cancel"))
    } else if(app.yt_has_info) {
        acts.push(DialogAction.make("Download", CommandId.make(CMD_YT_START), ButtonVariant.Primary, false, "cdm_yt_start"))
    }
    var vw = b.frame_data.viewport.size.width
    var vh = b.frame_data.viewport.size.height
    var dw = UI_DIALOG_WIDTH_SETTINGS
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var bh = vh - 190.0f
    if(bh < 160.0f) { bh = 160.0f }
    if(bh > 520.0f) { bh = 520.0f }
    var d = dialog(b, key_of("cdm_yt_dialog_key", KEY_NS_YT + 1u64), DialogProps.make(true, "YouTube", "Fetch a video or playlist, then download it.", acts.as_span(), CommandId.make(CMD_YT_CLOSE), dw, bh, false, true, true, "cdm_yt_dialog"))
    b.child(root, d.root)
    var yt_scroll = b.scroll(key_of("cdm_yt_scroll", KEY_NS_YT + 600u64), Style.new().width(Dim.Fill()).height(Dim.Fill()), Axis.Vertical)
    b.child(d.body, yt_scroll)
    var col = b.column(key_of("cdm_yt_form", KEY_NS_YT + 2u64), Style.new().width(Dim.Fill()).gap(Space.SM))
    b.child(yt_scroll, col)

    // URL row.
    app.field_view(b, col, k_yt_url(), "YouTube URL", app.yt_url.to_view(), "https://youtube.com/watch?v=...", "cdm_yt_url")
    var url_actions = b.row(key_of("cdm_yt_url_actions", KEY_NS_YT + 3u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(col, url_actions)

    if(app.yt_loading) {
        var spin = spinner(b, key_of("cdm_yt_spinner", KEY_NS_YT + 4u64), SpinnerProps.make(UI_ROW_SPINNER, "Fetching info", FeedbackTone.Info, true, "cdm_yt_spinner"))
        b.child(url_actions, spin)
        var lt = b.text(key_of("cdm_yt_loading_text", KEY_NS_YT + 5u64), "Fetching video info...", Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
        b.child(url_actions, lt)
        var cb = button(b, key_of("cdm_yt_cancel_info", KEY_NS_YT + 6u64), ButtonProps.make("Cancel", CommandId.make(CMD_YT_CANCEL_INFO), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_yt_cancel_info"))
        b.child(url_actions, cb)
    } else {
        var fb = button(b, key_of("cdm_yt_fetch", KEY_NS_YT + 7u64), ButtonProps.make("Fetch info", CommandId.make(CMD_YT_FETCH), ButtonVariant.Primary, ControlSize.Sm, 0u32, false, false, "cdm_yt_fetch"))
        b.child(url_actions, fb)
    }

    if(app.yt_error.size() > 0u) {
        var al = alert(b, key_of("cdm_yt_error", KEY_NS_YT + 8u64), AlertProps.make("Could not fetch info", CommandId.make(0u32), CommandId.make(0u32), app.yt_error.to_view(), FeedbackTone.Danger, FeedbackVariant.Soft, ControlSize.Sm, "", "", "cdm_yt_error"))
        b.child(col, al)
    }

    if(app.yt_has_info) {
        var title_node = b.text(key_of("cdm_yt_title", KEY_NS_YT + 9u64), app.yt_title.to_view(), Style.new().width(Dim.Fill()).text(TextRole.BodyStrong).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap))
        b.child(col, title_node)
        var meta = string()
        if(app.yt_duration.size() > 0u) { meta.append_view("Duration: "); meta.append_string(&app.yt_duration) }
        if(app.yt_is_playlist) {
            if(meta.size() > 0u) { meta.append_view("  ·  ") }
            meta.append_view("Playlist: ")
            if(app.yt_playlist_title.size() > 0u) { meta.append_string(&app.yt_playlist_title) } else { meta.append_view("Untitled") }
            meta.append_view("  ·  ")
            var cs = string(); cs.append_integer(app.yt_entry_count as bigint)
            meta.append_string(&cs); meta.append_view(" videos")
        }
        if(meta.size() > 0u) {
            var mn = b.text(key_of("cdm_yt_meta", KEY_NS_YT + 10u64), meta.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap))
            b.child(col, mn)
        }

        if(app.yt_is_playlist) { app.yt_playlist_section(b, col) }
        else { app.yt_formats_section(b, col) }
        app.yt_options_section(b, col)
    }

    if(app.yt_downloading) {
        var pct = string(); pct.append_double(app.yt_dl_progress, 1); pct.append_view("%")
        var pb = progress_bar(b, key_of("cdm_yt_progress", KEY_NS_YT + 11u64), ProgressBarProps.make(app.yt_dl_progress as float, 100.0f, false, "YouTube download", pct.to_view(), true, FeedbackTone.Info, UI_PROGRESS_HEIGHT, "cdm_yt_progress"))
        b.child(col, pb)
        app.yt_status_line(b, col, KEY_NS_YT + 12u64, app.yt_dl_status.to_view())
        if(app.yt_dl_error.size() > 0u) { app.yt_status_line(b, col, KEY_NS_YT + 13u64, app.yt_dl_error.to_view()) }
    }
}

func (app : &CdmUi) yt_playlist_section(b : &mut ViewBuilder, parent : NodeId) {
    var bar = b.row(key_of("cdm_yt_pl_bar", KEY_NS_YT + 20u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(parent, bar)
    var sa = button(b, key_of("cdm_yt_sel_all", KEY_NS_YT + 21u64), ButtonProps.make("Select all", CommandId.make(CMD_YT_SELECT_ALL), ButtonVariant.Secondary, ControlSize.Sm, 0u32, false, false, "cdm_yt_sel_all"))
    b.child(bar, sa)
    var da = button(b, key_of("cdm_yt_desel_all", KEY_NS_YT + 22u64), ButtonProps.make("Deselect all", CommandId.make(CMD_YT_DESELECT_ALL), ButtonVariant.Secondary, ControlSize.Sm, 0u32, false, false, "cdm_yt_desel_all"))
    b.child(bar, da)
    var cnt = string()
    var n = string(); n.append_integer(app.selected_yt_entry_count() as bigint)
    var tot = string(); tot.append_integer(app.yt_entries.size() as bigint)
    cnt.append_string(&n); cnt.append_view(" / "); cnt.append_string(&tot); cnt.append_view(" selected")
    var cn = b.text(key_of("cdm_yt_sel_count", KEY_NS_YT + 23u64), cnt.to_view(), Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
    b.child(bar, cn)

    var list = b.column(key_of("cdm_yt_entries", KEY_NS_YT + 25u64), Style.new().width(Dim.Fill()).gap(Space.XXS))
    b.child(parent, list)
    var i : size_t = 0u
    while(i < app.yt_entries.size()) {
        var e = app.yt_entries.get_ptr(i)
        var checked = unsafe(e.selected)
        var title = unsafe(e.title.copy())
        var label = string()
        label.append_string(&title)
        if(unsafe(e.duration) > 0) {
            label.append_view("  ·  ")
            label.append_string(&format_duration_seconds(unsafe(e.duration)))
        }
        var tid = string::make("cdm_yt_entry_")
        tid.append_uinteger(i as ubigint)
        var ecmd = CommandId.make(0u32)
        if(i < CMD_YT_ENTRY_CAP as size_t) { ecmd = CommandId.make(CMD_YT_ENTRY_BASE + i as u32) }
        app.yt_entry_row(b, list, KEY_NS_YT_ENTRY + (i as u64), label.to_view(), checked, ecmd, tid.to_view())
        i = i + 1u
    }
}

func (app : &CdmUi) yt_formats_section(b : &mut ViewBuilder, parent : NodeId) {
    var modes = vector<string_view>()
    modes.push("Video + Audio"); modes.push("Video only"); modes.push("Audio only")
    var mode_row = b.row(key_of("cdm_yt_mode_row", KEY_NS_YT + 30u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(parent, mode_row)
    var seg = segmented_control(b, key_of("cdm_yt_mode", KEY_NS_YT + 31u64), SegmentedControlProps.make(modes.as_span(), app.yt_format_mode as u32, CommandId.make(CMD_YT_MODE_BASE), false, "cdm_yt_mode"))
    b.child(mode_row, seg)
    var sw = switch_control(b, key_of("cdm_yt_auto_merge", KEY_NS_YT + 32u64), SwitchProps.make("Auto-merge video + audio", CommandId.make(CMD_YT_AUTO_MERGE), app.yt_auto_merge, false, "cdm_yt_auto_merge"))
    b.child(parent, sw)
    var sw2 = switch_control(b, key_of("cdm_yt_delete_sep", KEY_NS_YT + 33u64), SwitchProps.make("Delete separate files after merge", CommandId.make(CMD_YT_DELETE_SEPARATE), app.yt_delete_separate, false, "cdm_yt_delete_sep"))
    b.child(parent, sw2)

    if(app.yt_format_mode != 2u8) {
        app.yt_label(b, parent, KEY_NS_YT + 34u64, "Video formats")
        app.yt_choice_row(b, parent, KEY_NS_YT + 35u64, "Best quality (auto)", app.yt_selected_video < 0, CommandId.make(CMD_YT_VIDEO_BASE), "cdm_yt_video_best")
        var i : size_t = 0u
        while(i < app.yt_video_formats.size()) {
            var f = app.yt_video_formats.at_ref(i)
            var lbl = f.quality_label()
            var tid = string::make("cdm_yt_video_")
            tid.append_uinteger(i as ubigint)
            var cmd = CommandId.make(0u32)
            // Stay inside the video command range; out-of-range rows render
            // without an action instead of colliding with the audio range.
            if((i as u32) + 1u32 < CMD_YT_VIDEO_CAP) { cmd = CommandId.make(CMD_YT_VIDEO_BASE + (i as u32) + 1u32) }
            app.yt_choice_row(b, parent, KEY_NS_YT + 1000u64 + (i as u64), lbl.to_view(), app.yt_selected_video == i as int, cmd, tid.to_view())
            i = i + 1u
        }
    }
    if(app.yt_format_mode == 2u8 || app.yt_audio_formats.size() > 0u) {
        app.yt_label(b, parent, KEY_NS_YT + 9000u64, "Audio formats")
        app.yt_choice_row(b, parent, KEY_NS_YT + 9001u64, "Best audio (auto)", app.yt_selected_audio < 0, CommandId.make(CMD_YT_AUDIO_BASE), "cdm_yt_audio_best")
        var j : size_t = 0u
        while(j < app.yt_audio_formats.size()) {
            var af = app.yt_audio_formats.at_ref(j)
            var albl = af.quality_label()
            var atid = string::make("cdm_yt_audio_")
            atid.append_uinteger(j as ubigint)
            var acmd = CommandId.make(0u32)
            if((j as u32) + 1u32 < CMD_YT_AUDIO_CAP) { acmd = CommandId.make(CMD_YT_AUDIO_BASE + (j as u32) + 1u32) }
            app.yt_choice_row(b, parent, KEY_NS_YT + 10000u64 + (j as u64), albl.to_view(), app.yt_selected_audio == j as int, acmd, atid.to_view())
            j = j + 1u
        }
    }

    app.yt_quality_row(b, parent, "Min quality", app.yt_min_quality, CMD_YT_MINQ_BASE, KEY_NS_YT + 300u64, "cdm_yt_minq")
    app.yt_quality_row(b, parent, "Max quality", app.yt_max_quality, CMD_YT_MAXQ_BASE, KEY_NS_YT + 320u64, "cdm_yt_maxq")
}

func (app : &CdmUi) yt_quality_row(b : &mut ViewBuilder, parent : NodeId, label : string_view, current : int, base : u32, key_id : u64, tid : string_view) {
    app.yt_label(b, parent, key_id, label)
    var opts = vector<string_view>()
    opts.push("Any"); opts.push("360p"); opts.push("480p"); opts.push("720p")
    opts.push("1080p"); opts.push("1440p"); opts.push("2160p")
    var idx = yt_quality_index(current) as u32
    var seg = segmented_control(b, key_of("cdm_yt_q", key_id + 1u64), SegmentedControlProps.make(opts.as_span(), idx, CommandId.make(base), false, tid))
    b.child(parent, seg)
}

func (app : &CdmUi) yt_options_section(b : &mut ViewBuilder, parent : NodeId) {
    if(app.yt_is_playlist) {
        app.yt_label(b, parent, KEY_NS_YT + 400u64, "Retries per video (link/merge failure)")
        var opts = vector<string_view>()
        opts.push("1"); opts.push("2"); opts.push("3"); opts.push("5"); opts.push("10")
        var seg = segmented_control(b, key_of("cdm_yt_retries", KEY_NS_YT + 401u64), SegmentedControlProps.make(opts.as_span(), yt_retries_index(app.yt_max_retries) as u32, CommandId.make(CMD_YT_RETRIES_BASE), false, "cdm_yt_retries"))
        b.child(parent, seg)
    }
}

// ---- Tools dialog --------------------------------------------------------

func (app : &CdmUi) tool_block(b : &mut ViewBuilder, parent : NodeId, key_id : u64, name : string_view,
                              status : string_view, path_v : string_view, version : string_view,
                              err : string_view, progress : double, install_cmd : u32,
                              install_tid : string_view, progress_tid : string_view) {
    var installed = status.equals_view(string_view::make("installed"))
    var downloading = status.equals_view(string_view::make("downloading"))
    var card = b.column(key_of("cdm_tools_block", key_id), Style.new().width(Dim.Fill()).padding_all(Space.SM).gap(Space.XS).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}).radius(Radius.MD))
    b.child(parent, card)
    var top = b.row(key_of("cdm_tools_block_top", key_id), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(card, top)
    var tone = FeedbackTone.Danger
    if(installed) { tone = FeedbackTone.Success }
    else if(downloading) { tone = FeedbackTone.Info }
    var label = string()
    label.append_view(&name)
    label.append_view(": ")
    if(installed) { label.append_view("available") }
    else if(downloading) { label.append_view("downloading") }
    else { label.append_view("not available") }
    var dot = status_dot(b, key_of("cdm_tools_dot", key_id), StatusDotProps.make(tone, label.to_view(), downloading, ""))
    b.child(top, dot)
    var nm = b.text(key_of("cdm_tools_name", key_id), name, Style.new().width(Dim.Fill()).text(TextRole.BodyStrong).foreground(ColorToken.OnSurface))
    b.child(top, nm)
    var btn_label : string_view = "Install"
    if(installed) { btn_label = "Update" }
    var ib = button(b, key_of("cdm_tools_install", key_id), ButtonProps.make(btn_label, CommandId.make(install_cmd), ButtonVariant.Secondary, ControlSize.Sm, 0u32, downloading, downloading, install_tid))
    b.child(top, ib)

    var path_line = string()
    if(path_v.size() > 0u) { path_line.append_view("Path: "); path_line.append_view(&path_v) }
    if(version.size() > 0u) {
        if(path_line.size() > 0u) { path_line.append_view("  ·  ") }
        path_line.append_view("Version: "); path_line.append_view(&version)
    }
    if(path_line.size() > 0u) {
        var pl = b.text(key_of("cdm_tools_path", key_id), path_line.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap))
        b.child(card, pl)
    }
    if(err.size() > 0u) {
        var el = b.text(key_of("cdm_tools_err", key_id), err, Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).wrap(WrapMode.Wrap))
        b.child(card, el)
    }
    if(downloading) {
        var pct = string(); pct.append_double(progress, 1); pct.append_view("%")
        var pb = progress_bar(b, key_of("cdm_tools_progress", key_id), ProgressBarProps.make(progress as float, 100.0f, downloading && progress <= 0.0, "Tool download", pct.to_view(), true, FeedbackTone.Info, 6.0f, progress_tid))
        b.child(card, pb)
    }
}

func (app : &CdmUi) tools_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    acts.push(DialogAction.make("Done", CommandId.make(CMD_TOOLS_CLOSE), ButtonVariant.Primary, false, "cdm_tools_close"))
    var vw = b.frame_data.viewport.size.width
    var vh = b.frame_data.viewport.size.height
    var dw = UI_DIALOG_WIDTH_ADD
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var bh = vh - 220.0f
    if(bh < 140.0f) { bh = 140.0f }
    if(bh > 380.0f) { bh = 380.0f }
    var d = dialog(b, key_of("cdm_tools_dialog_key", KEY_NS_YT + 500u64), DialogProps.make(true, "Tools", "yt-dlp downloads videos; ffmpeg merges video + audio.", acts.as_span(), CommandId.make(CMD_TOOLS_CLOSE), dw, bh, false, true, true, "cdm_tools_dialog"))
    b.child(root, d.root)
    var tools_scroll = b.scroll(key_of("cdm_tools_scroll", KEY_NS_YT + 601u64), Style.new().width(Dim.Fill()).height(Dim.Fill()), Axis.Vertical)
    b.child(d.body, tools_scroll)
    var col = b.column(key_of("cdm_tools_col", KEY_NS_YT + 501u64), Style.new().width(Dim.Fill()).gap(Space.SM))
    b.child(tools_scroll, col)

    app.tool_block(b, col, KEY_NS_YT + 510u64, "yt-dlp", app.tools_yt_status.to_view(), app.tools_yt_path.to_view(), app.tools_yt_version.to_view(), app.tools_yt_error.to_view(), app.tools_yt_progress, CMD_TOOLS_INSTALL_YTDLP, "cdm_tools_yt_install", "cdm_tools_yt_progress")
    app.tool_block(b, col, KEY_NS_YT + 520u64, "ffmpeg", app.tools_ff_status.to_view(), app.tools_ff_path.to_view(), app.tools_ff_version.to_view(), app.tools_ff_error.to_view(), app.tools_ff_progress, CMD_TOOLS_INSTALL_FFMPEG, "cdm_tools_ff_install", "cdm_tools_ff_progress")

    var ready_text : string_view = "Both tools ready"
    if(!app.tools_both_ready) { ready_text = "Some tools are missing" }
    var rn = b.text(key_of("cdm_tools_ready", KEY_NS_YT + 530u64), ready_text, Style.new().width(Dim.Fill()).text(TextRole.Body).foreground(ColorToken.OnSurface))
    b.child(col, rn)
    if(app.tools_error.size() > 0u) {
        var en = b.text(key_of("cdm_tools_error", KEY_NS_YT + 531u64), app.tools_error.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).wrap(WrapMode.Wrap))
        b.child(col, en)
    }
    if(app.tools_downloading) {
        var pct = string(); pct.append_double(app.tools_dl_progress, 1); pct.append_view("%")
        var pb = progress_bar(b, key_of("cdm_tools_dl_progress", KEY_NS_YT + 532u64), ProgressBarProps.make(app.tools_dl_progress as float, 100.0f, false, "Tool install", pct.to_view(), true, FeedbackTone.Info, 6.0f, "cdm_tools_dl_progress"))
        b.child(col, pb)
    }
}

// ---- playlist card in the queue -----------------------------------------

func (app : &CdmUi) playlist_row_view(b : &mut ViewBuilder, root : NodeId, parent : NodeId,
                                      it : *mut DownloadItem, slot : u32) {
    var st = unsafe(it.state)
    var sk = slot as u64
    // Every button needs a globally unique numeric key id: ui_kit derives its
    // child label key from the parent's id alone, so two buttons sharing an id
    // collide even when their labels differ.
    var kbase = KEY_NS_YT_CARD + sk * 1000000u64
    var card = b.column(key_of("cdm_pl_card", kbase + 1u64), Style.new().width(Dim.Fill()).padding_all(Space.SM).gap(Space.XS).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}).radius(Radius.MD))
    b.child(parent, card)
    var top = b.row(key_of("cdm_pl_top", kbase + 2u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(card, top)
    var name = b.text(key_of("cdm_pl_name", kbase + 3u64), "YouTube playlist", Style.new().width(Dim.Fill()).text(TextRole.BodyStrong).foreground(ColorToken.OnSurface).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(top, name)
    var stname = format_state(st)
    var bd = badge(b, key_of("cdm_pl_badge", kbase + 4u64), BadgeProps.make(stname.to_view(), state_badge_tone(st), BadgeSize.Sm, ""))
    b.child(top, bd)
    // Card-level overflow menu: a playlist container has no row buttons of its
    // own, so Remove / Restart / Open folder live here. The destructive items go
    // through the same confirmation flow as normal rows.
    var menu_btn_tid = slot_test_id(string_view("cdm_pl_menu_btn_"), slot)
    var menu_btn = button(b, key_of("cdm_pl_menu_btn", kbase + 8u64), ButtonProps.make("More", CommandId.make(item_command(slot, ACT_MENU)), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, menu_btn_tid.to_view()))
    b.child(top, menu_btn)
    if(app.menu_slot == slot) {
        var entries = vector<MenuEntry>()
        var t_folder = menu_action_id(slot, ACT_FOLDER)
        var t_restart = menu_action_id(slot, ACT_RESTART)
        var t_remove = menu_action_id(slot, ACT_REMOVE)
        push_menu_item(&mut entries, "Open folder", item_command(slot, ACT_FOLDER), false, t_folder.to_view())
        push_menu_sep(&mut entries)
        push_menu_item(&mut entries, "Restart", item_command(slot, ACT_RESTART), false, t_restart.to_view())
        push_menu_item(&mut entries, "Remove", item_command(slot, ACT_REMOVE), true, t_remove.to_view())
        var menu_tid = slot_test_id(string_view("cdm_pl_menu_"), slot)
        var menu_node = menu(b, key_of("cdm_pl_menu", kbase + 9u64), MenuProps.make(menu_btn, true, entries.as_span(), CommandId.make(CMD_MENU_CLOSE), 0u32, 220.0f, OverlayPlacement.BottomEnd, menu_tid.to_view()))
        // Overlay: hang it off the view root so the queue scroll clip cannot cut
        // off its lower entries (same reason as the row menu).
        b.child(root, menu_node)
    }

    var total = unsafe(it.total_bytes)
    var down = unsafe(it.downloaded_bytes)
    var plabel = string()
    var pct_i = 0
    if(total > 0) { pct_i = ((down * 100) / total) as int }
    var pct_s = int_to_string(pct_i)
    plabel.append_string(&pct_s); plabel.append_view("%")
    var pb = progress_bar(b, key_of("cdm_pl_progress", kbase + 5u64), ProgressBarProps.make(down as float, total as float, total <= 0, "", plabel.to_view(), true, state_progress_tone(st), UI_PROGRESS_HEIGHT, ""))
    b.child(card, pb)

    var is_active = app.yt_pl_container_id.size() > 0u && unsafe(it.id.equals(&app.yt_pl_container_id))
    var vid_count : size_t = 0u
    if(is_active) { vid_count = app.yt_pl_videos.size() }
    var count_s = string(); count_s.append_integer(vid_count as bigint)
    var toggle_label = string::make("Show videos (")
    toggle_label.append_string(&count_s); toggle_label.append_view(")")
    if(app.yt_pl_expanded) { toggle_label = string::make("Hide videos") }
    var tb = button(b, key_of("cdm_pl_toggle", kbase + 6u64), ButtonProps.make(toggle_label.to_view(), CommandId.make(CMD_PL_TOGGLE), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_pl_toggle"))
    b.child(card, tb)

    if(app.yt_pl_expanded) {
        var list = b.column(key_of("cdm_pl_list", kbase + 7u64), Style.new().width(Dim.Fill()).gap(Space.XS))
        b.child(card, list)
        var i : size_t = 0u
        while(i < app.yt_pl_videos.size()) {
            var pv = app.yt_pl_videos.at_ref(i)
            app.pl_video_row(b, list, pv, kbase + 1000u64 + (i as u64) * 20u64)
            i = i + 1u
        }
    }
}

func (app : &CdmUi) pl_video_row(b : &mut ViewBuilder, parent : NodeId, pv : &YtPlVideoView, key_id : u64) {
    var row = b.column(key_of("cdm_plv_row", key_id + 1u64), Style.new().width(Dim.Fill()).padding_all(Space.XS).gap(Space.XXS).background(ColorToken.SurfaceSunken).radius(Radius.SM))
    b.child(parent, row)
    var top = b.row(key_of("cdm_plv_top", key_id + 2u64), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    b.child(row, top)
    var title = b.text(key_of("cdm_plv_title", key_id + 3u64), pv.title.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Body).foreground(ColorToken.OnSurface).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(top, title)
    var state_tone = BadgeTone.Neutral
    if(pv.state.equals_view(string_view::make("failed"))) { state_tone = BadgeTone.Danger }
    else if(pv.state.equals_view(string_view::make("downloading"))) { state_tone = BadgeTone.Primary }
    else if(pv.state.equals_view(string_view::make("done"))) { state_tone = BadgeTone.Neutral }
    var sb = badge(b, key_of("cdm_plv_state", key_id + 4u64), BadgeProps.make(pv.state.to_view(), state_tone, BadgeSize.Sm, ""))
    b.child(top, sb)

    var pb = progress_bar(b, key_of("cdm_plv_progress", key_id + 5u64), ProgressBarProps.make(pv.progress as float, 100.0f, false, "", "", false, FeedbackTone.Info, 4.0f, ""))
    b.child(row, pb)

    var acts = b.row(key_of("cdm_plv_acts", key_id + 6u64), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    b.child(row, acts)
    var merge_txt = string()
    if(pv.merge_status.size() > 0u) { merge_txt.append_view("Merge: "); merge_txt.append_string(&pv.merge_status) }
    if(pv.merge_error.size() > 0u) { merge_txt.append_view(" — "); merge_txt.append_string(&pv.merge_error) }
    if(merge_txt.size() > 0u) {
        var mn = b.text(key_of("cdm_plv_merge", key_id + 7u64), merge_txt.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
        b.child(acts, mn)
    }
    if(pv.state.equals_view(string_view::make("failed")) && pv.index >= 0 && (pv.index as u32) < CMD_PL_ITEM_CAP) {
        var rb = button(b, key_of("cdm_plv_retry", key_id + 8u64), ButtonProps.make("Retry", CommandId.make(CMD_PL_RETRY_BASE + pv.index as u32), ButtonVariant.Primary, ControlSize.Sm, 0u32, false, false, "cdm_plv_retry"))
        b.child(acts, rb)
    }
    if((pv.merge_status.equals_view(string_view::make("merged")) || pv.state.equals_view(string_view::make("done"))) && pv.index >= 0 && (pv.index as u32) < CMD_PL_ITEM_CAP) {
        var ob = button(b, key_of("cdm_plv_open", key_id + 9u64), ButtonProps.make("Open", CommandId.make(CMD_PL_OPEN_BASE + pv.index as u32), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_plv_open"))
        b.child(acts, ob)
    }
}

} // end namespace cdm
