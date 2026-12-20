// ChemicalDM — native UI views.
//
// Pure view-building helpers for CdmUi. `view` must not mutate the model or
// dispatch commands: interactive nodes only carry CommandIds, which `update`
// turns into state changes.

public namespace cdm {

using std::string;
using std::string_view;
using std::vector;
using std::ordered_map;
using std::Option;
using std::Result;

func u32_to_string(v : u32) : string {
    var s = string()
    s.append_uinteger(v as ubigint)
    return s
}

func state_badge_tone(state : int) : BadgeTone {
    if(state == STATE_DOWNLOADING) { return BadgeTone.Primary }
    // Success/OnSuccess is only 4.45:1 in the light theme under the audit's
    // luminance curve (below the 4.5 text minimum); Neutral is 14.9:1 light
    // and 13.5:1 dark. Failed/Paused (Danger/Warning) stay above 4.5.
    if(state == STATE_DONE) { return BadgeTone.Neutral }
    if(state == STATE_FAILED) { return BadgeTone.Danger }
    if(state == STATE_PAUSED) { return BadgeTone.Warning }
    if(state == STATE_CANCELLED) { return BadgeTone.Danger }
    return BadgeTone.Neutral
}

func state_progress_tone(state : int) : FeedbackTone {
    if(state == STATE_DONE) { return FeedbackTone.Success }
    if(state == STATE_FAILED || state == STATE_CANCELLED) { return FeedbackTone.Danger }
    if(state == STATE_PAUSED) { return FeedbackTone.Warning }
    if(state == STATE_QUEUED) { return FeedbackTone.Neutral }
    return FeedbackTone.Info
}

// ---- segment progress ------------------------------------------------------
// DownloadItem only carries the engine's pre-serialized segment array
// (`segments_json`), so the UI parses the small fixed-shape objects back into
// this POD for rendering. One thin bar per segment beats a single aggregate
// bar when a download is split across several connections.
public struct SegView {
    var index : int
    var copied : i64
    var total : i64
    var done : bool
}

func json_map_i64(m : &ordered_map<string, JsonValue>, key : string_view) : i64 {
    var k = key.to_string()
    var vp = m.get(&k)
    if(vp is Option.Some) {
        var Some(v) = vp else unsafe { unreachable }
        if(v is JsonValue.Number) {
            var Number(n) = v else unsafe { unreachable }
            var r = n.to_int()
            switch(r) {
                Ok(x) => { return x as i64 }
                Err(e) => { }
            }
        }
    }
    return 0
}

func json_map_bool(m : &ordered_map<string, JsonValue>, key : string_view) : bool {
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

public func parse_segments_json(js : string_view) : vector<SegView> {
    var out = vector<SegView>()
    if(js.size() == 0u) { return out }
    var parsed = json::parse(js)
    if(parsed is Result.Err) { return out }
    var Ok(root) = parsed else unsafe { unreachable }
    if(root is JsonValue.Array) {
        var Array(arr) = root else unsafe { unreachable }
        var i : size_t = 0u
        while(i < arr.size()) {
            var elem = arr.at_ref(i)
            if(elem is JsonValue.Object) {
                var Object(map) = elem else unsafe { unreachable }
                var seg = SegView{index:0, copied:0, total:0, done:false}
                seg.index = json_map_i64(&map, string_view("index")) as int
                seg.copied = json_map_i64(&map, string_view("copied"))
                seg.total = json_map_i64(&map, string_view("total"))
                seg.done = json_map_bool(&map, string_view("done"))
                out.push(seg)
            }
            i = i + 1u
        }
    }
    return out
}

func segment_progress_tone(seg : &SegView, item_state : int) : FeedbackTone {
    if(seg.done) { return FeedbackTone.Success }
    if(item_state == STATE_DOWNLOADING) { return FeedbackTone.Info }
    if(item_state == STATE_FAILED || item_state == STATE_CANCELLED) { return FeedbackTone.Danger }
    return FeedbackTone.Neutral
}

func btn_key(slot : u32, action : u32) : Key {
    // Namespaced away from the static chrome ids: the button's label child
    // reuses this id, so a bare slot*stride+action would collide with any
    // header button that happens to have the same small id.
    return key_of("cdm_act", KEY_NS_ACTION + (slot as u64) * (ACTION_STRIDE as u64) + (action as u64))
}

func (app : &CdmUi) action_button(b : &mut ViewBuilder, parent : NodeId, slot : u32, action : u32, label : string_view, variant : ButtonVariant) {
    var cmd = CommandId.make(item_command(slot, action))
    var tid = slot_test_id(string_view("cdm_act_"), slot)
    tid.append('_')
    tid.append_uinteger(action as ubigint)
    var btn = button(b, btn_key(slot, action), ButtonProps.make(label, cmd, variant, ControlSize.Sm, 0u32, false, false, tid.to_view()))
    b.child(parent, btn)
}

// ---- header --------------------------------------------------------------
func (app : &CdmUi) header_view(b : &mut ViewBuilder, parent : NodeId) {
    var head = b.row(key_of("cdm_header", 100u64), Style.new().width(Dim.Fill()).height(Dim.Px(UI_HEADER_HEIGHT)).padding_all(Space.SM).gap(Space.SM).align_items(Align.Center).justify(Justify.SpaceBetween).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}))
    var title_row = b.row(key_of("cdm_header_title_row", 101u64), Style.new().gap(Space.SM).align_items(Align.Center))
    // H1 so the sidebar's level-2 "Filters" heading does not skip a level.
    var title = heading(b, key_of("cdm_header_title", 102u64), HeadingProps.make("ChemicalDM", 1u8, "cdm_header_title"))
    b.child(title_row, title)
    b.child(head, title_row)

    var actions = b.wrap(key_of("cdm_header_actions", 103u64), Style.new().gap(Space.XS).align_items(Align.Center))
    // Lg (48 px) clears the 44 px preferred target; the 64 px header leaves
    // room for its padding.
    var add_btn = button(b, key_of("cdm_header_add", KEY_NS_STATIC + 1u64), ButtonProps.make("Add download", CommandId.make(CMD_ADD_OPEN), ButtonVariant.Primary, ControlSize.Lg, 0u32, false, false, "cdm_header_add"))
    b.child(actions, add_btn)
    var set_btn = button(b, key_of("cdm_header_settings", KEY_NS_STATIC + 2u64), ButtonProps.make("Settings", CommandId.make(CMD_SETTINGS_OPEN), ButtonVariant.Secondary, ControlSize.Lg, 0u32, false, false, "cdm_header_settings"))
    b.child(actions, set_btn)
    var yt_btn = button(b, key_of("cdm_header_youtube", KEY_NS_STATIC + 3u64), ButtonProps.make("YouTube", CommandId.make(CMD_YT_INFO), ButtonVariant.Ghost, ControlSize.Lg, 0u32, false, false, "cdm_header_youtube"))
    b.child(actions, yt_btn)
    var tools_btn = button(b, key_of("cdm_header_tools", KEY_NS_STATIC + 4u64), ButtonProps.make("Tools", CommandId.make(CMD_TOOLS_INFO), ButtonVariant.Ghost, ControlSize.Lg, 0u32, false, false, "cdm_header_tools"))
    b.child(actions, tools_btn)
    var theme_label : string_view = "Dark"
    if(app.theme_dark) { theme_label = "Light" }
    var theme_btn = button(b, key_of("cdm_header_theme", KEY_NS_STATIC + 5u64), ButtonProps.make(theme_label, CommandId.make(CMD_THEME_TOGGLE), ButtonVariant.Ghost, ControlSize.Lg, 0u32, false, false, "cdm_header_theme"))
    b.child(actions, theme_btn)
    b.child(head, actions)
    b.child(parent, head)
}

