// ChemicalDM — native UI application model.
//
// This replaces the old WebKitGTK webview front end. The UI is a Chemical
// `Application` (ui + ui_kit components) driven by `ui_host`. All download
// state is read from the DownloadManager through its locked public API
// (`snapshot_into`) and all mutations go through the same public queue API.
//
// Interaction model: components emit `CommandId`s, `update` dispatches them.
// The queue is polled on `EventKind.Frame` (~1s) and after every user action.

public namespace cdm {

using std::string;
using std::string_view;
using std::vector;
using std::ordered_map;
using std::Option;
using std::Result;
using std::Unit;

// ---- UI commands ---------------------------------------------------------
const CMD_ADD_OPEN : u32 = 10u32
const CMD_ADD_SUBMIT : u32 = 11u32
const CMD_ADD_CANCEL : u32 = 12u32
const CMD_SETTINGS_OPEN : u32 = 20u32
const CMD_SETTINGS_SAVE : u32 = 21u32
const CMD_SETTINGS_CANCEL : u32 = 22u32
const CMD_THEME_TOGGLE : u32 = 30u32
const CMD_SEARCH_CLEAR : u32 = 41u32
const CMD_SORT_BASE : u32 = 50u32        // 50,51,52 = Recent / State / Progress
const CMD_SORT_CYCLE : u32 = 53u32       // compact sort control: cycle the three modes
const CMD_FILTER_BASE : u32 = 60u32      // 60..64 = All/Active/Done/Failed/Paused
const CMD_CAT_BASE : u32 = 70u32         // 70 = All, 71..76 = Other..Compressed
const CMD_TOAST_CLOSE : u32 = 80u32
const CMD_MENU_CLOSE : u32 = 81u32
const CMD_RESET_FILTERS : u32 = 82u32
const CMD_SIDEBAR_SCHEDULER : u32 = 260u32
const CMD_YT_INFO : u32 = 90u32
const CMD_TOOLS_INFO : u32 = 91u32
const CMD_DUPLICATE_BASE : u32 = 95u32   // 95..97 = Rename/Overwrite/Skip
const CMD_AUTO_RESUME : u32 = 98u32
const CMD_CLEAR_FINISHED : u32 = 99u32
const CMD_CONFIRM_OK : u32 = 100u32
const CMD_CONFIRM_CANCEL : u32 = 101u32
const CMD_EDIT_SUBMIT : u32 = 130u32
const CMD_EDIT_CANCEL : u32 = 131u32
const CMD_CHANGE_SUBMIT : u32 = 140u32
const CMD_CHANGE_CANCEL : u32 = 141u32
const CMD_SET_VERIFY_SSL : u32 = 150u32
const CMD_SET_YT_AUDIO_ONLY : u32 = 151u32
const CMD_SET_THEME_BASE : u32 = 152u32  // 152..153 = Light/Dark
// Boolean settings switches. Each toggles one model flag; submit_settings
// copies the flag into CdmSettings.
const CMD_SET_ENABLE_RESUME : u32 = 170u32
const CMD_SET_ALLOW_SEGMENTS : u32 = 171u32
const CMD_SET_USE_CATEGORIES : u32 = 172u32
const CMD_SET_FORCE_IPV4 : u32 = 173u32
const CMD_SET_FORCE_IPV6 : u32 = 174u32
const CMD_SET_NOTIFICATIONS : u32 = 175u32
const CMD_SET_CLIPBOARD : u32 = 176u32
const CMD_SET_SCHEDULER : u32 = 177u32
const CMD_SET_YT_WRITE_SUBS : u32 = 178u32
const CMD_SET_YT_WRITE_AUTO_SUBS : u32 = 179u32
const CMD_SET_YT_EMBED_SUBS : u32 = 180u32
const CMD_SET_YT_EMBED_METADATA : u32 = 181u32
const CMD_SET_YT_EMBED_THUMBNAIL : u32 = 182u32
const CMD_SET_YT_WRITE_DESCRIPTION : u32 = 183u32
const CMD_SET_YT_WRITE_INFO_JSON : u32 = 184u32
const CMD_SET_YT_WRITE_COMMENTS : u32 = 185u32
const CMD_SET_YT_RESTRICT_FILENAMES : u32 = 186u32
const CMD_SET_YT_NO_OVERWRITES : u32 = 187u32
const CMD_SET_YT_GEO_BYPASS : u32 = 188u32
const CMD_SET_YT_NETRC : u32 = 189u32
const CMD_SET_YT_REMOVE_SPONSORBLOCK : u32 = 190u32
const CMD_SET_YT_LEGACY_CONNECT : u32 = 191u32
const CMD_SET_YT_NO_CHECK_CERTS : u32 = 192u32
const CMD_SET_AUTO_RENAME : u32 = 193u32
const CMD_ADD_CAT_BASE : u32 = 200u32    // 200..205 = add-dialog category chips
const CMD_EDIT_CAT_BASE : u32 = 210u32   // 210..215 = edit-dialog category chips
// Settings file/folder pickers (Linux only; the buttons are hidden elsewhere).
const CMD_BROWSE_DIR : u32 = 250u32
const CMD_BROWSE_TEMP : u32 = 251u32
const CMD_BROWSE_MOVE : u32 = 252u32
const CMD_SETTINGS_EXPORT : u32 = 253u32
const CMD_SETTINGS_IMPORT : u32 = 254u32

// YouTube dialog (ranges are spaced so per-row commands never collide).
const CMD_YT_FETCH : u32 = 300u32
const CMD_YT_CANCEL_INFO : u32 = 301u32
const CMD_YT_CLOSE : u32 = 302u32
const CMD_YT_MODE_BASE : u32 = 303u32    // 303..305 = merged / video only / audio only
const CMD_YT_AUTO_MERGE : u32 = 306u32
const CMD_YT_DELETE_SEPARATE : u32 = 307u32
const CMD_YT_START : u32 = 308u32
const CMD_YT_DOWNLOAD_CANCEL : u32 = 309u32
const CMD_YT_SELECT_ALL : u32 = 310u32
const CMD_YT_DESELECT_ALL : u32 = 311u32
public const CMD_YT_VIDEO_BASE : u32 = 400u32   // best + per-format rows
public const CMD_YT_VIDEO_CAP : u32 = 1000u32   // 400..1399
public const CMD_YT_AUDIO_BASE : u32 = 1400u32  // best + per-format rows
public const CMD_YT_AUDIO_CAP : u32 = 1000u32   // 1400..2399
public const CMD_YT_MINQ_BASE : u32 = 2400u32   // 2400..2406 = min quality chips
const CMD_YT_MAXQ_BASE : u32 = 2407u32   // 2407..2413 = max quality chips
const CMD_YT_RETRIES_BASE : u32 = 2414u32 // 2414..2418 = retry chips
public const CMD_YT_ENTRY_BASE : u32 = 3000u32  // playlist entry toggles
public const CMD_YT_ENTRY_CAP : u32 = 10000u32  // 3000..12999
public const CMD_PL_RETRY_BASE : u32 = 13000u32 // retry one playlist item
public const CMD_PL_ITEM_CAP : u32 = 10000u32   // 13000..22999
public const CMD_PL_OPEN_BASE : u32 = 23000u32  // open one playlist item
                                        // 23000..32999
public const CMD_TOOLS_CLOSE : u32 = 40000u32
const CMD_TOOLS_INSTALL_YTDLP : u32 = 40001u32
const CMD_TOOLS_INSTALL_FFMPEG : u32 = 40002u32
const CMD_PL_TOGGLE : u32 = 40010u32

// Disjoint-range predicates. Dispatch and the views both use these so a
// command can never fall into a neighbouring family at a boundary (the old
// BASE+500 style checks overlapped: entry 500 == tools close, format 50 ==
// audio base, retry 500 == open base).
public func yt_video_cmd(id : u32) : bool { return id >= CMD_YT_VIDEO_BASE && id < CMD_YT_VIDEO_BASE + CMD_YT_VIDEO_CAP }
public func yt_audio_cmd(id : u32) : bool { return id >= CMD_YT_AUDIO_BASE && id < CMD_YT_AUDIO_BASE + CMD_YT_AUDIO_CAP }
public func yt_entry_cmd(id : u32) : bool { return id >= CMD_YT_ENTRY_BASE && id < CMD_YT_ENTRY_BASE + CMD_YT_ENTRY_CAP }
public func pl_retry_cmd(id : u32) : bool { return id >= CMD_PL_RETRY_BASE && id < CMD_PL_RETRY_BASE + CMD_PL_ITEM_CAP }
public func pl_open_cmd(id : u32) : bool { return id >= CMD_PL_OPEN_BASE && id < CMD_PL_OPEN_BASE + CMD_PL_ITEM_CAP }

// Per-item actions are encoded as CMD_ITEM_BASE + slot * ACTION_STRIDE + action.
// A slot is a small integer permanently assigned to one item id for the life of
// the UI (see `assign_slots`), so a command can never be misrouted to another
// item: slots are never reused, and a click for a removed item resolves to an
// id that no longer exists and is ignored. Using the full slot (not a hash)
// makes both row keys and command ids collision-free.
const CMD_ITEM_BASE : u32 = 1000000u32
const ACTION_STRIDE : u32 = 16u32
const NO_SLOT : u32 = 0xFFFFFFFFu32

// Key-id namespaces. ui_kit components derive child keys from their parent's
// key id alone (e.g. button's label is key_of("btn_label", key.id())), so two
// components of the same kind with the same id collide no matter what their
// labels are. The header/static chrome and the per-item action buttons
// therefore live in disjoint, widely separated id ranges. Both are far above
// the ids used for view chrome (100..127) and their <<8 / <<16 derived ids.
const KEY_NS_STATIC : u64 = 0x0001000000000000u64   // 2^48
const KEY_NS_SIDEBAR : u64 = 0x0000100000000000u64  // 2^44
const KEY_NS_ACTION : u64 = 0x0000010000000000u64   // 2^40
const KEY_NS_SEGMENT : u64 = 0x0000001000000000u64  // 2^36
// The row menu button is not one of the stride-encoded actions: its id must
// stay disjoint from KEY_NS_ACTION + slot*ACTION_STRIDE + action, or its
// generic `btn_label` child shares a key with an action button's label child.
const KEY_NS_MENU_BTN : u64 = 0x0000000100000000u64 // 2^32
const KEY_NS_YT : u64 = 0x0000000010000000u64        // 2^28: YouTube/Tools dialog chrome
// Playlist entry rows need room for up to CMD_YT_ENTRY_CAP ids and must not
// overlap the fixed dialog chrome keys (retries, options) under 2^28.
const KEY_NS_YT_ENTRY : u64 = 0x0000000020000000u64  // 2^29
// Playlist cards in the queue: one 1M-wide block per permanent slot so the
// per-video rows (20 ids each) cannot run into the next slot's card.
const KEY_NS_YT_CARD : u64 = 0x0000000040000000u64   // 2^30
const ACT_PAUSE : u32 = 0u32
const ACT_RESUME : u32 = 1u32
const ACT_CANCEL : u32 = 2u32
const ACT_RETRY : u32 = 3u32
const ACT_REMOVE : u32 = 4u32
const ACT_OPEN : u32 = 5u32
const ACT_FOLDER : u32 = 6u32
const ACT_RESTART : u32 = 7u32
const ACT_EDIT : u32 = 8u32
const ACT_CHANGE_URL : u32 = 9u32
const ACT_MENU : u32 = 10u32
const ACT_REMOVE_FILE : u32 = 11u32

// What a pending confirmation will execute when accepted.
const CONFIRM_NONE : u8 = 0u8
const CONFIRM_REMOVE : u8 = 1u8
const CONFIRM_RESTART : u8 = 2u8
const CONFIRM_REMOVE_FILE : u8 = 3u8
const CONFIRM_CLEAR_FINISHED : u8 = 4u8

// What an in-flight native file/folder picker will do with its result.
const FD_NONE : u8 = 0u8
const FD_DOWNLOAD_DIR : u8 = 1u8
const FD_TEMP_DIR : u8 = 2u8
const FD_MOVE_COMPLETED : u8 = 3u8
const FD_EXPORT_SETTINGS : u8 = 4u8
const FD_IMPORT_SETTINGS : u8 = 5u8

// Toast lifetime (ms) shared by the model (expiry in update) and the view
// (which stops rendering an expired toast even before the next event).
const TOAST_MS : u32 = 4500u32

// Throttle for the YouTube/tools poll while an operation is in flight. Frames
// are requested continuously while busy, but the (process-spawning / locking)
// poll work runs at most this often.
const YT_POLL_MS : u32 = 250u32

// Kit dimensions with no public token of their own. Named once here instead of
// repeating literals in the view tree.
const UI_HEADER_HEIGHT : float = 44.0f
const UI_DIALOG_WIDTH_ADD : float = 520.0f
const UI_DIALOG_WIDTH_SETTINGS : float = 540.0f
// Half-width of a two-up field row: (dialog width - panel padding - gap) / 2.
const UI_PAIR_W_ADD : float = 238.0f
const UI_PAIR_W_SETTINGS : float = 248.0f
const UI_ROW_SPINNER : float = 14.0f
const UI_PROGRESS_HEIGHT : float = 6.0f

// Main-window metrics (variant A "Ledger"). Fixed column widths are shared by
// the table header and every queue row so the labels line up over the data.
// The scale is deliberately quiet: 44 px header, 40 px page head, 26 px table
// header, 48 px rows and a 24 px status strip.
const UI_SIDEBAR_WIDTH : float = 216.0f
const UI_CONTENT_HEAD_HEIGHT : float = 40.0f
const UI_TABLE_HEAD_HEIGHT : float = 26.0f
const UI_QUEUE_ROW_HEIGHT : float = 48.0f
const UI_STATUS_HEIGHT : float = 24.0f
const UI_COL_STATUS : float = 100.0f
const UI_COL_SIZE : float = 104.0f
const UI_COL_SPEED : float = 108.0f
const UI_COL_PROGRESS : float = 116.0f
const UI_COL_ACTIONS : float = 132.0f
const UI_ROW_GAP : float = 10.0f
const UI_TILE_SIZE : float = 28.0f
const UI_ICON_BTN : float = 24.0f

func item_command(slot : u32, action : u32) : u32 {
    return CMD_ITEM_BASE + slot * ACTION_STRIDE + (action % ACTION_STRIDE)
}

func slot_test_id(prefix : string_view, slot : u32) : string {
    var s = string()
    s.append_view(&prefix)
    s.append_uinteger(slot as ubigint)
    return s
}

// ---- Text field keys -----------------------------------------------------
func k_add_url() : Key { return key_of("cdm_add_url", 1u64) }
func k_add_dir() : Key { return key_of("cdm_add_dir", 2u64) }
func k_add_name() : Key { return key_of("cdm_add_name", 3u64) }
func k_add_priority() : Key { return key_of("cdm_add_priority", 4u64) }
func k_add_segments() : Key { return key_of("cdm_add_segments", 5u64) }
func k_add_speed() : Key { return key_of("cdm_add_speed", 6u64) }
func k_set_dir() : Key { return key_of("cdm_set_dir", 11u64) }
func k_set_concurrent() : Key { return key_of("cdm_set_concurrent", 12u64) }
func k_set_segments() : Key { return key_of("cdm_set_segments", 13u64) }
func k_set_speed() : Key { return key_of("cdm_set_speed", 14u64) }
func k_set_retries() : Key { return key_of("cdm_set_retries", 15u64) }
func k_set_retry_delay() : Key { return key_of("cdm_set_retry_delay", 16u64) }
func k_search() : Key { return key_of("cdm_search", 20u64) }
func k_edit_dir() : Key { return key_of("cdm_edit_dir", 30u64) }
func k_edit_name() : Key { return key_of("cdm_edit_name", 31u64) }
func k_edit_priority() : Key { return key_of("cdm_edit_priority", 32u64) }
func k_edit_segments() : Key { return key_of("cdm_edit_segments", 33u64) }
func k_edit_speed() : Key { return key_of("cdm_edit_speed", 34u64) }
func k_change_url() : Key { return key_of("cdm_change_url", 40u64) }
func k_set_cat_docs() : Key { return key_of("cdm_set_cat_docs", 50u64) }
func k_set_cat_programs() : Key { return key_of("cdm_set_cat_programs", 51u64) }
func k_set_cat_video() : Key { return key_of("cdm_set_cat_video", 52u64) }
func k_set_cat_music() : Key { return key_of("cdm_set_cat_music", 53u64) }
func k_set_cat_compressed() : Key { return key_of("cdm_set_cat_compressed", 54u64) }
func k_set_user_agent() : Key { return key_of("cdm_set_user_agent", 55u64) }
func k_set_cookie_file() : Key { return key_of("cdm_set_cookie_file", 56u64) }
func k_set_connect_timeout() : Key { return key_of("cdm_set_connect_timeout", 57u64) }
func k_set_proxy_host() : Key { return key_of("cdm_set_proxy_host", 58u64) }
func k_set_proxy_port() : Key { return key_of("cdm_set_proxy_port", 59u64) }
func k_set_max_size() : Key { return key_of("cdm_set_max_size", 60u64) }
func k_set_min_disk() : Key { return key_of("cdm_set_min_disk", 61u64) }
func k_set_post_cmd() : Key { return key_of("cdm_set_post_cmd", 62u64) }
func k_set_yt_quality() : Key { return key_of("cdm_set_yt_quality", 63u64) }
func k_set_yt_format() : Key { return key_of("cdm_set_yt_format", 64u64) }
func k_set_yt_max() : Key { return key_of("cdm_set_yt_max", 65u64) }
func k_set_yt_proxy() : Key { return key_of("cdm_set_yt_proxy", 66u64) }
// Settings fields added for parity with the old UI. Key identity is the
// numeric id alone, so these live in the 400+ block, clear of the text-field
// ids (1..70) and the view-chrome ids (100..170).
func k_set_min_segment() : Key { return key_of("cdm_set_min_segment", 400u64) }
func k_set_temp_folder() : Key { return key_of("cdm_set_temp_folder", 401u64) }
func k_set_referer() : Key { return key_of("cdm_set_referer", 402u64) }
func k_set_auth() : Key { return key_of("cdm_set_auth", 403u64) }
func k_set_filename_template() : Key { return key_of("cdm_set_filename_template", 404u64) }
func k_set_checksum() : Key { return key_of("cdm_set_checksum", 405u64) }
func k_set_language() : Key { return key_of("cdm_set_language", 406u64) }
func k_set_max_history() : Key { return key_of("cdm_set_max_history", 407u64) }
func k_set_sched_start() : Key { return key_of("cdm_set_sched_start", 408u64) }
func k_set_sched_end() : Key { return key_of("cdm_set_sched_end", 409u64) }
func k_set_per_limit() : Key { return key_of("cdm_set_per_limit", 410u64) }
func k_set_yt_output() : Key { return key_of("cdm_set_yt_output", 411u64) }
func k_set_yt_audio_format() : Key { return key_of("cdm_set_yt_audio_format", 412u64) }
func k_set_yt_audio_quality() : Key { return key_of("cdm_set_yt_audio_quality", 413u64) }
func k_set_yt_recode() : Key { return key_of("cdm_set_yt_recode", 414u64) }
func k_set_yt_merge() : Key { return key_of("cdm_set_yt_merge", 415u64) }
func k_set_yt_sub_langs() : Key { return key_of("cdm_set_yt_sub_langs", 416u64) }
func k_set_yt_convert_subs() : Key { return key_of("cdm_set_yt_convert_subs", 417u64) }
func k_set_yt_pl_start() : Key { return key_of("cdm_set_yt_pl_start", 418u64) }
func k_set_yt_pl_end() : Key { return key_of("cdm_set_yt_pl_end", 419u64) }
func k_set_yt_pl_items() : Key { return key_of("cdm_set_yt_pl_items", 420u64) }
func k_set_yt_geo_country() : Key { return key_of("cdm_set_yt_geo_country", 421u64) }
func k_set_yt_extractor_retries() : Key { return key_of("cdm_set_yt_extractor_retries", 422u64) }
func k_set_yt_socket_timeout() : Key { return key_of("cdm_set_yt_socket_timeout", 423u64) }
func k_set_yt_username() : Key { return key_of("cdm_set_yt_username", 424u64) }
func k_set_yt_password() : Key { return key_of("cdm_set_yt_password", 425u64) }
func k_set_yt_exec() : Key { return key_of("cdm_set_yt_exec", 426u64) }
func k_set_yt_ffmpeg() : Key { return key_of("cdm_set_yt_ffmpeg", 427u64) }
func k_set_yt_sb_mark() : Key { return key_of("cdm_set_yt_sb_mark", 428u64) }
func k_set_yt_source_addr() : Key { return key_of("cdm_set_yt_source_addr", 429u64) }
func k_set_yt_trim() : Key { return key_of("cdm_set_yt_trim", 430u64) }
func k_set_ff_vcodec() : Key { return key_of("cdm_set_ff_vcodec", 431u64) }
func k_set_ff_acodec() : Key { return key_of("cdm_set_ff_acodec", 432u64) }
func k_set_ff_abitrate() : Key { return key_of("cdm_set_ff_abitrate", 433u64) }
func k_set_move_completed() : Key { return key_of("cdm_set_move_completed", 434u64) }
func k_yt_url() : Key { return key_of("cdm_yt_url", 70u64) }

// ---- Small helpers -------------------------------------------------------
func cdm_ascii_lower(c : char) : char {
    if(c >= 'A' && c <= 'Z') { return (c + 32) as char }
    return c
}

func cdm_contains_ci(hay : string_view, needle : string_view) : bool {
    if(needle.size() == 0u) { return true }
    if(needle.size() > hay.size()) { return false }
    var i : size_t = 0u
    while(i + needle.size() <= hay.size()) {
        var matched = true
        var j : size_t = 0u
        while(j < needle.size()) {
            if(cdm_ascii_lower(hay.at(i + j)) != cdm_ascii_lower(needle.at(j))) { matched = false; break }
            j = j + 1u
        }
        if(matched) { return true }
        i = i + 1u
    }
    return false
}

func cdm_parse_int(s : string_view, def : int) : int {
    if(s.size() == 0u) { return def }
    var r = s.to_int()
    switch(r) {
        Ok(v) => { return v }
        Err(e) => { }
    }
    return def
}

// Strict optional-integer parse for dialog fields: empty means the default,
// but non-numeric text is rejected instead of silently becoming the default.
func cdm_parse_int_strict(s : string_view, def : int, out : &mut int) : bool {
    if(s.size() == 0u) { *out = def; return true }
    var r = s.to_int()
    switch(r) {
        Ok(v) => { *out = v; return true }
        Err(e) => { return false }
    }
    return false
}

func cdm_state_active(state : int) : bool {
    return state == STATE_QUEUED || state == STATE_DOWNLOADING
}

// "HH:MM" 24-hour clock check for the scheduler window. Only shape and range
// are validated; an empty string means "no time set".
func cdm_valid_hhmm(s : string_view) : bool {
    if(s.size() != 5u) { return false }
    if(s.at(2u) != ':') { return false }
    var i : size_t = 0u
    while(i < 5u) {
        if(i != 2u) {
            var c = s.at(i)
            if(c < '0' || c > '9') { return false }
        }
        i = i + 1u
    }
    var hh = (s.at(0u) - '0') * 10 + (s.at(1u) - '0')
    var mm = (s.at(3u) - '0') * 10 + (s.at(4u) - '0')
    return hh >= 0 && hh <= 23 && mm >= 0 && mm <= 59
}

// ---- Application model ---------------------------------------------------
@direct_init
public struct CdmUi {
    var dm : *mut DownloadManager
    var settings : CdmSettings

