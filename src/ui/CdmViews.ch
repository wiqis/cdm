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

// ---- shared main-window pieces -------------------------------------------
// The Ledger layout is built from a few small local helpers so the header,
// sidebar, table and status bar all agree on the same metrics. Everything is
// composed from ui_kit components or plain ViewBuilder nodes with tokens.
func cdm_icon(name : string_view) : IconId {
    var found = ui_icons::find(name)
    if(found is Option.Some) {
        var Some(id) = found else unsafe { unreachable }
        return id
    }
    return IconId.make(1u32)
}

// Host part of a URL without allocating: a view into the item's URL string.
func host_of(url : string_view) : string_view {
    var scheme = string_view::make("://")
    var start : size_t = 0u
    var pos = url.find_or_npos(&scheme)
    if(pos != std::NPOS) { start = pos + 3u }
    var end = start
    while(end < url.size()) {
        var c = url.at(end)
        if(c == '/' || c == '?' || c == '#') { break }
        end = end + 1u
    }
    return url.subview(start, end)
}

func pct_of(done : i64, total : i64) : int {
    if(total <= 0) { return 0 }
    var p = (done * 100) / total
    if(p < 0) { p = 0 }
    if(p > 100) { p = 100 }
    return p as int
}

func progress_token(state : int) : ColorToken {
    if(state == STATE_DONE) { return ColorToken.Success }
    if(state == STATE_FAILED || state == STATE_CANCELLED) { return ColorToken.Danger }
    if(state == STATE_PAUSED) { return ColorToken.Warning }
    if(state == STATE_QUEUED) { return ColorToken.BorderStrong }
    return ColorToken.Primary
}

func badge_text_token(state : int) : ColorToken {
    if(state == STATE_DOWNLOADING) { return ColorToken.Primary }
    if(state == STATE_DONE) { return ColorToken.Success }
    if(state == STATE_FAILED || state == STATE_CANCELLED) { return ColorToken.Danger }
    if(state == STATE_PAUSED) { return ColorToken.Warning }
    return ColorToken.OnSurfaceMuted
}

func category_icon(cat : int) : string_view {
    if(cat == 1) { return string_view::make("file") }
    if(cat == 2) { return string_view::make("download") }
    if(cat == 3) { return string_view::make("play") }
    if(cat == 4) { return string_view::make("volume") }
    if(cat == 5) { return string_view::make("folder") }
    return string_view::make("file")
}

// One-word category for the row's meta line at narrow widths, where the full
// name plus a host already fills the NAME column.
func short_category(cat : int) : string_view {
    if(cat == 1) { return string_view::make("Docs") }
    if(cat == 2) { return string_view::make("Apps") }
    if(cat == 3) { return string_view::make("Video") }
    if(cat == 4) { return string_view::make("Music") }
    if(cat == 5) { return string_view::make("Zip") }
    return string_view::make("Other")
}

// Free space of the filesystem holding `dir`. Returns false when the platform
// or the stat call cannot answer, so the caller can leave the line out instead
// of showing a made-up number.
func disk_space_for(dir : string_view, total_out : &mut u64, avail_out : &mut u64) : bool {
    comptime if(def.linux) {
        var pb = path::PathBuf.from_view(dir)
        var p = pb.as_path()
        var np = fs::native_path(&p)
        if(np is Result.Ok) {
            var Ok(raw_path) = np else unsafe { unreachable }
            var st : fs::Statvfs
            var rc = unsafe { fs::statvfs(raw_path, &raw mut st) }
            if(rc == 0) {
                var fr = st.f_frsize
                if(fr == 0u) { fr = st.f_bsize }
                *total_out = (st.f_blocks as u64) * (fr as u64)
                *avail_out = (st.f_bavail as u64) * (fr as u64)
                return true
            }
        } else { }
    } else {
        return false
    }
    return false
}

// A 24 px icon-only action: small enough for a dense table row, still above
// the 24 px minimum target. The icon child gets its own derived key so two
// actions never share a label key.
func (app : &CdmUi) icon_action(b : &mut ViewBuilder, parent : NodeId, key : Key, cmd : CommandId, icon_name : string_view, label : string_view, tid : string_view, size : float) : NodeId {
    var n = b.row(key, Style.new().width(Dim.Px(size)).height(Dim.Px(size)).align_items(Align.Center).justify(Justify.Center).radius(Radius.MD))
    b.child(parent, n)
    var ic = icon(b, key_of("cdm_ia_icon", key.id()), IconProps.make(cdm_icon(icon_name), label, Space.SM, ColorToken.OnSurfaceMuted))
    b.child(n, ic)
    b.focusable(n, 0i32)
    if(cmd.is_valid()) { b.command(n, cmd) }
    if(tid.size() > 0u) { b.test_id(n, tid) }
    soft_state(b, n, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken))
    b.semantics(n, control_sem(Role.Button, label, false, false, false))
    return n
}

// Compact status pill: a dot + word on the sunken surface. The shared Badge
// is 32 px tall and always solid-filled, which fights a 68 px table row.
//
// The visible word is deliberately short: the STATUS column is 68 px at narrow
// widths and a full "Downloading"/"Cancelled" gets ellipsized, which reads as a
// broken label. The full state name stays the accessible name.
func state_short(state : int) : string_view {
    if(state == STATE_DOWNLOADING) { return string_view::make("Active") }
    if(state == STATE_QUEUED) { return string_view::make("Queued") }
    if(state == STATE_DONE) { return string_view::make("Done") }
    if(state == STATE_PAUSED) { return string_view::make("Paused") }
    if(state == STATE_FAILED) { return string_view::make("Failed") }
    if(state == STATE_CANCELLED) { return string_view::make("Cancel") }
    return string_view::make("Idle")
}

func (app : &CdmUi) state_pill(b : &mut ViewBuilder, parent : NodeId, key : Key, state : int, tid : string_view, max_w : float) {
    var label = state_short(state)
    var full = format_state(state)
    var tone = badge_text_token(state)
    var pill = b.row(key, Style.new().height(Dim.Px(18.0f)).max_width(max_w).padding(Insets{left:5.0f,top:0.0f,right:5.0f,bottom:0.0f}).gap(Space.XS).align_items(Align.Center).background(ColorToken.Surface).radius(Radius.MD))
    b.child(parent, pill)
    var dot = b.row(key_of("cdm_pill_dot", key.id()), Style.new().width(Dim.Px(5.0f)).height(Dim.Px(5.0f)).radius(Radius.Full).background(tone))
    b.child(pill, dot)
    var text_w = max_w - 19.0f
    if(text_w < 16.0f) { text_w = 16.0f }
    // No ellipsis on the state word: the labels are short by construction and
    // "Pause…" is worse than a slightly wider pill. The pill's max width is
    // the backstop.
    var t = b.text(key_of("cdm_pill_text", key.id()), label, Style.new().max_width(text_w).text(TextRole.Caption).foreground(ColorToken.OnSurface).max_lines(1u16))
    b.child(pill, t)
    if(tid.size() > 0u) { b.test_id(pill, tid) }
    b.semantics(pill, kit_sem(Role.Status, full.to_view()))
}

func micro_label(b : &mut ViewBuilder, parent : NodeId, key : Key, label : string_view, width : Dim) {
    var st = micro_style(b, 12.0f, FontWeight.Medium, 0.4f, false)
    var t = b.text(key, label, ellipsis(st.width(width).foreground(ColorToken.OnSurfaceMuted)))
    b.child(parent, t)
}

// ---- responsive metrics ---------------------------------------------------
// One place decides how the Ledger layout adapts to the window width, so the
// header, sidebar, table header and every queue row agree on the same numbers.
// Breakpoints:
//   < 900   icon rail (56 px) sidebar, tighter columns, no segment dots
//   < 1150  full sidebar, tighter columns, no segment dots
//   >= 1150 the full Ledger layout
public struct QueueMetrics {
    var sidebar : float
    var status : float
    var size : float
    var speed : float
    var progress : float
    var actions : float
    var show_segments : bool
    var compact_actions : bool
    var rail : bool
    var compact_head : bool
    var gap : Space
}

// The sidebar keeps its labels as long as the table still has a usable NAME
// column: below ~720 px the labeled column would squeeze the queue to a sliver,
// so it becomes the icon rail there. A 132 px compact column is the widest that
// leaves every table column intact; the 168-180 px range in the brief would
// force dropping SIZE or SPEED.
func sidebar_width(vw : float) : float {
    if(vw < 720.0f) { return 56.0f }
    if(vw < 1000.0f) { return 132.0f }
    return UI_SIDEBAR_WIDTH
}

func queue_metrics(vw : float) : QueueMetrics {
    var sidebar = sidebar_width(vw)
    var rail = sidebar <= 56.0f
    var status = UI_COL_STATUS
    var size = UI_COL_SIZE
    var speed = UI_COL_SPEED
    var progress = UI_COL_PROGRESS
    var actions = UI_COL_ACTIONS
    var gap = Space.SM
    if(vw < 1150.0f) {
        status = 92.0f
        size = 96.0f
        speed = 100.0f
        progress = 108.0f
    }
    // Narrow: short state words need little room, so most of the fixed-width
    // budget returns to NAME. A 64 px pill fits every short state word and an
    // 8 px column gap is enough separation at this density.
    if(vw < 900.0f) {
        status = 64.0f
        size = 72.0f
        speed = 72.0f
        progress = 68.0f
        gap = Space.XS
    }
    // The row action area only collapses once the content column is actually
    // tight: at 1100 px the full action set still fits, and the UI test
    // contract drives those buttons directly at that width.
    var compact_actions = (vw - sidebar) < 870.0f
    if(compact_actions) { actions = 56.0f }
    // Per-segment dots need ~8 px each to stay readable; below that the
    // aggregate bar carries the information.
    var show_segments = progress >= 100.0f
    var compact_head = (vw - sidebar) < 800.0f
    return QueueMetrics{sidebar:sidebar, status:status, size:size, speed:speed, progress:progress, actions:actions, show_segments:show_segments, compact_actions:compact_actions, rail:rail, compact_head:compact_head, gap:gap}
}

// A single-line ellipsis only engages when the text actually wraps: for NoWrap
// the layout drops the width constraint and the glyphs run under the next
// column. Every one-line ellipsis text goes through this helper.
func ellipsis(s : Style) : Style {
    return s.wrap(WrapMode.Wrap).max_lines(1u16).text_overflow(TextOverflow.Ellipsis)
}

// ---- compact control metrics ---------------------------------------------
// ui_kit's controls are sized for touch-first forms: a 36 px small button with
// 4 px horizontal padding, a 38 px input. On a desktop table that reads as a
// tall, cramped control. These helpers keep the kit's structure (commands,
// semantics, states) and only override the box: a shorter height with the
// label vertically centered by the row, and real horizontal breathing room.
func cdm_control_h(size : ControlSize) : float {
    if(size == ControlSize.Sm) { return 28.0f }
    if(size == ControlSize.Lg) { return 34.0f }
    return 30.0f
}

func cdm_control_pad(size : ControlSize) : float {
    if(size == ControlSize.Sm) { return 10.0f }
    if(size == ControlSize.Lg) { return 14.0f }
    return 12.0f
}

// The kit scales its control heights with the text scale (200% text must not
// clip), so the compact override does the same instead of pinning a pixel box.
func cdm_scale(b : &ViewBuilder) : float {
    var ts = b.frame_data.text_scale
    if(ts <= 0.0f) { ts = 1.0f }
    return ts
}

// A text style built from the role scale but with the details the design
// language needs and TextRole cannot express: tabular figures for numeric
// columns and a little tracking on the all-caps table header. Sizes stay in
// the token scale (12 px caption / 13 px label) and honour text scale.
func micro_style(b : &ViewBuilder, size : float, weight : FontWeight, spacing : float, tnum : bool) : Style {
    var ts = cdm_scale(b)
    return Style.new().text_style(TextStyle{
        family : FontFamily.Ui,
        family_name : string_view::make(""),
        size : size * ts,
        weight : weight,
        italic : false,
        line_height : 1.35f,
        letter_spacing : spacing * ts,
        features : TextFeatures{ligatures:false, tabular_numbers:tnum, slashed_zero:false, stylistic_set:0u8, raw_tags: zeroed<[0]u32>()},
        tab_size : 4u8
    })
}

// Hover/selected fades instead of hard swaps: a 120 ms ease-out matches the
// design language's Fast motion token.
func soft_state(b : &mut ViewBuilder, n : NodeId, st : WidgetState, s : Style) {
    var spec = AnimationSpec{duration:Duration{ms:120.0f}, easing:Easing.EaseOut, delay:Duration{ms:0.0f}, repeat:0u32, alternate:false}
    b.animate_state(n, st, s, spec)
}

func cdm_pad_button(b : &mut ViewBuilder, n : NodeId, size : ControlSize) {
    var ts = cdm_scale(b)
    var h = cdm_control_h(size) * ts
    var px = cdm_control_pad(size) * ts
    b.style(n, Style.new().height(Dim.Px(h)).padding(Insets{left:px,top:0.0f,right:px,bottom:0.0f}))
}

func cdm_button(b : &mut ViewBuilder, key : Key, props : ButtonProps) : NodeId {
    var n = button(b, key, props)
    cdm_pad_button(b, n, props.size)
    return n
}