// ---- sidebar -------------------------------------------------------------
// One nav row. Kept local (instead of ui_kit's sidebar) because that component
// only wraps its section list in a ScrollView when text scale > 1.25 or the host
// scale > 1: at 1x on a short window the lower categories were clipped and
// unreachable. This list always lives in a vertical scroll.
func (app : &CdmUi) side_row(b : &mut ViewBuilder, parent : NodeId, idx : u64, label : string_view, badge_text : string_view, active : bool, cmd : CommandId, tid : string_view) {
    var bg = ColorToken.Transparent
    if(active) { bg = ColorToken.Selection }
    var row = b.row(key_of("cdm_side_row", KEY_NS_SIDEBAR + idx), Style.new().width(Dim.Fill()).height(Dim.Px(30.0f)).padding_all(Space.XS).gap(Space.XS).align_items(Align.Center).background(bg).radius(Radius.SM))
    var l = b.text(key_of("cdm_side_label", KEY_NS_SIDEBAR + idx), label, Style.new().height(Dim.Px(20.0f)).width(Dim.Fill()).max_lines(1u16).text(TextRole.Body).foreground(ColorToken.OnSurface).text_overflow(TextOverflow.Ellipsis))
    b.child(row, l)
    if(badge_text.size() > 0u) {
        var bd = b.text(key_of("cdm_side_badge", KEY_NS_SIDEBAR + idx), badge_text, Style.new().height(Dim.Px(18.0f)).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
        b.child(row, bd)
    }
    b.focusable(row, 0i32)
    if(cmd.is_valid()) { b.command(row, cmd) }
    if(tid.size() > 0u) { b.test_id(row, tid) }
    b.semantics(row, control_sem(Role.ListItem, label, false, false, active))
    b.child(parent, row)
}

func (app : &CdmUi) side_heading(b : &mut ViewBuilder, parent : NodeId, idx : u64, title : string_view) {
    var h = b.text(key_of("cdm_side_heading", KEY_NS_SIDEBAR + idx), title, Style.new().height(Dim.Px(18.0f)).padding(Insets{left:4.0f,top:0.0f,right:4.0f,bottom:0.0f}).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
    b.child(parent, h)
}

func (app : &CdmUi) sidebar_view(b : &mut ViewBuilder, parent : NodeId, items : &vector<DownloadItem>) {
    var c_all = 0u32
    var c_active = 0u32
    var c_done = 0u32
    var c_failed = 0u32
    var c_paused = 0u32
    var cc = vector<u32>()
    var ci = 0u32
    while(ci < 6u32) { cc.push(0u32); ci = ci + 1u32 }
    var i : size_t = 0u
    while(i < items.size()) {
        var it = items.get_ptr(i)
        var st = unsafe(it.state)
        var cat = unsafe(it.category)
        c_all = c_all + 1u32
        if(st == STATE_QUEUED || st == STATE_DOWNLOADING) { c_active = c_active + 1u32 }
        if(st == STATE_DONE) { c_done = c_done + 1u32 }
        if(st == STATE_FAILED || st == STATE_CANCELLED) { c_failed = c_failed + 1u32 }
        if(st == STATE_PAUSED) { c_paused = c_paused + 1u32 }
        if(cat >= 0 && cat < 6) { cc.set(cat as size_t, cc.at(cat as size_t) + 1u32) }
        i = i + 1u
    }
    var s_all = u32_to_string(c_all)
    var s_active = u32_to_string(c_active)
    var s_done = u32_to_string(c_done)
    var s_failed = u32_to_string(c_failed)
    var s_paused = u32_to_string(c_paused)
    var s_cat = vector<string>()
    var k : u32 = 0u32
    while(k < 6u32) { s_cat.push(u32_to_string(cc.at(k as size_t))); k = k + 1u32 }

    var side = b.column(key_of("cdm_sidebar", 104u64), Style.new().width(Dim.Px(220.0f)).height(Dim.Fill()).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}).padding_all(Space.XS).gap(Space.XS))
    b.test_id(side, "cdm_sidebar")
    b.semantics(side, kit_sem(Role.Navigation, "Sidebar"))
    b.child(parent, side)
    // H2 after the header's H1: no skipped heading level.
    var hh = b.text(key_of("cdm_sidebar_title", KEY_NS_SIDEBAR), "Filters", Style.new().height(Dim.Px(44.0f)).padding_all(Space.XS).text(TextRole.H3).foreground(ColorToken.OnSurface))
    var hs = kit_sem(Role.Heading, "Filters")
    hs.level = 2u8
    b.semantics(hh, hs)
    b.child(side, hh)
    var sc = b.scroll(key_of("cdm_sidebar_scroll", KEY_NS_SIDEBAR + 1u64), Style.new().width(Dim.Fill()).height(Dim.Fill()), Axis.Vertical)
    b.child(side, sc)
    var content = b.column(key_of("cdm_sidebar_content", KEY_NS_SIDEBAR + 2u64), Style.new().width(Dim.Fill()).gap(Space.XS))
    b.child(sc, content)

    app.side_heading(b, content, 10u64, "Downloads")
    app.side_row(b, content, 11u64, "All", s_all.to_view(), app.filter == 0u8, CommandId.make(CMD_FILTER_BASE), "cdm_nav_all")
    app.side_row(b, content, 12u64, "Active", s_active.to_view(), app.filter == 1u8, CommandId.make(CMD_FILTER_BASE + 1u32), "cdm_nav_active")
    app.side_row(b, content, 13u64, "Completed", s_done.to_view(), app.filter == 2u8, CommandId.make(CMD_FILTER_BASE + 2u32), "cdm_nav_done")
    app.side_row(b, content, 14u64, "Failed", s_failed.to_view(), app.filter == 3u8, CommandId.make(CMD_FILTER_BASE + 3u32), "cdm_nav_failed")
    app.side_row(b, content, 15u64, "Paused", s_paused.to_view(), app.filter == 4u8, CommandId.make(CMD_FILTER_BASE + 4u32), "cdm_nav_paused")

    app.side_heading(b, content, 20u64, "Categories")
    app.side_row(b, content, 21u64, "All files", "", app.category_filter == -1, CommandId.make(CMD_CAT_BASE), "cdm_cat_all")
    app.side_row(b, content, 22u64, "Other", unsafe { s_cat.get_ptr(0u).to_view() }, app.category_filter == 0, CommandId.make(CMD_CAT_BASE + 1u32), "cdm_cat_other")
    app.side_row(b, content, 23u64, "Documents", unsafe { s_cat.get_ptr(1u).to_view() }, app.category_filter == 1, CommandId.make(CMD_CAT_BASE + 2u32), "cdm_cat_documents")
    app.side_row(b, content, 24u64, "Programs", unsafe { s_cat.get_ptr(2u).to_view() }, app.category_filter == 2, CommandId.make(CMD_CAT_BASE + 3u32), "cdm_cat_programs")
    app.side_row(b, content, 25u64, "Video", unsafe { s_cat.get_ptr(3u).to_view() }, app.category_filter == 3, CommandId.make(CMD_CAT_BASE + 4u32), "cdm_cat_video")
    app.side_row(b, content, 26u64, "Music", unsafe { s_cat.get_ptr(4u).to_view() }, app.category_filter == 4, CommandId.make(CMD_CAT_BASE + 5u32), "cdm_cat_music")
    app.side_row(b, content, 27u64, "Compressed", unsafe { s_cat.get_ptr(5u).to_view() }, app.category_filter == 5, CommandId.make(CMD_CAT_BASE + 6u32), "cdm_cat_compressed")
}