    // Queue snapshot (refreshed by `poll`).
    var items : vector<DownloadItem>
    // Stable item-id → slot table. `slot_ids[slot]` is the item id; slots are
    // never reused so a stale command can only target a dead id, never a
    // different live item.
    var slot_ids : vector<string>
    var slot_of : ordered_map<string, u32>
    var next_slot : u32

    // Filters / view state.
    var filter : u8
    var category_filter : int
    var search : string
    var sort_mode : u8
    var last_poll_ms : double
    var last_yt_poll_ms : double
    var last_tools_poll_ms : double
    // Last known vertical scroll offset of the queue list. Updated from the
    // context in `update`; `view` cannot read layout state, and the queue uses
    // it to build only the visible rows.
    var queue_offset : float

    // Add-download dialog.
    var add_open : bool
    var add_url : string
    var add_dir : string
    var add_filename : string
    var add_priority : string
    var add_segments : string
    var add_speed : string
    var add_category : u8
    var add_error : string

    // Per-row overflow menu (only one open at a time; NO_SLOT = closed).
    var menu_slot : u32

    // Pending destructive action (remove / restart / remove file / clear
    // finished) waiting for the user's confirmation.
    var confirm_open : bool
    var confirm_kind : u8
    var confirm_slot : u32
    var confirm_title : string
    var confirm_desc : string

    // Edit dialog.
    var edit_open : bool
    var edit_id : string
    var edit_dir : string
    var edit_filename : string
    var edit_priority : string
    var edit_segments : string
    var edit_speed : string
    var edit_category : u8
    var edit_error : string

    // Change-URL dialog.
    var change_open : bool
    var change_id : string
    var change_url_value : string
    var change_error : string

    // YouTube dialog. Info is projected into model-owned POD fields: a parsed
    // YtVideoInfo/YtPlaylistInfo has no copy() and must never be stored here.
    var yt_open : bool
    var yt_url : string
    var yt_error : string
    var yt_loading : bool
    var yt_has_info : bool
    var yt_is_playlist : bool
    var yt_title : string
    var yt_duration : string
    var yt_playlist_title : string
    var yt_entry_count : int
    var yt_video_formats : vector<YtFormat>
    var yt_audio_formats : vector<YtFormat>
    var yt_entries : vector<YtEntryView>
    var yt_format_mode : u8
    var yt_selected_video : int
    var yt_selected_audio : int
    var yt_min_quality : int
    var yt_max_quality : int
    var yt_auto_merge : bool
    var yt_delete_separate : bool
    var yt_max_retries : int
    var yt_downloading : bool
    var yt_dl_progress : double
    var yt_dl_status : string
    var yt_dl_error : string
    var yt_pl_mode : bool
    var yt_pl_videos : vector<YtPlVideoView>
    var yt_pl_container_id : string
    var yt_pl_expanded : bool

    // Tools dialog.
    var tools_open : bool
    var tools_yt_status : string
    var tools_ff_status : string
    var tools_yt_path : string
    var tools_ff_path : string
    var tools_yt_version : string
    var tools_ff_version : string
    var tools_yt_progress : double
    var tools_ff_progress : double
    var tools_yt_error : string
    var tools_ff_error : string
    var tools_both_ready : bool
    var tools_downloading : bool
    var tools_installing : int   // 0 = yt-dlp, 1 = ffmpeg, -1 = none
    var tools_dl_progress : double
    var tools_error : string

    // Settings dialog.
    var settings_open : bool
    var set_dir : string
    var set_concurrent : string
    var set_segments : string
    var set_speed : string
    var set_retries : string
    var set_retry_delay : string
    var set_duplicate : u8
    var set_auto_resume : bool
    var set_error : string
    var set_cat_docs : string
    var set_cat_programs : string
    var set_cat_video : string
    var set_cat_music : string
    var set_cat_compressed : string
    var set_user_agent : string
    var set_cookie_file : string
    var set_connect_timeout : string
    var set_proxy_host : string
    var set_proxy_port : string
    var set_max_size : string
    var set_min_disk : string
    var set_post_cmd : string
    var set_yt_quality : string
    var set_yt_format : string
    var set_yt_max : string
    var set_yt_proxy : string
    var set_verify_ssl : bool
    var set_yt_audio_only : bool
    var set_theme : u8

    // Settings fields added for full CdmSettings coverage. Text fields hold
    // the dialog's raw text; booleans mirror a switch.
    var set_min_segment : string
    var set_temp_folder : string
    var set_referer : string
    var set_auth : string
    var set_filename_template : string
    var set_checksum : string
    var set_language : string
    var set_max_history : string
    var set_sched_start : string
    var set_sched_end : string
    var set_per_limit : string
    var set_yt_output : string
    var set_yt_audio_format : string
    var set_yt_audio_quality : string
    var set_yt_recode : string
    var set_yt_merge : string
    var set_yt_sub_langs : string
    var set_yt_convert_subs : string
    var set_yt_pl_start : string
    var set_yt_pl_end : string
    var set_yt_pl_items : string
    var set_yt_geo_country : string
    var set_yt_extractor_retries : string
    var set_yt_socket_timeout : string
    var set_yt_username : string
    var set_yt_password : string
    var set_yt_exec : string
    var set_yt_ffmpeg : string
    var set_yt_sb_mark : string
    var set_yt_source_addr : string
    var set_yt_trim : string
    var set_ff_vcodec : string
    var set_ff_acodec : string
    var set_ff_abitrate : string
    var set_move_completed : string

    var set_enable_resume : bool
    var set_allow_segments : bool
    var set_use_categories : bool
    var set_force_ipv4 : bool
    var set_force_ipv6 : bool
    var set_notifications : bool
    var set_clipboard : bool
    var set_scheduler : bool
    var set_yt_write_subs : bool
    var set_yt_write_auto_subs : bool
    var set_yt_embed_subs : bool
    var set_yt_embed_metadata : bool
    var set_yt_embed_thumbnail : bool
    var set_yt_write_description : bool
    var set_yt_write_info_json : bool
    var set_yt_write_comments : bool
    var set_yt_restrict_filenames : bool
    var set_yt_no_overwrites : bool
    var set_yt_geo_bypass : bool
    var set_yt_netrc : bool
    var set_yt_remove_sponsorblock : bool
    var set_yt_legacy_connect : bool
    var set_yt_no_check_certs : bool
    var set_auto_rename : bool
    // Inline success/notice line under the settings form (export/import).
    var set_notice : string
    // Non-blocking GTK file/folder picker opened from Settings. Only one can
    // be active at a time; `file_dialog_kind` says what to do with its path.
    var file_dialog : ui_native::GtkFileDialog
    var file_dialog_kind : u8