// The text input's focus row is keyed by the field key itself (ui_kit
// text_field builds it with `key`), so a caller can find it after the field is
// built and shrink its box without forking the component.
func cdm_pad_field(b : &mut ViewBuilder, k : Key, size : ControlSize) {
    var found = ui_internal::view_node_for_key(b, k)
    if(found is Option.Some) {
        var Some(n) = found else unsafe { unreachable }
        var ts = cdm_scale(b)
        var h = cdm_control_h(size) * ts
        var px = cdm_control_pad(size) * ts
        b.style(n, Style.new().height(Dim.Px(h)).padding(Insets{left:px,top:0.0f,right:px,bottom:0.0f}))
    }
}

// Segmented cells are built with key_of("seg", (key.id() << 8) | index); pad
// each one so the label is not glued to the cell edge.
func cdm_pad_segment(b : &mut ViewBuilder, key : Key, n : size_t, size : ControlSize) {
    var i : size_t = 0u
    var ts = cdm_scale(b)
    var h = cdm_control_h(size) * ts
    var px = cdm_control_pad(size) * ts
    while(i < n) {
        var cell_key = key_of("seg", ((key.id() << 8u64) | (i as u64)))
        var found = ui_internal::view_node_for_key(b, cell_key)
        if(found is Option.Some) {
            var Some(id) = found else unsafe { unreachable }
            b.style(id, Style.new().height(Dim.Px(h)).padding(Insets{left:px,top:0.0f,right:px,bottom:0.0f}))
        }
        i = i + 1u
    }
}

// Width left for the NAME column. Derived from the same metrics as the table
// header and the rows so the labels line up exactly.
func gap_px(g : Space) : float {
    if(g == Space.XXS) { return 2.0f }
    if(g == Space.XS) { return 4.0f }
    if(g == Space.SM) { return 8.0f }
    if(g == Space.MD) { return 12.0f }
    if(g == Space.LG) { return 16.0f }
    if(g == Space.XL) { return 24.0f }
    if(g == Space.XXL) { return 32.0f }
    if(g == Space.XXXL) { return 48.0f }
    return 0.0f
}

func queue_name_width(vw : float) : float {
    var m = queue_metrics(vw)
    var fixed = UI_TILE_SIZE + m.status + m.size + m.speed + m.progress + m.actions
    // Six inter-column gaps (tile, name, status, size, speed, progress,
    // actions = seven cells) plus the wrap/card padding and the divider.
    var w = vw - m.sidebar - 55.0f - fixed - 6.0f * gap_px(m.gap)
    if(w < 64.0f) { w = 64.0f }
    return w
}