// ---- search / sort bar ---------------------------------------------------
func (app : &CdmUi) search_bar_view(b : &mut ViewBuilder, parent : NodeId) {
    // Wrap (not row): at a narrow window the search field, sort control and
    // the bulk action flow onto extra lines instead of overlapping.
    var bar = b.wrap(key_of("cdm_search_bar", 105u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    // No change command: ui_kit's text_field never dispatches it (it is only
    // stored), and the search already syncs on TextInput/KeyDown in `update`.
    var sp = TextInputProps.make("Search", app.search.to_view(), CommandId.make(0u32), CommandId.make(0u32), CommandId.make(CMD_SEARCH_CLEAR), "Filter by name or URL", "", "", "", "", 0u32, false, true, false, false, false, false, false, "cdm_search")
    var sf = search_field(b, k_search(), sp)
    b.child(bar, sf)
    var opts = vector<string_view>()
    opts.push("Recent"); opts.push("State"); opts.push("Progress")
    var seg = segmented_control(b, key_of("cdm_sort", 106u64), SegmentedControlProps.make(opts.as_span(), app.sort_mode as u32, CommandId.make(CMD_SORT_BASE), false, "cdm_sort"))
    b.child(bar, seg)
    var clear_btn = button(b, key_of("cdm_clear_finished", KEY_NS_STATIC + 6u64), ButtonProps.make("Clear finished", CommandId.make(CMD_CLEAR_FINISHED), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_clear_finished"))
    b.child(bar, clear_btn)
    b.child(parent, bar)
}

// ---- queue ---------------------------------------------------------------
func menu_action_id(slot : u32, action : u32) : string {
    var tid = slot_test_id(string_view("cdm_menu_"), slot)
    tid.append('_')
    tid.append_uinteger(action as ubigint)
    return tid
}

func push_menu_item(entries : &mut vector<MenuEntry>, label : string_view, cmd : u32, danger : bool, tid : string_view) {
    entries.push(MenuEntry.Item(MenuItemProps.make(label, CommandId.make(cmd), string_view(""), 0u32, false, false, danger, tid)))
}

func push_menu_sep(entries : &mut vector<MenuEntry>) {
    entries.push(MenuEntry.Separator())
}

func segment_color(tone : FeedbackTone) : ColorToken {
    switch(tone) {
        FeedbackTone.Success => { return ColorToken.Success }
        FeedbackTone.Danger => { return ColorToken.Danger }
        FeedbackTone.Warning => { return ColorToken.Warning }
        FeedbackTone.Info => { return ColorToken.Primary }
        FeedbackTone.Neutral => { return ColorToken.OnSurfaceMuted }
    }
    return ColorToken.OnSurfaceMuted
}

// One thin bar for a single range. Local instead of progress_bar because that
// component reserves a header row and a 4 px gap per bar; with up to 16
// segments per row that doubles the row height for no information.
func thin_segment_bar(b : &mut ViewBuilder, parent : NodeId, key : Key, seg : &SegView, item_state : int, tid : string_view) {
    var ratio = 0.0f
    if(seg.total > 0) { ratio = (seg.copied as float) / (seg.total as float) }
    if(ratio < 0.0f) { ratio = 0.0f }
    if(ratio > 1.0f) { ratio = 1.0f }
    var track = b.row(key, Style.new().width(Dim.Fill()).height(Dim.Px(4.0f)).background(ColorToken.SurfaceSunken).radius(Radius.Full))
    var tone = segment_progress_tone(seg, item_state)
    var fill = b.row(key_of("seg_fill", key.id()), Style.new().width(Dim.Percent(ratio * 100.0f)).height(Dim.Fill()).background(segment_color(tone)).radius(Radius.Full))
    b.child(track, fill)
    var sem = kit_sem(Role.ProgressBar, "Segment")
    sem.states.busy = !seg.done && item_state == STATE_DOWNLOADING
    var pct = string()
    pct.append_uinteger((ratio * 100.0f) as ubigint)
    pct.append_view("%")
    sem.value = pct.to_view()
    b.semantics(track, sem)
    b.child(parent, track)
    if(tid.size() > 0u) { b.test_id(track, tid) }
}

func (app : &CdmUi) row_view(b : &mut ViewBuilder, root : NodeId, parent : NodeId, it : *mut DownloadItem, slot : u32) {
    var st = unsafe(it.state)
    var sk = slot as u64
    var card_key = key_of("cdm_row", sk)
    var card = b.column(card_key, Style.new().width(Dim.Fill()).padding_all(Space.SM).gap(Space.XS).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}).radius(Radius.MD))
    b.child(parent, card)

    var top = b.row(key_of("cdm_row_top", sk), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    var dn = unsafe(it.display_filename())
    var name = b.text(key_of("cdm_row_name", sk), dn.to_view(), Style.new().width(Dim.Fill()).text(TextRole.BodyStrong).foreground(ColorToken.OnSurface).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(top, name)
    var stname = format_state(st)
    var badge_tid = slot_test_id(string_view("cdm_row_badge_"), slot)
    var bd = badge(b, key_of("cdm_row_badge", sk), BadgeProps.make(stname.to_view(), state_badge_tone(st), BadgeSize.Sm, badge_tid.to_view()))
    b.child(top, bd)
    b.child(card, top)

    var acts = b.wrap(key_of("cdm_row_actions", sk), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    if(st == STATE_DOWNLOADING || st == STATE_QUEUED) {
        var spin = spinner(b, key_of("cdm_row_spin", sk), SpinnerProps.make(UI_ROW_SPINNER, "Downloading", FeedbackTone.Info, true, ""))
        b.child(acts, spin)
        app.action_button(b, acts, slot, ACT_PAUSE, "Pause", ButtonVariant.Secondary)
        app.action_button(b, acts, slot, ACT_CANCEL, "Cancel", ButtonVariant.Ghost)
    } else if(st == STATE_PAUSED) {
        app.action_button(b, acts, slot, ACT_RESUME, "Resume", ButtonVariant.Primary)
        app.action_button(b, acts, slot, ACT_CANCEL, "Cancel", ButtonVariant.Ghost)
    } else if(st == STATE_FAILED || st == STATE_CANCELLED) {
        app.action_button(b, acts, slot, ACT_RETRY, "Retry", ButtonVariant.Primary)
        app.action_button(b, acts, slot, ACT_RESTART, "Restart", ButtonVariant.Ghost)
    } else if(st == STATE_DONE) {
        app.action_button(b, acts, slot, ACT_OPEN, "Open", ButtonVariant.Primary)
    }
    app.action_button(b, acts, slot, ACT_FOLDER, "Folder", ButtonVariant.Ghost)
    app.action_button(b, acts, slot, ACT_REMOVE, "Remove", ButtonVariant.Ghost)
    var menu_btn_tid = slot_test_id(string_view("cdm_menu_btn_"), slot)
    var menu_btn = button(b, key_of("cdm_row_menu_btn", KEY_NS_MENU_BTN + sk), ButtonProps.make("More", CommandId.make(item_command(slot, ACT_MENU)), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, menu_btn_tid.to_view()))
    b.child(acts, menu_btn)
    b.child(card, acts)

    if(app.menu_slot == slot) {
        var entries = vector<MenuEntry>()
        var active = st == STATE_QUEUED || st == STATE_DOWNLOADING
        // Test ids must outlive the menu build: MenuItemProps stores views, so
        // each id lives in a local until row_view returns.
        var t_open = menu_action_id(slot, ACT_OPEN)
        var t_folder = menu_action_id(slot, ACT_FOLDER)
        var t_pause = menu_action_id(slot, ACT_PAUSE)
        var t_resume = menu_action_id(slot, ACT_RESUME)
        var t_retry = menu_action_id(slot, ACT_RETRY)
        var t_restart = menu_action_id(slot, ACT_RESTART)
        var t_cancel = menu_action_id(slot, ACT_CANCEL)
        var t_edit = menu_action_id(slot, ACT_EDIT)
        var t_change = menu_action_id(slot, ACT_CHANGE_URL)
        var t_remove = menu_action_id(slot, ACT_REMOVE)
        var t_remove_file = menu_action_id(slot, ACT_REMOVE_FILE)
        if(st == STATE_DONE) { push_menu_item(&mut entries, "Open file", item_command(slot, ACT_OPEN), false, t_open.to_view()) }
        push_menu_item(&mut entries, "Show in folder", item_command(slot, ACT_FOLDER), false, t_folder.to_view())
        push_menu_sep(&mut entries)
        if(active) {
            push_menu_item(&mut entries, "Pause", item_command(slot, ACT_PAUSE), false, t_pause.to_view())
        } else if(st == STATE_PAUSED || st == STATE_FAILED || st == STATE_CANCELLED) {
            push_menu_item(&mut entries, "Resume", item_command(slot, ACT_RESUME), false, t_resume.to_view())
        }
        if(st == STATE_FAILED || st == STATE_CANCELLED) { push_menu_item(&mut entries, "Retry", item_command(slot, ACT_RETRY), false, t_retry.to_view()) }
        if(!active) { push_menu_item(&mut entries, "Restart", item_command(slot, ACT_RESTART), false, t_restart.to_view()) }
        if(active) { push_menu_item(&mut entries, "Cancel", item_command(slot, ACT_CANCEL), true, t_cancel.to_view()) }
        push_menu_sep(&mut entries)
        if(!active) {
            push_menu_item(&mut entries, "Edit", item_command(slot, ACT_EDIT), false, t_edit.to_view())
            push_menu_item(&mut entries, "Change URL", item_command(slot, ACT_CHANGE_URL), false, t_change.to_view())
        }
        push_menu_sep(&mut entries)
        push_menu_item(&mut entries, "Remove", item_command(slot, ACT_REMOVE), true, t_remove.to_view())
        // Deleting the file is only offered when nothing is running: the
        // engine may still hold the file open.
        if(!active) { push_menu_item(&mut entries, "Remove file from disk", item_command(slot, ACT_REMOVE_FILE), true, t_remove_file.to_view()) }
        var menu_tid = slot_test_id(string_view("cdm_menu_"), slot)
        var menu_node = menu(b, key_of("cdm_row_menu", sk), MenuProps.make(menu_btn, true, entries.as_span(), CommandId.make(CMD_MENU_CLOSE), 0u32, 220.0f, OverlayPlacement.BottomEnd, menu_tid.to_view()))
        // The menu is an overlay, so it must hang off the view root: as a
        // child of the row card it is painted inside the queue scroll clip and
        // its lower entries are cut off. The anchor keeps it next to the ⋮.
        b.child(root, menu_node)
    }

    var url = unsafe(it.url.copy())
    var url_node = b.text(key_of("cdm_row_url", sk), url.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(card, url_node)

    var total = unsafe(it.total_bytes)
    var down = unsafe(it.downloaded_bytes)
    var indeterminate = false
    if(total <= 0 && st == STATE_DOWNLOADING) { indeterminate = true }
    var plabel = string()
    var sz_total = format_bytes(total)
    var sz_down = format_bytes(down)
    var pct_i = 0
    if(total > 0) { pct_i = ((down * 100) / total) as int }
    var pct_s = int_to_string(pct_i)
    plabel.append_string(&pct_s)
    plabel.append_view("%  ·  ")
    plabel.append_string(&sz_down)
    plabel.append_view(" / ")
    plabel.append_string(&sz_total)
    var prog_tid = slot_test_id(string_view("cdm_row_progress_"), slot)
    var pb = progress_bar(b, key_of("cdm_row_progress", sk), ProgressBarProps.make(down as float, total as float, indeterminate, "", plabel.to_view(), true, state_progress_tone(st), UI_PROGRESS_HEIGHT, prog_tid.to_view()))
    b.child(card, pb)

    // Per-segment bars replace the "one aggregate bar" view when the engine
    // actually split the file into several ranges.
    var segs = parse_segments_json(unsafe(it.segments_json.to_view()))
    if(segs.size() > 1u) {
        var seg_col = b.column(key_of("cdm_row_segs", sk), Style.new().width(Dim.Fill()).gap(Space.XXS))
        var segs_tid = slot_test_id(string_view("cdm_row_segs_"), slot)
        b.test_id(seg_col, segs_tid.to_view())
        var si : size_t = 0u
        while(si < segs.size()) {
            var sg = segs.at_ref(si)
            var seg_tid = slot_test_id(string_view("cdm_row_seg_"), slot)
            seg_tid.append('_')
            seg_tid.append_uinteger(si as ubigint)
            thin_segment_bar(b, seg_col, key_of("cdm_row_seg", KEY_NS_SEGMENT + sk * 64u64 + (si as u64)), sg, st, seg_tid.to_view())
            si = si + 1u
        }
        b.child(card, seg_col)
    }

    var meta = string()
    var catname = format_category(unsafe(it.category))
    meta.append_string(&catname)
    var speed = unsafe(it.speed_bytes_per_sec)
    if(speed > 0) {
        var spd = format_speed(speed)
        meta.append_view("  ·  ")
        meta.append_string(&spd)
    }
    if(total > down) {
        var eta = format_eta(total - down, speed)
        if(eta.size() > 0u) {
            meta.append_view("  ·  ETA ")
            meta.append_string(&eta)
        }
    }
    // OnSurfaceFaint is 4.16:1 on the raised card in the light theme, below the
    // 4.5 minimum; OnSurfaceMuted is 6.6:1 light and 12.6:1 dark.
    var meta_node = b.text(key_of("cdm_row_meta", sk), meta.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16).text_overflow(TextOverflow.Ellipsis))
    b.child(card, meta_node)

    // The engine's failure reason is the most useful thing on a failed row;
    // the old web UI showed it inline too.
    var err_text = unsafe(it.error.copy())
    if(st == STATE_FAILED && err_text.size() > 0u) {
        var err_node = b.text(key_of("cdm_row_error", sk), err_text.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).max_lines(2u16).text_overflow(TextOverflow.Ellipsis))
        b.child(card, err_node)
    }
}

func (app : &CdmUi) queue_view(b : &mut ViewBuilder, root : NodeId, parent : NodeId, live : &vector<DownloadItem>) {
    // The snapshot is read once per frame in build_view. The GTK host redraws
    // as long as an animation is active; active rows render an animated
    // spinner, so the list stays live while downloads run.
    var order = app.compute_order(live)
    if(order.size() == 0u) {
        var es = empty_state(b, key_of("cdm_empty", 107u64), EmptyStateProps.make("No downloads", CommandId.make(CMD_ADD_OPEN), "Add a download to get started.", "↓", "Add download", "cdm_empty"))
        b.child(parent, es)
        return
    }
    var scroll = b.scroll(key_of("cdm_queue_scroll", 108u64), Style.new().width(Dim.Fill()).height(Dim.Fill()), Axis.Vertical)
    var list = b.column(key_of("cdm_queue_list", 109u64), Style.new().width(Dim.Fill()).gap(Space.SM))
    b.child(scroll, list)
    var i : size_t = 0u
    while(i < order.size()) {
        var idx = order.at(i)
        var it = live.get_ptr(idx as size_t)
        var slot = unsafe { app.slot_for(&it.id) }
        // A row without a slot is a brand-new item the model has not polled
        // yet; skipping it for one frame is safer than a colliding key.
        if(slot != NO_SLOT) {
            if(unsafe(it.card_type) == ITEM_TYPE_PLAYLIST) { app.playlist_row_view(b, root, list, it, slot) }
            else { app.row_view(b, root, list, it, slot) }
        }
        i = i + 1u
    }
    b.child(parent, scroll)
}

// ---- status bar ----------------------------------------------------------
func (app : &CdmUi) status_view(b : &mut ViewBuilder, parent : NodeId, items : &vector<DownloadItem>) {
    var active = 0u32
    var done = 0u32
    var speed : i64 = 0
    var i : size_t = 0u
    while(i < items.size()) {
        var it = items.get_ptr(i)
        var st = unsafe(it.state)
        if(st == STATE_DOWNLOADING) { active = active + 1u32; speed = speed + unsafe(it.speed_bytes_per_sec) }
        if(st == STATE_QUEUED) { active = active + 1u32 }
        if(st == STATE_DONE) { done = done + 1u32 }
        i = i + 1u
    }
    var s1 = string(); s1.append_view("Items: "); s1.append_uinteger(items.size() as ubigint)
    var s2 = string(); s2.append_view("Active: "); s2.append_uinteger(active as ubigint)
    var s3 = string(); s3.append_view("Completed: "); s3.append_uinteger(done as ubigint)
    var s4 = string(); s4.append_view("Speed: "); var spd = format_speed(speed); s4.append_string(&spd)
    var status_items = vector<StatusItem>()
    status_items.push(StatusItem.make(s1.to_view(), ColorToken.OnSurfaceMuted))
    status_items.push(StatusItem.make(s2.to_view(), ColorToken.OnSurfaceMuted))
    status_items.push(StatusItem.make(s3.to_view(), ColorToken.OnSurfaceMuted))
    status_items.push(StatusItem.make(s4.to_view(), ColorToken.OnSurfaceMuted))
    var sb = status_bar(b, key_of("cdm_statusbar", 110u64), StatusBarProps.make(status_items.as_span(), "cdm_statusbar"))
    b.child(parent, sb)
}

// ---- reusable field ------------------------------------------------------
func (app : &CdmUi) field_view(b : &mut ViewBuilder, parent : NodeId, k : Key, label : string_view, value : string_view, hint : string_view, test_id : string_view) {
    var p = TextInputProps.make(label, value, CommandId.make(0u32), CommandId.make(0u32), CommandId.make(0u32), hint, "", "", "", "", 0u32, false, false, false, false, false, false, false, test_id)
    var fh = form_field(b, k, FormFieldProps.make(p, false, false, false, 3u32, test_id))
    b.child(parent, fh.root)
}

// Field plus a native "Browse…" button. Only used on Linux: the GTK chooser is
// the ui_native shell integration and has no headless equivalent.
func (app : &CdmUi) field_browse_view(b : &mut ViewBuilder, parent : NodeId, k : Key, label : string_view, value : string_view, hint : string_view, test_id : string_view, browse_cmd : u32) {
    var row = b.row(key_of("cdm_field_browse_row", (k.id() << 1u64) | 1u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(parent, row)
    app.field_view(b, row, k, label, value, hint, test_id)
    var browse_tid = string()
    browse_tid.append_view(&test_id)
    browse_tid.append_view("_browse")
    var btn = button(b, key_of("cdm_browse_btn", (k.id() << 1u64) | 2u64), ButtonProps.make("Browse…", CommandId.make(browse_cmd), ButtonVariant.Secondary, ControlSize.Md, 0u32, false, false, browse_tid.to_view()))
    b.child(row, btn)
}

// ---- add dialog ----------------------------------------------------------
func (app : &CdmUi) add_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    acts.push(DialogAction.make("Cancel", CommandId.make(CMD_ADD_CANCEL), ButtonVariant.Ghost, false, "cdm_add_cancel"))
    acts.push(DialogAction.make("Add download", CommandId.make(CMD_ADD_SUBMIT), ButtonVariant.Primary, false, "cdm_add_submit"))
    var vw = b.frame_data.viewport.size.width
    var vh = b.frame_data.viewport.size.height
    var dw = UI_DIALOG_WIDTH_ADD
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var bh = vh - 190.0f
    if(bh < 120.0f) { bh = 120.0f }
    if(bh > 380.0f) { bh = 380.0f }
    var d = dialog(b, key_of("cdm_add_dialog", 111u64), DialogProps.make(true, "Add download", "Queue a new download.", acts.as_span(), CommandId.make(CMD_ADD_CANCEL), dw, bh, false, true, true, "cdm_add_dialog"))
    b.child(root, d.root)
    var col = b.column(key_of("cdm_add_form", 112u64), Style.new().width(Dim.Fill()).gap(Space.SM))
    b.child(d.body, col)
    app.field_view(b, col, k_add_url(), "URL", app.add_url.to_view(), "https://example.com/file.zip", "cdm_add_url")
    app.field_view(b, col, k_add_dir(), "Directory (optional)", app.add_dir.to_view(), "Defaults to the download folder", "cdm_add_dir")
    app.field_view(b, col, k_add_name(), "Filename (optional)", app.add_filename.to_view(), "Derived from the URL", "cdm_add_name")
    app.field_view(b, col, k_add_priority(), "Priority", app.add_priority.to_view(), "0 = highest", "cdm_add_priority")
    app.field_view(b, col, k_add_segments(), "Segments (optional)", app.add_segments.to_view(), "0 = default", "cdm_add_segments")
    app.field_view(b, col, k_add_speed(), "Speed limit KB/s (optional)", app.add_speed.to_view(), "0 = unlimited", "cdm_add_speed")

    var cat_opts = vector<string_view>()
    cat_opts.push("Other"); cat_opts.push("Documents"); cat_opts.push("Programs"); cat_opts.push("Video"); cat_opts.push("Music"); cat_opts.push("Compressed")
    var cat_row = b.row(key_of("cdm_add_category_row", 113u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    var cat_lbl = b.text(key_of("cdm_add_category_label", 114u64), "Category", Style.new().text(TextRole.Label).foreground(ColorToken.OnSurface))
    b.child(cat_row, cat_lbl)
    var cat_seg = segmented_control(b, key_of("cdm_add_category", 115u64), SegmentedControlProps.make(cat_opts.as_span(), app.add_category as u32, CommandId.make(CMD_ADD_CAT_BASE), false, "cdm_add_category"))
    b.child(cat_row, cat_seg)
    b.child(col, cat_row)

    if(app.add_error.size() > 0u) {
        var err = b.text(key_of("cdm_add_error", 116u64), app.add_error.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).wrap(WrapMode.Wrap))
        b.child(col, err)
    }
}

// ---- edit dialog ---------------------------------------------------------
func (app : &CdmUi) edit_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    acts.push(DialogAction.make("Cancel", CommandId.make(CMD_EDIT_CANCEL), ButtonVariant.Ghost, false, "cdm_edit_cancel"))
    acts.push(DialogAction.make("Save changes", CommandId.make(CMD_EDIT_SUBMIT), ButtonVariant.Primary, false, "cdm_edit_submit"))
    var vw = b.frame_data.viewport.size.width
    var vh = b.frame_data.viewport.size.height
    var dw = UI_DIALOG_WIDTH_ADD
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var bh = vh - 190.0f
    if(bh < 120.0f) { bh = 120.0f }
    if(bh > 400.0f) { bh = 400.0f }
    var d = dialog(b, key_of("cdm_edit_dialog", 130u64), DialogProps.make(true, "Edit download", "Only stopped items can be edited.", acts.as_span(), CommandId.make(CMD_EDIT_CANCEL), dw, bh, false, true, true, "cdm_edit_dialog"))
    b.child(root, d.root)
    var col = b.column(key_of("cdm_edit_form", 131u64), Style.new().width(Dim.Fill()).gap(Space.SM))
    b.child(d.body, col)
    app.field_view(b, col, k_edit_dir(), "Directory", app.edit_dir.to_view(), "Leave empty to keep the current folder", "cdm_edit_dir")
    app.field_view(b, col, k_edit_name(), "Filename", app.edit_filename.to_view(), "Leave empty to keep the current name", "cdm_edit_name")
    app.field_view(b, col, k_edit_priority(), "Priority", app.edit_priority.to_view(), "0 = highest", "cdm_edit_priority")
    app.field_view(b, col, k_edit_segments(), "Max segments", app.edit_segments.to_view(), "0 = keep current", "cdm_edit_segments")
    app.field_view(b, col, k_edit_speed(), "Speed limit KB/s", app.edit_speed.to_view(), "0 = unlimited", "cdm_edit_speed")

    var cat_opts = vector<string_view>()
    cat_opts.push("Other"); cat_opts.push("Documents"); cat_opts.push("Programs"); cat_opts.push("Video"); cat_opts.push("Music"); cat_opts.push("Compressed")
    var cat_row = b.row(key_of("cdm_edit_category_row", 132u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    var cat_lbl = b.text(key_of("cdm_edit_category_label", 133u64), "Category", Style.new().text(TextRole.Label).foreground(ColorToken.OnSurface))
    b.child(cat_row, cat_lbl)
    var cat_seg = segmented_control(b, key_of("cdm_edit_category", 134u64), SegmentedControlProps.make(cat_opts.as_span(), app.edit_category as u32, CommandId.make(CMD_EDIT_CAT_BASE), false, "cdm_edit_category"))
    b.child(cat_row, cat_seg)
    b.child(col, cat_row)

    if(app.edit_error.size() > 0u) {
        var err = b.text(key_of("cdm_edit_error", 135u64), app.edit_error.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).wrap(WrapMode.Wrap))
        b.child(col, err)
    }
}

// ---- change-url dialog ---------------------------------------------------
func (app : &CdmUi) change_url_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    acts.push(DialogAction.make("Cancel", CommandId.make(CMD_CHANGE_CANCEL), ButtonVariant.Ghost, false, "cdm_change_cancel"))
    acts.push(DialogAction.make("Apply & resume", CommandId.make(CMD_CHANGE_SUBMIT), ButtonVariant.Primary, false, "cdm_change_submit"))
    var vw = b.frame_data.viewport.size.width
    var vh = b.frame_data.viewport.size.height
    var dw = UI_DIALOG_WIDTH_ADD
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var bh = vh - 240.0f
    if(bh < 120.0f) { bh = 120.0f }
    if(bh > 300.0f) { bh = 300.0f }
    var d = dialog(b, key_of("cdm_change_dialog", 140u64), DialogProps.make(true, "Change URL", "Point this download at a fresh link.", acts.as_span(), CommandId.make(CMD_CHANGE_CANCEL), dw, bh, false, true, true, "cdm_change_dialog"))
    b.child(root, d.root)
    var col = b.column(key_of("cdm_change_form", 141u64), Style.new().width(Dim.Fill()).gap(Space.SM))
    b.child(d.body, col)

    // Current file / downloaded bytes / URL come from the live snapshot.
    var info_file = string()
    var info_down = string()
    var info_url = string()
    var it = app.find_item(&app.change_id)
    if(it != null) {
        unsafe {
            info_file = it.display_filename()
            info_down = format_bytes(it.downloaded_bytes)
            info_url = it.url.copy()
        }
    }
    var l1 = b.text(key_of("cdm_change_file", 142u64), info_file.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Body).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap))
    b.child(col, l1)
    var l2 = b.text(key_of("cdm_change_downloaded", 143u64), info_down.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
    b.child(col, l2)
    var l3 = b.text(key_of("cdm_change_current", 144u64), info_url.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap))
    b.child(col, l3)
    app.field_view(b, col, k_change_url(), "New URL", app.change_url_value.to_view(), "https://example.com/file.zip", "cdm_change_url")
    if(app.change_error.size() > 0u) {
        var err = b.text(key_of("cdm_change_error", 145u64), app.change_error.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).wrap(WrapMode.Wrap))
        b.child(col, err)
    }
}

// ---- confirmation dialog -------------------------------------------------
func (app : &CdmUi) confirm_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    acts.push(DialogAction.make("Cancel", CommandId.make(CMD_CONFIRM_CANCEL), ButtonVariant.Ghost, false, "cdm_confirm_cancel"))
    acts.push(DialogAction.make("Confirm", CommandId.make(CMD_CONFIRM_OK), ButtonVariant.Danger, false, "cdm_confirm_ok"))
    var vw = b.frame_data.viewport.size.width
    var dw = 480.0f
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var d = confirm_dialog(b, key_of("cdm_confirm_dialog", 146u64), DialogProps.make(true, app.confirm_title.to_view(), app.confirm_desc.to_view(), acts.as_span(), CommandId.make(CMD_CONFIRM_CANCEL), dw, 24.0f, true, true, true, "cdm_confirm_dialog"))
    b.child(root, d.root)
}

// ---- settings dialog -----------------------------------------------------
func (app : &CdmUi) switch_view(b : &mut ViewBuilder, parent : NodeId, k : Key, label : string_view, cmd : u32, value : bool, tid : string_view) {
    var sw = switch_control(b, k, SwitchProps.make(label, CommandId.make(cmd), value, false, tid))
    b.child(parent, sw)
}

// Every CdmSettings field that makes sense in the GUI has a control here.
// Deliberately not exposed (CLI / config-only):
//   categories      -- the CLI --categories list; the GUI uses category folders
//   auto_start      -- launch behaviour owned by the CLI
//   quiet           -- CLI output verbosity
//   network_timeout -- legacy field the engine never reads (connect_timeout is
//                      the one the HTTP client uses)
func (app : &CdmUi) settings_general(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_general", 160u64), FormSectionProps.make("General", "Queue, engine, storage and window defaults.", "cdm_settings_sec_general"))
    b.child(col, sec)
    comptime if(def.linux) {
        app.field_browse_view(b, sec, k_set_dir(), "Download folder", app.set_dir.to_view(), "~/Downloads/cdm", "cdm_set_dir", CMD_BROWSE_DIR)
    } else {
        app.field_view(b, sec, k_set_dir(), "Download folder", app.set_dir.to_view(), "~/Downloads/cdm", "cdm_set_dir")
    }
    app.field_view(b, sec, k_set_concurrent(), "Parallel downloads", app.set_concurrent.to_view(), "1-16", "cdm_set_concurrent")
    app.field_view(b, sec, k_set_segments(), "Max segments", app.set_segments.to_view(), "1-16", "cdm_set_segments")
    app.field_view(b, sec, k_set_min_segment(), "Min segment size bytes", app.set_min_segment.to_view(), "262144", "cdm_set_min_segment")
    app.field_view(b, sec, k_set_speed(), "Global speed limit KB/s", app.set_speed.to_view(), "0 = unlimited", "cdm_set_speed")
    app.field_view(b, sec, k_set_retries(), "Max retries", app.set_retries.to_view(), "-1 = infinite", "cdm_set_retries")
    app.field_view(b, sec, k_set_retry_delay(), "Retry delay ms", app.set_retry_delay.to_view(), "e.g. 1000", "cdm_set_retry_delay")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 200u64), "Resume interrupted downloads", CMD_SET_ENABLE_RESUME, app.set_enable_resume, "cdm_settings_enable_resume")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 201u64), "Allow segmented downloads", CMD_SET_ALLOW_SEGMENTS, app.set_allow_segments, "cdm_settings_allow_segments")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 202u64), "Sort into category folders", CMD_SET_USE_CATEGORIES, app.set_use_categories, "cdm_settings_use_categories")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 223u64), "Auto-rename duplicates", CMD_SET_AUTO_RENAME, app.set_auto_rename, "cdm_settings_auto_rename")
    comptime if(def.linux) {
        app.field_browse_view(b, sec, k_set_temp_folder(), "Temporary folder", app.set_temp_folder.to_view(), "Empty = next to the output file", "cdm_set_temp_folder", CMD_BROWSE_TEMP)
    } else {
        app.field_view(b, sec, k_set_temp_folder(), "Temporary folder", app.set_temp_folder.to_view(), "Empty = next to the output file", "cdm_set_temp_folder")
    }

    var dup_opts = vector<string_view>()
    dup_opts.push("Rename"); dup_opts.push("Overwrite"); dup_opts.push("Skip")
    var dup_row = b.row(key_of("cdm_settings_dup_row", 119u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    var dup_lbl = b.text(key_of("cdm_settings_dup_label", 120u64), "Duplicate names", Style.new().text(TextRole.Label).foreground(ColorToken.OnSurface))
    b.child(dup_row, dup_lbl)
    var dup_seg = segmented_control(b, key_of("cdm_settings_dup", 121u64), SegmentedControlProps.make(dup_opts.as_span(), app.set_duplicate as u32, CommandId.make(CMD_DUPLICATE_BASE), false, "cdm_settings_dup"))
    b.child(dup_row, dup_seg)
    b.child(sec, dup_row)

    app.switch_view(b, sec, key_of("cdm_settings_auto_resume", 122u64), "Auto-resume failed downloads", CMD_AUTO_RESUME, app.set_auto_resume, "cdm_settings_auto_resume")

    var theme_opts = vector<string_view>()
    theme_opts.push("Light"); theme_opts.push("Dark")
    var theme_row = b.row(key_of("cdm_settings_theme_row", 161u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    var theme_lbl = b.text(key_of("cdm_settings_theme_label", 162u64), "Theme", Style.new().text(TextRole.Label).foreground(ColorToken.OnSurface))
    b.child(theme_row, theme_lbl)
    var theme_idx : u32 = 0u32
    if(app.set_theme == 2u8) { theme_idx = 1u32 }
    var theme_seg = segmented_control(b, key_of("cdm_settings_theme", 163u64), SegmentedControlProps.make(theme_opts.as_span(), theme_idx, CommandId.make(CMD_SET_THEME_BASE), false, "cdm_settings_theme"))
    b.child(theme_row, theme_seg)
    b.child(sec, theme_row)
}

func (app : &CdmUi) settings_categories(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_categories", 164u64), FormSectionProps.make("Categories", "Sub-folder per category. Empty = built-in default.", "cdm_settings_sec_categories"))
    b.child(col, sec)
    app.field_view(b, sec, k_set_cat_docs(), "Documents folder", app.set_cat_docs.to_view(), "Documents", "cdm_set_cat_docs")
    app.field_view(b, sec, k_set_cat_programs(), "Programs folder", app.set_cat_programs.to_view(), "Programs", "cdm_set_cat_programs")
    app.field_view(b, sec, k_set_cat_video(), "Video folder", app.set_cat_video.to_view(), "Video", "cdm_set_cat_video")
    app.field_view(b, sec, k_set_cat_music(), "Music folder", app.set_cat_music.to_view(), "Music", "cdm_set_cat_music")
    app.field_view(b, sec, k_set_cat_compressed(), "Compressed folder", app.set_cat_compressed.to_view(), "Compressed", "cdm_set_cat_compressed")
}

func (app : &CdmUi) settings_network(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_network", 165u64), FormSectionProps.make("Network", "HTTP client behaviour, headers and proxy.", "cdm_settings_sec_network"))
    b.child(col, sec)
    app.field_view(b, sec, k_set_user_agent(), "User agent", app.set_user_agent.to_view(), "Empty = default", "cdm_set_user_agent")
    app.field_view(b, sec, k_set_referer(), "Referer header", app.set_referer.to_view(), "Empty = none", "cdm_set_referer")
    app.field_view(b, sec, k_set_auth(), "Authorization header", app.set_auth.to_view(), "e.g. Bearer abc123", "cdm_set_auth")
    app.field_view(b, sec, k_set_cookie_file(), "Cookie file", app.set_cookie_file.to_view(), "/path/to/cookies.txt", "cdm_set_cookie_file")
    app.switch_view(b, sec, key_of("cdm_settings_verify_ssl", 166u64), "Verify SSL certificates", CMD_SET_VERIFY_SSL, app.set_verify_ssl, "cdm_settings_verify_ssl")
    app.field_view(b, sec, k_set_connect_timeout(), "Connect timeout s", app.set_connect_timeout.to_view(), "30", "cdm_set_connect_timeout")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 206u64), "Force IPv4", CMD_SET_FORCE_IPV4, app.set_force_ipv4, "cdm_settings_force_ipv4")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 207u64), "Force IPv6", CMD_SET_FORCE_IPV6, app.set_force_ipv6, "cdm_settings_force_ipv6")
    app.field_view(b, sec, k_set_proxy_host(), "Proxy host", app.set_proxy_host.to_view(), "Empty = direct", "cdm_set_proxy_host")
    app.field_view(b, sec, k_set_proxy_port(), "Proxy port", app.set_proxy_port.to_view(), "0 = none", "cdm_set_proxy_port")
}