    // Toast.
    var toast_open : bool
    var toast_text : string
    var toast_tone : ToastTone
    var toast_at : double
    // Monotonic wall clock at the last toast: the UI clock advances a fixed
    // 16 ms per rendered frame, so on a slow (debug) build 4.5 s of animation
    // time can take minutes and the toast animation keeps the frame loop
    // alive the whole time. Expiry is the earlier of the two clocks.
    var toast_wall : std::chrono::Instant

    var theme_dark : bool

    @make func make(dm : *mut DownloadManager, s : CdmSettings) : CdmUi {
        var dark = false
        var darkv = string_view::make("dark")
        if(s.theme.equals_view(&darkv)) { dark = true }
        return CdmUi {
            dm : dm, settings : s,
            items : vector<DownloadItem>(),
            slot_ids : vector<string>(), slot_of : ordered_map<string, u32>(), next_slot : 0u32,
            filter : 0u8, category_filter : -1, search : string(), sort_mode : 0u8,
            last_poll_ms : 0.0, last_yt_poll_ms : 0.0, last_tools_poll_ms : 0.0,
            queue_offset : 0.0f,
            add_open : false, add_url : string(), add_dir : string(), add_filename : string(),
            add_priority : string(), add_segments : string(), add_speed : string(),
            add_category : 0u8, add_error : string(),
            menu_slot : NO_SLOT,
            confirm_open : false, confirm_kind : CONFIRM_NONE, confirm_slot : NO_SLOT,
            confirm_title : string(), confirm_desc : string(),
            edit_open : false, edit_id : string(), edit_dir : string(), edit_filename : string(),
            edit_priority : string(), edit_segments : string(), edit_speed : string(),
            edit_category : 0u8, edit_error : string(),
            change_open : false, change_id : string(), change_url_value : string(), change_error : string(),
            yt_open : false, yt_url : string(), yt_error : string(), yt_loading : false,
            yt_has_info : false, yt_is_playlist : false, yt_title : string(), yt_duration : string(),
            yt_playlist_title : string(), yt_entry_count : 0,
            yt_video_formats : vector<YtFormat>(), yt_audio_formats : vector<YtFormat>(),
            yt_entries : vector<YtEntryView>(),
            yt_format_mode : 0u8, yt_selected_video : -1, yt_selected_audio : -1,
            yt_min_quality : 0, yt_max_quality : 0,
            yt_auto_merge : true, yt_delete_separate : true, yt_max_retries : 3,
            yt_downloading : false, yt_dl_progress : 0.0, yt_dl_status : string(), yt_dl_error : string(),
            yt_pl_mode : false, yt_pl_videos : vector<YtPlVideoView>(),
            yt_pl_container_id : string(), yt_pl_expanded : false,
            tools_open : false, tools_yt_status : string(), tools_ff_status : string(),
            tools_yt_path : string(), tools_ff_path : string(),
            tools_yt_version : string(), tools_ff_version : string(),
            tools_yt_progress : 0.0, tools_ff_progress : 0.0,
            tools_yt_error : string(), tools_ff_error : string(),
            tools_both_ready : false, tools_downloading : false, tools_installing : -1, tools_dl_progress : 0.0,
            tools_error : string(),
            settings_open : false, set_dir : string(), set_concurrent : string(),
            set_segments : string(), set_speed : string(), set_retries : string(),
            set_retry_delay : string(), set_duplicate : 0u8, set_auto_resume : false,
            set_error : string(),
            set_cat_docs : string(), set_cat_programs : string(), set_cat_video : string(),
            set_cat_music : string(), set_cat_compressed : string(),
            set_user_agent : string(), set_cookie_file : string(), set_connect_timeout : string(),
            set_proxy_host : string(), set_proxy_port : string(), set_max_size : string(),
            set_min_disk : string(), set_post_cmd : string(),
            set_yt_quality : string(), set_yt_format : string(), set_yt_max : string(), set_yt_proxy : string(),
            set_verify_ssl : true, set_yt_audio_only : false, set_theme : 0u8,
            set_min_segment : string(), set_temp_folder : string(), set_referer : string(),
            set_auth : string(), set_filename_template : string(), set_checksum : string(),
            set_language : string(), set_max_history : string(), set_sched_start : string(),
            set_sched_end : string(), set_per_limit : string(), set_yt_output : string(),
            set_yt_audio_format : string(), set_yt_audio_quality : string(),
            set_yt_recode : string(), set_yt_merge : string(), set_yt_sub_langs : string(),
            set_yt_convert_subs : string(), set_yt_pl_start : string(), set_yt_pl_end : string(),
            set_yt_pl_items : string(), set_yt_geo_country : string(),
            set_yt_extractor_retries : string(), set_yt_socket_timeout : string(),
            set_yt_username : string(), set_yt_password : string(), set_yt_exec : string(),
            set_yt_ffmpeg : string(), set_yt_sb_mark : string(), set_yt_source_addr : string(),
            set_yt_trim : string(), set_ff_vcodec : string(), set_ff_acodec : string(),
            set_ff_abitrate : string(),
            set_move_completed : string(),
            set_enable_resume : true, set_allow_segments : true, set_use_categories : true,
            set_force_ipv4 : false, set_force_ipv6 : false, set_notifications : true,
            set_clipboard : false, set_scheduler : false,
            set_yt_write_subs : false, set_yt_write_auto_subs : false,
            set_yt_embed_subs : false, set_yt_embed_metadata : true,
            set_yt_embed_thumbnail : false, set_yt_write_description : false,
            set_yt_write_info_json : false, set_yt_write_comments : false,
            set_yt_restrict_filenames : false, set_yt_no_overwrites : true,
            set_yt_geo_bypass : false, set_yt_netrc : false,
            set_yt_remove_sponsorblock : false, set_yt_legacy_connect : false,
            set_yt_no_check_certs : false, set_auto_rename : false,
            set_notice : string(),
            file_dialog : ui_native::GtkFileDialog.empty(), file_dialog_kind : FD_NONE,
            toast_open : false, toast_text : string(), toast_tone : ToastTone.Info, toast_at : 0.0,
            toast_wall : std::chrono::Instant.init(),
            theme_dark : dark
        }
    }

    // ---- data refresh ----
    public func poll(&mut self) {
        unsafe { snapshot_into(&mut *self.dm, &mut self.items) }
        self.assign_slots()
    }

    // Keep the queue's scroll offset in the model so the view can window its
    // rows. Reading it is cheap and happens on every event; the value is one
    // frame old at worst, which overscan hides.
    func sync_queue_scroll(&mut self, ctx : &mut UiCtx) {
        var p = ctx.scroll_offset(key_of("cdm_queue_scroll", 108u64))
        var y = p.y
        if(y < 0.0f) { y = 0.0f }
        self.queue_offset = y
    }

    // Give every item in the snapshot a permanent slot. Called from `poll`
    // (never from `view`, which must not mutate the model).
    func assign_slots(&mut self) {
        unsafe {
        var i : size_t = 0u
        while(i < self.items.size()) {
            var it = self.items.get_ptr(i)
            var existing = self.slot_of.get_ptr(&it.id)
            if(existing == null) {
                var s = self.next_slot
                self.slot_ids.push(it.id.copy())
                self.slot_of.insert(it.id.copy(), s)
                self.next_slot = s + 1u32
            }
            i = i + 1u
        }
        }
    }

    func slot_for(&self, id : &string) : u32 {
        unsafe {
        var p = self.slot_of.get_ptr(id)
        if(p != null) { return *p }
        return NO_SLOT
        }
    }

    func matches(&self, it : &DownloadItem) : bool {
        if(it.card_type == ITEM_TYPE_YT_CHILD) { return false }
        if(self.search.size() > 0u) {
            var sv = self.search.to_view()
            if(!cdm_contains_ci(it.filename.to_view(), sv) && !cdm_contains_ci(it.url.to_view(), sv)) { return false }
        }
        if(self.category_filter >= 0 && it.category != self.category_filter) { return false }
        if(self.filter == 1u8) { return it.state == STATE_QUEUED || it.state == STATE_DOWNLOADING }
        if(self.filter == 2u8) { return it.state == STATE_DONE }
        if(self.filter == 3u8) { return it.state == STATE_FAILED || it.state == STATE_CANCELLED }
        if(self.filter == 4u8) { return it.state == STATE_PAUSED }
        return true
    }

    func sort_key(&self, it : &DownloadItem) : f64 {
        if(self.sort_mode == 1u8) {
            return (it.state as f64) * 1000000000.0 + (0.0 - it.created_at as f64)
        }
        if(self.sort_mode == 2u8) {
            var pct = 0.0
            if(it.total_bytes > 0) { pct = it.downloaded_bytes as f64 * 100.0 / it.total_bytes as f64 }
            return 0.0 - pct
        }
        return 0.0 - it.created_at as f64
    }

    // Filtered + sorted index order for a snapshot. This is the single order
    // computation per frame: the queue renders straight from its result.
    public func compute_order(&self, items : &vector<DownloadItem>) : vector<u32> {
        var order = vector<u32>()
        unsafe {
            var i : size_t = 0u
            while(i < items.size()) {
                var it = items.get_ptr(i)
                if(self.matches(&*it)) { order.push(i as u32) }
                i = i + 1u
            }
        }
        return self.sort_order(items, order)
    }

    func order_before(&self, items : &vector<DownloadItem>, a : u32, b : u32) : bool {
        unsafe {
        var ka = self.sort_key(&*items.get_ptr(a as size_t))
        var kb = self.sort_key(&*items.get_ptr(b as size_t))
        if(ka == kb) { return a < b }   // stable: preserve snapshot order on ties
        return ka < kb
        }
    }

    // Bottom-up merge sort of queue indices: O(n log n) instead of the old
    // O(n²) insertion sort, with one reusable scratch vector.
    func sort_order(&self, items : &vector<DownloadItem>, order : vector<u32>) : vector<u32> {
        if(order.size() < 2u) { return order }
        var tmp = vector<u32>()
        var z : size_t = 0u
        while(z < order.size()) { tmp.push(0u32); z = z + 1u }
        var width : size_t = 1u
        while(width < order.size()) {
            var lo : size_t = 0u
            while(lo < order.size()) {
                var mid = lo + width
                if(mid > order.size()) { mid = order.size() }
                var hi = lo + width * 2u
                if(hi > order.size()) { hi = order.size() }
                var a = lo
                var bb = mid
                var k = lo
                while(a < mid && bb < hi) {
                    if(self.order_before(items, order.at(bb), order.at(a))) { tmp.set(k, order.at(bb)); bb = bb + 1u }
                    else { tmp.set(k, order.at(a)); a = a + 1u }
                    k = k + 1u
                }
                while(a < mid) { tmp.set(k, order.at(a)); a = a + 1u; k = k + 1u }
                while(bb < hi) { tmp.set(k, order.at(bb)); bb = bb + 1u; k = k + 1u }
                lo = hi
            }
            var j : size_t = 0u
            while(j < order.size()) { order.set(j, tmp.at(j)); j = j + 1u }
            width = width * 2u
        }
        return order
    }

    public func any_active(&self) : bool {
        var i : size_t = 0u
        while(i < self.items.size()) {
            var it = self.items.get_ptr(i)
            var st = unsafe(it.state)
            if(st == STATE_QUEUED || st == STATE_DOWNLOADING) { return true }
            i = i + 1u
        }
        return false
    }

    // Cheap fingerprint of everything the queue view draws. The Frame handler
    // only invalidates the view when this changes, so an idle app stops
    // requesting frames: on a slow (debug) build every frame takes longer than
    // the 1 s poll interval, and an unconditional request_view() after each
    // poll would otherwise keep the frame loop alive forever at 100% CPU.
    func sig_mix(h : u64, v : i64) : u64 {
        return (h ^ (v as u64)) * 1099511628211u64
    }

    func queue_signature(items : &vector<DownloadItem>) : u64 {
        var h : u64 = 1469598103934665603u64
        h = sig_mix(h, items.size() as i64)
        var i : size_t = 0u
        while(i < items.size()) {
            var it = items.get_ptr(i)
            h = sig_mix(h, unsafe(it.state) as i64)
            h = sig_mix(h, unsafe(it.downloaded_bytes))
            h = sig_mix(h, unsafe(it.total_bytes))
            h = sig_mix(h, unsafe(it.speed_bytes_per_sec))
            h = sig_mix(h, unsafe(it.retry_count) as i64)
            h = sig_mix(h, unsafe(it.card_type) as i64)
            h = sig_mix(h, unsafe(it.segments_json.size()) as i64)
            h = sig_mix(h, unsafe(it.error.size()) as i64)
            h = sig_mix(h, unsafe(it.filename.size()) as i64)
            h = sig_mix(h, unsafe(it.url.size()) as i64)
            h = sig_mix(h, unsafe(it.pause_requested) as i64)
            h = sig_mix(h, unsafe(it.cancel_requested) as i64)
            i = i + 1u
        }
        return h
    }

    // ---- text field plumbing ----
    func sync_text(ctx : &mut UiCtx, k : Key, out : &mut string) : bool {
        var st = ctx.text_state(text_input_edit_key(k))
        if(st is Option.Some) {
            var Some(v) = st else return false
            out.clear()
            out.append_view(&v.text)
            return true
        }
        return false
    }

    func sync_add_fields(&mut self, ctx : &mut UiCtx) {
        var _a = self.sync_text(ctx, k_add_url(), &mut self.add_url)
        var _b = self.sync_text(ctx, k_add_dir(), &mut self.add_dir)
        var _c = self.sync_text(ctx, k_add_name(), &mut self.add_filename)
        var _d = self.sync_text(ctx, k_add_priority(), &mut self.add_priority)
        var _e = self.sync_text(ctx, k_add_segments(), &mut self.add_segments)
        var _f = self.sync_text(ctx, k_add_speed(), &mut self.add_speed)
    }