// ---- header --------------------------------------------------------------
func (app : &CdmUi) header_view(b : &mut ViewBuilder, parent : NodeId) {
    var vw = b.frame_data.viewport.size.width
    var wrap = b.column(key_of("cdm_header_wrap", 150u64), Style.new().width(Dim.Fill()).height(Dim.Px(UI_HEADER_HEIGHT)))
    b.child(parent, wrap)
    var head = b.row(key_of("cdm_header", 100u64), Style.new().width(Dim.Fill()).height(Dim.Fill()).padding(Insets{left:16.0f,top:0.0f,right:12.0f,bottom:0.0f}).gap(Space.SM).align_items(Align.Center).background(ColorToken.SurfaceRaised))
    b.child(wrap, head)

    // Brand column is 200 px at full width so its right edge lines up with the
    // sidebar edge (16 px header padding + 200 = 216 px sidebar). On a narrow
    // window the wordmark is dropped so the search field and the action group
    // keep their room instead of pushing Settings off-screen.
    var compact = vw < 1000.0f
    var brand_w = 200.0f
    if(compact) { brand_w = 24.0f }
    var brand = b.row(key_of("cdm_brand", 151u64), Style.new().width(Dim.Px(brand_w)).height(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(head, brand)
    var mark = b.row(key_of("cdm_brand_mark", 152u64), Style.new().width(Dim.Px(22.0f)).height(Dim.Px(22.0f)).align_items(Align.Center).justify(Justify.Center).background(ColorToken.Primary).radius(Radius.MD))
    b.child(brand, mark)
    var mi = icon(b, key_of("cdm_brand_icon", 153u64), IconProps.make(cdm_icon(string_view::make("download")), "ChemicalDM", Space.SM, ColorToken.OnPrimary))
    b.child(mark, mi)
    if(!compact) {
        var bn = b.text(key_of("cdm_brand_name", 154u64), "ChemicalDM", Style.new().text(TextRole.Label).weight(FontWeight.Medium).foreground(ColorToken.OnSurface).max_lines(1u16))
        b.child(brand, bn)
    }

    // Search shrinks before anything else: 280 px preferred, 160 px floor.
    var swrap = b.row(key_of("cdm_search_wrap", 155u64), Style.new().width(Dim.Px(280.0f)).min_width(160.0f).max_width(280.0f).shrink(1.0f).align_items(Align.Center))
    b.child(head, swrap)
    // Empty label/hint keeps the field to one compact row; the placeholder is
    // the accessible name (SearchBox) and the clear affordance stays.
    var sp = TextInputProps.make("", app.search.to_view(), CommandId.make(0u32), CommandId.make(0u32), CommandId.make(CMD_SEARCH_CLEAR), "Search downloads", "", "", "", "", 0u32, false, true, false, false, false, false, false, "cdm_search")
    var sf = search_field(b, k_search(), sp)
    cdm_pad_field(b, k_search(), ControlSize.Sm)
    b.child(swrap, sf)

    var actions = b.row(key_of("cdm_header_actions", 103u64), Style.new().grow(1.0f).gap(Space.XXS).align_items(Align.Center).justify(Justify.End))
    b.child(head, actions)
    var add_btn = cdm_button(b, key_of("cdm_header_add", KEY_NS_STATIC + 1u64), ButtonProps.make("Add download", CommandId.make(CMD_ADD_OPEN), ButtonVariant.Primary, ControlSize.Sm, 0u32, false, false, "cdm_header_add"))
    b.child(actions, add_btn)
    var vdiv = b.row(key_of("cdm_header_div", 156u64), Style.new().width(Dim.Px(1.0f)).height(Dim.Px(16.0f)).background(ColorToken.Border))
    b.child(actions, vdiv)
    var _yt = app.icon_action(b, actions, key_of("cdm_header_yt_btn", KEY_NS_STATIC + 20u64), CommandId.make(CMD_YT_INFO), string_view::make("play"), string_view::make("YouTube download"), string_view::make("cdm_header_youtube"), 26.0f)
    var _tl = app.icon_action(b, actions, key_of("cdm_header_tools_btn", KEY_NS_STATIC + 21u64), CommandId.make(CMD_TOOLS_INFO), string_view::make("download"), string_view::make("Tools"), string_view::make("cdm_header_tools"), 26.0f)
    app.theme_action(b, actions)
    var _st = app.icon_action(b, actions, key_of("cdm_header_settings_btn", KEY_NS_STATIC + 22u64), CommandId.make(CMD_SETTINGS_OPEN), string_view::make("settings"), string_view::make("Settings"), string_view::make("cdm_header_settings"), 26.0f)

    var line = b.row(key_of("cdm_header_line", 157u64), Style.new().width(Dim.Fill()).height(Dim.Px(1.0f)).background(ColorToken.Border))
    b.child(wrap, line)
}

// Theme toggle sized like its 28 px icon neighbours instead of a tall text
// button. The icon set has no sun/moon glyph, so the current target theme is
// the label ("Dark" while light, "Light" while dark) at the same height.
func (app : &CdmUi) theme_action(b : &mut ViewBuilder, parent : NodeId) {
    var theme_label : string_view = "Dark"
    if(app.theme_dark) { theme_label = "Light" }
    var n = b.row(key_of("cdm_header_theme", KEY_NS_STATIC + 5u64), Style.new().height(Dim.Px(26.0f)).padding(Insets{left:10.0f,top:0.0f,right:10.0f,bottom:0.0f}).align_items(Align.Center).justify(Justify.Center).radius(Radius.MD))
    b.child(parent, n)
    var t = b.text(key_of("cdm_header_theme_text", KEY_NS_STATIC + 6u64), theme_label, Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
    b.child(n, t)
    b.focusable(n, 0i32)
    b.command(n, CommandId.make(CMD_THEME_TOGGLE))
    b.test_id(n, "cdm_header_theme")
    soft_state(b, n, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken))
    b.semantics(n, control_sem(Role.Button, "Toggle theme", false, false, false))
}

// ---- sidebar -------------------------------------------------------------
// One nav row: icon, label, right-aligned tabular count. Kept local (instead
// of ui_kit's sidebar) because that component only wraps its section list in a
// ScrollView at scale > 1; this list always lives in a vertical scroll.
func (app : &CdmUi) side_row(b : &mut ViewBuilder, parent : NodeId, idx : u64, label : string_view, badge_text : string_view, active : bool, cmd : CommandId, tid : string_view, icon_name : string_view, rail : bool) {
    var bg = ColorToken.Transparent
    var fg = ColorToken.OnSurfaceMuted
    var icon_fg = ColorToken.OnSurfaceMuted
    var count_fg = ColorToken.OnSurfaceMuted
    if(active) {
        bg = ColorToken.Selection
        fg = ColorToken.OnSurface
        icon_fg = ColorToken.Primary
        count_fg = ColorToken.OnSurface
    }
    var rs = Style.new().width(Dim.Fill()).height(Dim.Px(26.0f)).gap(Space.SM).align_items(Align.Center).background(bg).radius(Radius.MD)
    if(rail) { rs = rs.justify(Justify.Center) }
    else { rs = rs.padding(Insets{left:8.0f,top:0.0f,right:8.0f,bottom:0.0f}) }
    var row = b.row(key_of("cdm_side_row", KEY_NS_SIDEBAR + idx), rs)
    b.child(parent, row)
    var icon_px = 14.0f
    if(rail) { icon_px = 16.0f }
    var ic = b.icon(key_of("cdm_side_icon", KEY_NS_SIDEBAR + idx), cdm_icon(icon_name), Style.new().width(Dim.Px(icon_px)).height(Dim.Px(icon_px)).foreground(icon_fg))
    b.child(row, ic)
    b.semantics(ic, kit_sem(Role.Image, label))
    if(!rail) {
        var l = b.text(key_of("cdm_side_label", KEY_NS_SIDEBAR + idx), label, ellipsis(Style.new().height(Dim.Px(18.0f)).width(Dim.Fill()).text(TextRole.Caption).foreground(fg)))
        b.child(row, l)
        if(badge_text.size() > 0u) {
            var bd = b.text(key_of("cdm_side_badge", KEY_NS_SIDEBAR + idx), badge_text, Style.new().height(Dim.Px(16.0f)).text(TextRole.Caption).foreground(count_fg))
            b.child(row, bd)
        }
    }
    b.focusable(row, 0i32)
    if(cmd.is_valid()) { b.command(row, cmd) }
    if(tid.size() > 0u) { b.test_id(row, tid) }
    if(!active) { soft_state(b, row, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken)) }
    b.semantics(row, control_sem(Role.ListItem, label, false, false, active))
}

func (app : &CdmUi) side_heading(b : &mut ViewBuilder, parent : NodeId, idx : u64, title : string_view, rail : bool) {
    if(rail) { return }
    var h = b.text(key_of("cdm_side_heading", KEY_NS_SIDEBAR + idx), title, Style.new().height(Dim.Px(20.0f)).padding(Insets{left:8.0f,top:6.0f,right:8.0f,bottom:0.0f}).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
    b.child(parent, h)
}

// Compact scheduler switch (the shared Switch is a 32 px form row with a
// 140 px minimum, too wide for the 216 px rail).
func (app : &CdmUi) mini_switch(b : &mut ViewBuilder, parent : NodeId, key : Key, label : string_view, cmd : CommandId, checked : bool) {
    var row = b.row(key, Style.new().width(Dim.Fill()).height(Dim.Px(24.0f)).gap(Space.XS).align_items(Align.Center))
    b.child(parent, row)
    var t = b.text(key_of("switch_label", key.id()), label, ellipsis(Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted)))
    b.child(row, t)
    var track_bg = ColorToken.BorderStrong
    if(checked) { track_bg = ColorToken.Primary }
    var j = Justify.Start
    if(checked) { j = Justify.End }
    var track = b.row(key_of("switch_track", key.id()), Style.new().width(Dim.Px(28.0f)).height(Dim.Px(16.0f)).padding(Insets{left:2.0f,top:2.0f,right:2.0f,bottom:2.0f}).align_items(Align.Center).justify(j).background(track_bg).radius(Radius.Full))
    b.child(row, track)
    var knob_bg = ColorToken.SurfaceRaised
    if(checked) { knob_bg = ColorToken.OnPrimary }
    var knob = b.row(key_of("switch_knob", key.id()), Style.new().width(Dim.Px(12.0f)).height(Dim.Px(12.0f)).radius(Radius.Full).background(knob_bg))
    b.child(track, knob)
    b.focusable(row, 0i32)
    b.command(row, cmd)
    b.semantics(row, control_sem(Role.Switch, label, false, checked, false))
}

func (app : &CdmUi) sidebar_view(b : &mut ViewBuilder, parent : NodeId, items : &vector<DownloadItem>) {
    var vw = b.frame_data.viewport.size.width
    var m = queue_metrics(vw)
    var rail = m.rail
    // A state filter and a category filter are alternative views: a category
    // selection suppresses the state highlights (and vice versa) so the
    // sidebar never shows two unrelated rows as selected at once.
    var cat_mode = app.category_filter >= 0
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

    var side = b.column(key_of("cdm_sidebar", 104u64), Style.new().width(Dim.Px(m.sidebar)).height(Dim.Fill()).background(ColorToken.SurfaceRaised).padding(Insets{left:8.0f,top:10.0f,right:8.0f,bottom:8.0f}).gap(Space.XXS))
    b.test_id(side, "cdm_sidebar")
    b.semantics(side, kit_sem(Role.Navigation, "Sidebar"))
    b.child(parent, side)

    var sc = b.scroll(key_of("cdm_sidebar_scroll", KEY_NS_SIDEBAR + 1u64), Style.new().width(Dim.Fill()).height(Dim.Fill()), Axis.Vertical)
    b.child(side, sc)
    var content = b.column(key_of("cdm_sidebar_content", KEY_NS_SIDEBAR + 2u64), Style.new().width(Dim.Fill()).gap(Space.XXS))
    b.child(sc, content)

    app.side_heading(b, content, 10u64, "DOWNLOADS", rail)
    var all_label : string_view = "All downloads"
    if(m.sidebar < 180.0f) { all_label = "All" }
    app.side_row(b, content, 11u64, all_label, s_all.to_view(), !cat_mode && app.filter == 0u8, CommandId.make(CMD_FILTER_BASE), "cdm_nav_all", string_view::make("download"), rail)
    app.side_row(b, content, 12u64, "Active", s_active.to_view(), !cat_mode && app.filter == 1u8, CommandId.make(CMD_FILTER_BASE + 1u32), "cdm_nav_active", string_view::make("play"), rail)
    app.side_row(b, content, 13u64, "Completed", s_done.to_view(), !cat_mode && app.filter == 2u8, CommandId.make(CMD_FILTER_BASE + 2u32), "cdm_nav_done", string_view::make("check"), rail)
    app.side_row(b, content, 14u64, "Failed", s_failed.to_view(), !cat_mode && app.filter == 3u8, CommandId.make(CMD_FILTER_BASE + 3u32), "cdm_nav_failed", string_view::make("x"), rail)
    app.side_row(b, content, 15u64, "Paused", s_paused.to_view(), !cat_mode && app.filter == 4u8, CommandId.make(CMD_FILTER_BASE + 4u32), "cdm_nav_paused", string_view::make("pause"), rail)

    app.side_heading(b, content, 20u64, "CATEGORIES", rail)
    app.side_row(b, content, 21u64, "All files", s_all.to_view(), false, CommandId.make(CMD_CAT_BASE), "cdm_cat_all", string_view::make("file"), rail)
    app.side_row(b, content, 22u64, "Other", unsafe { s_cat.get_ptr(0u).to_view() }, app.category_filter == 0, CommandId.make(CMD_CAT_BASE + 1u32), "cdm_cat_other", string_view::make("file"), rail)
    app.side_row(b, content, 23u64, "Documents", unsafe { s_cat.get_ptr(1u).to_view() }, app.category_filter == 1, CommandId.make(CMD_CAT_BASE + 2u32), "cdm_cat_documents", string_view::make("file"), rail)
    app.side_row(b, content, 24u64, "Programs", unsafe { s_cat.get_ptr(2u).to_view() }, app.category_filter == 2, CommandId.make(CMD_CAT_BASE + 3u32), "cdm_cat_programs", string_view::make("download"), rail)
    app.side_row(b, content, 25u64, "Video", unsafe { s_cat.get_ptr(3u).to_view() }, app.category_filter == 3, CommandId.make(CMD_CAT_BASE + 4u32), "cdm_cat_video", string_view::make("play"), rail)
    app.side_row(b, content, 26u64, "Music", unsafe { s_cat.get_ptr(4u).to_view() }, app.category_filter == 4, CommandId.make(CMD_CAT_BASE + 5u32), "cdm_cat_music", string_view::make("volume"), rail)
    var zip_label : string_view = "Compressed"
    if(m.sidebar < 180.0f) { zip_label = "Archive" }
    app.side_row(b, content, 27u64, zip_label, unsafe { s_cat.get_ptr(5u).to_view() }, app.category_filter == 5, CommandId.make(CMD_CAT_BASE + 6u32), "cdm_cat_compressed", string_view::make("folder"), rail)

    // The icon rail has no room for the footer stack, and the 132 px compact
    // column would ellipsize every line in it; the Settings dialog exposes the
    // scheduler and the storage details in full.
    if(rail || m.sidebar < 180.0f) { return }

    // Foot: scheduler, download folder + free space, version.
    var foot = b.column(key_of("cdm_side_foot", 158u64), Style.new().width(Dim.Fill()).gap(Space.SM).padding(Insets{left:0.0f,top:8.0f,right:0.0f,bottom:0.0f}))
    b.child(side, foot)
    var fline = b.row(key_of("cdm_side_foot_line", 159u64), Style.new().width(Dim.Fill()).height(Dim.Px(1.0f)).background(ColorToken.Border))
    b.child(foot, fline)
    app.mini_switch(b, foot, key_of("cdm_sched_switch", 160u64), string_view::make("Scheduler"), CommandId.make(CMD_SIDEBAR_SCHEDULER), app.settings.download_scheduler_enabled)

    var storage = b.column(key_of("cdm_storage", 161u64), Style.new().width(Dim.Fill()).gap(Space.XXS))
    b.child(foot, storage)
    var total : u64 = 0u64
    var avail : u64 = 0u64
    var have_space = disk_space_for(app.settings.download_dir.to_view(), &mut total, &mut avail)
    var free_text = string()
    if(have_space) {
        var fb = format_bytes(avail as i64)
        free_text.append_string(&fb)
        free_text.append_view(" free")
    }
    var srow = b.row(key_of("cdm_storage_head", 162u64), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    b.child(storage, srow)
    var slabel = b.text(key_of("cdm_storage_label", 163u64), "Downloads folder", ellipsis(Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted)))
    b.child(srow, slabel)
    if(free_text.size() > 0u) {
        var sfree = b.text(key_of("cdm_storage_free", 164u64), free_text.to_view(), Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
        b.child(srow, sfree)
    }
    var meter = b.row(key_of("cdm_storage_meter", 165u64), Style.new().width(Dim.Fill()).height(Dim.Px(3.0f)).background(ColorToken.SurfaceSunken).radius(Radius.Full))
    b.child(storage, meter)
    if(have_space && total > 0u64) {
        var used_pct = 100.0f - ((avail as double) * 100.0 / (total as double)) as float
        // Dim.Percent takes a fraction (layout multiplies the raw value by the
        // available length), so the 0..100 percentage is divided back down.
        var fill = b.row(key_of("cdm_storage_meter_fill", 166u64), Style.new().width(Dim.Percent(used_pct / 100.0f)).height(Dim.Fill()).background(ColorToken.Primary).radius(Radius.Full))
        b.child(meter, fill)
    }
    var prow = b.row(key_of("cdm_storage_path_row", 167u64), Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Center))
    b.child(storage, prow)
    var fic = b.icon(key_of("cdm_storage_path_icon", 168u64), cdm_icon(string_view::make("folder")), Style.new().width(Dim.Px(12.0f)).height(Dim.Px(12.0f)).foreground(ColorToken.OnSurfaceMuted))
    b.child(prow, fic)
    b.semantics(fic, kit_sem(Role.Image, string_view::make("Download folder")))
    var ptext = b.text(key_of("cdm_storage_path", 169u64), app.settings.download_dir.to_view(), ellipsis(Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted)))
    b.child(prow, ptext)

    var ver = string::make("ChemicalDM v")
    var vs = unsafe { string_view::make_no_len(CDM_VERSION) }
    ver.append_view(&vs)
    var vtext = b.text(key_of("cdm_version", 170u64), ver.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
    b.child(foot, vtext)
}

// ---- content head --------------------------------------------------------
func state_title_word(filter : u8) : string_view {
    if(filter == 1u8) { return string_view::make("Active") }
    if(filter == 2u8) { return string_view::make("Completed") }
    if(filter == 3u8) { return string_view::make("Failed") }
    if(filter == 4u8) { return string_view::make("Paused") }
    return string_view::make("All")
}

// The page title reflects every active facet, so an empty view under a
// category filter says which category it is empty for instead of claiming
// that nothing has ever been downloaded.
func (app : &CdmUi) content_title() : string {
    var t = string()
    if(app.category_filter >= 0) {
        var cn = format_category(app.category_filter)
        if(app.filter != 0u8) {
            t.append_view(state_title_word(app.filter))
            t.append_view(" in ")
        }
        t.append_string(&cn)
        t.append_view(" downloads")
        return t
    }
    t.append_view(state_title_word(app.filter))
    t.append_view(" downloads")
    return t
}

func (app : &CdmUi) content_head_view(b : &mut ViewBuilder, parent : NodeId, order : &vector<u32>) {
    var vw = b.frame_data.viewport.size.width
    var m = queue_metrics(vw)
    var head = b.row(key_of("cdm_content_head", 171u64), Style.new().width(Dim.Fill()).height(Dim.Px(UI_CONTENT_HEAD_HEIGHT)).padding(Insets{left:16.0f,top:0.0f,right:16.0f,bottom:0.0f}).gap(Space.SM).align_items(Align.Center))
    b.child(parent, head)
    var title_s = app.content_title()
    var title = b.text(key_of("cdm_content_title", 172u64), title_s.to_view(), ellipsis(Style.new().max_width(260.0f).text(TextRole.H4).foreground(ColorToken.OnSurface)))
    var hs = kit_sem(Role.Heading, title_s.to_view())
    hs.level = 1u8
    b.semantics(title, hs)
    b.child(head, title)
    var count_s = u32_to_string(order.size() as u32)
    var pill = b.row(key_of("cdm_count_pill", 173u64), Style.new().height(Dim.Px(16.0f)).padding(Insets{left:5.0f,top:0.0f,right:5.0f,bottom:0.0f}).align_items(Align.Center).justify(Justify.Center).background(ColorToken.SurfaceSunken).radius(Radius.SM))
    b.child(head, pill)
    var cnt = b.text(key_of("cdm_count_text", 174u64), count_s.to_view(), Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
    b.child(pill, cnt)

    var fill = b.row(key_of("cdm_content_head_fill", 175u64), Style.new().grow(1.0f))
    b.child(head, fill)

    var opts = vector<string_view>()
    opts.push("All"); opts.push("Active"); opts.push("Completed"); opts.push("Failed"); opts.push("Paused")
    var seg = segmented_control(b, key_of("cdm_head_filter", 176u64), SegmentedControlProps.make(opts.as_span(), app.filter as u32, CommandId.make(CMD_FILTER_BASE), false, "cdm_head_filter"))
    cdm_pad_segment(b, key_of("cdm_head_filter", 176u64), opts.size(), ControlSize.Sm)
    b.child(head, seg)
    var sopts = vector<string_view>()
    sopts.push("Newest"); sopts.push("State"); sopts.push("Progress")
    if(m.compact_head) {
        // Narrow: one compact button that cycles the sort mode, and the bulk
        // Clear finished action moves to the queue footer.
        var sort_label = sopts.at(app.sort_mode as size_t)
        var sort_btn = cdm_button(b, key_of("cdm_head_sort_compact", 177u64), ButtonProps.make(sort_label, CommandId.make(CMD_SORT_CYCLE), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_head_sort"))
        b.child(head, sort_btn)
    } else {
        var sseg = segmented_control(b, key_of("cdm_head_sort", 177u64), SegmentedControlProps.make(sopts.as_span(), app.sort_mode as u32, CommandId.make(CMD_SORT_BASE), false, "cdm_head_sort"))
        cdm_pad_segment(b, key_of("cdm_head_sort", 177u64), sopts.size(), ControlSize.Sm)
        b.child(head, sseg)
        var _clear = app.icon_action(b, head, key_of("cdm_head_clear", KEY_NS_STATIC + 23u64), CommandId.make(CMD_CLEAR_FINISHED), string_view::make("trash"), string_view::make("Clear finished"), string_view::make("cdm_clear_finished"), 28.0f)
    }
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
func thin_segment_bar(b : &mut ViewBuilder, parent : NodeId, key : Key, seg : &SegView, item_state : int, tid : string_view, bar_w : float) {
    var ratio = 0.0f
    if(seg.total > 0) { ratio = (seg.copied as float) / (seg.total as float) }
    if(ratio < 0.0f) { ratio = 0.0f }
    if(ratio > 1.0f) { ratio = 1.0f }
    var track = b.row(key, Style.new().width(Dim.Px(bar_w)).height(Dim.Px(4.0f)).background(ColorToken.SurfaceSunken).radius(Radius.Full))
    var tone = segment_progress_tone(seg, item_state)
    // Percent widths resolve against the flex container's available width,
    // not this tiny track, so the fill is sized in pixels from the known width.
    var fill = b.row(key_of("seg_fill", key.id()), Style.new().width(Dim.Px(bar_w * ratio)).height(Dim.Fill()).background(segment_color(tone)).radius(Radius.Full))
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

// Progress cell: aggregate bar + percent, plus one slim bar per engine segment
// when the file was actually split (their test ids are part of the UI contract).
// The segment strip is always present (empty when hidden) so every row keeps
// the same height whether or not it has per-segment dots.
func (app : &CdmUi) progress_cell(b : &mut ViewBuilder, parent : NodeId, key : Key, slot : u32, st : int, down : i64, total : i64, segs : &vector<SegView>, tid : string_view, col_w : float, show_segments : bool) {
    var col = b.column(key, Style.new().width(Dim.Px(col_w)).height(Dim.Px(22.0f)).gap(Space.XXS))
    b.child(parent, col)
    if(tid.size() > 0u) { b.test_id(col, tid) }
    var prow = b.row(key_of("cdm_prog_row", key.id()), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(col, prow)
    var track = b.row(key_of("cdm_prog_track", key.id()), Style.new().width(Dim.Fill()).height(Dim.Px(4.0f)).background(ColorToken.SurfaceSunken).radius(Radius.Full))
    b.child(prow, track)
    var pct = pct_of(down, total)
    // Same reason as thin_segment_bar: an explicit pixel width is exact where
    // Percent would resolve against the enclosing row.
    var track_w = col_w - 30.0f - 8.0f
    if(track_w < 8.0f) { track_w = 8.0f }
    var fill = b.row(key_of("cdm_prog_fill", key.id()), Style.new().width(Dim.Px(track_w * (pct as float) / 100.0f)).height(Dim.Fill()).background(progress_token(st)).radius(Radius.Full))
    b.child(track, fill)
    var pct_s = string()
    pct_s.append_integer(pct as bigint)
    pct_s.append_view("%")
    var pst = micro_style(b, 12.0f, FontWeight.Regular, 0.0f, true)
    var pt = b.text(key_of("cdm_prog_pct", key.id()), pct_s.to_view(), pst.width(Dim.Px(30.0f)).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
    b.child(prow, pt)
    var srow = b.row(key_of("cdm_prog_segs", key.id()), Style.new().width(Dim.Fill()).height(Dim.Px(4.0f)).gap(Space.XXS))
    b.child(col, srow)
    if(show_segments && segs.size() > 1u) {
        var si : size_t = 0u
        var seg_n = segs.size() as float
        var seg_w = (col_w - (seg_n - 1.0f) * 2.0f) / seg_n
        if(seg_w < 2.0f) { seg_w = 2.0f }
        while(si < segs.size()) {
            var sg = segs.at_ref(si)
            var seg_tid = slot_test_id(string_view("cdm_row_seg_"), slot)
            seg_tid.append('_')
            seg_tid.append_uinteger(si as ubigint)
            thin_segment_bar(b, srow, key_of("cdm_row_seg", KEY_NS_SEGMENT + key.id() * 64u64 + (si as u64)), sg, st, seg_tid.to_view(), seg_w)
            si = si + 1u
        }
    }
}

// Two-line numeric cell (size, speed): a strong primary value over a muted
// sub-line, fixed width so the values line up down the table.
func (app : &CdmUi) stat_cell(b : &mut ViewBuilder, parent : NodeId, key : Key, kid : u64, width : float, main : string_view, sub : string_view, sub_tone : ColorToken) {
    var c = b.column(key, Style.new().width(Dim.Px(width)).gap(Space.XXS))
    b.child(parent, c)
    var mst = micro_style(b, 13.0f, FontWeight.Medium, 0.0f, true)
    var m = b.text(key_of("cdm_stat_main", kid), main, ellipsis(mst.width(Dim.Fill()).foreground(ColorToken.OnSurface)))
    b.child(c, m)
    if(sub.size() > 0u) {
        var sst = micro_style(b, 12.0f, FontWeight.Regular, 0.0f, true)
        var s = b.text(key_of("cdm_stat_sub", kid), sub, ellipsis(sst.width(Dim.Fill()).foreground(sub_tone)))
        b.child(c, s)
    }
}

func (app : &CdmUi) row_action(b : &mut ViewBuilder, parent : NodeId, slot : u32, action : u32, icon_name : string_view, label : string_view) : NodeId {
    var tid = slot_test_id(string_view("cdm_act_"), slot)
    tid.append('_')
    tid.append_uinteger(action as ubigint)
    return app.icon_action(b, parent, key_of("cdm_row_act", KEY_NS_ACTION + (slot as u64) * (ACTION_STRIDE as u64) + (action as u64)), CommandId.make(item_command(slot, action)), icon_name, label, tid.to_view(), UI_ICON_BTN)
}

func (app : &CdmUi) row_menu(b : &mut ViewBuilder, root : NodeId, parent : NodeId, sk : u64, slot : u32, st : int) : NodeId {
    var menu_btn_tid = slot_test_id(string_view("cdm_menu_btn_"), slot)
    var menu_btn = app.icon_action(b, parent, key_of("cdm_row_menu_btn", KEY_NS_MENU_BTN + sk), CommandId.make(item_command(slot, ACT_MENU)), string_view::make("more-horizontal"), string_view::make("More"), menu_btn_tid.to_view(), UI_ICON_BTN)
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
        // child of the row it is painted inside the queue scroll clip and its
        // lower entries are cut off. The anchor keeps it next to the ⋮.
        b.child(root, menu_node)
    }
    return menu_btn
}

func (app : &CdmUi) row_view(b : &mut ViewBuilder, root : NodeId, parent : NodeId, it : *mut DownloadItem, slot : u32) {
    var st = unsafe(it.state)
    var sk = slot as u64
    var vw = b.frame_data.viewport.size.width
    var m = queue_metrics(vw)
    var row = b.row(key_of("cdm_row", sk), Style.new().width(Dim.Fill()).height(Dim.Px(UI_QUEUE_ROW_HEIGHT)).padding(Insets{left:12.0f,top:0.0f,right:8.0f,bottom:0.0f}).gap(m.gap).align_items(Align.Center).background(ColorToken.SurfaceRaised).clip(true))
    b.child(parent, row)
    soft_state(b, row, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken))

    // File-type tile.
    var tile = b.row(key_of("cdm_row_tile", sk), Style.new().width(Dim.Px(UI_TILE_SIZE)).height(Dim.Px(UI_TILE_SIZE)).align_items(Align.Center).justify(Justify.Center).background(ColorToken.SurfaceSunken).radius(Radius.MD))
    b.child(row, tile)
    var cat = unsafe(it.category)
    var ti = icon(b, key_of("cdm_row_tile_icon", sk), IconProps.make(cdm_icon(category_icon(cat)), "File", Space.SM, ColorToken.OnSurfaceMuted))
    b.child(tile, ti)

    // Name + meta.
    var name_w = queue_name_width(vw)
    var name_col = b.column(key_of("cdm_row_name_col", sk), Style.new().width(Dim.Px(name_w)).gap(Space.XXS).clip(true))
    b.child(row, name_col)
    var dn = unsafe(it.display_filename())
    var name = b.text(key_of("cdm_row_name", sk), dn.to_view(), ellipsis(Style.new().width(Dim.Px(name_w)).text(TextRole.Label).foreground(ColorToken.OnSurface)))
    b.child(name_col, name)
    var segs = parse_segments_json(unsafe(it.segments_json.to_view()))
    var meta = string()
    var url_v = unsafe(it.url.to_view())
    var host = host_of(url_v)
    meta.append_view(&host)
    var catname = string()
    if(name_w >= 220.0f) { catname = format_category(cat) } else { catname.append_view(short_category(cat)) }
    meta.append_view(" · ")
    meta.append_string(&catname)
    var err_text = unsafe(it.error.copy())
    if(err_text.size() > 0u) {
        meta.append_view(" · ")
        meta.append_string(&err_text)
    } else if(segs.size() > 1u && (st == STATE_DOWNLOADING || st == STATE_QUEUED) && name_w >= 200.0f) {
        // Connection count is the least useful part of the line: drop it first
        // when the NAME column is narrow so the category survives.
        meta.append_view(" · ")
        meta.append_uinteger(segs.size() as ubigint)
        meta.append_view(" connections")
    }
    var meta_node = b.text(key_of("cdm_row_meta", sk), meta.to_view(), ellipsis(Style.new().width(Dim.Px(name_w)).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted)))
    b.child(name_col, meta_node)

    // Status.
    var status_col = b.row(key_of("cdm_row_status_col", sk), Style.new().width(Dim.Px(m.status)).align_items(Align.Center).clip(true))
    b.child(row, status_col)
    var badge_tid = slot_test_id(string_view("cdm_row_badge_"), slot)
    app.state_pill(b, status_col, key_of("cdm_row_badge", sk), st, badge_tid.to_view(), m.status)

    // Size.
    var total = unsafe(it.total_bytes)
    var down = unsafe(it.downloaded_bytes)
    var size_main = format_bytes(down)
    if(st == STATE_DONE && total > 0) { size_main = format_bytes(total) }
    var size_sub = string()
    if(total > 0) {
        size_sub.append_view("of ")
        var tb = format_bytes(total)
        size_sub.append_string(&tb)
    } else {
        size_sub.append_view("unknown")
    }
    app.stat_cell(b, row, key_of("cdm_row_size", sk), sk * 2u64, m.size, size_main.to_view(), size_sub.to_view(), ColorToken.OnSurfaceMuted)

    // Speed + ETA.
    var speed = unsafe(it.speed_bytes_per_sec)
    var spd_main = string()
    if(st == STATE_DONE) { spd_main = string::make("—") }
    else if(speed > 0) { spd_main = format_speed(speed) }
    else { spd_main = string::make("0 B/s") }
    var spd_sub = string()
    if(total > down && speed > 0) {
        var eta = format_eta(total - down, speed)
        if(eta.size() > 0u) { spd_sub.append_view("ETA "); spd_sub.append_string(&eta) }
    }
    if(spd_sub.size() == 0u) {
        if(st == STATE_DONE) { spd_sub = string::make("complete") }
        else if(st == STATE_PAUSED) { spd_sub = string::make("paused") }
        else if(st == STATE_FAILED || st == STATE_CANCELLED) {
            spd_sub.append_integer(unsafe(it.retry_count) as bigint)
            spd_sub.append_view(" attempts")
        } else if(st == STATE_QUEUED) { spd_sub = string::make("waiting") }
        else { spd_sub = string::make("starting") }
    }
    app.stat_cell(b, row, key_of("cdm_row_speed", sk), sk * 2u64 + 1u64, m.speed, spd_main.to_view(), spd_sub.to_view(), ColorToken.OnSurfaceMuted)

    // Progress.
    var prog_tid = slot_test_id(string_view("cdm_row_progress_"), slot)
    app.progress_cell(b, row, key_of("cdm_row_progress", sk), slot, st, down, total, &segs, prog_tid.to_view(), m.progress, m.show_segments)

    // Actions. Narrow windows keep only the contextual action plus the ⋮
    // menu (cancel/folder/remove/edit all live in that menu), so the row
    // never runs past the card's right edge.
    var acts = b.row(key_of("cdm_row_actions", sk), Style.new().width(Dim.Px(m.actions)).gap(Space.XXS).align_items(Align.Center).justify(Justify.End))
    b.child(row, acts)
    if(st == STATE_DOWNLOADING || st == STATE_QUEUED) {
        var _0 = app.row_action(b, acts, slot, ACT_PAUSE, string_view::make("pause"), string_view::make("Pause"))
        if(!m.compact_actions) { var _2 = app.row_action(b, acts, slot, ACT_CANCEL, string_view::make("x"), string_view::make("Cancel")) } else { }
    } else if(st == STATE_PAUSED) {
        var _1 = app.row_action(b, acts, slot, ACT_RESUME, string_view::make("play"), string_view::make("Resume"))
        if(!m.compact_actions) { var _2 = app.row_action(b, acts, slot, ACT_CANCEL, string_view::make("x"), string_view::make("Cancel")) } else { }
    } else if(st == STATE_FAILED || st == STATE_CANCELLED) {
        var _3 = app.row_action(b, acts, slot, ACT_RETRY, string_view::make("download"), string_view::make("Retry"))
        if(!m.compact_actions) { var _7 = app.row_action(b, acts, slot, ACT_RESTART, string_view::make("upload"), string_view::make("Restart")) } else { }
    } else if(st == STATE_DONE) {
        var _5 = app.row_action(b, acts, slot, ACT_OPEN, string_view::make("file"), string_view::make("Open"))
    }
    if(!m.compact_actions) {
        var _6 = app.row_action(b, acts, slot, ACT_FOLDER, string_view::make("folder"), string_view::make("Show in folder"))
        var _4 = app.row_action(b, acts, slot, ACT_REMOVE, string_view::make("trash"), string_view::make("Remove"))
    }
    var _m = app.row_menu(b, root, acts, sk, slot, st)
}

// Empty queue: a quiet centered block inside the same raised card the table
// uses, with one primary action and a supported-protocol hint.
func (app : &CdmUi) empty_queue_view(b : &mut ViewBuilder, parent : NodeId) {
    var wrap = b.column(key_of("cdm_empty_wrap", 178u64), Style.new().width(Dim.Fill()).height(Dim.Fill()).padding(Insets{left:16.0f,top:0.0f,right:16.0f,bottom:8.0f}))
    b.child(parent, wrap)
    var card = b.column(key_of("cdm_empty", 107u64), Style.new().width(Dim.Fill()).height(Dim.Fill()).justify(Justify.Center).padding_all(Space.LG).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}).radius(Radius.LG))
    b.test_id(card, "cdm_empty")
    b.child(wrap, card)
    // align_items(Center) does not center intrinsic children in this layout, so
    // the block is centered by a full-width row's main-axis justify instead.
    var center_row = b.row(key_of("cdm_empty_center", 203u64), Style.new().width(Dim.Fill()).justify(Justify.Center).align_items(Align.Center))
    b.child(card, center_row)
    // A definite (bounded) width is what makes wrapping honest: with an
    // intrinsic-width block the body text is measured at exactly its own width
    // and a sub-pixel rounding difference at a fractional device scale makes
    // the rasterizer wrap it into a second line the layout never reserved
    // space for -- the button then paints over that line. A real pixel width
    // gives the text slack and every wrapped line is measured. (A Fill width
    // with max_width does not work: Fill is arranged at the parent's full
    // width and the max clamp only applies to intrinsic sizing.)
    var vw = b.frame_data.viewport.size.width
    var side_w = sidebar_width(vw)
    var block_w = vw - side_w - 1.0f - 32.0f - 40.0f
    if(block_w > 420.0f) { block_w = 420.0f }
    if(block_w < 120.0f) { block_w = 120.0f }
    var block = b.column(key_of("cdm_empty_block", 204u64), Style.new().width(Dim.Px(block_w)).gap(Space.SM))
    b.child(center_row, block)
    var tile = b.row(key_of("cdm_empty_tile", 197u64), Style.new().width(Dim.Px(40.0f)).height(Dim.Px(40.0f)).align_items(Align.Center).justify(Justify.Center).background(ColorToken.Selection).radius(Radius.MD))
    b.child(block, tile)
    var ic = icon(b, key_of("cdm_empty_icon", 198u64), IconProps.make(cdm_icon(string_view::make("download")), "Downloads", Space.LG, ColorToken.Primary))
    b.child(tile, ic)
    // Copy follows the active facet: an empty category is not an empty queue.
    var title_s = string::make("No downloads yet")
    var body_s = string::make("Add a download or drop a link to get started.")
    if(app.category_filter >= 0) {
        var cn = format_category(app.category_filter)
        title_s = string::make("No ")
        title_s.append_string(&cn)
        title_s.append_view(" downloads yet")
        body_s = string::make("Downloads in this category will appear here.")
    } else if(app.filter != 0u8) {
        title_s = string::make("No ")
        title_s.append_view(state_title_word(app.filter))
        title_s.append_view(" downloads")
        body_s = string::make("Nothing matches this filter right now.")
    }
    var title = b.text(key_of("cdm_empty_title", 199u64), title_s.to_view(), Style.new().width(Dim.Fill()).text(TextRole.H4).foreground(ColorToken.OnSurface).wrap(WrapMode.Wrap).max_lines(2u16).text_overflow(TextOverflow.Ellipsis))
    b.child(block, title)
    var body = b.text(key_of("cdm_empty_body", 200u64), body_s.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap).max_lines(2u16).text_overflow(TextOverflow.Ellipsis))
    b.child(block, body)
    var add = cdm_button(b, key_of("cdm_empty_add", 201u64), ButtonProps.make("Add download", CommandId.make(CMD_ADD_OPEN), ButtonVariant.Primary, ControlSize.Sm, 0u32, false, false, "cdm_empty_add"))
    b.child(block, add)
    var hint = b.text(key_of("cdm_empty_hint", 202u64), "HTTP · HTTPS · FTP · YouTube", Style.new().text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).max_lines(1u16))
    b.child(block, hint)
}

// Height available to the queue scroll: the window minus the header, content
// head, status bar, table head, footer and the card's padding/border. Used only
// to size the windowed row range (overscan absorbs any error).
func queue_viewport_h(b : &ViewBuilder) : float {
    var vh = b.frame_data.viewport.size.height
    var h = vh - UI_HEADER_HEIGHT - UI_CONTENT_HEAD_HEIGHT - UI_STATUS_HEIGHT - UI_TABLE_HEAD_HEIGHT - 1.0f - 32.0f - 8.0f - 2.0f
    if(h < 40.0f) { h = 40.0f }
    return h
}

// Rows are a fixed height (row + separator), so the visible window is pure
// arithmetic. Playlist cards are variable height, so their presence disables
// windowing for that frame rather than desynchronising the scroll extent.
func queue_can_window(live : &vector<DownloadItem>, order : &vector<u32>) : bool {
    var i : size_t = 0u
    while(i < order.size()) {
        var it = live.get_ptr(order.at(i) as size_t)
        if(unsafe(it.card_type) == ITEM_TYPE_PLAYLIST) { return false }
        i = i + 1u
    }
    return true
}

func (app : &CdmUi) queue_view(b : &mut ViewBuilder, root : NodeId, parent : NodeId, live : &vector<DownloadItem>, order : &vector<u32>) {
    if(order.size() == 0u) {
        app.empty_queue_view(b, parent)
        return
    }
    var wrap = b.column(key_of("cdm_queue_wrap", 179u64), Style.new().width(Dim.Fill()).height(Dim.Fill()).padding(Insets{left:16.0f,top:0.0f,right:16.0f,bottom:8.0f}))
    b.child(parent, wrap)
    // No elevation on this card: it covers the whole queue surface and its
    // shadow was re-rasterized on every scroll frame -- measured at 2x it was
    // ~85% of the frame's paint time (paint fell from ~0.6-1.0 s to
    // ~65-150 ms without it). The 1 px border separates it from the page.
    var card = b.column(key_of("cdm_queue_card", 180u64), Style.new().width(Dim.Fill()).height(Dim.Fill()).background(ColorToken.SurfaceRaised).border(Border{width:1.0f,color:ColorToken.Border}).radius(Radius.LG).clip(true))
    b.test_id(card, "cdm_queue_card")
    b.child(wrap, card)

    // Column header.
    var vw = b.frame_data.viewport.size.width
    var m = queue_metrics(vw)
    var cols = b.row(key_of("cdm_table_head", 181u64), Style.new().width(Dim.Fill()).height(Dim.Px(UI_TABLE_HEAD_HEIGHT)).padding(Insets{left:12.0f,top:0.0f,right:8.0f,bottom:0.0f}).gap(m.gap).align_items(Align.Center).background(ColorToken.SurfaceSunken))
    b.child(card, cols)
    var th_line = b.row(key_of("cdm_table_head_line", 210u64), Style.new().width(Dim.Fill()).height(Dim.Px(1.0f)).background(ColorToken.Border))
    b.child(card, th_line)
    var c0 = b.row(key_of("cdm_th_tile", 182u64), Style.new().width(Dim.Px(UI_TILE_SIZE)))
    b.child(cols, c0)
    micro_label(b, cols, key_of("cdm_th_name", 183u64), "NAME", Dim.Px(queue_name_width(vw)))
    micro_label(b, cols, key_of("cdm_th_status", 184u64), "STATUS", Dim.Px(m.status))
    micro_label(b, cols, key_of("cdm_th_size", 185u64), "SIZE", Dim.Px(m.size))
    micro_label(b, cols, key_of("cdm_th_speed", 186u64), "SPEED", Dim.Px(m.speed))
    var progress_label : string_view = "PROGRESS"
    if(m.progress < 92.0f) { progress_label = "PROG" }
    micro_label(b, cols, key_of("cdm_th_progress", 187u64), progress_label, Dim.Px(m.progress))
    micro_label(b, cols, key_of("cdm_th_actions", 188u64), "", Dim.Px(m.actions))

    var scroll = b.scroll(key_of("cdm_queue_scroll", 108u64), Style.new().width(Dim.Fill()).height(Dim.Fill()), Axis.Vertical)
    b.test_id(scroll, "cdm_queue_scroll")
    b.child(card, scroll)
    var list = b.column(key_of("cdm_queue_list", 109u64), Style.new().width(Dim.Fill()))
    b.child(scroll, list)
    var row_h = UI_QUEUE_ROW_HEIGHT + 1.0f
    var first : size_t = 0u
    var last : size_t = order.size()
    if(order.size() > 12u && queue_can_window(live, order)) {
        var off = app.queue_offset
        if(off < 0.0f) { off = 0.0f }
        var f = (off / row_h) as u32
        if(f > 2u32) { f = f - 2u32 } else { f = 0u32 }
        var l = ((off + queue_viewport_h(b)) / row_h) as u32 + 3u32
        if(l > order.size() as u32) { l = order.size() as u32 }
        if(f > l) { f = l }
        first = f as size_t
        last = l as size_t
    }
    if(first > 0u) {
        var top = b.row(key_of("cdm_queue_window_top", 205u64), Style.new().width(Dim.Fill()).height(Dim.Px((first as float) * row_h)))
        b.child(list, top)
    }
    var i : size_t = first
    while(i < last) {
        var idx = order.at(i)
        var it = live.get_ptr(idx as size_t)
        var slot = unsafe { app.slot_for(&it.id) }
        // A row without a slot is a brand-new item the model has not polled
        // yet; skipping it for one frame is safer than a colliding key.
        if(slot != NO_SLOT) {
            if(unsafe(it.card_type) == ITEM_TYPE_PLAYLIST) { app.playlist_row_view(b, root, list, it, slot) }
            else { app.row_view(b, root, list, it, slot) }
            var sep = b.row(key_of("cdm_row_sep", slot as u64), Style.new().width(Dim.Fill()).height(Dim.Px(1.0f)).background(ColorToken.Border))
            b.child(list, sep)
        }
        i = i + 1u
    }
    if(last < order.size()) {
        var bottom = b.row(key_of("cdm_queue_window_bottom", 206u64), Style.new().width(Dim.Fill()).height(Dim.Px(((order.size() - last) as float) * row_h)))
        b.child(list, bottom)
    }
    // Breathing room at the end of the list so the last row can scroll fully
    // above the footer instead of being half-hidden under it.
    // The footer is a later sibling, so the scroll viewport extends underneath
    // it; the pad must cover the footer height (32) plus breathing room.
    var end_pad = b.row(key_of("cdm_queue_end_pad", 207u64), Style.new().width(Dim.Fill()).height(Dim.Px(44.0f)))
    b.child(list, end_pad)

    // Footer summary.
    var queued = 0u32
    var done = 0u32
    var j : size_t = 0u
    while(j < order.size()) {
        var oi = order.at(j)
        var oit = live.get_ptr(oi as size_t)
        var ost = unsafe(oit.state)
        if(ost == STATE_QUEUED) { queued = queued + 1u32 }
        if(ost == STATE_DONE) { done = done + 1u32 }
        j = j + 1u
    }
    var foot = b.row(key_of("cdm_queue_foot", 189u64), Style.new().width(Dim.Fill()).height(Dim.Px(32.0f)).padding(Insets{left:12.0f,top:0.0f,right:8.0f,bottom:0.0f}).gap(Space.SM).align_items(Align.Center).background(ColorToken.SurfaceRaised))
    b.child(card, foot)
    var fsum = string()
    fsum.append_uinteger(order.size() as ubigint)
    fsum.append_view(" downloads · ")
    fsum.append_uinteger(queued as ubigint)
    fsum.append_view(" queued · ")
    fsum.append_uinteger(done as ubigint)
    fsum.append_view(" completed")
    var ft = b.text(key_of("cdm_queue_foot_text", 190u64), fsum.to_view(), ellipsis(Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted)))
    b.child(foot, ft)
    var show_all = cdm_button(b, key_of("cdm_queue_show_all", 191u64), ButtonProps.make("Show all", CommandId.make(CMD_RESET_FILTERS), ButtonVariant.Ghost, ControlSize.Sm, 0u32, false, false, "cdm_queue_show_all"))
    b.child(foot, show_all)
    // Narrow windows move the bulk Clear finished action here: the content head
    // has no room for it next to the compact sort control.
    if(m.compact_head) {
        var _clear = app.icon_action(b, foot, key_of("cdm_head_clear", KEY_NS_STATIC + 23u64), CommandId.make(CMD_CLEAR_FINISHED), string_view::make("trash"), string_view::make("Clear finished"), string_view::make("cdm_clear_finished"), 28.0f)
    }
}