func (app : &CdmUi) settings_limits(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_limits", 167u64), FormSectionProps.make("Limits", "Safety stops for size, disk space and speed.", "cdm_settings_sec_limits"))
    b.child(col, sec)
    app.field_view(b, sec, k_set_max_size(), "Max download size bytes", app.set_max_size.to_view(), "0 = unlimited", "cdm_set_max_size")
    app.field_view(b, sec, k_set_min_disk(), "Min disk space MB", app.set_min_disk.to_view(), "0 = unchecked", "cdm_set_min_disk")
    app.field_view(b, sec, k_set_per_limit(), "Per-download limit KB/s", app.set_per_limit.to_view(), "0 = unlimited", "cdm_set_per_limit")
}

func (app : &CdmUi) settings_files(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_files", 340u64), FormSectionProps.make("Files", "Naming, verification and finished-file handling.", "cdm_settings_sec_files"))
    b.child(col, sec)
    app.field_view(b, sec, k_set_filename_template(), "Filename template", app.set_filename_template.to_view(), "{name}.{ext}", "cdm_set_filename_template")
    app.field_view(b, sec, k_set_checksum(), "Checksum", app.set_checksum.to_view(), "md5:... or sha256:...", "cdm_set_checksum")
    comptime if(def.linux) {
        app.field_browse_view(b, sec, k_set_move_completed(), "Move completed to", app.set_move_completed.to_view(), "Empty = keep in place", "cdm_set_move_completed", CMD_BROWSE_MOVE)
    } else {
        app.field_view(b, sec, k_set_move_completed(), "Move completed to", app.set_move_completed.to_view(), "Empty = keep in place", "cdm_set_move_completed")
    }
}