    func sync_settings_fields(&mut self, ctx : &mut UiCtx) {
        var _a = self.sync_text(ctx, k_set_dir(), &mut self.set_dir)
        var _b = self.sync_text(ctx, k_set_concurrent(), &mut self.set_concurrent)
        var _c = self.sync_text(ctx, k_set_segments(), &mut self.set_segments)
        var _d = self.sync_text(ctx, k_set_speed(), &mut self.set_speed)
        var _e = self.sync_text(ctx, k_set_retries(), &mut self.set_retries)
        var _f = self.sync_text(ctx, k_set_retry_delay(), &mut self.set_retry_delay)
        var _g = self.sync_text(ctx, k_set_cat_docs(), &mut self.set_cat_docs)
        var _h = self.sync_text(ctx, k_set_cat_programs(), &mut self.set_cat_programs)
        var _i = self.sync_text(ctx, k_set_cat_video(), &mut self.set_cat_video)
        var _j = self.sync_text(ctx, k_set_cat_music(), &mut self.set_cat_music)
        var _k = self.sync_text(ctx, k_set_cat_compressed(), &mut self.set_cat_compressed)
        var _l = self.sync_text(ctx, k_set_user_agent(), &mut self.set_user_agent)
        var _m = self.sync_text(ctx, k_set_cookie_file(), &mut self.set_cookie_file)
        var _n = self.sync_text(ctx, k_set_connect_timeout(), &mut self.set_connect_timeout)
        var _o = self.sync_text(ctx, k_set_proxy_host(), &mut self.set_proxy_host)
        var _p = self.sync_text(ctx, k_set_proxy_port(), &mut self.set_proxy_port)
        var _q = self.sync_text(ctx, k_set_max_size(), &mut self.set_max_size)
        var _r = self.sync_text(ctx, k_set_min_disk(), &mut self.set_min_disk)
        var _s = self.sync_text(ctx, k_set_post_cmd(), &mut self.set_post_cmd)
        var _t = self.sync_text(ctx, k_set_yt_quality(), &mut self.set_yt_quality)
        var _u = self.sync_text(ctx, k_set_yt_format(), &mut self.set_yt_format)
        var _v = self.sync_text(ctx, k_set_yt_max(), &mut self.set_yt_max)
        var _w = self.sync_text(ctx, k_set_yt_proxy(), &mut self.set_yt_proxy)
        var _x1 = self.sync_text(ctx, k_set_min_segment(), &mut self.set_min_segment)
        var _x2 = self.sync_text(ctx, k_set_temp_folder(), &mut self.set_temp_folder)
        var _x3 = self.sync_text(ctx, k_set_referer(), &mut self.set_referer)
        var _x4 = self.sync_text(ctx, k_set_auth(), &mut self.set_auth)
        var _x5 = self.sync_text(ctx, k_set_filename_template(), &mut self.set_filename_template)
        var _x6 = self.sync_text(ctx, k_set_checksum(), &mut self.set_checksum)
        var _x7 = self.sync_text(ctx, k_set_language(), &mut self.set_language)
        var _x8 = self.sync_text(ctx, k_set_max_history(), &mut self.set_max_history)
        var _x9 = self.sync_text(ctx, k_set_sched_start(), &mut self.set_sched_start)
        var _x10 = self.sync_text(ctx, k_set_sched_end(), &mut self.set_sched_end)
        var _x11 = self.sync_text(ctx, k_set_per_limit(), &mut self.set_per_limit)
        var _x12 = self.sync_text(ctx, k_set_yt_output(), &mut self.set_yt_output)
        var _x13 = self.sync_text(ctx, k_set_yt_audio_format(), &mut self.set_yt_audio_format)
        var _x14 = self.sync_text(ctx, k_set_yt_audio_quality(), &mut self.set_yt_audio_quality)
        var _x15 = self.sync_text(ctx, k_set_yt_recode(), &mut self.set_yt_recode)
        var _x16 = self.sync_text(ctx, k_set_yt_merge(), &mut self.set_yt_merge)
        var _x17 = self.sync_text(ctx, k_set_yt_sub_langs(), &mut self.set_yt_sub_langs)
        var _x18 = self.sync_text(ctx, k_set_yt_convert_subs(), &mut self.set_yt_convert_subs)
        var _x19 = self.sync_text(ctx, k_set_yt_pl_start(), &mut self.set_yt_pl_start)
        var _x20 = self.sync_text(ctx, k_set_yt_pl_end(), &mut self.set_yt_pl_end)
        var _x21 = self.sync_text(ctx, k_set_yt_pl_items(), &mut self.set_yt_pl_items)
        var _x22 = self.sync_text(ctx, k_set_yt_geo_country(), &mut self.set_yt_geo_country)
        var _x23 = self.sync_text(ctx, k_set_yt_extractor_retries(), &mut self.set_yt_extractor_retries)
        var _x24 = self.sync_text(ctx, k_set_yt_socket_timeout(), &mut self.set_yt_socket_timeout)
        var _x25 = self.sync_text(ctx, k_set_yt_username(), &mut self.set_yt_username)
        var _x26 = self.sync_text(ctx, k_set_yt_password(), &mut self.set_yt_password)
        var _x27 = self.sync_text(ctx, k_set_yt_exec(), &mut self.set_yt_exec)
        var _x28 = self.sync_text(ctx, k_set_yt_ffmpeg(), &mut self.set_yt_ffmpeg)
        var _x29 = self.sync_text(ctx, k_set_yt_sb_mark(), &mut self.set_yt_sb_mark)
        var _x30 = self.sync_text(ctx, k_set_yt_source_addr(), &mut self.set_yt_source_addr)
        var _x31 = self.sync_text(ctx, k_set_yt_trim(), &mut self.set_yt_trim)
        var _x32 = self.sync_text(ctx, k_set_ff_vcodec(), &mut self.set_ff_vcodec)
        var _x33 = self.sync_text(ctx, k_set_ff_acodec(), &mut self.set_ff_acodec)
        var _x34 = self.sync_text(ctx, k_set_ff_abitrate(), &mut self.set_ff_abitrate)
        var _x35 = self.sync_text(ctx, k_set_move_completed(), &mut self.set_move_completed)
    }

    func sync_edit_fields(&mut self, ctx : &mut UiCtx) {
        var _a = self.sync_text(ctx, k_edit_dir(), &mut self.edit_dir)
        var _b = self.sync_text(ctx, k_edit_name(), &mut self.edit_filename)
        var _c = self.sync_text(ctx, k_edit_priority(), &mut self.edit_priority)
        var _d = self.sync_text(ctx, k_edit_segments(), &mut self.edit_segments)
        var _e = self.sync_text(ctx, k_edit_speed(), &mut self.edit_speed)
    }

    func sync_change_fields(&mut self, ctx : &mut UiCtx) {
        var _a = self.sync_text(ctx, k_change_url(), &mut self.change_url_value)
    }

    func sync_search(&mut self, ctx : &mut UiCtx) {
        var _changed = self.sync_text(ctx, k_search(), &mut self.search)
    }

    func focus_edit(&self, ctx : &mut UiCtx, k : Key, value : string_view) {
        var _ = ctx.begin_edit(text_input_edit_key(k), value, false, false, 0u32)
    }

    // ---- toasts ----
    public func show_toast(&mut self, msg : string_view, tone : ToastTone, ctx : &mut UiCtx) {
        self.toast_text.clear()
        self.toast_text.append_view(&msg)
        self.toast_tone = tone
        self.toast_open = true
        self.toast_at = ctx.now_ms()
        self.toast_wall = std::chrono::Instant.now()
        ctx.request_view()
        // Keep frames coming so the toast can expire without user input.
        ctx.request_frame()
    }

    // Expiry uses both clocks: the frame clock (deterministic tests advance it
    // directly) and the monotonic wall clock (the real lifetime on a slow
    // build, where the frame clock crawls at 16 ms per rendered frame).
    public func toast_expired_now(&self, now_ms : double) : bool {
        if(toast_expired(now_ms, self.toast_at, TOAST_MS, false)) { return true }
        return self.toast_wall.elapsed().as_millis() >= TOAST_MS as i64
    }

    // ---- add dialog ----
    public func open_add(&mut self, ctx : &mut UiCtx) {
        self.add_open = true
        self.add_error = string()
        self.add_url = string()
        self.add_dir = string()
        self.add_filename = string()
        self.add_priority = string::make("0")
        self.add_segments = string()
        self.add_speed = string()
        self.add_category = 0u8
        var _ = ctx.begin_edit(text_input_edit_key(k_add_url()), string_view(""), false, false, 0u32)
        ctx.request_view()
    }

    public func submit_add(&mut self, ctx : &mut UiCtx) {
        self.sync_add_fields(ctx)
        var urlv = self.add_url.to_view()
        if(urlv.size() == 0u) { self.add_error = string("URL is required"); ctx.request_view(); return }
        var verr = validate_url(urlv)
        if(!verr.is_ok()) { self.add_error = verr.message.copy(); ctx.request_view(); return }

        var cat = self.add_category as int
        var dir = self.add_dir.copy()
        if(dir.size() == 0u) { dir = self.settings.category_dir_for(cat as Category, urlv) }

        var prio = 0
        if(!cdm_parse_int_strict(self.add_priority.to_view(), 0, &mut prio)) { self.add_error = string("Priority must be a whole number"); ctx.request_view(); return }
        var segs = 0
        if(!cdm_parse_int_strict(self.add_segments.to_view(), 0, &mut segs)) { self.add_error = string("Segments must be a whole number"); ctx.request_view(); return }
        var sl = 0
        if(!cdm_parse_int_strict(self.add_speed.to_view(), 0, &mut sl)) { self.add_error = string("Speed limit must be a whole number"); ctx.request_view(); return }
        var pv = validate_priority(prio)
        if(!pv.is_ok()) { self.add_error = pv.message.copy(); ctx.request_view(); return }
        var sgv = validate_segments(segs)
        if(!sgv.is_ok()) { self.add_error = sgv.message.copy(); ctx.request_view(); return }
        var slv = validate_task_speed_limit(sl as i64)
        if(!slv.is_ok()) { self.add_error = slv.message.copy(); ctx.request_view(); return }
        var namev = self.add_filename.to_view()
        var dirv = dir.to_view()
        // Per-item segments/speed are applied inside the library before the
        // task is scheduled, so the runtime is built with them (the old code
        // wrote them after start_pending had already spawned the worker).
        var id = unsafe { add_task_ex_opts(&mut *self.dm, urlv, dirv, namev, prio, cat, segs, sl as i64) }
        if(id.size() == 0u) {
            self.add_error = string("Duplicate download skipped (file already exists).")
            ctx.request_view()
            return
        }
        self.add_open = false
        self.show_toast(string_view("Download added"), ToastTone.Success, ctx)
        self.poll()
    }

    // ---- edit / change-url dialogs ----
    // Look up a snapshot item by id. The returned pointer is only valid until
    // the next poll, so callers copy what they need before mutating the model.
    func find_item(&self, id : &string) : *mut DownloadItem {
        unsafe {
            var i : size_t = 0u
            while(i < self.items.size()) {
                var it = self.items.get_ptr(i)
                if(it.id.equals(id)) { return it }
                i = i + 1u
            }
        }
        return null
    }

    public func open_edit(&mut self, id : &string) {
        var it = self.find_item(id)
        if(it == null) { return }
        self.edit_open = true
        self.edit_error = string()
        unsafe {
            self.edit_id = it.id.copy()
            self.edit_dir = it.dir.copy()
            self.edit_filename = it.filename.copy()
            self.edit_priority = int_to_string(it.priority)
            self.edit_segments = int_to_string(it.max_segments)
            self.edit_speed = int_to_string(it.speed_limit_kbps as int)
            var cat = it.category
            if(cat < 0 || cat > 5) { cat = 0 }
            self.edit_category = cat as u8
        }
    }

    public func submit_edit(&mut self, ctx : &mut UiCtx) {
        self.sync_edit_fields(ctx)
        if(self.edit_id.size() == 0u) { self.edit_open = false; return }
        if(self.edit_dir.size() > 0u) {
            var dv = validate_directory(self.edit_dir.to_view())
            if(!dv.is_ok()) { self.edit_error = dv.message.copy(); ctx.request_view(); return }
        }
        var prio = 0
        if(!cdm_parse_int_strict(self.edit_priority.to_view(), 0, &mut prio)) { self.edit_error = string("Priority must be a whole number"); ctx.request_view(); return }
        var segs = 0
        if(!cdm_parse_int_strict(self.edit_segments.to_view(), 0, &mut segs)) { self.edit_error = string("Segments must be a whole number"); ctx.request_view(); return }
        var sl = 0
        if(!cdm_parse_int_strict(self.edit_speed.to_view(), 0, &mut sl)) { self.edit_error = string("Speed limit must be a whole number"); ctx.request_view(); return }
        var pv = validate_priority(prio)
        if(!pv.is_ok()) { self.edit_error = pv.message.copy(); ctx.request_view(); return }
        var sgv = validate_segments(segs)
        if(!sgv.is_ok()) { self.edit_error = sgv.message.copy(); ctx.request_view(); return }
        var slv = validate_task_speed_limit(sl as i64)
        if(!slv.is_ok()) { self.edit_error = slv.message.copy(); ctx.request_view(); return }
        // Every field is prefilled from the item, so passing them back only
        // writes values the user actually saw; edit_item itself ignores an
        // empty dir/filename and a zero segment count.
        var ok = unsafe { edit_item(&mut *self.dm, &self.edit_id, self.edit_dir.to_view(),
                                    self.edit_filename.to_view(), prio, segs, sl as i64,
                                    self.edit_category as int) }
        if(!ok) {
            self.edit_error = string("Cannot edit a running item. Pause or cancel it first.")
            ctx.request_view()
            return
        }
        self.edit_open = false
        self.show_toast(string_view("Download updated"), ToastTone.Success, ctx)
        self.poll()
    }

    public func open_change(&mut self, id : &string) {
        var it = self.find_item(id)
        if(it == null) { return }
        self.change_open = true
        self.change_error = string()
        unsafe {
            self.change_id = it.id.copy()
            self.change_url_value = it.url.copy()
        }
    }

    public func submit_change(&mut self, ctx : &mut UiCtx) {
        self.sync_change_fields(ctx)
        if(self.change_id.size() == 0u) { self.change_open = false; return }
        var verr = validate_url(self.change_url_value.to_view())
        if(!verr.is_ok()) { self.change_error = verr.message.copy(); ctx.request_view(); return }
        var ok = unsafe { change_url(&mut *self.dm, &self.change_id, self.change_url_value.to_view()) }
        if(!ok) {
            self.change_error = string("Cannot change the URL while the download is running. Pause or cancel it first.")
            ctx.request_view()
            return
        }
        self.change_open = false
        self.show_toast(string_view("URL changed"), ToastTone.Success, ctx)
        self.poll()
    }

    // ---- settings dialog ----
    func category_override(&self, name : string_view) : string {
        var k = name.to_string()
        var v = self.settings.category_dirs.get(&k)
        if(v is Option.Some) {
            var Some(s) = v else unsafe { unreachable }
            return s.copy()
        }
        return string()
    }