// ---- status bar ----------------------------------------------------------
func status_sep(b : &mut ViewBuilder, parent : NodeId, id : u64) {
    var s = b.row(key_of("cdm_status_sep", id), Style.new().width(Dim.Px(1.0f)).height(Dim.Px(12.0f)).background(ColorToken.Border))
    b.child(parent, s)
}

func status_text(b : &mut ViewBuilder, parent : NodeId, id : u64, text : string_view, tone : ColorToken) {
    var t = b.text(key_of("cdm_status_text", id), text, Style.new().text(TextRole.Caption).foreground(tone).max_lines(1u16))
    b.child(parent, t)
}

func (app : &CdmUi) status_view(b : &mut ViewBuilder, parent : NodeId, items : &vector<DownloadItem>) {
    var active = 0u32
    var failed = 0u32
    var done = 0u32
    var speed : i64 = 0
    var i : size_t = 0u
    while(i < items.size()) {
        var it = items.get_ptr(i)
        var st = unsafe(it.state)
        if(st == STATE_DOWNLOADING) { active = active + 1u32; speed = speed + unsafe(it.speed_bytes_per_sec) }
        if(st == STATE_QUEUED) { active = active + 1u32 }
        if(st == STATE_DONE) { done = done + 1u32 }
        if(st == STATE_FAILED || st == STATE_CANCELLED) { failed = failed + 1u32 }
        i = i + 1u
    }
    var wrap = b.column(key_of("cdm_status_wrap", 192u64), Style.new().width(Dim.Fill()).height(Dim.Px(UI_STATUS_HEIGHT)))
    b.child(parent, wrap)
    var line = b.row(key_of("cdm_status_line", 193u64), Style.new().width(Dim.Fill()).height(Dim.Px(1.0f)).background(ColorToken.Border))
    b.child(wrap, line)
    var bar = b.row(key_of("cdm_statusbar", 110u64), Style.new().width(Dim.Fill()).height(Dim.Fill()).padding(Insets{left:12.0f,top:0.0f,right:8.0f,bottom:0.0f}).gap(Space.SM).align_items(Align.Center).background(ColorToken.SurfaceRaised))
    b.test_id(bar, "cdm_statusbar")
    b.semantics(bar, kit_sem(Role.Status, "Status bar"))
    b.child(wrap, bar)

    var live_tone = ColorToken.BorderStrong
    if(active > 0u32) { live_tone = ColorToken.Success }
    var live = b.row(key_of("cdm_status_live", 194u64), Style.new().width(Dim.Px(6.0f)).height(Dim.Px(6.0f)).radius(Radius.Full).background(live_tone))
    b.child(bar, live)
    var s_active = string(); s_active.append_uinteger(active as ubigint); s_active.append_view(" active")
    status_text(b, bar, 1u64, s_active.to_view(), ColorToken.OnSurfaceMuted)
    status_sep(b, bar, 2u64)
    var s_total = string(); s_total.append_uinteger(items.size() as ubigint); s_total.append_view(" downloads")
    status_text(b, bar, 3u64, s_total.to_view(), ColorToken.OnSurfaceMuted)
    status_sep(b, bar, 4u64)
    var s_failed = string(); s_failed.append_uinteger(failed as ubigint); s_failed.append_view(" failed")
    status_text(b, bar, 5u64, s_failed.to_view(), ColorToken.Danger)
    var total : u64 = 0u64
    var avail : u64 = 0u64
    if(disk_space_for(app.settings.download_dir.to_view(), &mut total, &mut avail)) {
        status_sep(b, bar, 6u64)
        var fb = format_bytes(avail as i64)
        var sfree = string(); sfree.append_string(&fb); sfree.append_view(" free")
        status_text(b, bar, 7u64, sfree.to_view(), ColorToken.OnSurfaceMuted)
    }

    var spacer_row = b.row(key_of("cdm_status_spacer", 195u64), Style.new().grow(1.0f))
    b.child(bar, spacer_row)
    var s_speed = string()
    if(speed > 0) { var sp = format_speed(speed); s_speed.append_string(&sp) }
    else if(active > 0u32) { s_speed.append_view("0 B/s") }
    else { s_speed.append_view("Idle") }
    status_text(b, bar, 8u64, s_speed.to_view(), ColorToken.OnSurface)
    status_sep(b, bar, 9u64)
    var sched_text : string_view = "Scheduler off"
    if(app.settings.download_scheduler_enabled) { sched_text = "Scheduler on" }
    status_text(b, bar, 10u64, sched_text, ColorToken.OnSurfaceMuted)
}