func (app : &CdmUi) settings_automation(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_automation", 341u64), FormSectionProps.make("Automation", "Notifications, history, clipboard and the scheduler.", "cdm_settings_sec_automation"))
    b.child(col, sec)
    app.switch_view(b, sec, key_of("cdm_settings_sw", 203u64), "Desktop notifications", CMD_SET_NOTIFICATIONS, app.set_notifications, "cdm_settings_notifications")
    app.field_view(b, sec, k_set_language(), "Language", app.set_language.to_view(), "Empty = system", "cdm_set_language")
    app.field_view(b, sec, k_set_max_history(), "Max history items", app.set_max_history.to_view(), "0 = unlimited", "cdm_set_max_history")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 204u64), "Monitor clipboard for URLs", CMD_SET_CLIPBOARD, app.set_clipboard, "cdm_settings_clipboard")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 205u64), "Enable download scheduler", CMD_SET_SCHEDULER, app.set_scheduler, "cdm_settings_scheduler")
    app.field_view(b, sec, k_set_sched_start(), "Scheduler start HH:MM", app.set_sched_start.to_view(), "e.g. 01:00", "cdm_set_sched_start")
    app.field_view(b, sec, k_set_sched_end(), "Scheduler end HH:MM", app.set_sched_end.to_view(), "e.g. 07:00", "cdm_set_sched_end")
}