    public func open_settings(&mut self) {
        self.close_file_dialog()
        self.settings_open = true
        self.set_error = string()
        self.set_notice = string()
        self.set_dir = self.settings.download_dir.copy()
        self.set_concurrent = int_to_string(self.settings.max_concurrent)
        self.set_segments = int_to_string(self.settings.max_segments)
        self.set_speed = int_to_string(self.settings.speed_limit_kbps as int)
        self.set_retries = int_to_string(self.settings.max_retries)
        self.set_retry_delay = int_to_string(self.settings.retry_delay_ms as int)
        self.set_duplicate = self.settings.duplicate_action as u8
        self.set_auto_resume = self.settings.auto_resume_failed
        self.set_cat_docs = self.category_override(string_view("documents"))
        self.set_cat_programs = self.category_override(string_view("programs"))
        self.set_cat_video = self.category_override(string_view("video"))
        self.set_cat_music = self.category_override(string_view("music"))
        self.set_cat_compressed = self.category_override(string_view("compressed"))
        self.set_user_agent = self.settings.user_agent.copy()
        self.set_cookie_file = self.settings.cookie_file.copy()
        self.set_connect_timeout = int_to_string(self.settings.connect_timeout)
        self.set_proxy_host = self.settings.proxy_host.copy()
        self.set_proxy_port = int_to_string(self.settings.proxy_port)
        self.set_max_size = int_to_string(self.settings.max_download_size as int)
        self.set_min_disk = int_to_string(self.settings.min_disk_space_mb)
        self.set_post_cmd = self.settings.post_download_cmd.copy()
        self.set_yt_quality = self.settings.yt_quality.copy()
        self.set_yt_format = self.settings.yt_format.copy()
        self.set_yt_max = int_to_string(self.settings.yt_max_playlist_items)
        self.set_yt_proxy = self.settings.yt_proxy.copy()
        self.set_min_segment = int_to_string(self.settings.min_segment_size as int)
        self.set_temp_folder = self.settings.temporary_folder.copy()
        self.set_referer = self.settings.referer_header.copy()
        self.set_auth = self.settings.auth_header.copy()
        self.set_filename_template = self.settings.filename_template.copy()
        self.set_checksum = self.settings.checksum.copy()
        self.set_language = self.settings.language.copy()
        self.set_max_history = int_to_string(self.settings.max_history)
        self.set_sched_start = self.settings.download_scheduler_start.copy()
        self.set_sched_end = self.settings.download_scheduler_end.copy()
        self.set_per_limit = int_to_string(self.settings.bandwidth_limit_per as int)
        self.set_yt_output = self.settings.yt_output_template.copy()
        self.set_yt_audio_format = self.settings.yt_audio_format.copy()
        self.set_yt_audio_quality = int_to_string(self.settings.yt_audio_quality)
        self.set_yt_recode = self.settings.yt_recode_video.copy()
        self.set_yt_merge = self.settings.yt_merge_output_format.copy()
        self.set_yt_sub_langs = self.settings.yt_sub_langs.copy()
        self.set_yt_convert_subs = self.settings.yt_convert_subs.copy()
        self.set_yt_pl_start = int_to_string(self.settings.yt_playlist_start)
        self.set_yt_pl_end = int_to_string(self.settings.yt_playlist_end)
        self.set_yt_pl_items = self.settings.yt_playlist_items.copy()
        self.set_yt_geo_country = self.settings.yt_geo_bypass_country.copy()
        self.set_yt_extractor_retries = int_to_string(self.settings.yt_extractor_retries)
        self.set_yt_socket_timeout = int_to_string(self.settings.yt_socket_timeout)
        self.set_yt_username = self.settings.yt_username.copy()
        self.set_yt_password = self.settings.yt_password.copy()
        self.set_yt_exec = self.settings.yt_exec_cmd.copy()
        self.set_yt_ffmpeg = self.settings.yt_ffmpeg_location.copy()
        self.set_yt_sb_mark = self.settings.yt_sponsorblock_mark.copy()
        self.set_yt_source_addr = self.settings.yt_source_address.copy()
        self.set_yt_trim = int_to_string(self.settings.yt_trim_filenames)
        self.set_ff_vcodec = self.settings.ffmpeg_video_codec.copy()
        self.set_ff_acodec = self.settings.ffmpeg_audio_codec.copy()
        self.set_ff_abitrate = self.settings.ffmpeg_audio_bitrate.copy()
        self.set_move_completed = self.settings.move_completed_to.copy()
        self.set_enable_resume = self.settings.enable_resume
        self.set_allow_segments = self.settings.allow_segments
        self.set_use_categories = self.settings.use_categories
        self.set_force_ipv4 = self.settings.force_ipv4
        self.set_force_ipv6 = self.settings.force_ipv6
        self.set_notifications = self.settings.notifications_enabled
        self.set_clipboard = self.settings.clipboard_monitor
        self.set_scheduler = self.settings.download_scheduler_enabled
        self.set_yt_write_subs = self.settings.yt_write_subs
        self.set_yt_write_auto_subs = self.settings.yt_write_auto_subs
        self.set_yt_embed_subs = self.settings.yt_embed_subs
        self.set_yt_embed_metadata = self.settings.yt_embed_metadata
        self.set_yt_embed_thumbnail = self.settings.yt_embed_thumbnail
        self.set_yt_write_description = self.settings.yt_write_description
        self.set_yt_write_info_json = self.settings.yt_write_info_json
        self.set_yt_write_comments = self.settings.yt_write_comments
        self.set_yt_restrict_filenames = self.settings.yt_restrict_filenames
        self.set_yt_no_overwrites = self.settings.yt_no_overwrites
        self.set_yt_geo_bypass = self.settings.yt_geo_bypass
        self.set_yt_netrc = self.settings.yt_netrc
        self.set_yt_remove_sponsorblock = self.settings.yt_remove_sponsorblock
        self.set_yt_legacy_connect = self.settings.yt_legacy_server_connect
        self.set_yt_no_check_certs = self.settings.yt_no_check_certificates
        self.set_auto_rename = self.settings.auto_rename_duplicates
        self.set_verify_ssl = self.settings.verify_ssl
        self.set_yt_audio_only = self.settings.yt_audio_only
        if(self.settings.theme.equals_view(string_view("dark"))) { self.set_theme = 2u8 }
        else { self.set_theme = 1u8 }
    }

    public func submit_settings(&mut self, ctx : &mut UiCtx) {
        self.sync_settings_fields(ctx)
        var conc = cdm_parse_int(self.set_concurrent.to_view(), self.settings.max_concurrent)
        var segs = cdm_parse_int(self.set_segments.to_view(), self.settings.max_segments)
        var speed = cdm_parse_int(self.set_speed.to_view(), self.settings.speed_limit_kbps as int)
        var retries = cdm_parse_int(self.set_retries.to_view(), self.settings.max_retries)
        var rdelay = cdm_parse_int(self.set_retry_delay.to_view(), self.settings.retry_delay_ms as int)
        var ctmo = cdm_parse_int(self.set_connect_timeout.to_view(), self.settings.connect_timeout)
        var pport = cdm_parse_int(self.set_proxy_port.to_view(), self.settings.proxy_port)
        var ytmax = cdm_parse_int(self.set_yt_max.to_view(), self.settings.yt_max_playlist_items)
        var minseg = 0
        if(!cdm_parse_int_strict(self.set_min_segment.to_view(), self.settings.min_segment_size as int, &mut minseg)) { self.set_error = string("Min segment size must be a whole number"); ctx.request_view(); return }
        var maxhist = 0
        if(!cdm_parse_int_strict(self.set_max_history.to_view(), self.settings.max_history, &mut maxhist)) { self.set_error = string("Max history must be a whole number"); ctx.request_view(); return }
        var perlimit = 0
        if(!cdm_parse_int_strict(self.set_per_limit.to_view(), self.settings.bandwidth_limit_per as int, &mut perlimit)) { self.set_error = string("Per-download limit must be a whole number"); ctx.request_view(); return }
        var yt_aq = 0
        if(!cdm_parse_int_strict(self.set_yt_audio_quality.to_view(), self.settings.yt_audio_quality, &mut yt_aq)) { self.set_error = string("Audio quality must be a whole number"); ctx.request_view(); return }
        var yt_pls = 0
        if(!cdm_parse_int_strict(self.set_yt_pl_start.to_view(), self.settings.yt_playlist_start, &mut yt_pls)) { self.set_error = string("Playlist start must be a whole number"); ctx.request_view(); return }
        var yt_ple = 0
        if(!cdm_parse_int_strict(self.set_yt_pl_end.to_view(), self.settings.yt_playlist_end, &mut yt_ple)) { self.set_error = string("Playlist end must be a whole number"); ctx.request_view(); return }
        var yt_er = 0
        if(!cdm_parse_int_strict(self.set_yt_extractor_retries.to_view(), self.settings.yt_extractor_retries, &mut yt_er)) { self.set_error = string("Extractor retries must be a whole number"); ctx.request_view(); return }
        var yt_st = 0
        if(!cdm_parse_int_strict(self.set_yt_socket_timeout.to_view(), self.settings.yt_socket_timeout, &mut yt_st)) { self.set_error = string("Socket timeout must be a whole number"); ctx.request_view(); return }
        var yt_trim = 0
        if(!cdm_parse_int_strict(self.set_yt_trim.to_view(), self.settings.yt_trim_filenames, &mut yt_trim)) { self.set_error = string("Filename length limit must be a whole number"); ctx.request_view(); return }
        var maxsz = 0
        if(!cdm_parse_int_strict(self.set_max_size.to_view(), 0, &mut maxsz)) { self.set_error = string("Max download size must be a whole number"); ctx.request_view(); return }
        var mindisk = 0
        if(!cdm_parse_int_strict(self.set_min_disk.to_view(), 0, &mut mindisk)) { self.set_error = string("Min disk space must be a whole number"); ctx.request_view(); return }

        var cv = validate_max_concurrent(conc)
        if(!cv.is_ok()) { self.set_error = cv.message.copy(); ctx.request_view(); return }
        var sv = validate_max_segments(segs)
        if(!sv.is_ok()) { self.set_error = sv.message.copy(); ctx.request_view(); return }
        var slv = validate_speed_limit(speed as i64)
        if(!slv.is_ok()) { self.set_error = slv.message.copy(); ctx.request_view(); return }
        var rv = validate_max_retries(retries)
        if(!rv.is_ok()) { self.set_error = rv.message.copy(); ctx.request_view(); return }
        var rlv = validate_retry_delay(rdelay as i64)
        if(!rlv.is_ok()) { self.set_error = rlv.message.copy(); ctx.request_view(); return }
        if(ctmo <= 0) { self.set_error = string("Connect timeout must be greater than zero"); ctx.request_view(); return }
        if(pport < 0 || pport > 65535) { self.set_error = string("Proxy port must be 0-65535"); ctx.request_view(); return }
        if(ytmax < 0) { self.set_error = string("Max playlist items cannot be negative"); ctx.request_view(); return }
        if(maxsz < 0) { self.set_error = string("Max download size cannot be negative"); ctx.request_view(); return }
        if(mindisk < 0) { self.set_error = string("Min disk space cannot be negative"); ctx.request_view(); return }
        if(minseg < 0) { self.set_error = string("Min segment size cannot be negative"); ctx.request_view(); return }
        if(maxhist < 0) { self.set_error = string("Max history cannot be negative"); ctx.request_view(); return }
        var plv = validate_speed_limit(perlimit as i64)
        if(!plv.is_ok()) { self.set_error = plv.message.copy(); ctx.request_view(); return }
        if(yt_aq < 0 || yt_aq > 10) { self.set_error = string("Audio quality must be 0-10"); ctx.request_view(); return }
        if(yt_pls < 0) { self.set_error = string("Playlist start cannot be negative"); ctx.request_view(); return }
        if(yt_ple < 0) { self.set_error = string("Playlist end cannot be negative"); ctx.request_view(); return }
        if(yt_er < 0) { self.set_error = string("Extractor retries cannot be negative"); ctx.request_view(); return }
        if(yt_st <= 0) { self.set_error = string("Socket timeout must be greater than zero"); ctx.request_view(); return }
        if(yt_trim < 0) { self.set_error = string("Filename length limit cannot be negative"); ctx.request_view(); return }
        if(self.set_force_ipv4 && self.set_force_ipv6) { self.set_error = string("IPv4 and IPv6 cannot both be forced"); ctx.request_view(); return }
        if(self.set_temp_folder.size() > 0u) {
            var tv = validate_directory(self.set_temp_folder.to_view())
            if(!tv.is_ok()) { self.set_error = tv.message.copy(); ctx.request_view(); return }
        }
        if(self.set_move_completed.size() > 0u) {
            var mv = validate_directory(self.set_move_completed.to_view())
            if(!mv.is_ok()) { self.set_error = mv.message.copy(); ctx.request_view(); return }
        }
        if(self.set_yt_ffmpeg.size() > 0u) {
            var fv = validate_directory(self.set_yt_ffmpeg.to_view())
            if(!fv.is_ok()) { self.set_error = fv.message.copy(); ctx.request_view(); return }
        }
        if(self.set_sched_start.size() > 0u && !cdm_valid_hhmm(self.set_sched_start.to_view())) { self.set_error = string("Scheduler start must be HH:MM"); ctx.request_view(); return }
        if(self.set_sched_end.size() > 0u && !cdm_valid_hhmm(self.set_sched_end.to_view())) { self.set_error = string("Scheduler end must be HH:MM"); ctx.request_view(); return }
        if(self.set_scheduler && (self.set_sched_start.size() == 0u || self.set_sched_end.size() == 0u)) { self.set_error = string("Scheduler needs a start and end time"); ctx.request_view(); return }
        // The download folder is always non-empty in the live manager, so an
        // empty field is rejected rather than persisted as "" while the manager
        // keeps the old directory.
        if(self.set_dir.size() == 0u) { self.set_error = string("Download folder cannot be empty"); ctx.request_view(); return }
        var dv = validate_directory(self.set_dir.to_view())
        if(!dv.is_ok()) { self.set_error = dv.message.copy(); ctx.request_view(); return }

        self.settings.download_dir = self.set_dir.copy()
        self.settings.max_concurrent = conc
        self.settings.max_segments = segs
        self.settings.speed_limit_kbps = speed as i64
        self.settings.max_retries = retries
        self.settings.retry_delay_ms = rdelay as i64
        self.settings.duplicate_action = self.set_duplicate as int
        self.settings.auto_resume_failed = self.set_auto_resume
        self.settings.user_agent = self.set_user_agent.copy()
        self.settings.cookie_file = self.set_cookie_file.copy()
        self.settings.connect_timeout = ctmo
        self.settings.proxy_host = self.set_proxy_host.copy()
        self.settings.proxy_port = pport
        self.settings.max_download_size = maxsz as i64
        self.settings.min_disk_space_mb = mindisk
        self.settings.post_download_cmd = self.set_post_cmd.copy()
        self.settings.yt_quality = self.set_yt_quality.copy()
        self.settings.yt_format = self.set_yt_format.copy()
        self.settings.yt_max_playlist_items = ytmax
        self.settings.yt_proxy = self.set_yt_proxy.copy()
        self.settings.min_segment_size = minseg as i64
        self.settings.temporary_folder = self.set_temp_folder.copy()
        self.settings.referer_header = self.set_referer.copy()
        self.settings.auth_header = self.set_auth.copy()
        self.settings.filename_template = self.set_filename_template.copy()
        self.settings.checksum = self.set_checksum.copy()
        self.settings.language = self.set_language.copy()
        self.settings.max_history = maxhist
        self.settings.download_scheduler_start = self.set_sched_start.copy()
        self.settings.download_scheduler_end = self.set_sched_end.copy()
        self.settings.bandwidth_limit_per = perlimit as i64
        self.settings.yt_output_template = self.set_yt_output.copy()
        self.settings.yt_audio_format = self.set_yt_audio_format.copy()
        self.settings.yt_audio_quality = yt_aq
        self.settings.yt_recode_video = self.set_yt_recode.copy()
        self.settings.yt_merge_output_format = self.set_yt_merge.copy()
        self.settings.yt_sub_langs = self.set_yt_sub_langs.copy()
        self.settings.yt_convert_subs = self.set_yt_convert_subs.copy()
        self.settings.yt_playlist_start = yt_pls
        self.settings.yt_playlist_end = yt_ple
        self.settings.yt_playlist_items = self.set_yt_pl_items.copy()
        self.settings.yt_geo_bypass_country = self.set_yt_geo_country.copy()
        self.settings.yt_extractor_retries = yt_er
        self.settings.yt_socket_timeout = yt_st
        self.settings.yt_username = self.set_yt_username.copy()
        self.settings.yt_password = self.set_yt_password.copy()
        self.settings.yt_exec_cmd = self.set_yt_exec.copy()
        self.settings.yt_ffmpeg_location = self.set_yt_ffmpeg.copy()
        self.settings.yt_sponsorblock_mark = self.set_yt_sb_mark.copy()
        self.settings.yt_source_address = self.set_yt_source_addr.copy()
        self.settings.yt_trim_filenames = yt_trim
        self.settings.ffmpeg_video_codec = self.set_ff_vcodec.copy()
        self.settings.ffmpeg_audio_codec = self.set_ff_acodec.copy()
        self.settings.ffmpeg_audio_bitrate = self.set_ff_abitrate.copy()
        self.settings.move_completed_to = self.set_move_completed.copy()
        self.settings.enable_resume = self.set_enable_resume
        self.settings.allow_segments = self.set_allow_segments
        self.settings.use_categories = self.set_use_categories
        self.settings.force_ipv4 = self.set_force_ipv4
        self.settings.force_ipv6 = self.set_force_ipv6
        self.settings.notifications_enabled = self.set_notifications
        self.settings.clipboard_monitor = self.set_clipboard
        self.settings.download_scheduler_enabled = self.set_scheduler
        self.settings.yt_write_subs = self.set_yt_write_subs
        self.settings.yt_write_auto_subs = self.set_yt_write_auto_subs
        self.settings.yt_embed_subs = self.set_yt_embed_subs
        self.settings.yt_embed_metadata = self.set_yt_embed_metadata
        self.settings.yt_embed_thumbnail = self.set_yt_embed_thumbnail
        self.settings.yt_write_description = self.set_yt_write_description
        self.settings.yt_write_info_json = self.set_yt_write_info_json
        self.settings.yt_write_comments = self.set_yt_write_comments
        self.settings.yt_restrict_filenames = self.set_yt_restrict_filenames
        self.settings.yt_no_overwrites = self.set_yt_no_overwrites
        self.settings.yt_geo_bypass = self.set_yt_geo_bypass
        self.settings.yt_netrc = self.set_yt_netrc
        self.settings.yt_remove_sponsorblock = self.set_yt_remove_sponsorblock
        self.settings.yt_legacy_server_connect = self.set_yt_legacy_connect
        self.settings.yt_no_check_certificates = self.set_yt_no_check_certs
        self.settings.auto_rename_duplicates = self.set_auto_rename
        self.settings.verify_ssl = self.set_verify_ssl
        self.settings.yt_audio_only = self.set_yt_audio_only
        if(self.set_theme == 2u8) {
            self.settings.theme = string::make("dark")
            self.theme_dark = true
            ctx.set_theme_mode(ThemeMode.Dark)
        } else {
            self.settings.theme = string::make("light")
            self.theme_dark = false
            ctx.set_theme_mode(ThemeMode.Light)
        }

        self.apply_category_overrides()
        unsafe { apply_settings_to_dm(&mut *self.dm, &self.settings) }
        if(!save_settings(&self.settings)) {
            self.set_error = string("Could not save settings to disk.")
            ctx.request_view()
            return
        }
        self.settings_open = false
        self.show_toast(string_view("Settings saved"), ToastTone.Success, ctx)
    }