// ---- reusable field ------------------------------------------------------
func (app : &CdmUi) field_node(b : &mut ViewBuilder, parent : NodeId, k : Key, label : string_view, value : string_view, hint : string_view, test_id : string_view) : NodeId {
    var p = TextInputProps.make(label, value, CommandId.make(0u32), CommandId.make(0u32), CommandId.make(0u32), hint, "", "", "", "", 0u32, false, false, false, false, false, false, false, test_id)
    var fh = form_field(b, k, FormFieldProps.make(p, false, false, false, 3u32, test_id))
    b.child(parent, fh.root)
    return fh.root
}

func (app : &CdmUi) field_view(b : &mut ViewBuilder, parent : NodeId, k : Key, label : string_view, value : string_view, hint : string_view, test_id : string_view) {
    var _ = app.field_node(b, parent, k, label, value, hint, test_id)
    cdm_pad_field(b, k, ControlSize.Sm)
}

// Field plus a native "Browse…" button. Only used on Linux: the GTK chooser is
// the ui_native shell integration and has no headless equivalent.
func (app : &CdmUi) field_browse_view(b : &mut ViewBuilder, parent : NodeId, k : Key, label : string_view, value : string_view, hint : string_view, test_id : string_view, browse_cmd : u32) {
    // Align.End keeps the button's bottom edge on the input's bottom edge: the
    // text field is 38 px while a ControlSize.Md button is taller, so centering
    // the row visibly misaligns the two.
    var row = b.row(key_of("cdm_field_browse_row", (k.id() << 1u64) | 1u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.End))
    b.child(parent, row)
    app.field_view(b, row, k, label, value, hint, test_id)
    var browse_tid = string()
    browse_tid.append_view(&test_id)
    browse_tid.append_view("_browse")
    var btn = cdm_button(b, key_of("cdm_browse_btn", (k.id() << 1u64) | 2u64), ButtonProps.make("Browse…", CommandId.make(browse_cmd), ButtonVariant.Secondary, ControlSize.Sm, 0u32, false, false, browse_tid.to_view()))
    b.child(row, btn)
}