func (app : &CdmUi) settings_post(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_post", 168u64), FormSectionProps.make("Post-processing", "Runs after a download completes.", "cdm_settings_sec_post"))
    b.child(col, sec)
    app.field_view(b, sec, k_set_post_cmd(), "Post-download command", app.set_post_cmd.to_view(), "Empty = none", "cdm_set_post_cmd")
    app.field_view(b, sec, k_set_ff_vcodec(), "ffmpeg video codec", app.set_ff_vcodec.to_view(), "h264 / h265 / vp9 / av1", "cdm_set_ff_vcodec")
    app.field_view(b, sec, k_set_ff_acodec(), "ffmpeg audio codec", app.set_ff_acodec.to_view(), "aac / mp3 / opus", "cdm_set_ff_acodec")
    app.field_view(b, sec, k_set_ff_abitrate(), "ffmpeg audio bitrate", app.set_ff_abitrate.to_view(), "e.g. 192K", "cdm_set_ff_abitrate")
}

func (app : &CdmUi) settings_youtube(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_youtube", 169u64), FormSectionProps.make("YouTube", "yt-dlp defaults.", "cdm_settings_sec_youtube"))
    b.child(col, sec)
    app.field_view(b, sec, k_set_yt_quality(), "Quality", app.set_yt_quality.to_view(), "best / 1080 / worst", "cdm_set_yt_quality")
    app.field_view(b, sec, k_set_yt_format(), "Format", app.set_yt_format.to_view(), "video+audio", "cdm_set_yt_format")
    app.switch_view(b, sec, key_of("cdm_settings_yt_audio", 170u64), "Audio only", CMD_SET_YT_AUDIO_ONLY, app.set_yt_audio_only, "cdm_settings_yt_audio")
    app.field_view(b, sec, k_set_yt_max(), "Max playlist items", app.set_yt_max.to_view(), "0 = unlimited", "cdm_set_yt_max")
    app.field_view(b, sec, k_set_yt_proxy(), "yt-dlp proxy", app.set_yt_proxy.to_view(), "socks5://host:port", "cdm_set_yt_proxy")
    app.field_view(b, sec, k_set_yt_output(), "Output template", app.set_yt_output.to_view(), "%(title)s.%(ext)s", "cdm_set_yt_output")
    app.field_view(b, sec, k_set_yt_audio_format(), "Audio format", app.set_yt_audio_format.to_view(), "mp3 / aac / flac / opus", "cdm_set_yt_audio_format")
    app.field_view(b, sec, k_set_yt_audio_quality(), "Audio quality", app.set_yt_audio_quality.to_view(), "0 = best, 10 = worst", "cdm_set_yt_audio_quality")
    app.field_view(b, sec, k_set_yt_recode(), "Recode video to", app.set_yt_recode.to_view(), "Empty = keep original", "cdm_set_yt_recode")
    app.field_view(b, sec, k_set_yt_merge(), "Merge output format", app.set_yt_merge.to_view(), "mp4 / mkv / webm", "cdm_set_yt_merge")
    app.field_view(b, sec, k_set_yt_pl_start(), "Playlist start", app.set_yt_pl_start.to_view(), "0 = first", "cdm_set_yt_pl_start")
    app.field_view(b, sec, k_set_yt_pl_end(), "Playlist end", app.set_yt_pl_end.to_view(), "0 = all", "cdm_set_yt_pl_end")
    app.field_view(b, sec, k_set_yt_pl_items(), "Playlist items", app.set_yt_pl_items.to_view(), "1,2,5-10", "cdm_set_yt_pl_items")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 218u64), "Geo-restriction bypass", CMD_SET_YT_GEO_BYPASS, app.set_yt_geo_bypass, "cdm_settings_yt_geo_bypass")
    app.field_view(b, sec, k_set_yt_geo_country(), "Geo-bypass country", app.set_yt_geo_country.to_view(), "e.g. US", "cdm_set_yt_geo_country")
    app.field_view(b, sec, k_set_yt_extractor_retries(), "Extractor retries", app.set_yt_extractor_retries.to_view(), "3", "cdm_set_yt_extractor_retries")
    app.field_view(b, sec, k_set_yt_socket_timeout(), "Socket timeout s", app.set_yt_socket_timeout.to_view(), "30", "cdm_set_yt_socket_timeout")
    app.field_view(b, sec, k_set_yt_username(), "YouTube username", app.set_yt_username.to_view(), "Empty = anonymous", "cdm_set_yt_username")
    app.field_view(b, sec, k_set_yt_password(), "YouTube password", app.set_yt_password.to_view(), "Stored in plain text", "cdm_set_yt_password")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 219u64), "Use .netrc credentials", CMD_SET_YT_NETRC, app.set_yt_netrc, "cdm_settings_yt_netrc")
    app.field_view(b, sec, k_set_yt_exec(), "Run command after download", app.set_yt_exec.to_view(), "Empty = none", "cdm_set_yt_exec")
    app.field_view(b, sec, k_set_yt_ffmpeg(), "ffmpeg location", app.set_yt_ffmpeg.to_view(), "Empty = auto", "cdm_set_yt_ffmpeg")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 220u64), "Remove sponsor segments", CMD_SET_YT_REMOVE_SPONSORBLOCK, app.set_yt_remove_sponsorblock, "cdm_settings_yt_sponsorblock")
    app.field_view(b, sec, k_set_yt_sb_mark(), "Mark sponsor segments", app.set_yt_sb_mark.to_view(), "e.g. sponsor,selfpromo", "cdm_set_yt_sb_mark")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 216u64), "ASCII-only filenames", CMD_SET_YT_RESTRICT_FILENAMES, app.set_yt_restrict_filenames, "cdm_settings_yt_restrict")
    app.field_view(b, sec, k_set_yt_trim(), "Filename length limit", app.set_yt_trim.to_view(), "0 = unlimited", "cdm_set_yt_trim")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 217u64), "Do not overwrite existing files", CMD_SET_YT_NO_OVERWRITES, app.set_yt_no_overwrites, "cdm_settings_yt_no_overwrites")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 208u64), "Download subtitles", CMD_SET_YT_WRITE_SUBS, app.set_yt_write_subs, "cdm_settings_yt_write_subs")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 209u64), "Include auto-generated subtitles", CMD_SET_YT_WRITE_AUTO_SUBS, app.set_yt_write_auto_subs, "cdm_settings_yt_auto_subs")
    app.field_view(b, sec, k_set_yt_sub_langs(), "Subtitle languages", app.set_yt_sub_langs.to_view(), "en,ja,es", "cdm_set_yt_sub_langs")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 210u64), "Embed subtitles", CMD_SET_YT_EMBED_SUBS, app.set_yt_embed_subs, "cdm_settings_yt_embed_subs")
    app.field_view(b, sec, k_set_yt_convert_subs(), "Convert subtitles to", app.set_yt_convert_subs.to_view(), "srt / vtt / ass", "cdm_set_yt_convert_subs")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 211u64), "Embed metadata", CMD_SET_YT_EMBED_METADATA, app.set_yt_embed_metadata, "cdm_settings_yt_embed_metadata")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 212u64), "Embed thumbnail", CMD_SET_YT_EMBED_THUMBNAIL, app.set_yt_embed_thumbnail, "cdm_settings_yt_embed_thumb")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 213u64), "Write description file", CMD_SET_YT_WRITE_DESCRIPTION, app.set_yt_write_description, "cdm_settings_yt_write_desc")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 214u64), "Write info.json file", CMD_SET_YT_WRITE_INFO_JSON, app.set_yt_write_info_json, "cdm_settings_yt_write_info")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 215u64), "Write comments", CMD_SET_YT_WRITE_COMMENTS, app.set_yt_write_comments, "cdm_settings_yt_write_comments")
    app.field_view(b, sec, k_set_yt_source_addr(), "Source IP address", app.set_yt_source_addr.to_view(), "Empty = automatic", "cdm_set_yt_source_addr")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 221u64), "Legacy SSL connections", CMD_SET_YT_LEGACY_CONNECT, app.set_yt_legacy_connect, "cdm_settings_yt_legacy_connect")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 222u64), "Skip yt-dlp SSL verification", CMD_SET_YT_NO_CHECK_CERTS, app.set_yt_no_check_certs, "cdm_settings_yt_no_check_certs")
}