    // ---- settings file/folder pickers ----
    // The native GTK chooser is non-blocking: `open` creates it and returns;
    // the GTK loop delivers the response into the handle, and `poll_file_dialog`
    // (driven by Frame events, which keep being requested while it is pending)
    // consumes it. Never block the UI thread with `run_modal` here.

    func close_file_dialog(&mut self) {
        self.file_dialog.close()
        self.file_dialog_kind = FD_NONE
    }

    // First non-space character of a view (0 when the view is all whitespace).
    func first_non_space(sv : string_view) : char {
        var i : size_t = 0u
        while(i < sv.size()) {
            var c = sv.at(i)
            if(c != ' ' && c != '\n' && c != '\t' && c != '\r') { return c }
            i = i + 1u
        }
        return '\0'
    }

    // A folder picker is a save chooser with a placeholder name: GTK's file
    // chooser API here only exposes OPEN/SAVE, so the user navigates into the
    // wanted folder and accepts; the folder is the placeholder's parent.
    func folder_of_picked(p : string_view) : string {
        var pb = path::PathBuf.from_view(p)
        if(fs::is_dir(&pb.as_path())) { return p.to_string() }
        return path::raw::parent(p)
    }

    public func begin_file_pick(&mut self, kind : u8, ctx : &mut UiCtx) {
        self.close_file_dialog()
        var title = string_view::make("Choose folder")
        var start_name = string()
        var start_dir = string()
        var save = true
        var filters = vector<ui_native::NativeFileFilter>()
        if(kind == FD_EXPORT_SETTINGS) {
            title = string_view::make("Export settings")
            save = true
            start_name = string::make("cdm-settings.json")
            start_dir = self.settings.download_dir.copy()
            filters.push(ui_native::NativeFileFilter.filter("JSON settings", "*.json"))
            filters.push(ui_native::NativeFileFilter.filter("All files", "*"))
        } else if(kind == FD_IMPORT_SETTINGS) {
            title = string_view::make("Import settings")
            save = false
            start_dir = self.settings.download_dir.copy()
            filters.push(ui_native::NativeFileFilter.filter("JSON settings", "*.json"))
            filters.push(ui_native::NativeFileFilter.filter("All files", "*"))
        } else {
            start_name = string::make(".cdm-folder-pick")
            if(kind == FD_DOWNLOAD_DIR) { start_dir = self.set_dir.copy() }
            else if(kind == FD_TEMP_DIR) { start_dir = self.set_temp_folder.copy() }
            else if(kind == FD_MOVE_COMPLETED) { start_dir = self.set_move_completed.copy() }
        }
        var r = ui_native::GtkFileDialog.open(title, filters.as_span(), save, null, start_name.to_view())
        switch(r) {
            Ok(fd) => {
                var fd_mut = fd
                if(start_dir.size() > 0u) {
                    var _set = fd_mut.set_start_folder(start_dir.to_view())
                }
                self.file_dialog = fd_mut
                self.file_dialog_kind = kind
            }
            Err(e) => {
                self.set_error = string::make("Could not open the file picker.")
            }
        }
        ctx.request_frame()
        ctx.request_view()
    }

    public func poll_file_dialog(&mut self, ctx : &mut UiCtx) {
        if(self.file_dialog_kind == FD_NONE) { return }
        if(self.file_dialog.is_pending()) {
            ctx.request_frame()
            return
        }
        var status = self.file_dialog.status()
        var picked = string()
        if(status == ui_native::NativeDialogStatus.Accepted) {
            var p = self.file_dialog.take_path()
            if(p is Option.Some) {
                var Some(v) = p else unsafe { unreachable }
                picked = v
            }
        }
        var kind = self.file_dialog_kind
        self.file_dialog.close()
        self.file_dialog_kind = FD_NONE
        if(picked.size() > 0u) {
            self.apply_picked_path(kind, picked.to_view(), ctx)
        } else if(status == ui_native::NativeDialogStatus.Failed) {
            self.set_error = string::make("The file picker returned no path.")
            ctx.request_view()
        }
    }

    func apply_picked_path(&mut self, kind : u8, picked : string_view, ctx : &mut UiCtx) {
        if(kind == FD_DOWNLOAD_DIR) { self.set_dir = folder_of_picked(picked) }
        else if(kind == FD_TEMP_DIR) { self.set_temp_folder = folder_of_picked(picked) }
        else if(kind == FD_MOVE_COMPLETED) { self.set_move_completed = folder_of_picked(picked) }
        else if(kind == FD_EXPORT_SETTINGS) {
            var _ok = self.export_settings_to(picked)
        } else if(kind == FD_IMPORT_SETTINGS) {
            var _ok = self.import_settings_from(picked)
        }
        ctx.request_view()
    }

    // File I/O is split out of the dialog handlers so tests can drive a full
    // export/import round-trip against temp paths without a real GTK dialog.
    public func export_settings_to(&mut self, file : string_view) : bool {
        var data = unsafe { settings_json(&*self.dm) }
        var fs_path = file.to_string()
        unsafe {
            var f = fopen(fs_path.data(), "w")
            if(f == null) {
                self.set_error = string::make("Could not write the settings file.")
                return false
            }
            var n = fwrite(data.data() as *mut u8, 1, data.size(), f)
            fclose(f)
            if(n != data.size()) {
                self.set_error = string::make("Could not write the whole settings file.")
                return false
            }
        }
        self.set_error = string()
        self.set_notice = string::make("Settings exported.")
        return true
    }

    public func import_settings_from(&mut self, file : string_view) : bool {
        var pb = path::PathBuf.from_view(file)
        var rd = fs::read_to_string(&pb.as_path())
        if(rd is Result.Err) {
            self.set_error = string::make("Could not read the settings file.")
            return false
        }
        var Ok(text_data) = rd else unsafe { unreachable }
        if(first_non_space(text_data.to_view()) != '{') {
            self.set_error = string::make("The settings file is not a JSON object.")
            return false
        }
        var imported = CdmSettings()
        var ok = parse_settings_json(text_data.data() as *u8, text_data.size(), &mut imported)
        if(!ok) {
            self.set_error = string::make("Could not parse the settings file.")
            return false
        }
        self.settings = imported
        // Re-populating from the imported settings also refreshes every dialog
        // field and clears the previous error/notice.
        self.open_settings()
        unsafe { apply_settings_to_dm(&mut *self.dm, &self.settings) }
        self.set_notice = string::make("Settings imported. Review and Save to keep them.")
        return true
    }

    // Store the five editable category overrides. An empty field means "use
    // the built-in default", so the key is erased instead of persisted as "".
    func apply_category_overrides(&mut self) {
        var dk = string::make("documents")
        var pk = string::make("programs")
        var vk = string::make("video")
        var mk = string::make("music")
        var ck = string::make("compressed")
        if(self.set_cat_docs.size() > 0u) { self.settings.category_dirs.insert(dk.copy(), self.set_cat_docs.copy()) }
        else { var _ = self.settings.category_dirs.erase(&dk) }
        if(self.set_cat_programs.size() > 0u) { self.settings.category_dirs.insert(pk.copy(), self.set_cat_programs.copy()) }
        else { var _ = self.settings.category_dirs.erase(&pk) }
        if(self.set_cat_video.size() > 0u) { self.settings.category_dirs.insert(vk.copy(), self.set_cat_video.copy()) }
        else { var _ = self.settings.category_dirs.erase(&vk) }
        if(self.set_cat_music.size() > 0u) { self.settings.category_dirs.insert(mk.copy(), self.set_cat_music.copy()) }
        else { var _ = self.settings.category_dirs.erase(&mk) }
        if(self.set_cat_compressed.size() > 0u) { self.settings.category_dirs.insert(ck.copy(), self.set_cat_compressed.copy()) }
        else { var _ = self.settings.category_dirs.erase(&ck) }
    }

    public func toggle_theme(&mut self, ctx : &mut UiCtx) {
        if(self.theme_dark) {
            self.theme_dark = false
            ctx.set_theme_mode(ThemeMode.Light)
            self.settings.theme = string::make("light")
        } else {
            self.theme_dark = true
            ctx.set_theme_mode(ThemeMode.Dark)
            self.settings.theme = string::make("dark")
        }
        var _saved = save_settings(&self.settings)
    }

    // ---- confirmation dialogs ----
    // Destructive actions (remove, restart, delete file, clear finished) only
    // open a dialog; `perform_confirm` runs the action once the user accepts.
    public func open_confirm(&mut self, kind : u8, slot : u32, title : string_view, desc : string_view, ctx : &mut UiCtx) {
        self.confirm_open = true
        self.confirm_kind = kind
        self.confirm_slot = slot
        self.confirm_title.clear()
        self.confirm_title.append_view(&title)
        self.confirm_desc.clear()
        self.confirm_desc.append_view(&desc)
        ctx.request_view()
    }

    public func close_confirm(&mut self, ctx : &mut UiCtx) {
        self.confirm_open = false
        self.confirm_kind = CONFIRM_NONE
        self.confirm_slot = NO_SLOT
        ctx.request_view()
    }

    public func perform_confirm(&mut self, ctx : &mut UiCtx) {
        var kind = self.confirm_kind
        var slot = self.confirm_slot
        self.confirm_open = false
        self.confirm_kind = CONFIRM_NONE
        self.confirm_slot = NO_SLOT
        if(kind == CONFIRM_CLEAR_FINISHED) {
            var n = unsafe { clear_finished(&mut *self.dm) }
            if(n > 0) { self.show_toast(string_view("Finished downloads cleared"), ToastTone.Info, ctx) }
            else { self.show_toast(string_view("Nothing to clear"), ToastTone.Info, ctx) }
        } else {
            var id = string()
            if(slot < self.slot_ids.size()) { unsafe { id = self.slot_ids.get_ptr(slot as size_t).copy() } }
            if(id.size() > 0u) {
                if(kind == CONFIRM_REMOVE) {
                    unsafe { remove_task(&mut *self.dm, &id) }
                    self.show_toast(string_view("Removed from list"), ToastTone.Info, ctx)
                } else if(kind == CONFIRM_RESTART) {
                    var ok = unsafe { restart_task(&mut *self.dm, &id) }
                    if(ok) { self.show_toast(string_view("Restarted"), ToastTone.Info, ctx) } else { self.show_toast(string_view("Cannot restart this item"), ToastTone.Warning, ctx) }
                } else if(kind == CONFIRM_REMOVE_FILE) {
                    unsafe { remove_task_file(&mut *self.dm, &id, true) }
                    self.show_toast(string_view("File deleted"), ToastTone.Info, ctx)
                }
            }
        }
        self.poll()
        ctx.request_view()
    }