// ---- shared dialog chrome ------------------------------------------------
// The kit Dialog hard-codes its own metrics (20 px title, sunken body, a text
// "Close"). The Ledger language wants a quieter, denser panel: a 16 px title,
// a one-line muted subtitle, a borderless scroll body and a right-aligned
// footer. This local shell keeps the kit's overlay, focus trap and Dialog
// semantics but owns the chrome, so every cdm dialog looks identical.
public struct CdmDialogHandle {
    var root : NodeId
    var panel : NodeId
    var body : NodeId
    var actions : NodeId
}

func cdm_dialog(b : &mut ViewBuilder, key : Key, title : string_view, description : string_view,
                actions : &[DialogAction], close_cmd : CommandId, width : float,
                body_height : float, danger : bool, role : Role, test_id : string_view) : CdmDialogHandle {
    var ov = b.overlay(key, OverlayLayer.Dialog, Option.None<NodeId>())
    b.style(ov, Style.new().width(Dim.Fill()).height(Dim.Fill()).background(ColorToken.Scrim).padding_all(Space.LG).align_items(Align.Center).justify(Justify.Center))
    b.overlay_options(ov, OverlayPlacement.AnchorStart, 0.0f, false, false, true)

    var edge = ColorToken.BorderStrong
    if(danger) { edge = ColorToken.Danger }
    var panel = b.column(key_of("cdm_dlg_panel", key.id()), Style.new().width(Dim.Px(width)).max_width(width).align_self(Align.Center).background(ColorToken.SurfaceOverlay).border(Border{width:1.0f,color:edge}).radius(Radius.LG).shadow(Elevation.Medium).padding_all(Space.LG).gap(Space.SM))
    b.child(ov, panel)

    var head = b.row(key_of("cdm_dlg_head", key.id()), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Start).justify(Justify.SpaceBetween))
    b.child(panel, head)
    var titles = b.column(key_of("cdm_dlg_titles", key.id()), Style.new().grow(1.0f).gap(Space.XXS))
    b.child(head, titles)
    var tn = b.text(key_of("cdm_dlg_title", key.id()), title, ellipsis(Style.new().width(Dim.Fill()).text(TextRole.H4).weight(FontWeight.Semibold).foreground(ColorToken.OnSurface)))
    b.child(titles, tn)
    if(description.size() > 0u) {
        var dn = b.text(key_of("cdm_dlg_desc", key.id()), description, Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap).max_lines(3u16).text_overflow(TextOverflow.Ellipsis))
        b.child(titles, dn)
    }
    if(close_cmd.is_valid()) {
        var x = b.row(key_of("cdm_dlg_close", key.id()), Style.new().width(Dim.Px(24.0f)).height(Dim.Px(24.0f)).align_items(Align.Center).justify(Justify.Center).radius(Radius.MD))
        b.child(head, x)
        var xi = icon(b, key_of("cdm_dlg_close_icon", key.id()), IconProps.make(cdm_icon(string_view::make("x")), "Close", Space.SM, ColorToken.OnSurfaceMuted))
        b.child(x, xi)
        b.focusable(x, 0i32)
        b.command(x, close_cmd)
        b.state_style(x, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken))
        b.semantics(x, control_sem(Role.Button, "Close", false, false, false))
    }

    var body = zeroed<NodeId>()
    if(body_height > 0.0f) {
        // The scroll body owns its own quiet overlay scrollbar (painted by the
        // ui library from layout geometry), so no separate chevron affordance
        // is needed here.
        body = b.scroll(key_of("cdm_dlg_body", key.id()), Style.new().width(Dim.Fill()).height(Dim.Px(body_height)), Axis.Vertical)
        b.child(panel, body)
    }

    var actions_row = b.row(key_of("cdm_dlg_actions", key.id()), Style.new().width(Dim.Fill()).height(Dim.Px(30.0f)).gap(Space.SM).align_items(Align.Center).justify(Justify.End))
    b.child(panel, actions_row)
    var i : size_t = 0u
    while(i < actions.size()) {
        var a = actions[i]
        var ab = cdm_button(b, key_of("cdm_dlg_action", (key.id() << 8u64) | (i as u64)), ButtonProps.make(a.label, a.command, a.variant, ControlSize.Sm, 0u32, false, a.disabled, a.test_id))
        b.child(actions_row, ab)
        i = i + 1u
    }

    var sem = kit_sem(role, title)
    sem.description = description
    sem.states.modal = true
    b.semantics(panel, sem)
    if(test_id.size() > 0u) { b.test_id(ov, test_id) }
    return CdmDialogHandle{root:ov, panel:panel, body:body, actions:actions_row}
}

// A quiet grouped section: a semibold label, an optional one-line description
// and the controls stacked underneath. The kit FormSection uses a 16 px H4,
// which would compete with the dialog title; this keeps sections subordinate.
func dlg_section(b : &mut ViewBuilder, parent : NodeId, key : Key, title : string_view, desc : string_view, tid : string_view) : NodeId {
    var sec = b.column(key, Style.new().width(Dim.Fill()).gap(Space.SM))
    b.child(parent, sec)
    var titles = b.column(key_of("cdm_sec_titles", key.id()), Style.new().width(Dim.Fill()).gap(Space.XXS))
    b.child(sec, titles)
    var tn = b.text(key_of("cdm_sec_title", key.id()), title, Style.new().width(Dim.Fill()).text(TextRole.Label).weight(FontWeight.Semibold).foreground(ColorToken.OnSurface))
    b.child(titles, tn)
    if(desc.size() > 0u) {
        var dn = b.text(key_of("cdm_sec_desc", key.id()), desc, Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted).wrap(WrapMode.Wrap))
        b.child(titles, dn)
    }
    var sem = kit_sem(Role.Group, title)
    sem.description = desc
    b.semantics(sec, sem)
    if(tid.size() > 0u) { b.test_id(sec, tid) }
    return sec
}

// Two fields side by side with definite half-width columns. Percent and Fr
// tracks resolve against an unbounded measure inside the dialog's vertical
// scroll, so the cell width is passed in from the dialog that owns it.
func (app : &CdmUi) field_pair(b : &mut ViewBuilder, parent : NodeId, cell_w : float,
                               k1 : Key, l1 : string_view, v1 : string_view, h1 : string_view, t1 : string_view,
                               k2 : Key, l2 : string_view, v2 : string_view, h2 : string_view, t2 : string_view) {
    var row = b.row(key_of("cdm_pair", k1.id()), Style.new().width(Dim.Fill()).gap(Space.MD).align_items(Align.Start))
    b.child(parent, row)
    var c1 = b.column(key_of("cdm_pair_a", k1.id()), Style.new().width(Dim.Px(cell_w)))
    b.child(row, c1)
    app.field_view(b, c1, k1, l1, v1, h1, t1)
    var c2 = b.column(key_of("cdm_pair_b", k2.id()), Style.new().width(Dim.Px(cell_w)))
    b.child(row, c2)
    app.field_view(b, c2, k2, l2, v2, h2, t2)
}

// Full-width switch row with the track pinned to the right edge. The kit
// Switch caps its label at 220 px, so the track floats mid-row in a 520 px
// dialog instead of lining up with the other controls.
func (app : &CdmUi) toggle_row(b : &mut ViewBuilder, parent : NodeId, key : Key, label : string_view, checked : bool, cmd : u32, tid : string_view) {
    var row = b.row(key, Style.new().width(Dim.Fill()).height(Dim.Px(30.0f)).gap(Space.SM).align_items(Align.Center).radius(Radius.MD))
    b.child(parent, row)
    var t = b.text(key_of("cdm_toggle_label", key.id()), label, ellipsis(Style.new().width(Dim.Fill()).text(TextRole.Label).foreground(ColorToken.OnSurface)))
    b.child(row, t)
    var track_bg = ColorToken.BorderStrong
    if(checked) { track_bg = ColorToken.Primary }
    var j = Justify.Start
    if(checked) { j = Justify.End }
    var track = b.row(key_of("cdm_toggle_track", key.id()), Style.new().width(Dim.Px(36.0f)).height(Dim.Px(20.0f)).padding(Insets{left:2.0f,top:2.0f,right:2.0f,bottom:2.0f}).align_items(Align.Center).justify(j).background(track_bg).radius(Radius.Full))
    b.child(row, track)
    var knob_bg = ColorToken.SurfaceRaised
    if(checked) { knob_bg = ColorToken.OnPrimary }
    var knob = b.row(key_of("cdm_toggle_knob", key.id()), Style.new().width(Dim.Px(16.0f)).height(Dim.Px(16.0f)).radius(Radius.Full).background(knob_bg))
    b.child(track, knob)
    b.focusable(row, 0i32)
    b.command(row, CommandId.make(cmd))
    b.state_style(row, WidgetState.Hover, Style.new().background(ColorToken.SurfaceSunken))
    b.semantics(row, control_sem(Role.Switch, label, false, checked, false))
    if(tid.size() > 0u) { b.test_id(row, tid) }
}