// Backup: export the live settings as JSON or load a JSON file back into the
// dialog. The pickers are native GTK dialogs, so the buttons only exist on
// Linux; the file I/O behind them is platform-neutral.
func (app : &CdmUi) settings_backup(b : &mut ViewBuilder, col : NodeId) {
    var sec = form_section(b, key_of("cdm_settings_sec_backup", 342u64), FormSectionProps.make("Backup", "Export the settings as JSON, or import a previously exported file.", "cdm_settings_sec_backup"))
    b.child(col, sec)
    var row = b.wrap(key_of("cdm_settings_backup_row", 343u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(sec, row)
    comptime if(def.linux) {
        var eb = button(b, key_of("cdm_settings_export", 344u64), ButtonProps.make("Export…", CommandId.make(CMD_SETTINGS_EXPORT), ButtonVariant.Secondary, ControlSize.Md, 0u32, false, false, "cdm_settings_export"))
        b.child(row, eb)
        var ib = button(b, key_of("cdm_settings_import", 345u64), ButtonProps.make("Import…", CommandId.make(CMD_SETTINGS_IMPORT), ButtonVariant.Secondary, ControlSize.Md, 0u32, false, false, "cdm_settings_import"))
        b.child(row, ib)
    } else {
        var unavailable = b.text(key_of("cdm_settings_backup_unavailable", 346u64), "Export/import is available in the Linux build.", Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap))
        b.child(row, unavailable)
    }
    if(app.set_notice.size() > 0u) {
        var notice = b.text(key_of("cdm_settings_notice", 347u64), app.set_notice.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap))
        b.child(sec, notice)
    }
}