    // ---- per-item actions ----
    func do_item_action(&mut self, slot : u32, action : u32, ctx : &mut UiCtx) {
        var id = string()
        if(slot < self.slot_ids.size()) {
            unsafe { id = self.slot_ids.get_ptr(slot as size_t).copy() }
        }
        if(id.size() == 0u) { return }
        var st = -1
        var path = string()
        var dir = string()
        var found = false
        unsafe {
            var snap = vector<DownloadItem>()
            snapshot_into(&mut *self.dm, &mut snap)
            var i : size_t = 0u
            while(i < snap.size()) {
                var s_it = snap.get_ptr(i)
                if(s_it.id.equals(&id)) {
                    st = s_it.state
                    path = s_it.local_path()
                    dir = s_it.dir.copy()
                    found = true
                    break
                }
                i = i + 1u
            }
        }
        // The item was removed (or the slot was never live): nothing to do.
        if(!found) { return }
        if(action == ACT_MENU) {
            if(self.menu_slot == slot) { self.menu_slot = NO_SLOT } else { self.menu_slot = slot }
            ctx.request_view()
            return
        }
        // Any other action closes the overflow menu.
        self.menu_slot = NO_SLOT
        if(action == ACT_PAUSE) {
            unsafe { pause_task(&mut *self.dm, &id) }
            self.show_toast(string_view("Paused"), ToastTone.Info, ctx)
        } else if(action == ACT_RESUME) {
            unsafe { resume_task(&mut *self.dm, &id) }
            self.show_toast(string_view("Resumed"), ToastTone.Info, ctx)
        } else if(action == ACT_CANCEL) {
            unsafe { cancel_task(&mut *self.dm, &id) }
            self.show_toast(string_view("Cancelled"), ToastTone.Warning, ctx)
        } else if(action == ACT_RETRY) {
            var ok = unsafe { retry_task(&mut *self.dm, &id) }
            if(ok) { self.show_toast(string_view("Retrying"), ToastTone.Info, ctx) } else { self.show_toast(string_view("Cannot retry this item"), ToastTone.Warning, ctx) }
        } else if(action == ACT_RESTART) {
            self.open_confirm(CONFIRM_RESTART, slot, string_view("Restart this download?"), string_view("The existing file and partial data are deleted, then the download starts over."), ctx)
            return
        } else if(action == ACT_REMOVE) {
            self.open_confirm(CONFIRM_REMOVE, slot, string_view("Remove from the list?"), string_view("The item leaves the queue. The file on disk is kept."), ctx)
            return
        } else if(action == ACT_REMOVE_FILE) {
            self.open_confirm(CONFIRM_REMOVE_FILE, slot, string_view("Delete the downloaded file?"), string_view("The file and any partial data are deleted from disk and the item is removed. This cannot be undone."), ctx)
            return
        } else if(action == ACT_OPEN) {
            if(st == STATE_DONE) { self.launch(path.to_view()) } else { self.show_toast(string_view("File is not finished yet"), ToastTone.Warning, ctx) }
        } else if(action == ACT_FOLDER) {
            self.launch(dir.to_view())
        } else if(action == ACT_EDIT) {
            self.open_edit(&id)
        } else if(action == ACT_CHANGE_URL) {
            self.open_change(&id)
        }
        self.poll()
        ctx.request_view()
    }

    func launch(&mut self, target : string_view) {
        if(target.size() == 0u) { return }
        var prog = string::make("xdg-open")
        var arg = target.to_string()
        var cmd = process::Command.new(std::str::make_string(&prog))
        var _a = cmd.arg(std::str::make_string(&arg))
        var _o = cmd.stdout(process::Stdio.Inherit())
        var _e = cmd.stderr(process::Stdio.Inherit())
        var _r = cmd.output()
    }

    // ---- command dispatch ----
    public func handle_command(&mut self, id : u32, ctx : &mut UiCtx) {
        if(id >= CMD_ITEM_BASE) {
            var rel = id - CMD_ITEM_BASE
            var action = rel % ACTION_STRIDE
            var slot = rel / ACTION_STRIDE
            self.do_item_action(slot, action, ctx)
            return
        }
        if(id == CMD_ADD_OPEN) { self.open_add(ctx) }
        else if(id == CMD_ADD_SUBMIT) { self.submit_add(ctx) }
        else if(id == CMD_ADD_CANCEL) { self.add_open = false; ctx.request_view() }
        else if(id == CMD_SETTINGS_OPEN) { self.open_settings(); ctx.request_view() }
        else if(id == CMD_SETTINGS_SAVE) { self.close_file_dialog(); self.submit_settings(ctx) }
        else if(id == CMD_SETTINGS_CANCEL) { self.close_file_dialog(); self.settings_open = false; ctx.request_view() }
        else if(id == CMD_BROWSE_DIR) { self.begin_file_pick(FD_DOWNLOAD_DIR, ctx) }
        else if(id == CMD_BROWSE_TEMP) { self.begin_file_pick(FD_TEMP_DIR, ctx) }
        else if(id == CMD_BROWSE_MOVE) { self.begin_file_pick(FD_MOVE_COMPLETED, ctx) }
        else if(id == CMD_SETTINGS_EXPORT) { self.begin_file_pick(FD_EXPORT_SETTINGS, ctx) }
        else if(id == CMD_SETTINGS_IMPORT) { self.begin_file_pick(FD_IMPORT_SETTINGS, ctx) }
        else if(id == CMD_THEME_TOGGLE) { self.toggle_theme(ctx) }
        else if(id == CMD_SEARCH_CLEAR) { self.search = string(); var _c = ctx.set_text(text_input_edit_key(k_search()), string_view("")) }
        else if(id == CMD_TOAST_CLOSE) { self.toast_open = false }
        else if(id == CMD_MENU_CLOSE) { self.menu_slot = NO_SLOT; ctx.request_view() }
        else if(id == CMD_EDIT_SUBMIT) { self.submit_edit(ctx) }
        else if(id == CMD_EDIT_CANCEL) { self.edit_open = false; ctx.request_view() }
        else if(id == CMD_CHANGE_SUBMIT) { self.submit_change(ctx) }
        else if(id == CMD_CHANGE_CANCEL) { self.change_open = false; ctx.request_view() }
        else if(id == CMD_SET_VERIFY_SSL) { self.set_verify_ssl = !self.set_verify_ssl }
        else if(id == CMD_SET_YT_AUDIO_ONLY) { self.set_yt_audio_only = !self.set_yt_audio_only }
        else if(id == CMD_SET_ENABLE_RESUME) { self.set_enable_resume = !self.set_enable_resume }
        else if(id == CMD_SET_ALLOW_SEGMENTS) { self.set_allow_segments = !self.set_allow_segments }
        else if(id == CMD_SET_USE_CATEGORIES) { self.set_use_categories = !self.set_use_categories }
        else if(id == CMD_SET_FORCE_IPV4) { self.set_force_ipv4 = !self.set_force_ipv4 }
        else if(id == CMD_SET_FORCE_IPV6) { self.set_force_ipv6 = !self.set_force_ipv6 }
        else if(id == CMD_SET_NOTIFICATIONS) { self.set_notifications = !self.set_notifications }
        else if(id == CMD_SET_CLIPBOARD) { self.set_clipboard = !self.set_clipboard }
        else if(id == CMD_SET_SCHEDULER) { self.set_scheduler = !self.set_scheduler }
        else if(id == CMD_SET_YT_WRITE_SUBS) { self.set_yt_write_subs = !self.set_yt_write_subs }
        else if(id == CMD_SET_YT_WRITE_AUTO_SUBS) { self.set_yt_write_auto_subs = !self.set_yt_write_auto_subs }
        else if(id == CMD_SET_YT_EMBED_SUBS) { self.set_yt_embed_subs = !self.set_yt_embed_subs }
        else if(id == CMD_SET_YT_EMBED_METADATA) { self.set_yt_embed_metadata = !self.set_yt_embed_metadata }
        else if(id == CMD_SET_YT_EMBED_THUMBNAIL) { self.set_yt_embed_thumbnail = !self.set_yt_embed_thumbnail }
        else if(id == CMD_SET_YT_WRITE_DESCRIPTION) { self.set_yt_write_description = !self.set_yt_write_description }
        else if(id == CMD_SET_YT_WRITE_INFO_JSON) { self.set_yt_write_info_json = !self.set_yt_write_info_json }
        else if(id == CMD_SET_YT_WRITE_COMMENTS) { self.set_yt_write_comments = !self.set_yt_write_comments }
        else if(id == CMD_SET_YT_RESTRICT_FILENAMES) { self.set_yt_restrict_filenames = !self.set_yt_restrict_filenames }
        else if(id == CMD_SET_YT_NO_OVERWRITES) { self.set_yt_no_overwrites = !self.set_yt_no_overwrites }
        else if(id == CMD_SET_YT_GEO_BYPASS) { self.set_yt_geo_bypass = !self.set_yt_geo_bypass }
        else if(id == CMD_SET_YT_NETRC) { self.set_yt_netrc = !self.set_yt_netrc }
        else if(id == CMD_SET_YT_REMOVE_SPONSORBLOCK) { self.set_yt_remove_sponsorblock = !self.set_yt_remove_sponsorblock }
        else if(id == CMD_SET_YT_LEGACY_CONNECT) { self.set_yt_legacy_connect = !self.set_yt_legacy_connect }
        else if(id == CMD_SET_YT_NO_CHECK_CERTS) { self.set_yt_no_check_certs = !self.set_yt_no_check_certs }
        else if(id == CMD_SET_AUTO_RENAME) { self.set_auto_rename = !self.set_auto_rename }
        else if(id == CMD_CLEAR_FINISHED) { self.open_confirm(CONFIRM_CLEAR_FINISHED, NO_SLOT, string_view("Clear finished downloads?"), string_view("Completed, failed and cancelled items are removed from the list. Files already on disk are kept."), ctx) }
        else if(id == CMD_CONFIRM_OK) { self.perform_confirm(ctx) }
        else if(id == CMD_CONFIRM_CANCEL) { self.close_confirm(ctx) }
        else if(id == CMD_SET_THEME_BASE) { self.set_theme = 1u8 }
        else if(id == CMD_SET_THEME_BASE + 1u32) { self.set_theme = 2u8 }
        else if(id == CMD_YT_INFO) { self.open_yt(ctx) }
        else if(id == CMD_TOOLS_INFO) { self.open_tools(ctx) }
        else if(id == CMD_YT_FETCH) { self.fetch_yt_info(ctx) }
        else if(id == CMD_YT_CANCEL_INFO) { self.cancel_yt_info(ctx) }
        else if(id == CMD_YT_CLOSE) { self.close_yt(ctx) }
        else if(id == CMD_YT_START) { self.start_yt_download(ctx) }
        else if(id == CMD_YT_DOWNLOAD_CANCEL) { self.cancel_yt_download(ctx) }
        else if(id == CMD_YT_AUTO_MERGE) { self.yt_auto_merge = !self.yt_auto_merge; ctx.request_view() }
        else if(id == CMD_YT_DELETE_SEPARATE) { self.yt_delete_separate = !self.yt_delete_separate; ctx.request_view() }
        else if(id == CMD_YT_SELECT_ALL) { self.select_all_yt_entries(true, ctx) }
        else if(id == CMD_YT_DESELECT_ALL) { self.select_all_yt_entries(false, ctx) }
        else if(id == CMD_TOOLS_CLOSE) { self.tools_open = false; ctx.request_view() }
        else if(id == CMD_TOOLS_INSTALL_YTDLP) { self.install_tool(0, ctx) }
        else if(id == CMD_TOOLS_INSTALL_FFMPEG) { self.install_tool(1, ctx) }
        else if(id == CMD_PL_TOGGLE) { self.yt_pl_expanded = !self.yt_pl_expanded; ctx.request_view() }
        else if(pl_retry_cmd(id)) { self.retry_pl_item((id - CMD_PL_RETRY_BASE) as int, ctx) }
        else if(pl_open_cmd(id)) { self.open_pl_item((id - CMD_PL_OPEN_BASE) as int, ctx) }
        else if(yt_entry_cmd(id)) { self.toggle_yt_entry((id - CMD_YT_ENTRY_BASE) as int, ctx) }
        else if(yt_video_cmd(id)) { self.yt_selected_video = (id - CMD_YT_VIDEO_BASE) as int - 1; ctx.request_view() }
        else if(yt_audio_cmd(id)) { self.yt_selected_audio = (id - CMD_YT_AUDIO_BASE) as int - 1; ctx.request_view() }
        else if(id >= CMD_YT_MODE_BASE && id < CMD_YT_MODE_BASE + 3u32) { self.yt_format_mode = (id - CMD_YT_MODE_BASE) as u8; ctx.request_view() }
        else if(id >= CMD_YT_MINQ_BASE && id < CMD_YT_MINQ_BASE + 7u32) { self.yt_min_quality = yt_quality_at((id - CMD_YT_MINQ_BASE) as int); ctx.request_view() }
        else if(id >= CMD_YT_MAXQ_BASE && id < CMD_YT_MAXQ_BASE + 7u32) { self.yt_max_quality = yt_quality_at((id - CMD_YT_MAXQ_BASE) as int); ctx.request_view() }
        else if(id >= CMD_YT_RETRIES_BASE && id < CMD_YT_RETRIES_BASE + 5u32) { self.yt_max_retries = yt_retries_at((id - CMD_YT_RETRIES_BASE) as int); ctx.request_view() }
        else if(id == CMD_AUTO_RESUME) { self.set_auto_resume = !self.set_auto_resume }
        else if(id >= CMD_ADD_CAT_BASE && id < CMD_ADD_CAT_BASE + 6u32) { self.add_category = (id - CMD_ADD_CAT_BASE) as u8 }
        else if(id >= CMD_EDIT_CAT_BASE && id < CMD_EDIT_CAT_BASE + 6u32) { self.edit_category = (id - CMD_EDIT_CAT_BASE) as u8 }
        else if(id >= CMD_DUPLICATE_BASE && id < CMD_DUPLICATE_BASE + 3u32) { self.set_duplicate = (id - CMD_DUPLICATE_BASE) as u8 }
        else if(id >= CMD_SORT_BASE && id < CMD_SORT_BASE + 3u32) { self.sort_mode = (id - CMD_SORT_BASE) as u8 }
        else if(id == CMD_SORT_CYCLE) { self.sort_mode = (self.sort_mode + 1u8) % 3u8; ctx.request_view() }
        // A state filter and a category filter are alternative views of the
        // queue, not independent ones: selecting one clears the other so the
        // sidebar never shows two different rows as selected.
        else if(id >= CMD_FILTER_BASE && id < CMD_FILTER_BASE + 5u32) { self.filter = (id - CMD_FILTER_BASE) as u8; self.category_filter = -1 }
        else if(id >= CMD_CAT_BASE && id < CMD_CAT_BASE + 7u32) { self.category_filter = (id - CMD_CAT_BASE) as int - 1; self.filter = 0u8 }
        else if(id == CMD_RESET_FILTERS) {
            self.filter = 0u8
            self.category_filter = -1
            self.search = string()
            var _c = ctx.set_text(text_input_edit_key(k_search()), string_view(""))
            ctx.request_view()
        }
        else if(id == CMD_SIDEBAR_SCHEDULER) {
            self.settings.download_scheduler_enabled = !self.settings.download_scheduler_enabled
            var _saved = save_settings(&self.settings)
            if(self.settings.download_scheduler_enabled) { self.show_toast(string_view("Scheduler on"), ToastTone.Info, ctx) }
            else { self.show_toast(string_view("Scheduler off"), ToastTone.Info, ctx) }
            ctx.request_view()
        }
    }