// Label on the left, segmented control on the right (the "two-column where
// width allows" row).
func (app : &CdmUi) segment_row(b : &mut ViewBuilder, parent : NodeId, key : Key, label : string_view, opts : &[string_view], selected : u32, base : u32, tid : string_view) {
    var row = b.row(key, Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(parent, row)
    var t = b.text(key_of("cdm_seg_label", key.id()), label, ellipsis(Style.new().width(Dim.Fill()).text(TextRole.Label).foreground(ColorToken.OnSurface)))
    b.child(row, t)
    var seg = segmented_control(b, key_of("cdm_seg", key.id()), SegmentedControlProps.make(opts, selected, CommandId.make(base), false, tid))
    cdm_pad_segment(b, key_of("cdm_seg", key.id()), opts.size(), ControlSize.Sm)
    b.child(row, seg)
}

func (app : &CdmUi) category_row(b : &mut ViewBuilder, parent : NodeId, id : u64, tid : string_view, selected : u8, base : u32) {
    var opts = vector<string_view>()
    opts.push("Other"); opts.push("Documents"); opts.push("Programs"); opts.push("Video"); opts.push("Music"); opts.push("Compressed")
    var row = b.row(key_of("cdm_cat_row", id), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(parent, row)
    var lbl = b.text(key_of("cdm_cat_label", id), "Category", Style.new().width(Dim.Px(72.0f)).text(TextRole.Label).foreground(ColorToken.OnSurface).max_lines(1u16))
    b.child(row, lbl)
    var seg = segmented_control(b, key_of("cdm_cat_seg", id), SegmentedControlProps.make(opts.as_span(), selected as u32, CommandId.make(base), false, tid))
    cdm_pad_segment(b, key_of("cdm_cat_seg", id), opts.size(), ControlSize.Sm)
    b.child(row, seg)
}

// Inline validation line: a danger dot + wrapped caption, never a full alert
// box. The test id stays on the row so the dialog contract is unchanged.
func inline_error(b : &mut ViewBuilder, parent : NodeId, key : Key, message : string_view, tid : string_view) {
    if(message.size() == 0u) { return }
    var row = b.row(key, Style.new().width(Dim.Fill()).gap(Space.XS).align_items(Align.Start))
    b.child(parent, row)
    var dot = b.row(key_of("cdm_err_dot", key.id()), Style.new().width(Dim.Px(5.0f)).height(Dim.Px(5.0f)).radius(Radius.Full).background(ColorToken.Danger))
    b.child(row, dot)
    var t = b.text(key_of("cdm_err_text", key.id()), message, Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.Danger).wrap(WrapMode.Wrap))
    b.child(row, t)
    if(tid.size() > 0u) { b.test_id(row, tid) }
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
    var bh = vh - 170.0f
    if(bh < 160.0f) { bh = 160.0f }
    if(bh > 480.0f) { bh = 480.0f }
    var d = cdm_dialog(b, key_of("cdm_add_dialog", 111u64), "Add download", "Queue a new download from a link.", acts.as_span(), CommandId.make(CMD_ADD_CANCEL), dw, bh, false, Role.Dialog, "cdm_add_dialog")
    b.child(root, d.root)
    var col = b.column(key_of("cdm_add_form", 112u64), Style.new().width(Dim.Fill()).padding(Insets{left:0.0f,top:0.0f,right:4.0f,bottom:12.0f}).gap(Space.SM))
    b.child(d.body, col)

    var link = dlg_section(b, col, key_of("cdm_add_sec_link", 4200u64), "Link", "HTTP, HTTPS, FTP and YouTube links are accepted.", "")
    app.field_view(b, link, k_add_url(), "URL", app.add_url.to_view(), "https://example.com/file.zip", "cdm_add_url")

    var dest = dlg_section(b, col, key_of("cdm_add_sec_dest", 4201u64), "Destination", "Leave a field empty to use the defaults.", "")
    app.field_view(b, dest, k_add_dir(), "Directory", app.add_dir.to_view(), "Defaults to the download folder", "cdm_add_dir")
    app.field_view(b, dest, k_add_name(), "Filename", app.add_filename.to_view(), "Derived from the URL", "cdm_add_name")

    var xfer = dlg_section(b, col, key_of("cdm_add_sec_xfer", 4202u64), "Transfer", "Overrides for this download only.", "")
    app.field_pair(b, xfer, UI_PAIR_W_ADD, k_add_priority(), "Priority", app.add_priority.to_view(), "0 = highest", "cdm_add_priority", k_add_segments(), "Segments", app.add_segments.to_view(), "0 = default", "cdm_add_segments")
    app.field_view(b, xfer, k_add_speed(), "Speed limit KB/s", app.add_speed.to_view(), "0 = unlimited", "cdm_add_speed")
    app.category_row(b, xfer, 4203u64, "cdm_add_category", app.add_category, CMD_ADD_CAT_BASE)

    inline_error(b, col, key_of("cdm_add_error_row", 4204u64), app.add_error.to_view(), "cdm_add_error")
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
    var bh = vh - 170.0f
    if(bh < 160.0f) { bh = 160.0f }
    if(bh > 380.0f) { bh = 380.0f }
    var d = cdm_dialog(b, key_of("cdm_edit_dialog", 130u64), "Edit download", "Only stopped items can be edited.", acts.as_span(), CommandId.make(CMD_EDIT_CANCEL), dw, bh, false, Role.Dialog, "cdm_edit_dialog")
    b.child(root, d.root)
    var col = b.column(key_of("cdm_edit_form", 131u64), Style.new().width(Dim.Fill()).padding(Insets{left:0.0f,top:0.0f,right:4.0f,bottom:12.0f}).gap(Space.SM))
    b.child(d.body, col)

    var dest = dlg_section(b, col, key_of("cdm_edit_sec_dest", 4300u64), "Destination", "Leave a field empty to keep the current value.", "")
    app.field_view(b, dest, k_edit_dir(), "Directory", app.edit_dir.to_view(), "Current folder", "cdm_edit_dir")
    app.field_view(b, dest, k_edit_name(), "Filename", app.edit_filename.to_view(), "Current name", "cdm_edit_name")

    var xfer = dlg_section(b, col, key_of("cdm_edit_sec_xfer", 4301u64), "Transfer", "Overrides for this download only.", "")
    app.field_pair(b, xfer, UI_PAIR_W_ADD, k_edit_priority(), "Priority", app.edit_priority.to_view(), "0 = highest", "cdm_edit_priority", k_edit_segments(), "Max segments", app.edit_segments.to_view(), "0 = keep current", "cdm_edit_segments")
    app.field_view(b, xfer, k_edit_speed(), "Speed limit KB/s", app.edit_speed.to_view(), "0 = unlimited", "cdm_edit_speed")
    app.category_row(b, xfer, 4302u64, "cdm_edit_category", app.edit_category, CMD_EDIT_CAT_BASE)

    inline_error(b, col, key_of("cdm_edit_error_row", 4303u64), app.edit_error.to_view(), "cdm_edit_error")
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
    var bh = vh - 190.0f
    if(bh < 140.0f) { bh = 140.0f }
    if(bh > 300.0f) { bh = 300.0f }
    var d = cdm_dialog(b, key_of("cdm_change_dialog", 140u64), "Change URL", "Point this download at a fresh link.", acts.as_span(), CommandId.make(CMD_CHANGE_CANCEL), dw, bh, false, Role.Dialog, "cdm_change_dialog")
    b.child(root, d.root)
    var col = b.column(key_of("cdm_change_form", 141u64), Style.new().width(Dim.Fill()).padding(Insets{left:0.0f,top:0.0f,right:4.0f,bottom:12.0f}).gap(Space.SM))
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
    var cur = dlg_section(b, col, key_of("cdm_change_sec_cur", 4400u64), "Current download", "Progress is kept when the new link resumes the same file.", "")
    var card = b.column(key_of("cdm_change_card", 4401u64), Style.new().width(Dim.Fill()).padding_all(Space.SM).gap(Space.XXS).background(ColorToken.SurfaceSunken).radius(Radius.MD))
    b.child(cur, card)
    var l1 = b.text(key_of("cdm_change_file", 142u64), info_file.to_view(), ellipsis(Style.new().width(Dim.Fill()).text(TextRole.BodyStrong).foreground(ColorToken.OnSurface)))
    b.child(card, l1)
    var l2 = b.text(key_of("cdm_change_downloaded", 143u64), info_down.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceMuted))
    b.child(card, l2)
    var l3 = b.text(key_of("cdm_change_current", 144u64), info_url.to_view(), Style.new().width(Dim.Fill()).text(TextRole.Caption).foreground(ColorToken.OnSurfaceFaint).wrap(WrapMode.Wrap))
    b.child(card, l3)

    var fresh = dlg_section(b, col, key_of("cdm_change_sec_new", 4402u64), "New link", "", "")
    app.field_view(b, fresh, k_change_url(), "URL", app.change_url_value.to_view(), "https://example.com/file.zip", "cdm_change_url")
    inline_error(b, col, key_of("cdm_change_error_row", 4403u64), app.change_error.to_view(), "cdm_change_error")
}

// ---- confirmation dialog -------------------------------------------------
func (app : &CdmUi) confirm_dialog_view(b : &mut ViewBuilder, root : NodeId) {
    var acts = vector<DialogAction>()
    var label : string_view = "Confirm"
    if(app.confirm_kind == CONFIRM_REMOVE) { label = "Remove" }
    else if(app.confirm_kind == CONFIRM_RESTART) { label = "Restart" }
    else if(app.confirm_kind == CONFIRM_REMOVE_FILE) { label = "Delete file" }
    else if(app.confirm_kind == CONFIRM_CLEAR_FINISHED) { label = "Clear" }
    acts.push(DialogAction.make("Cancel", CommandId.make(CMD_CONFIRM_CANCEL), ButtonVariant.Ghost, false, "cdm_confirm_cancel"))
    acts.push(DialogAction.make(label, CommandId.make(CMD_CONFIRM_OK), ButtonVariant.Danger, false, "cdm_confirm_ok"))
    var vw = b.frame_data.viewport.size.width
    var dw = 440.0f
    if(dw > vw - 32.0f) { dw = vw - 32.0f }
    var d = cdm_dialog(b, key_of("cdm_confirm_dialog", 146u64), app.confirm_title.to_view(), app.confirm_desc.to_view(), acts.as_span(), CommandId.make(CMD_CONFIRM_CANCEL), dw, 0.0f, true, Role.AlertDialog, "cdm_confirm_dialog")
    b.child(root, d.root)
}

// ---- settings dialog -----------------------------------------------------
func (app : &CdmUi) switch_view(b : &mut ViewBuilder, parent : NodeId, k : Key, label : string_view, cmd : u32, value : bool, tid : string_view) {
    app.toggle_row(b, parent, k, label, value, cmd, tid)
}

// Every CdmSettings field that makes sense in the GUI has a control here.
// Deliberately not exposed (CLI / config-only):
//   categories      -- the CLI --categories list; the GUI uses category folders
//   auto_start      -- launch behaviour owned by the CLI
//   quiet           -- CLI output verbosity
//   network_timeout -- legacy field the engine never reads (connect_timeout is
//                      the one the HTTP client uses)
func (app : &CdmUi) settings_general(b : &mut ViewBuilder, col : NodeId) {
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_general", 160u64), "General", "Queue, engine, storage and window defaults.", "cdm_settings_sec_general")
    comptime if(def.linux) {
        app.field_browse_view(b, sec, k_set_dir(), "Download folder", app.set_dir.to_view(), "~/Downloads/cdm", "cdm_set_dir", CMD_BROWSE_DIR)
    } else {
        app.field_view(b, sec, k_set_dir(), "Download folder", app.set_dir.to_view(), "~/Downloads/cdm", "cdm_set_dir")
    }
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_concurrent(), "Parallel downloads", app.set_concurrent.to_view(), "1-16", "cdm_set_concurrent", k_set_segments(), "Max segments", app.set_segments.to_view(), "1-16", "cdm_set_segments")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_min_segment(), "Min segment size bytes", app.set_min_segment.to_view(), "262144", "cdm_set_min_segment", k_set_speed(), "Global speed limit KB/s", app.set_speed.to_view(), "0 = unlimited", "cdm_set_speed")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_retries(), "Max retries", app.set_retries.to_view(), "-1 = infinite", "cdm_set_retries", k_set_retry_delay(), "Retry delay ms", app.set_retry_delay.to_view(), "e.g. 1000", "cdm_set_retry_delay")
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
    app.segment_row(b, sec, key_of("cdm_settings_dup_row", 119u64), "Duplicate names", dup_opts.as_span(), app.set_duplicate as u32, CMD_DUPLICATE_BASE, "cdm_settings_dup")

    app.switch_view(b, sec, key_of("cdm_settings_auto_resume", 122u64), "Auto-resume failed downloads", CMD_AUTO_RESUME, app.set_auto_resume, "cdm_settings_auto_resume")

    var theme_opts = vector<string_view>()
    theme_opts.push("Light"); theme_opts.push("Dark")
    var theme_idx : u32 = 0u32
    if(app.set_theme == 2u8) { theme_idx = 1u32 }
    app.segment_row(b, sec, key_of("cdm_settings_theme_row", 161u64), "Theme", theme_opts.as_span(), theme_idx, CMD_SET_THEME_BASE, "cdm_settings_theme")
}

func (app : &CdmUi) settings_categories(b : &mut ViewBuilder, col : NodeId) {
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_categories", 164u64), "Categories", "Sub-folder per category. Empty = built-in default.", "cdm_settings_sec_categories")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_cat_docs(), "Documents folder", app.set_cat_docs.to_view(), "Documents", "cdm_set_cat_docs", k_set_cat_programs(), "Programs folder", app.set_cat_programs.to_view(), "Programs", "cdm_set_cat_programs")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_cat_video(), "Video folder", app.set_cat_video.to_view(), "Video", "cdm_set_cat_video", k_set_cat_music(), "Music folder", app.set_cat_music.to_view(), "Music", "cdm_set_cat_music")
    app.field_view(b, sec, k_set_cat_compressed(), "Compressed folder", app.set_cat_compressed.to_view(), "Compressed", "cdm_set_cat_compressed")
}