func (app : &CdmUi) settings_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    acts.push(DialogAction.make("Cancel", CommandId.make(CMD_SETTINGS_CANCEL), ButtonVariant.Ghost, false, "cdm_settings_cancel"))
    acts.push(DialogAction.make("Save", CommandId.make(CMD_SETTINGS_SAVE), ButtonVariant.Primary, false, "cdm_settings_save"))
    var vw = b.frame_data.viewport.size.width
    var vh = b.frame_data.viewport.size.height
    var dw = UI_DIALOG_WIDTH_SETTINGS
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var bh = vh - 190.0f
    if(bh < 120.0f) { bh = 120.0f }
    if(bh > 520.0f) { bh = 520.0f }
    var d = dialog(b, key_of("cdm_settings_dialog", 117u64), DialogProps.make(true, "Settings", "Changes apply immediately and are saved to disk.", acts.as_span(), CommandId.make(CMD_SETTINGS_CANCEL), dw, bh, false, true, true, "cdm_settings_dialog"))
    b.child(root, d.root)
    b.test_id(d.body, "cdm_settings_body")
    var col = b.column(key_of("cdm_settings_form", 118u64), Style.new().width(Dim.Fill()).gap(Space.MD))
    b.child(d.body, col)

    app.settings_general(b, col)
    app.settings_categories(b, col)
    app.settings_network(b, col)
    app.settings_limits(b, col)
    app.settings_files(b, col)
    app.settings_automation(b, col)
    app.settings_post(b, col)
    app.settings_youtube(b, col)
    app.settings_backup(b, col)

    if(app.set_error.size() > 0u) {
        var err = b.text(key_of("cdm_settings_error", 123u64), app.set_error.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).wrap(WrapMode.Wrap))
        b.child(col, err)
    }
}

// ---- toast ---------------------------------------------------------------
// Expiry is evaluated here too (view never mutates the model), so an expired
// toast stops being drawn even when the host delivers no further Frame event.
func (app : &CdmUi) toast_view(b : &mut ViewBuilder, root : NodeId, now_ms : double) {
    if(toast_expired(now_ms, app.toast_at, TOAST_MS, false)) { return }
    var toasts = vector<ToastData>()
    toasts.push(ToastData.make(app.toast_text.to_view(), "", app.toast_tone, "", CommandId.make(0u32), CommandId.make(CMD_TOAST_CLOSE), TOAST_MS, app.toast_at, false, "cdm_toast"))
    var th = toast_host(b, key_of("cdm_toast_host", 124u64), ToastHostProps.make(toasts.as_span(), 3u32, OverlayPlacement.TopEnd, "cdm_toast_host"))
    if(th.is_valid()) {
        // The GTK host only keeps rendering while an animation is active. A
        // delayed fade-out keeps the frame clock running for the toast's whole
        // lifetime, so `toast_expired` is actually reached without user input.
        var fade = AnimationSpec{duration:Duration{ms:400.0f}, easing:Easing.EaseOut,
                                 delay:Duration{ms:(TOAST_MS - 400u32) as float}, repeat:0u32, alternate:false}
        b.animate_spec(th, AnimProperty.Opacity, 0.0f, fade)
        b.child(root, th)
    }
}

// ---- root ----------------------------------------------------------------
// Content body shared by the polled snapshot and the live one.
func (app : &CdmUi) body_view(b : &mut ViewBuilder, root : NodeId, col : NodeId, items : &vector<DownloadItem>) {
    var body = b.row(key_of("cdm_body", 125u64), Style.new().width(Dim.Fill()).height(Dim.Fill()))
    b.child(col, body)
    app.sidebar_view(b, body, items)
    var main = b.column(key_of("cdm_main", 126u64), Style.new().width(Dim.Fill()).height(Dim.Fill()).padding_all(Space.MD).gap(Space.SM))
    b.child(body, main)
    app.search_bar_view(b, main)
    app.queue_view(b, root, main, items)
    app.status_view(b, col, items)
}

func (app : &CdmUi) build_view(frame : &FrameInfo, b : &mut ViewBuilder) : NodeId {
    var root = ui_internal::view_root(b)
    b.style(root, Style.new().width(Dim.Fill()).height(Dim.Fill()).background(ColorToken.Surface))
    var col = b.column(key_of("cdm_root", 127u64), Style.new().width(Dim.Fill()).height(Dim.Fill()))
    b.child(root, col)
    app.header_view(b, col)
    // While work is active a fresh snapshot per frame keeps progress live
    // (spinner animation redraws without update events). When idle, reuse the
    // snapshot taken by the ~1 s poll instead of deep-copying every item on
    // every redraw.
    if(app.any_active()) {
        var live = vector<DownloadItem>()
        unsafe { snapshot_into(&mut *app.dm, &mut live) }
        app.body_view(b, root, col, &live)
    } else {
        app.body_view(b, root, col, &app.items)
    }
    if(app.add_open) { app.add_dialog_view(b, root) }
    if(app.edit_open) { app.edit_dialog_view(b, root) }
    if(app.change_open) { app.change_url_dialog_view(b, root) }
    if(app.settings_open) { app.settings_dialog_view(b, root) }
    if(app.confirm_open) { app.confirm_dialog_view(b, root) }
    if(app.yt_open) { app.yt_dialog_view(b, root) }
    if(app.tools_open) { app.tools_dialog_view(b, root) }
    if(app.toast_open) { app.toast_view(b, root, frame.now_ms) }
    return root
}

} // end namespace cdm
