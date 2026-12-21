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
    var fg = ColorToken.OnSurface
    var mark = ColorToken.BorderStrong
    if(selected) { bg = ColorToken.Selection; mark = ColorToken.Primary }
    var row = b.row(key_of("cdm_yt_choice", key_id), Style.new().width(Dim.Fill()).height(Dim.Px(30.0f)).padding(Insets{left:8.0f,top:0.0f,right:8.0f,bottom:0.0f}).gap(Space.SM).align_items(Align.Center).background(bg).radius(Radius.SM))
    b.child(parent, row)
    var dot = b.row(key_of("cdm_yt_choice_dot", key_id), Style.new().width(Dim.Px(7.0f)).height(Dim.Px(7.0f)).radius(Radius.Full).background(mark))
    b.child(row, dot)
    var t = b.text(key_of("cdm_yt_choice_t", key_id), label, Style.new().width(Dim.Fill()).text(TextRole.Label).foreground(fg).wrap(WrapMode.Wrap).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(row, t)
    b.focusable(row, 0i32)
    if(cmd.is_valid()) { b.command(row, cmd) }
    if(tid.size() > 0u) { b.test_id(row, tid) }
    b.state_style(row, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken))
    b.semantics(row, control_sem(Role.ListItem, label, false, false, selected))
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
    var row = b.row(key_of("cdm_yt_entry_row", key_id), Style.new().width(Dim.Fill()).height(Dim.Px(30.0f)).padding(Insets{left:6.0f,top:0.0f,right:6.0f,bottom:0.0f}).gap(Space.SM).align_items(Align.Center).radius(Radius.SM))
    b.child(parent, row)
    var box_bg = ColorToken.SurfaceRaised
    var box_edge = ColorToken.BorderStrong
    if(checked) { box_bg = ColorToken.Primary; box_edge = ColorToken.Primary }
    var box = b.row(key_of("cdm_yt_entry_box", key_id), Style.new().width(Dim.Px(14.0f)).height(Dim.Px(14.0f)).align_items(Align.Center).justify(Justify.Center).background(box_bg).border(Border{width:1.0f,color:box_edge}).radius(Radius.XS))
    b.child(row, box)
    if(checked) {
        var ck = icon(b, key_of("cdm_yt_entry_check", key_id), IconProps.make(cdm_icon(string_view::make("check")), "", Space.None, ColorToken.OnPrimary))
        b.child(box, ck)
    }
    var t = b.text(key_of("cdm_yt_entry_label", key_id), label, Style.new().width(Dim.Fill()).text(TextRole.Body).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(row, t)
    b.focusable(row, 0i32)
    if(cmd.is_valid()) { b.command(row, cmd) }
    if(tid.size() > 0u) { b.test_id(row, tid) }
    b.state_style(row, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken))
    b.semantics(row, control_sem(Role.Checkbox, label, false, checked, false))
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
    var bh = vh - 210.0f
    if(bh < 160.0f) { bh = 160.0f }
    if(bh > 520.0f) { bh = 520.0f }
    var has_scrollable = app.yt_has_info || app.yt_downloading || app.yt_loading
    var d = cdm_dialog(b, key_of("cdm_yt_dialog_key", KEY_NS_YT + 1u64), "YouTube", "Fetch a video or playlist, then download it.", acts.as_span(), CommandId.make(CMD_YT_CLOSE), dw, bh, false, Role.Dialog, "cdm_yt_dialog", has_scrollable && bh < 520.0f)
    b.child(root, d.root)
    var col = b.column(key_of("cdm_yt_form", KEY_NS_YT + 2u64), Style.new().width(Dim.Fill()).padding(Insets{left:0.0f,top:0.0f,right:4.0f,bottom:24.0f}).gap(Space.LG))
    b.child(d.body, col)

    // Source: URL field plus fetch / cancel.
    var src = dlg_section(b, col, key_of("cdm_yt_sec_src", KEY_NS_YT + 600u64), "Source", "", "")
    app.field_view(b, src, k_yt_url(), "YouTube URL", app.yt_url.to_view(), "https://youtube.com/watch?v=...", "cdm_yt_url")
    var url_actions = b.row(key_of("cdm_yt_url_actions", KEY_NS_YT + 3u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(src, url_actions)

    if(app.yt_loading) {
        var spin = spinner(b, key_of("cdm_yt_spinner", KEY_NS_YT + 4u64), SpinnerProps.make(UI_ROW_SPINNER, "Fetching info", FeedbackTone.Info, true, "cdm_yt_spinner"))
        b.child(url_actions, spin)
        var lt = b.text(key_of("cdm_yt_loading_text", KEY_NS_YT + 5u64), "Fetching video info…", Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
        b.child(url_actions, lt)
        var cb = cdm_button(b, key_of("cdm_yt_cancel_info", KEY_NS_YT + 6u64), ButtonProps.make("Cancel", CommandId.make(CMD_YT_CANCEL_INFO), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_yt_cancel_info"))
        b.child(url_actions, cb)
    } else {
        var fb = cdm_button(b, key_of("cdm_yt_fetch", KEY_NS_YT + 7u64), ButtonProps.make("Fetch info", CommandId.make(CMD_YT_FETCH), ButtonVariant.Secondary, ControlSize.Sm, 0u32, false, false, "cdm_yt_fetch"))
        b.child(url_actions, fb)
    }
    inline_error(b, src, key_of("cdm_yt_error_row", KEY_NS_YT + 8u64), app.yt_error.to_view(), "cdm_yt_error")

    if(app.yt_has_info) {
        var info = dlg_section(b, col, key_of("cdm_yt_sec_info", KEY_NS_YT + 601u64), "Details", "", "")
        var card = b.column(key_of("cdm_yt_info_card", KEY_NS_YT + 602u64), Style.new().width(Dim.Fill()).padding_all(Space.SM).gap(Space.XXS).background(ColorToken.SurfaceSunken).radius(Radius.SM))
        b.child(info, card)
        var title_node = b.text(key_of("cdm_yt_title", KEY_NS_YT + 9u64), app.yt_title.to_view(), Style.new().width(Dim.Fill()).text(TextRole.BodyStrong).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap).max_lines(2u16).text_overflow(TextOverflow.Ellipsis))
        b.child(card, title_node)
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
            b.child(card, mn)
        }

        if(app.yt_is_playlist) { app.yt_playlist_section(b, col) }
        else { app.yt_formats_section(b, col) }
        app.yt_options_section(b, col)
    }

    if(app.yt_downloading) {
        var prog = dlg_section(b, col, key_of("cdm_yt_sec_prog", KEY_NS_YT + 603u64), "Progress", "", "")
        var pct = string(); pct.append_double(app.yt_dl_progress, 1); pct.append_view("%")
        var pb = progress_bar(b, key_of("cdm_yt_progress", KEY_NS_YT + 11u64), ProgressBarProps.make(app.yt_dl_progress as float, 100.0f, false, "YouTube download", pct.to_view(), true, FeedbackTone.Info, UI_PROGRESS_HEIGHT, "cdm_yt_progress"))
        b.child(prog, pb)
        app.yt_status_line(b, prog, KEY_NS_YT + 12u64, app.yt_dl_status.to_view())
        inline_error(b, prog, key_of("cdm_yt_dl_error_row", KEY_NS_YT + 13u64), app.yt_dl_error.to_view(), "cdm_yt_dl_error")
    }
}

func (app : &CdmUi) yt_playlist_section(b : &mut ViewBuilder, parent : NodeId) {
    var sec = dlg_section(b, parent, key_of("cdm_yt_sec_pl", KEY_NS_YT + 604u64), "Playlist", "Choose the videos to download.", "")
    var bar = b.row(key_of("cdm_yt_pl_bar", KEY_NS_YT + 20u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(sec, bar)
    var sa = cdm_button(b, key_of("cdm_yt_sel_all", KEY_NS_YT + 21u64), ButtonProps.make("Select all", CommandId.make(CMD_YT_SELECT_ALL), ButtonVariant.Secondary, ControlSize.Sm, 0u32, false, false, "cdm_yt_sel_all"))
    b.child(bar, sa)
    var da = cdm_button(b, key_of("cdm_yt_desel_all", KEY_NS_YT + 22u64), ButtonProps.make("Deselect all", CommandId.make(CMD_YT_DESELECT_ALL), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_yt_desel_all"))
    b.child(bar, da)
    var cnt = string()
    var n = string(); n.append_integer(app.selected_yt_entry_count() as bigint)
    var tot = string(); tot.append_integer(app.yt_entries.size() as bigint)
    cnt.append_string(&n); cnt.append_view(" / "); cnt.append_string(&tot); cnt.append_view(" selected")
    var cn = b.text(key_of("cdm_yt_sel_count", KEY_NS_YT + 23u64), cnt.to_view(), Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
    b.child(bar, cn)

    var list = b.column(key_of("cdm_yt_entries", KEY_NS_YT + 25u64), Style.new().width(Dim.Fill()).gap(Space.XXS))
    b.child(sec, list)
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
    var sec = dlg_section(b, parent, key_of("cdm_yt_sec_fmt", KEY_NS_YT + 605u64), "Format", "Pick the stream to download.", "")
    var modes = vector<string_view>()
    modes.push("Video + Audio"); modes.push("Video only"); modes.push("Audio only")
    var mode_row = b.row(key_of("cdm_yt_mode_row", KEY_NS_YT + 30u64), Style.new().width(Dim.Fill()))
    b.child(sec, mode_row)
    var seg = segmented_control(b, key_of("cdm_yt_mode", KEY_NS_YT + 31u64), SegmentedControlProps.make(modes.as_span(), app.yt_format_mode as u32, CommandId.make(CMD_YT_MODE_BASE), false, "cdm_yt_mode"))
    cdm_pad_segment(b, key_of("cdm_yt_mode", KEY_NS_YT + 31u64), modes.size(), ControlSize.Sm)
    b.child(mode_row, seg)
    app.toggle_row(b, sec, key_of("cdm_yt_auto_merge", KEY_NS_YT + 32u64), "Auto-merge video + audio", app.yt_auto_merge, CMD_YT_AUTO_MERGE, "cdm_yt_auto_merge")
    app.toggle_row(b, sec, key_of("cdm_yt_delete_sep", KEY_NS_YT + 33u64), "Delete separate files after merge", app.yt_delete_separate, CMD_YT_DELETE_SEPARATE, "cdm_yt_delete_sep")

    if(app.yt_format_mode != 2u8) {
        app.yt_label(b, sec, KEY_NS_YT + 34u64, "Video formats")
        app.yt_choice_row(b, sec, KEY_NS_YT + 35u64, "Best quality (auto)", app.yt_selected_video < 0, CommandId.make(CMD_YT_VIDEO_BASE), "cdm_yt_video_best")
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
            app.yt_choice_row(b, sec, KEY_NS_YT + 1000u64 + (i as u64), lbl.to_view(), app.yt_selected_video == i as int, cmd, tid.to_view())
            i = i + 1u
        }
    }
    if(app.yt_format_mode == 2u8 || app.yt_audio_formats.size() > 0u) {
        app.yt_label(b, sec, KEY_NS_YT + 9000u64, "Audio formats")
        app.yt_choice_row(b, sec, KEY_NS_YT + 9001u64, "Best audio (auto)", app.yt_selected_audio < 0, CommandId.make(CMD_YT_AUDIO_BASE), "cdm_yt_audio_best")
        var j : size_t = 0u
        while(j < app.yt_audio_formats.size()) {
            var af = app.yt_audio_formats.at_ref(j)
            var albl = af.quality_label()
            var atid = string::make("cdm_yt_audio_")
            atid.append_uinteger(j as ubigint)
            var acmd = CommandId.make(0u32)
            if((j as u32) + 1u32 < CMD_YT_AUDIO_CAP) { acmd = CommandId.make(CMD_YT_AUDIO_BASE + (j as u32) + 1u32) }
            app.yt_choice_row(b, sec, KEY_NS_YT + 10000u64 + (j as u64), albl.to_view(), app.yt_selected_audio == j as int, acmd, atid.to_view())
            j = j + 1u
        }
    }

    app.yt_quality_row(b, sec, "Min quality", app.yt_min_quality, CMD_YT_MINQ_BASE, KEY_NS_YT + 300u64, "cdm_yt_minq")
    app.yt_quality_row(b, sec, "Max quality", app.yt_max_quality, CMD_YT_MAXQ_BASE, KEY_NS_YT + 320u64, "cdm_yt_maxq")
}

func (app : &CdmUi) yt_quality_row(b : &mut ViewBuilder, parent : NodeId, label : string_view, current : int, base : u32, key_id : u64, tid : string_view) {
    var opts = vector<string_view>()
    opts.push("Any"); opts.push("360p"); opts.push("480p"); opts.push("720p")
    opts.push("1080p"); opts.push("1440p"); opts.push("2160p")
    var idx = yt_quality_index(current) as u32
    app.segment_row(b, parent, key_of("cdm_yt_q", key_id + 1u64), label, opts.as_span(), idx, base, tid)
}

func (app : &CdmUi) yt_options_section(b : &mut ViewBuilder, parent : NodeId) {
    if(app.yt_is_playlist) {
        var sec = dlg_section(b, parent, key_of("cdm_yt_sec_opts", KEY_NS_YT + 606u64), "Options", "", "")
        var opts = vector<string_view>()
        opts.push("1"); opts.push("2"); opts.push("3"); opts.push("5"); opts.push("10")
        app.segment_row(b, sec, key_of("cdm_yt_retries", KEY_NS_YT + 401u64), "Retries per video", opts.as_span(), yt_retries_index(app.yt_max_retries) as u32, CMD_YT_RETRIES_BASE, "cdm_yt_retries")
    }
}

// ---- Tools dialog --------------------------------------------------------

func (app : &CdmUi) tool_block(b : &mut ViewBuilder, parent : NodeId, key_id : u64, name : string_view,
                              status : string_view, path_v : string_view, version : string_view,
                              err : string_view, progress : double, install_cmd : u32,
                              install_tid : string_view, progress_tid : string_view) {
    var installed = status.equals_view(string_view::make("installed"))
    var downloading = status.equals_view(string_view::make("downloading"))
    var card = b.column(key_of("cdm_tools_block", key_id), Style.new().width(Dim.Fill()).padding_all(Space.MD).gap(Space.SM).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}).radius(Radius.MD))
    b.child(parent, card)

    var top = b.row(key_of("cdm_tools_block_top", key_id), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(card, top)
    var tone = FeedbackTone.Danger
    var state_label : string_view = "Not installed"
    if(installed) { tone = FeedbackTone.Success; state_label = "Installed" }
    else if(downloading) { tone = FeedbackTone.Info; state_label = "Downloading" }
    var nm = b.text(key_of("cdm_tools_name", key_id), name, Style.new().width(Dim.Fill()).text(TextRole.BodyStrong).foreground(ColorToken.OnSurface))
    b.child(top, nm)
    var dot = status_dot(b, key_of("cdm_tools_dot", key_id), StatusDotProps.make(tone, state_label, downloading, ""))
    b.child(top, dot)
    var btn_label : string_view = "Install"
    if(installed) { btn_label = "Update" }
    var ib = cdm_button(b, key_of("cdm_tools_install", key_id), ButtonProps.make(btn_label, CommandId.make(install_cmd), ButtonVariant.Secondary, ControlSize.Sm, 0u32, downloading, downloading, install_tid))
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
    var bh = vh - 240.0f
    if(bh < 140.0f) { bh = 140.0f }
    if(bh > 240.0f) { bh = 240.0f }
    var d = cdm_dialog(b, key_of("cdm_tools_dialog_key", KEY_NS_YT + 500u64), "Tools", "yt-dlp downloads videos; ffmpeg merges video + audio.", acts.as_span(), CommandId.make(CMD_TOOLS_CLOSE), dw, bh, false, Role.Dialog, "cdm_tools_dialog", bh < 220.0f)
    b.child(root, d.root)
    var col = b.column(key_of("cdm_tools_col", KEY_NS_YT + 501u64), Style.new().width(Dim.Fill()).padding(Insets{left:0.0f,top:0.0f,right:4.0f,bottom:24.0f}).gap(Space.MD))
    b.child(d.body, col)

    app.tool_block(b, col, KEY_NS_YT + 510u64, "yt-dlp", app.tools_yt_status.to_view(), app.tools_yt_path.to_view(), app.tools_yt_version.to_view(), app.tools_yt_error.to_view(), app.tools_yt_progress, CMD_TOOLS_INSTALL_YTDLP, "cdm_tools_yt_install", "cdm_tools_yt_progress")
    app.tool_block(b, col, KEY_NS_YT + 520u64, "ffmpeg", app.tools_ff_status.to_view(), app.tools_ff_path.to_view(), app.tools_ff_version.to_view(), app.tools_ff_error.to_view(), app.tools_ff_progress, CMD_TOOLS_INSTALL_FFMPEG, "cdm_tools_ff_install", "cdm_tools_ff_progress")

    var ready_tone = FeedbackTone.Warning
    var ready_text : string_view = "Both tools ready"
    if(app.tools_both_ready) { ready_tone = FeedbackTone.Success }
    else { ready_text = "Some tools are missing" }
    var ready_row = b.row(key_of("cdm_tools_ready_row", KEY_NS_YT + 533u64), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    b.child(col, ready_row)
    var rdot = status_dot(b, key_of("cdm_tools_ready_dot", KEY_NS_YT + 534u64), StatusDotProps.make(ready_tone, ready_text, false, "cdm_tools_ready"))
    b.child(ready_row, rdot)
    inline_error(b, col, key_of("cdm_tools_error_row", KEY_NS_YT + 531u64), app.tools_error.to_view(), "cdm_tools_error")
    if(app.tools_downloading) {
        var pct = string(); pct.append_double(app.tools_dl_progress, 1); pct.append_view("%")
        var pb = progress_bar(b, key_of("cdm_tools_dl_progress", KEY_NS_YT + 532u64), ProgressBarProps.make(app.tools_dl_progress as float, 100.0f, false, "Tool install", pct.to_view(), true, FeedbackTone.Info, 6.0f, "cdm_tools_dl_progress"))
        b.child(col, pb)
    }
}

// ---- playlist card in the queue -----------------------------------------
// The container renders as a normal queue row (same columns as every other
// row) followed by indented child rows, so a playlist does not break the
// table rhythm. Test ids are the UI contract: cdm_pl_toggle, cdm_pl_menu_btn_*,
// cdm_pl_menu_*, cdm_plv_retry, cdm_plv_open.

func pl_state_tone(state : string_view) : BadgeTone {
    if(state.equals_view(string_view::make("failed"))) { return BadgeTone.Danger }
    if(state.equals_view(string_view::make("downloading"))) { return BadgeTone.Primary }
    if(state.equals_view(string_view::make("done"))) { return BadgeTone.Neutral }
    return BadgeTone.Neutral
}

func pl_state_color(state : string_view) : ColorToken {
    if(state.equals_view(string_view::make("failed"))) { return ColorToken.Danger }
    if(state.equals_view(string_view::make("downloading"))) { return ColorToken.Primary }
    if(state.equals_view(string_view::make("done"))) { return ColorToken.Success }
    return ColorToken.OnSurfaceMuted
}

func (app : &CdmUi) playlist_row_view(b : &mut ViewBuilder, root : NodeId, parent : NodeId,
                                      it : *mut DownloadItem, slot : u32) {
    var st = unsafe(it.state)
    var sk = slot as u64
    // Every button needs a globally unique numeric key id: ui_kit derives its
    // child label key from the parent's id alone, so two buttons sharing an id
    // collide even when their labels differ.
    var kbase = KEY_NS_YT_CARD + sk * 1000000u64
    var vw = b.frame_data.viewport.size.width
    var m = queue_metrics(vw)
    var name_w = queue_name_width(vw)
    var block = b.column(key_of("cdm_pl_card", kbase + 1u64), Style.new().width(Dim.Fill()))
    b.child(parent, block)

    var row = b.row(key_of("cdm_pl_row", kbase + 2u64), Style.new().width(Dim.Fill()).height(Dim.Px(UI_QUEUE_ROW_HEIGHT)).padding(Insets{left:12.0f,top:0.0f,right:12.0f,bottom:0.0f}).gap(m.gap).align_items(Align.Center).background(ColorToken.SurfaceRaised).clip(true))
    b.child(block, row)

    var tile = b.row(key_of("cdm_pl_tile", kbase + 3u64), Style.new().width(Dim.Px(UI_TILE_SIZE)).height(Dim.Px(UI_TILE_SIZE)).align_items(Align.Center).justify(Justify.Center).background(ColorToken.SurfaceSunken).radius(Radius.SM))
    b.child(row, tile)
    var ti = icon(b, key_of("cdm_pl_tile_icon", kbase + 4u64), IconProps.make(cdm_icon(string_view::make("menu")), "Playlist", Space.SM, ColorToken.OnSurfaceMuted))
    b.child(tile, ti)

    var name_col = b.column(key_of("cdm_pl_name_col", kbase + 5u64), Style.new().width(Dim.Px(name_w)).gap(Space.XXS).clip(true))
    b.child(row, name_col)
    var title_row = b.row(key_of("cdm_pl_title_row", kbase + 6u64), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    b.child(name_col, title_row)
    var expanded = app.yt_pl_expanded
    var chev = string_view::make("chevron-right")
    if(expanded) { chev = string_view::make("chevron-down") }
    var _tg = app.icon_action(b, title_row, key_of("cdm_pl_toggle", kbase + 7u64), CommandId.make(CMD_PL_TOGGLE), chev, string_view::make("Toggle videos"), string_view::make("cdm_pl_toggle"), UI_ICON_BTN)
    var title_s = unsafe(it.display_filename())
    if(title_s.size() == 0u) { title_s = string::make("YouTube playlist") }
    // Definite width (24 px disclosure + 4 px gap) so the shaper really
    // ellipsizes instead of spilling into the next column at narrow widths.
    var title_w = name_w - 28.0f
    if(title_w < 60.0f) { title_w = 60.0f }
    var title = b.text(key_of("cdm_pl_name", kbase + 8u64), title_s.to_view(), Style.new().width(Dim.Px(title_w)).text(TextRole.Label).weight(FontWeight.Semibold).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(title_row, title)

    var is_active = app.yt_pl_container_id.size() > 0u && unsafe(it.id.equals(&app.yt_pl_container_id))
    var vid_count : size_t = 0u
    if(is_active) { vid_count = app.yt_pl_videos.size() }
    var done_count : size_t = 0u
    if(is_active) {
        var di : size_t = 0u
        while(di < app.yt_pl_videos.size()) {
            var dv = app.yt_pl_videos.at_ref(di)
            if(dv.state.equals_view(string_view::make("done"))) { done_count = done_count + 1u }
            di = di + 1u
        }
    }
    var meta = string()
    var host = host_of(unsafe(it.url.to_view()))
    meta.append_view(&host)
    meta.append_view(" · YouTube · ")
    meta.append_uinteger(vid_count as ubigint)
    meta.append_view(" videos · ")
    meta.append_uinteger(done_count as ubigint)
    meta.append_view(" of ")
    meta.append_uinteger(vid_count as ubigint)
    meta.append_view(" complete")
    var meta_n = b.text(key_of("cdm_pl_meta", kbase + 11u64), meta.to_view(), Style.new().width(Dim.Px(name_w)).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(name_col, meta_n)

    var status_col = b.row(key_of("cdm_pl_status_col", kbase + 12u64), Style.new().width(Dim.Px(m.status)).align_items(Align.Center).clip(true))
    b.child(row, status_col)
    app.state_pill(b, status_col, key_of("cdm_pl_badge", kbase + 13u64), st, string_view(), m.status)

    var total = unsafe(it.total_bytes)
    var down = unsafe(it.downloaded_bytes)
    var size_main = format_bytes(down)
    var size_sub = string()
    if(total > 0) { size_sub.append_view("of "); var tb = format_bytes(total); size_sub.append_string(&tb) }
    else { size_sub.append_view("unknown size") }
    app.stat_cell(b, row, key_of("cdm_pl_size", kbase + 14u64), kbase + 14u64, m.size, size_main.to_view(), size_sub.to_view(), ColorToken.OnSurfaceMuted)

    var speed = unsafe(it.speed_bytes_per_sec)
    var spd_main = string::make("0 B/s")
    if(speed > 0) { spd_main = format_speed(speed) }
    var spd_sub = string()
    if(total > down && speed > 0) {
        var eta = format_eta(total - down, speed)
        if(eta.size() > 0u) { spd_sub.append_view("ETA "); spd_sub.append_string(&eta) }
    }
    if(spd_sub.size() == 0u) { spd_sub.append_view("playlist") }
    app.stat_cell(b, row, key_of("cdm_pl_speed", kbase + 15u64), kbase + 15u64, m.speed, spd_main.to_view(), spd_sub.to_view(), ColorToken.OnSurfaceMuted)

    var no_segs = vector<SegView>()
    app.progress_cell(b, row, key_of("cdm_pl_progress", kbase + 16u64), slot, st, down, total, &no_segs, string_view(), m.progress, false)

    var acts = b.row(key_of("cdm_pl_acts", kbase + 17u64), Style.new().width(Dim.Px(m.actions)).gap(Space.XXS).align_items(Align.Center).justify(Justify.End))
    b.child(row, acts)
    var menu_btn_tid = slot_test_id(string_view("cdm_pl_menu_btn_"), slot)
    var menu_btn = app.icon_action(b, acts, key_of("cdm_pl_menu_btn", kbase + 18u64), CommandId.make(item_command(slot, ACT_MENU)), string_view::make("more-horizontal"), string_view::make("More"), menu_btn_tid.to_view(), UI_ICON_BTN)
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
        var menu_node = menu(b, key_of("cdm_pl_menu", kbase + 19u64), MenuProps.make(menu_btn, true, entries.as_span(), CommandId.make(CMD_MENU_CLOSE), 0u32, 220.0f, OverlayPlacement.BottomEnd, menu_tid.to_view()))
        // Overlay: hang it off the view root so the queue scroll clip cannot cut
        // off its lower entries (same reason as the row menu).
        b.child(root, menu_node)
    }

    if(expanded) {
        var list = b.column(key_of("cdm_pl_list", kbase + 20u64), Style.new().width(Dim.Fill()))
        b.child(block, list)
        var i : size_t = 0u
        while(i < app.yt_pl_videos.size()) {
            var pv = app.yt_pl_videos.at_ref(i)
            app.pl_video_row(b, list, pv, kbase + 1000u64 + (i as u64) * 100u64)
            i = i + 1u
        }
    }
}

func (app : &CdmUi) pl_video_row(b : &mut ViewBuilder, parent : NodeId, pv : &YtPlVideoView, key_id : u64) {
    var vw = b.frame_data.viewport.size.width
    var m = queue_metrics(vw)
    var line = b.row(key_of("cdm_plv_line", key_id + 1u64), Style.new().width(Dim.Fill()).height(Dim.Px(1.0f)).background(ColorToken.Border))
    b.child(parent, line)
    var row = b.row(key_of("cdm_plv_row", key_id + 2u64), Style.new().width(Dim.Fill()).height(Dim.Px(42.0f)).padding(Insets{left:24.0f,top:0.0f,right:12.0f,bottom:0.0f}).gap(Space.MD).align_items(Align.Center).background(ColorToken.Surface))
    b.child(parent, row)

    var idx = string()
    var shown = pv.index + 1
    if(shown < 10) { idx.append('0') }
    idx.append_integer(shown as bigint)
    var idx_n = b.text(key_of("cdm_plv_index", key_id + 3u64), idx.to_view(), Style.new().width(Dim.Px(20.0f)).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
    b.child(row, idx_n)

    var name_col = b.column(key_of("cdm_plv_name_col", key_id + 4u64), Style.new().width(Dim.Fill()).gap(Space.XXS))
    b.child(row, name_col)
    var title_row = b.row(key_of("cdm_plv_title_row", key_id + 5u64), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    b.child(name_col, title_row)
    var vic = icon(b, key_of("cdm_plv_icon", key_id + 6u64), IconProps.make(cdm_icon(string_view::make("play")), "Video", Space.SM, ColorToken.OnSurfaceMuted))
    b.child(title_row, vic)
    var title = b.text(key_of("cdm_plv_title", key_id + 7u64), pv.title.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(title_row, title)
    var merge_txt = string()
    if(pv.merge_status.size() > 0u) { merge_txt.append_view("Merge: "); merge_txt.append_string(&pv.merge_status) }
    if(pv.merge_error.size() > 0u) { merge_txt.append_view(" — "); merge_txt.append_string(&pv.merge_error) }
    if(merge_txt.size() > 0u) {
        var mn = b.text(key_of("cdm_plv_merge", key_id + 8u64), merge_txt.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
        b.child(name_col, mn)
    }

    var state_row = b.row(key_of("cdm_plv_state_row", key_id + 9u64), Style.new().width(Dim.Px(80.0f)).gap(Space.XS).align_items(Align.Center))
    b.child(row, state_row)
    var sdot = b.row(key_of("cdm_plv_dot", key_id + 10u64), Style.new().width(Dim.Px(5.0f)).height(Dim.Px(5.0f)).radius(Radius.Full).background(pl_state_color(pv.state.to_view())))
    b.child(state_row, sdot)
    var stext = b.text(key_of("cdm_plv_state", key_id + 11u64), pv.state.to_view(), Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurface).max_lines(1u16))
    b.child(state_row, stext)

    var prog_col = b.row(key_of("cdm_plv_progress", key_id + 12u64), Style.new().width(Dim.Px(m.progress)).gap(Space.SM).align_items(Align.Center))
    b.child(row, prog_col)
    var bar_w = m.progress - 30.0f - 8.0f
    if(bar_w < 8.0f) { bar_w = 8.0f }
    var track = b.row(key_of("cdm_plv_track", key_id + 13u64), Style.new().width(Dim.Px(bar_w)).height(Dim.Px(4.0f)).background(ColorToken.SurfaceSunken).radius(Radius.Full))
    b.child(prog_col, track)
    var pr = pv.progress as float
    if(pr < 0.0f) { pr = 0.0f }
    if(pr > 100.0f) { pr = 100.0f }
    var fill = b.row(key_of("cdm_plv_fill", key_id + 14u64), Style.new().width(Dim.Px(bar_w * pr / 100.0f)).height(Dim.Fill()).background(pl_state_color(pv.state.to_view())).radius(Radius.Full))
    b.child(track, fill)
    var pct = string(); pct.append_integer(pr as bigint); pct.append_view("%")
    var pct_n = b.text(key_of("cdm_plv_pct", key_id + 15u64), pct.to_view(), Style.new().width(Dim.Px(30.0f)).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
    b.child(prog_col, pct_n)

    var acts = b.row(key_of("cdm_plv_acts", key_id + 16u64), Style.new().width(Dim.Px(m.actions)).gap(Space.XXS).align_items(Align.Center).justify(Justify.End))
    b.child(row, acts)
    if(pv.state.equals_view(string_view::make("failed")) && pv.index >= 0 && (pv.index as u32) < CMD_PL_ITEM_CAP) {
        var _rb = app.icon_action(b, acts, key_of("cdm_plv_retry", key_id + 17u64), CommandId.make(CMD_PL_RETRY_BASE + pv.index as u32), string_view::make("download"), string_view::make("Retry"), string_view::make("cdm_plv_retry"), UI_ICON_BTN)
    }
    if((pv.merge_status.equals_view(string_view::make("merged")) || pv.state.equals_view(string_view::make("done"))) && pv.index >= 0 && (pv.index as u32) < CMD_PL_ITEM_CAP) {
        var _ob = app.icon_action(b, acts, key_of("cdm_plv_open", key_id + 18u64), CommandId.make(CMD_PL_OPEN_BASE + pv.index as u32), string_view::make("file"), string_view::make("Open"), string_view::make("cdm_plv_open"), UI_ICON_BTN)
    }
}

} // end namespace cdm