func (app : &CdmUi) settings_network(b : &mut ViewBuilder, col : NodeId) {
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_network", 165u64), "Network", "HTTP client behaviour, headers and proxy.", "cdm_settings_sec_network")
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
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_limits", 167u64), "Limits", "Safety stops for size, disk space and speed.", "cdm_settings_sec_limits")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_max_size(), "Max download size bytes", app.set_max_size.to_view(), "0 = unlimited", "cdm_set_max_size", k_set_min_disk(), "Min disk space MB", app.set_min_disk.to_view(), "0 = unchecked", "cdm_set_min_disk")
    app.field_view(b, sec, k_set_per_limit(), "Per-download limit KB/s", app.set_per_limit.to_view(), "0 = unlimited", "cdm_set_per_limit")
}

func (app : &CdmUi) settings_files(b : &mut ViewBuilder, col : NodeId) {
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_files", 340u64), "Files", "Naming, verification and finished-file handling.", "cdm_settings_sec_files")
    app.field_view(b, sec, k_set_filename_template(), "Filename template", app.set_filename_template.to_view(), "{name}.{ext}", "cdm_set_filename_template")
    app.field_view(b, sec, k_set_checksum(), "Checksum", app.set_checksum.to_view(), "md5:... or sha256:...", "cdm_set_checksum")
    comptime if(def.linux) {
        app.field_browse_view(b, sec, k_set_move_completed(), "Move completed to", app.set_move_completed.to_view(), "Empty = keep in place", "cdm_set_move_completed", CMD_BROWSE_MOVE)
    } else {
        app.field_view(b, sec, k_set_move_completed(), "Move completed to", app.set_move_completed.to_view(), "Empty = keep in place", "cdm_set_move_completed")
    }
}

func (app : &CdmUi) settings_automation(b : &mut ViewBuilder, col : NodeId) {
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_automation", 341u64), "Automation", "Notifications, history, clipboard and the scheduler.", "cdm_settings_sec_automation")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 203u64), "Desktop notifications", CMD_SET_NOTIFICATIONS, app.set_notifications, "cdm_settings_notifications")
    app.field_view(b, sec, k_set_language(), "Language", app.set_language.to_view(), "Empty = system", "cdm_set_language")
    app.field_view(b, sec, k_set_max_history(), "Max history items", app.set_max_history.to_view(), "0 = unlimited", "cdm_set_max_history")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 204u64), "Monitor clipboard for URLs", CMD_SET_CLIPBOARD, app.set_clipboard, "cdm_settings_clipboard")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 205u64), "Enable download scheduler", CMD_SET_SCHEDULER, app.set_scheduler, "cdm_settings_scheduler")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_sched_start(), "Scheduler start HH:MM", app.set_sched_start.to_view(), "e.g. 01:00", "cdm_set_sched_start", k_set_sched_end(), "Scheduler end HH:MM", app.set_sched_end.to_view(), "e.g. 07:00", "cdm_set_sched_end")
}

func (app : &CdmUi) settings_post(b : &mut ViewBuilder, col : NodeId) {
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_post", 168u64), "Post-processing", "Runs after a download completes.", "cdm_settings_sec_post")
    app.field_view(b, sec, k_set_post_cmd(), "Post-download command", app.set_post_cmd.to_view(), "Empty = none", "cdm_set_post_cmd")
    app.field_view(b, sec, k_set_ff_vcodec(), "ffmpeg video codec", app.set_ff_vcodec.to_view(), "h264 / h265 / vp9 / av1", "cdm_set_ff_vcodec")
    app.field_view(b, sec, k_set_ff_acodec(), "ffmpeg audio codec", app.set_ff_acodec.to_view(), "aac / mp3 / opus", "cdm_set_ff_acodec")
    app.field_view(b, sec, k_set_ff_abitrate(), "ffmpeg audio bitrate", app.set_ff_abitrate.to_view(), "e.g. 192K", "cdm_set_ff_abitrate")
}

func (app : &CdmUi) settings_youtube(b : &mut ViewBuilder, col : NodeId) {
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_youtube", 169u64), "YouTube", "yt-dlp defaults.", "cdm_settings_sec_youtube")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_quality(), "Quality", app.set_yt_quality.to_view(), "best / 1080 / worst", "cdm_set_yt_quality", k_set_yt_format(), "Format", app.set_yt_format.to_view(), "video+audio", "cdm_set_yt_format")
    app.switch_view(b, sec, key_of("cdm_settings_yt_audio", 170u64), "Audio only", CMD_SET_YT_AUDIO_ONLY, app.set_yt_audio_only, "cdm_settings_yt_audio")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_max(), "Max playlist items", app.set_yt_max.to_view(), "0 = unlimited", "cdm_set_yt_max", k_set_yt_proxy(), "yt-dlp proxy", app.set_yt_proxy.to_view(), "socks5://host:port", "cdm_set_yt_proxy")
    app.field_view(b, sec, k_set_yt_output(), "Output template", app.set_yt_output.to_view(), "%(title)s.%(ext)s", "cdm_set_yt_output")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_audio_format(), "Audio format", app.set_yt_audio_format.to_view(), "mp3 / aac / flac / opus", "cdm_set_yt_audio_format", k_set_yt_audio_quality(), "Audio quality", app.set_yt_audio_quality.to_view(), "0 = best, 10 = worst", "cdm_set_yt_audio_quality")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_recode(), "Recode video to", app.set_yt_recode.to_view(), "Empty = keep original", "cdm_set_yt_recode", k_set_yt_merge(), "Merge output format", app.set_yt_merge.to_view(), "mp4 / mkv / webm", "cdm_set_yt_merge")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_pl_start(), "Playlist start", app.set_yt_pl_start.to_view(), "0 = first", "cdm_set_yt_pl_start", k_set_yt_pl_end(), "Playlist end", app.set_yt_pl_end.to_view(), "0 = all", "cdm_set_yt_pl_end")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_pl_items(), "Playlist items", app.set_yt_pl_items.to_view(), "1,2,5-10", "cdm_set_yt_pl_items", k_set_yt_geo_country(), "Geo-bypass country", app.set_yt_geo_country.to_view(), "e.g. US", "cdm_set_yt_geo_country")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 218u64), "Geo-restriction bypass", CMD_SET_YT_GEO_BYPASS, app.set_yt_geo_bypass, "cdm_settings_yt_geo_bypass")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_extractor_retries(), "Extractor retries", app.set_yt_extractor_retries.to_view(), "3", "cdm_set_yt_extractor_retries", k_set_yt_socket_timeout(), "Socket timeout s", app.set_yt_socket_timeout.to_view(), "30", "cdm_set_yt_socket_timeout")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_username(), "YouTube username", app.set_yt_username.to_view(), "Empty = anonymous", "cdm_set_yt_username", k_set_yt_password(), "YouTube password", app.set_yt_password.to_view(), "Stored in plain text", "cdm_set_yt_password")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 219u64), "Use .netrc credentials", CMD_SET_YT_NETRC, app.set_yt_netrc, "cdm_settings_yt_netrc")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_exec(), "Run command after download", app.set_yt_exec.to_view(), "Empty = none", "cdm_set_yt_exec", k_set_yt_ffmpeg(), "ffmpeg location", app.set_yt_ffmpeg.to_view(), "Empty = auto", "cdm_set_yt_ffmpeg")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 220u64), "Remove sponsor segments", CMD_SET_YT_REMOVE_SPONSORBLOCK, app.set_yt_remove_sponsorblock, "cdm_settings_yt_sponsorblock")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_sb_mark(), "Mark sponsor segments", app.set_yt_sb_mark.to_view(), "e.g. sponsor,selfpromo", "cdm_set_yt_sb_mark", k_set_yt_trim(), "Filename length limit", app.set_yt_trim.to_view(), "0 = unlimited", "cdm_set_yt_trim")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 216u64), "ASCII-only filenames", CMD_SET_YT_RESTRICT_FILENAMES, app.set_yt_restrict_filenames, "cdm_settings_yt_restrict")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 217u64), "Do not overwrite existing files", CMD_SET_YT_NO_OVERWRITES, app.set_yt_no_overwrites, "cdm_settings_yt_no_overwrites")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 208u64), "Download subtitles", CMD_SET_YT_WRITE_SUBS, app.set_yt_write_subs, "cdm_settings_yt_write_subs")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 209u64), "Include auto-generated subtitles", CMD_SET_YT_WRITE_AUTO_SUBS, app.set_yt_write_auto_subs, "cdm_settings_yt_auto_subs")
    app.field_pair(b, sec, UI_PAIR_W_SETTINGS, k_set_yt_sub_langs(), "Subtitle languages", app.set_yt_sub_langs.to_view(), "en,ja,es", "cdm_set_yt_sub_langs", k_set_yt_convert_subs(), "Convert subtitles to", app.set_yt_convert_subs.to_view(), "srt / vtt / ass", "cdm_set_yt_convert_subs")
    app.switch_view(b, sec, key_of("cdm_settings_sw", 210u64), "Embed subtitles", CMD_SET_YT_EMBED_SUBS, app.set_yt_embed_subs, "cdm_settings_yt_embed_subs")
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
    var sec = dlg_section(b, col, key_of("cdm_settings_sec_backup", 342u64), "Backup", "Export the settings as JSON, or import a previously exported file.", "cdm_settings_sec_backup")
    var row = b.wrap(key_of("cdm_settings_backup_row", 343u64), Style.new().width(Dim.Fill()).gap(Space.SM).align_items(Align.Center))
    b.child(sec, row)
    comptime if(def.linux) {
        var eb = cdm_button(b, key_of("cdm_settings_export", 344u64), ButtonProps.make("Export…", CommandId.make(CMD_SETTINGS_EXPORT), ButtonVariant.Secondary, ControlSize.Sm, 0u32, false, false, "cdm_settings_export"))
        b.child(row, eb)
        var ib = cdm_button(b, key_of("cdm_settings_import", 345u64), ButtonProps.make("Import…", CommandId.make(CMD_SETTINGS_IMPORT), ButtonVariant.Secondary, ControlSize.Sm, 0u32, false, false, "cdm_settings_import"))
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
    var bh = vh - 170.0f
    if(bh < 160.0f) { bh = 160.0f }
    if(bh > 640.0f) { bh = 640.0f }
    var d = cdm_dialog(b, key_of("cdm_settings_dialog", 117u64), "Settings", "Changes apply immediately and are saved to disk.", acts.as_span(), CommandId.make(CMD_SETTINGS_CANCEL), dw, bh, false, Role.Dialog, "cdm_settings_dialog")
    b.child(root, d.root)
    b.test_id(d.body, "cdm_settings_body")
    var col = b.column(key_of("cdm_settings_form", 118u64), Style.new().width(Dim.Fill()).padding(Insets{left:0.0f,top:0.0f,right:4.0f,bottom:12.0f}).gap(Space.MD))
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

    inline_error(b, col, key_of("cdm_settings_error_row", 123u64), app.set_error.to_view(), "cdm_settings_error")
}

// ---- toast ---------------------------------------------------------------
// Expiry is evaluated here too (view never mutates the model), so an expired
// toast stops being drawn even when the host delivers no further Frame event.
func (app : &CdmUi) toast_view(b : &mut ViewBuilder, root : NodeId, now_ms : double) {
    if(app.toast_expired_now(now_ms)) { return }
    var toasts = vector<ToastData>()
    toasts.push(ToastData.make(app.toast_text.to_view(), "", app.toast_tone, "", CommandId.make(0u32), CommandId.make(CMD_TOAST_CLOSE), TOAST_MS, app.toast_at, false, "cdm_toast"))
    var th = toast_host(b, key_of("cdm_toast_host", 124u64), ToastHostProps.make(toasts.as_span(), 3u32, OverlayPlacement.BottomEnd, "cdm_toast_host"))
    if(th.is_valid()) {
        // Bottom-end is the usual notification corner, but the 30 px status
        // bar owns the last strip of the window: keep the toast just above it.
        b.overlay_options(th, OverlayPlacement.BottomEnd, UI_STATUS_HEIGHT + 8.0f, true, true, false)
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
    // One order computation per frame, shared by the page head (count) and the
    // queue (rows) instead of sorting the snapshot twice.
    var order = app.compute_order(items)
    var body = b.row(key_of("cdm_body", 125u64), Style.new().width(Dim.Fill()).height(Dim.Fill()))
    b.child(col, body)
    app.sidebar_view(b, body, items)
    var vdiv = b.row(key_of("cdm_side_divider", 196u64), Style.new().width(Dim.Px(1.0f)).height(Dim.Fill()).background(ColorToken.Border))
    b.child(body, vdiv)
    var main = b.column(key_of("cdm_main", 126u64), Style.new().width(Dim.Fill()).height(Dim.Fill()))
    b.child(body, main)
    app.content_head_view(b, main, &order)
    app.queue_view(b, root, main, items, &order)
    app.status_view(b, col, items)
}

func (app : &CdmUi) build_view(frame : &FrameInfo, b : &mut ViewBuilder) : NodeId {
    var root = ui_internal::view_root(b)
    b.style(root, Style.new().width(Dim.Fill()).height(Dim.Fill()).background(ColorToken.Surface))
    var col = b.column(key_of("cdm_root", 127u64), Style.new().width(Dim.Fill()).height(Dim.Fill()))
    b.child(root, col)
    app.header_view(b, col)
    // Draw from the polled snapshot. `update` polls at 4 Hz while work is
    // active (the spinner keeps frames coming) and at 1 Hz when idle, so the
    // view never deep-copies the whole queue per redraw.
    app.body_view(b, root, col, &app.items)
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