    public func on_focus(&mut self, k : Key, ctx : &mut UiCtx) {
        if(k.equals_key(k_add_url())) { self.focus_edit(ctx, k, self.add_url.to_view()) }
        else if(k.equals_key(k_add_dir())) { self.focus_edit(ctx, k, self.add_dir.to_view()) }
        else if(k.equals_key(k_add_name())) { self.focus_edit(ctx, k, self.add_filename.to_view()) }
        else if(k.equals_key(k_add_priority())) { self.focus_edit(ctx, k, self.add_priority.to_view()) }
        else if(k.equals_key(k_add_segments())) { self.focus_edit(ctx, k, self.add_segments.to_view()) }
        else if(k.equals_key(k_add_speed())) { self.focus_edit(ctx, k, self.add_speed.to_view()) }
        else if(k.equals_key(k_set_dir())) { self.focus_edit(ctx, k, self.set_dir.to_view()) }
        else if(k.equals_key(k_set_concurrent())) { self.focus_edit(ctx, k, self.set_concurrent.to_view()) }
        else if(k.equals_key(k_set_segments())) { self.focus_edit(ctx, k, self.set_segments.to_view()) }
        else if(k.equals_key(k_set_speed())) { self.focus_edit(ctx, k, self.set_speed.to_view()) }
        else if(k.equals_key(k_set_retries())) { self.focus_edit(ctx, k, self.set_retries.to_view()) }
        else if(k.equals_key(k_set_retry_delay())) { self.focus_edit(ctx, k, self.set_retry_delay.to_view()) }
        else if(k.equals_key(k_edit_dir())) { self.focus_edit(ctx, k, self.edit_dir.to_view()) }
        else if(k.equals_key(k_edit_name())) { self.focus_edit(ctx, k, self.edit_filename.to_view()) }
        else if(k.equals_key(k_edit_priority())) { self.focus_edit(ctx, k, self.edit_priority.to_view()) }
        else if(k.equals_key(k_edit_segments())) { self.focus_edit(ctx, k, self.edit_segments.to_view()) }
        else if(k.equals_key(k_edit_speed())) { self.focus_edit(ctx, k, self.edit_speed.to_view()) }
        else if(k.equals_key(k_change_url())) { self.focus_edit(ctx, k, self.change_url_value.to_view()) }
        else if(k.equals_key(k_set_cat_docs())) { self.focus_edit(ctx, k, self.set_cat_docs.to_view()) }
        else if(k.equals_key(k_set_cat_programs())) { self.focus_edit(ctx, k, self.set_cat_programs.to_view()) }
        else if(k.equals_key(k_set_cat_video())) { self.focus_edit(ctx, k, self.set_cat_video.to_view()) }
        else if(k.equals_key(k_set_cat_music())) { self.focus_edit(ctx, k, self.set_cat_music.to_view()) }
        else if(k.equals_key(k_set_cat_compressed())) { self.focus_edit(ctx, k, self.set_cat_compressed.to_view()) }
        else if(k.equals_key(k_set_user_agent())) { self.focus_edit(ctx, k, self.set_user_agent.to_view()) }
        else if(k.equals_key(k_set_cookie_file())) { self.focus_edit(ctx, k, self.set_cookie_file.to_view()) }
        else if(k.equals_key(k_set_connect_timeout())) { self.focus_edit(ctx, k, self.set_connect_timeout.to_view()) }
        else if(k.equals_key(k_set_proxy_host())) { self.focus_edit(ctx, k, self.set_proxy_host.to_view()) }
        else if(k.equals_key(k_set_proxy_port())) { self.focus_edit(ctx, k, self.set_proxy_port.to_view()) }
        else if(k.equals_key(k_set_max_size())) { self.focus_edit(ctx, k, self.set_max_size.to_view()) }
        else if(k.equals_key(k_set_min_disk())) { self.focus_edit(ctx, k, self.set_min_disk.to_view()) }
        else if(k.equals_key(k_set_post_cmd())) { self.focus_edit(ctx, k, self.set_post_cmd.to_view()) }
        else if(k.equals_key(k_set_yt_quality())) { self.focus_edit(ctx, k, self.set_yt_quality.to_view()) }
        else if(k.equals_key(k_set_yt_format())) { self.focus_edit(ctx, k, self.set_yt_format.to_view()) }
        else if(k.equals_key(k_set_yt_max())) { self.focus_edit(ctx, k, self.set_yt_max.to_view()) }
        else if(k.equals_key(k_set_yt_proxy())) { self.focus_edit(ctx, k, self.set_yt_proxy.to_view()) }
        else if(k.equals_key(k_set_min_segment())) { self.focus_edit(ctx, k, self.set_min_segment.to_view()) }
        else if(k.equals_key(k_set_temp_folder())) { self.focus_edit(ctx, k, self.set_temp_folder.to_view()) }
        else if(k.equals_key(k_set_referer())) { self.focus_edit(ctx, k, self.set_referer.to_view()) }
        else if(k.equals_key(k_set_auth())) { self.focus_edit(ctx, k, self.set_auth.to_view()) }
        else if(k.equals_key(k_set_filename_template())) { self.focus_edit(ctx, k, self.set_filename_template.to_view()) }
        else if(k.equals_key(k_set_checksum())) { self.focus_edit(ctx, k, self.set_checksum.to_view()) }
        else if(k.equals_key(k_set_language())) { self.focus_edit(ctx, k, self.set_language.to_view()) }
        else if(k.equals_key(k_set_max_history())) { self.focus_edit(ctx, k, self.set_max_history.to_view()) }
        else if(k.equals_key(k_set_sched_start())) { self.focus_edit(ctx, k, self.set_sched_start.to_view()) }
        else if(k.equals_key(k_set_sched_end())) { self.focus_edit(ctx, k, self.set_sched_end.to_view()) }
        else if(k.equals_key(k_set_per_limit())) { self.focus_edit(ctx, k, self.set_per_limit.to_view()) }
        else if(k.equals_key(k_set_yt_output())) { self.focus_edit(ctx, k, self.set_yt_output.to_view()) }
        else if(k.equals_key(k_set_yt_audio_format())) { self.focus_edit(ctx, k, self.set_yt_audio_format.to_view()) }
        else if(k.equals_key(k_set_yt_audio_quality())) { self.focus_edit(ctx, k, self.set_yt_audio_quality.to_view()) }
        else if(k.equals_key(k_set_yt_recode())) { self.focus_edit(ctx, k, self.set_yt_recode.to_view()) }
        else if(k.equals_key(k_set_yt_merge())) { self.focus_edit(ctx, k, self.set_yt_merge.to_view()) }
        else if(k.equals_key(k_set_yt_sub_langs())) { self.focus_edit(ctx, k, self.set_yt_sub_langs.to_view()) }
        else if(k.equals_key(k_set_yt_convert_subs())) { self.focus_edit(ctx, k, self.set_yt_convert_subs.to_view()) }
        else if(k.equals_key(k_set_yt_pl_start())) { self.focus_edit(ctx, k, self.set_yt_pl_start.to_view()) }
        else if(k.equals_key(k_set_yt_pl_end())) { self.focus_edit(ctx, k, self.set_yt_pl_end.to_view()) }
        else if(k.equals_key(k_set_yt_pl_items())) { self.focus_edit(ctx, k, self.set_yt_pl_items.to_view()) }
        else if(k.equals_key(k_set_yt_geo_country())) { self.focus_edit(ctx, k, self.set_yt_geo_country.to_view()) }
        else if(k.equals_key(k_set_yt_extractor_retries())) { self.focus_edit(ctx, k, self.set_yt_extractor_retries.to_view()) }
        else if(k.equals_key(k_set_yt_socket_timeout())) { self.focus_edit(ctx, k, self.set_yt_socket_timeout.to_view()) }
        else if(k.equals_key(k_set_yt_username())) { self.focus_edit(ctx, k, self.set_yt_username.to_view()) }
        else if(k.equals_key(k_set_yt_password())) { self.focus_edit(ctx, k, self.set_yt_password.to_view()) }
        else if(k.equals_key(k_set_yt_exec())) { self.focus_edit(ctx, k, self.set_yt_exec.to_view()) }
        else if(k.equals_key(k_set_yt_ffmpeg())) { self.focus_edit(ctx, k, self.set_yt_ffmpeg.to_view()) }
        else if(k.equals_key(k_set_yt_sb_mark())) { self.focus_edit(ctx, k, self.set_yt_sb_mark.to_view()) }
        else if(k.equals_key(k_set_yt_source_addr())) { self.focus_edit(ctx, k, self.set_yt_source_addr.to_view()) }
        else if(k.equals_key(k_set_yt_trim())) { self.focus_edit(ctx, k, self.set_yt_trim.to_view()) }
        else if(k.equals_key(k_set_ff_vcodec())) { self.focus_edit(ctx, k, self.set_ff_vcodec.to_view()) }
        else if(k.equals_key(k_set_ff_acodec())) { self.focus_edit(ctx, k, self.set_ff_acodec.to_view()) }
        else if(k.equals_key(k_set_ff_abitrate())) { self.focus_edit(ctx, k, self.set_ff_abitrate.to_view()) }
        else if(k.equals_key(k_set_move_completed())) { self.focus_edit(ctx, k, self.set_move_completed.to_view()) }
        else if(k.equals_key(k_yt_url())) { self.focus_edit(ctx, k, self.yt_url.to_view()) }
        else if(k.equals_key(k_search())) { self.focus_edit(ctx, k, self.search.to_view()) }
    }
}

public impl Application for CdmUi {
    public func on_start(&mut self, frame : &FrameInfo, ctx : &mut UiCtx) : Result<Unit,UiError> {
        if(self.theme_dark) { ctx.set_theme_mode(ThemeMode.Dark) } else { ctx.set_theme_mode(ThemeMode.Light) }
        // The Ledger layout is a compact desktop density: 6/10/14 spacing keeps
        // the sidebar, table and status bar on the mockup's rhythm.
        ctx.set_density(Density.Compact)
        self.poll()
        self.last_poll_ms = ctx.now_ms()
        return Result.Ok<Unit,UiError>(Unit{})
    }

    public func update(&mut self, ev : &UiEvent, ctx : &mut UiCtx) : Result<Unit,UiError> {
        self.sync_queue_scroll(ctx)
        if(ev.kind == EventKind.Focus) { self.on_focus(ev.key, ctx) }
        if(ev.kind == EventKind.TextInput || ev.kind == EventKind.KeyDown) {
            self.sync_search(ctx)
            if(self.add_open) { self.sync_add_fields(ctx) }
            if(self.settings_open) { self.sync_settings_fields(ctx) }
            if(self.edit_open) { self.sync_edit_fields(ctx) }
            if(self.change_open) { self.sync_change_fields(ctx) }
            if(self.yt_open) { self.sync_yt_fields(ctx) }
        }
        if(ev.kind == EventKind.Frame) {
            var now = ctx.now_ms()
            self.poll_file_dialog(ctx)
            var yt_busy = self.yt_loading || self.yt_downloading
            // request_frame() is the wake path: the host delivers exactly one
            // more Frame event per request. Polling must therefore request a
            // frame while busy (request_view only invalidates the view, it does
            // not schedule another Frame, so async results stayed invisible).
            if(yt_busy && (self.last_yt_poll_ms <= 0.0 || now - self.last_yt_poll_ms >= YT_POLL_MS as double)) {
                self.last_yt_poll_ms = now
                self.poll_yt(ctx)
            }
            if(self.tools_downloading && (self.last_tools_poll_ms <= 0.0 || now - self.last_tools_poll_ms >= YT_POLL_MS as double)) {
                self.last_tools_poll_ms = now
                self.poll_tools(ctx)
            }
            // Poll the queue at most once per second, not on every frame, and
            // only invalidate the view when the snapshot actually changed.
            // Re-requesting a view on every poll kept the frame loop alive
            // forever on slow builds (a frame taking >1 s makes the next poll
            // fire immediately, which requests another frame, ...).
            // While something is downloading the spinner keeps frames coming,
            // so polling at 4 Hz keeps progress live without deep-copying the
            // whole queue on every one of those frames (the old path did a
            // snapshot per redraw, which dominated scroll jank on big queues).
            var poll_interval : double = 1000.0
            if(self.any_active()) { poll_interval = 250.0 }
            if(self.last_poll_ms <= 0.0 || now - self.last_poll_ms >= poll_interval) {
                var before = self.queue_signature(&self.items)
                self.poll()
                self.last_poll_ms = now
                if(self.queue_signature(&self.items) != before) { ctx.request_view() }
            }
            if(self.yt_loading || self.yt_downloading || self.tools_downloading) { ctx.request_frame() }
            // Keep asking for frames while a toast is alive so it can expire on
            // its own; the view also hides it once past TOAST_MS even if the
            // host is idle and delivers no further frames.
            if(self.toast_open) {
                if(self.toast_expired_now(now)) { self.toast_open = false }
                else { ctx.request_frame() }
            }
        }
        if(ev.kind == EventKind.KeyDown) {
            if(ev.modifiers.ctrl && ev.key_code == KeyCode.N) { self.open_add(ctx) }
            else if(ev.modifiers.ctrl && ev.key_code == KeyCode.Comma) { self.open_settings() }
            else if(ev.key_code == KeyCode.Escape) { self.close_file_dialog(); self.add_open = false; self.settings_open = false; self.edit_open = false; self.change_open = false; self.menu_slot = NO_SLOT; self.toast_open = false; self.confirm_open = false; self.confirm_kind = CONFIRM_NONE; if(!self.yt_loading && !self.yt_downloading) { self.yt_open = false }; self.tools_open = false; ctx.request_view() }
        }
        if(ev.kind == EventKind.Command) {
            switch(ev.payload) {
                Command(p) => { self.handle_command(p.id.raw(), ctx) }
                default => { }
            }
        }
        return Result.Ok<Unit,UiError>(Unit{})
    }

    public func view(&self, frame : &FrameInfo, b : &mut ViewBuilder) : Result<NodeId,UiError> {
        return Result.Ok<NodeId,UiError>(self.build_view(frame, b))
    }

    public func paint(&self, frame : &FrameInfo, canvas : CanvasPaint, p : &mut Painter) : Result<Unit,UiError> {
        return Result.Ok<Unit,UiError>(Unit{})
    }

    public func on_close(&mut self, frame : &FrameInfo, ctx : &mut UiCtx) : CloseAction {
        return CloseAction.Allow
    }
}

// Integer → string without an intermediate allocation dance.
func int_to_string(v : int) : string {
    var s = string()
    s.append_integer(v as bigint)
    return s
}

} // end namespace cdm
