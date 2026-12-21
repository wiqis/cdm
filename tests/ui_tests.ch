// ChemicalDM — native UI tests (ui_test harness).
//
// The old webview bridge is gone, so these drive the real CdmUi Application
// through the production view -> reconcile -> layout -> semantics pipeline and
// route input through the real UiEvent/Command host path.

using std::string;
using std::string_view;
using std::vector;
using std::Option;
using std::Result;
using std::Unit;

// The harness is generic over A : Application. Interface impls are resolved
// from the instantiating module, so the app module's impl on CdmUi is not
// visible here; this thin local wrapper satisfies the constraint by
// delegating every call to the real CdmUi implementation.
@direct_init
public struct UiTestApp {
    var inner : cdm::CdmUi
}

impl Application for UiTestApp {
    public func on_start(&mut self, frame : &FrameInfo, ctx : &mut UiCtx) : Result<Unit,UiError> {
        return self.inner.on_start(frame, ctx)
    }
    public func view(&self, frame : &FrameInfo, b : &mut ViewBuilder) : Result<NodeId,UiError> {
        return self.inner.view(frame, b)
    }
    public func update(&mut self, ev : &UiEvent, ctx : &mut UiCtx) : Result<Unit,UiError> {
        return self.inner.update(ev, ctx)
    }
    public func paint(&self, frame : &FrameInfo, canvas : CanvasPaint, p : &mut Painter) : Result<Unit,UiError> {
        return self.inner.paint(frame, canvas, p)
    }
    public func on_close(&mut self, frame : &FrameInfo, ctx : &mut UiCtx) : CloseAction {
        return self.inner.on_close(frame, ctx)
    }
}

// ---- helpers -------------------------------------------------------------

func ui_options() : Options {
    var o = Options.make()
    o.width = 1100
    o.height = 760
    o.headless = true
    o.fixed_time = true
    o.scale = 1.0f
    o.theme = ThemeMode.Light
    return o
}

func ui_temp_dir(tag : string_view) : string {
    var d = string("/tmp/cdm_ui_test_")
    d.append_view(&tag)
    d.append('_')
    var uuid_res = uuid::v4()
    if(uuid_res is Result.Ok) {
        var Ok(uid) = uuid_res else unsafe { unreachable }
        var uid_str = uid.to_string()
        d.append_string(&uid_str)
    } else {}
    return d
}

func ui_begin(tag : string_view) : string {
    var dir = ui_temp_dir(tag)
    var _r = unsafe { environment::set(string_view::make("CDM_CONFIG_DIR"), dir.to_view()) }
    ui_mkdir(dir.to_view())
    return dir
}

func ui_mkdir(dir : string_view) {
    var p = path::PathBuf.from_view(dir)
    var _r = fs::create_dir_all(&p.as_path())
}

func ui_rm(dir : string_view) {
    var p = path::PathBuf.from_view(dir)
    var _r = fs::remove_dir_all(&p.as_path())
}

func ui_path_exists(p : string_view) : bool {
    var pb = path::PathBuf.from_view(p)
    return fs::exists(&pb.as_path())
}

// Drive a few frames without demanding a full settle (an active queue keeps
// requesting frames on purpose, so settle() would time out by design).
func <A> ui_step(h : &mut UiHarness<A>, n : u32) where A : Application {
    var i = 0u32
    while(i < n) {
        var _r = h.frame()
        i = i + 1u32
    }
}

func <A> ui_has(h : &UiHarness<A>, tid : string_view) : bool where A : Application {
    return h.find_test_id(tid) is Option.Some
}

// Report every audit finding with a distinguishable message so a failure says
// which accessibility rule tripped (env.error only takes literals).
func ui_report_audit(env : &mut TestEnv, rep : &AuditReport) {
    var fi : u32 = 0u32
    while(fi < rep.findings.size() as u32) {
        var f = rep.findings.at_ref(fi as size_t)
        if(f.severity == AuditSeverity.Error) {
            if(f.code.equals(&string_view::make("UI-A11Y-001"))) { env.error("audit 001: interactive node has no accessible name") }
            else if(f.code.equals(&string_view::make("UI-A11Y-002"))) { env.error("audit 002: focusable node has no semantic role") }
            else if(f.code.equals(&string_view::make("UI-A11Y-003"))) { env.error("audit 003: focusable node is disabled") }
            else if(f.code.equals(&string_view::make("UI-A11Y-004"))) { env.error("audit 004: interactive node is clipped") }
            else if(f.code.equals(&string_view::make("UI-A11Y-005"))) { env.error("audit 005: interactive target below 24px") }
            else if(f.code.equals(&string_view::make("UI-A11Y-007"))) { env.error("audit 007: text contrast too low") }
            else if(f.code.equals(&string_view::make("UI-A11Y-008"))) { env.error("audit 008: image/icon has no alt") }
            else if(f.code.equals(&string_view::make("UI-A11Y-009"))) { env.error("audit 009: secure text leaks value") }
            else if(f.code.equals(&string_view::make("UI-A11Y-011"))) { env.error("audit 011: duplicate key") }
            else if(f.code.equals(&string_view::make("UI-A11Y-012"))) { env.error("audit 012: duplicate test id") }
            else { env.error("audit: other error finding") }
        }
        fi = fi + 1u32
    }
}

func <A> ui_click(h : &mut UiHarness<A>, tid : string_view) : bool where A : Application {    var found = h.find_test_id(tid)    if(found is Option.None) { return false } else {}
    var Some(n) = found else unsafe { unreachable }
    var r = h.click(n)
    // Commands are queued and dispatched at the end of the next frame, so two
    // frames are needed for both the model change and the rebuilt view.
    ui_step(h, 2u32)
    return r is Result.Ok
}

// Scroll the settings body until `tid` is inside the body viewport, then click
// it. Controls deep in a long dialog are clipped; a click on a clipped node
// never reaches it.
func <A> ui_click_visible_in_settings(h : &mut UiHarness<A>, tid : string_view) : bool where A : Application {
    var tries = 0u32
    while(tries < 60u32) {
        var target = h.find_test_id(tid)
        var body = h.find_test_id(string_view::make("cdm_settings_body"))
        if(target is Option.Some && body is Option.Some) {
            var Some(tn) = target else unsafe { unreachable }
            var Some(bn) = body else unsafe { unreachable }
            var tb = h.bounds(tn)
            var bb = h.bounds(bn)
            if(tb is Option.Some && bb is Option.Some) {
                var Some(tr) = tb else unsafe { unreachable }
                var Some(br) = bb else unsafe { unreachable }
                if(tr.y >= br.y && tr.y + tr.h <= br.y + br.h) { return ui_click(h, tid) }
            }
        }
        var sc = h.find_test_id(string_view::make("cdm_settings_body"))
        if(sc is Option.Some) {
            var Some(sn) = sc else unsafe { unreachable }
            var _s = h.scroll(sn, 0.0f, 80.0f)
        }
        ui_step(h, 1u32)
        tries = tries + 1u32
    }
    return false
}

func ui_item_state(dm : &cdm::DownloadManager, id : &string) : int {
    var idx = cdm::find_item_index(dm, id)
    if(idx == dm.items.size()) { return -999 }
    return dm.items.at_ref(idx).state
}

func ui_set_item_state(dm : &mut cdm::DownloadManager, id : &string, state : int) {
    var p = cdm::find_item_for_tests(dm, id)
    if(p != null) {
        unsafe { p.state = state }
    } else {}
}

// ---- pure model logic ----------------------------------------------------

@test
public func CDM_UI_compute_order_filters_search_sort(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("order"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = cdm::CdmUi.make(&raw mut dm, settings)

    var ida = cdm::add_task_ex_id(&mut dm, string_view::make("a1"),
        string_view::make("https://example.com/alpha.zip"),
        string_view::make_view(&dir), string_view(), 0, cdm::Category.Compressed as int)
    var idb = cdm::add_task_ex_id(&mut dm, string_view::make("b1"),
        string_view::make("https://example.com/beta.mp4"),
        string_view::make_view(&dir), string_view(), 0, cdm::Category.Video as int)
    var idc = cdm::add_task_ex_id(&mut dm, string_view::make("c1"),
        string_view::make("https://example.com/gamma.mp3"),
        string_view::make_view(&dir), string_view(), 0, cdm::Category.Music as int)
    if(ida.size() == 0u || idb.size() == 0u || idc.size() == 0u) { env.error("add failed"); ui_rm(dir.to_view()); return }

    ui_set_item_state(&mut dm, &ida, cdm::STATE_QUEUED)
    ui_set_item_state(&mut dm, &idb, cdm::STATE_DONE)
    ui_set_item_state(&mut dm, &idc, cdm::STATE_FAILED)
    var ia = cdm::find_item_index(&dm, &ida)
    var ib = cdm::find_item_index(&dm, &idb)
    var ic = cdm::find_item_index(&dm, &idc)
    dm.items.at_mut(ia).created_at = 1000
    dm.items.at_mut(ib).created_at = 1000
    dm.items.at_mut(ic).created_at = 1000
    dm.items.at_mut(ia).downloaded_bytes = 10
    dm.items.at_mut(ia).total_bytes = 100
    dm.items.at_mut(ib).downloaded_bytes = 100
    dm.items.at_mut(ib).total_bytes = 100
    dm.items.at_mut(ic).downloaded_bytes = 0
    dm.items.at_mut(ic).total_bytes = 0
    app.poll()

    var all = app.compute_order(&app.items)
    if(all.size() != 3u) { env.error("unfiltered order should contain 3"); ui_rm(dir.to_view()); return }

    app.filter = 2u8
    var done = app.compute_order(&app.items)
    if(done.size() != 1u) { env.error("done filter size"); ui_rm(dir.to_view()); return }
    if(!app.items.at_ref(done.at(0)).id.equals(&idb)) { env.error("done filter picked wrong item"); ui_rm(dir.to_view()); return }

    app.filter = 3u8
    var failed = app.compute_order(&app.items)
    if(failed.size() != 1u) { env.error("failed filter size"); ui_rm(dir.to_view()); return }
    if(!app.items.at_ref(failed.at(0)).id.equals(&idc)) { env.error("failed filter picked wrong item"); ui_rm(dir.to_view()); return }

    app.filter = 4u8
    var paused = app.compute_order(&app.items)
    if(paused.size() != 0u) { env.error("paused filter should be empty"); ui_rm(dir.to_view()); return }
    app.filter = 0u8

    app.search = string("alpha")
    var searched = app.compute_order(&app.items)
    if(searched.size() != 1u) { env.error("search size"); ui_rm(dir.to_view()); return }
    if(!app.items.at_ref(searched.at(0)).id.equals(&ida)) { env.error("search picked wrong item"); ui_rm(dir.to_view()); return }
    app.search = string()

    app.category_filter = cdm::Category.Video as int
    var catv = app.compute_order(&app.items)
    if(catv.size() != 1u) { env.error("category filter size"); ui_rm(dir.to_view()); return }
    if(!app.items.at_ref(catv.at(0)).id.equals(&idb)) { env.error("category filter picked wrong item"); ui_rm(dir.to_view()); return }
    app.category_filter = -1

    app.sort_mode = 1u8
    var by_state = app.compute_order(&app.items)
    if(by_state.size() != 3u) { env.error("state sort size"); ui_rm(dir.to_view()); return }
    if(!app.items.at_ref(by_state.at(0)).id.equals(&ida)) { env.error("state sort should put QUEUED first"); ui_rm(dir.to_view()); return }

    app.sort_mode = 2u8
    var by_progress = app.compute_order(&app.items)
    if(by_progress.size() != 3u) { env.error("progress sort size"); ui_rm(dir.to_view()); return }
    if(!app.items.at_ref(by_progress.at(0)).id.equals(&idb)) { env.error("progress sort should put 100% first"); ui_rm(dir.to_view()); return }

    ui_rm(dir.to_view())
}

@test
public func CDM_UI_slot_assignment_is_stable_and_never_reused(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("slots"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = cdm::CdmUi.make(&raw mut dm, settings)

    var s1 = string("s-1")
    var s2 = string("s-2")
    var s3 = string("s-3")
    var _1 = cdm::add_task_ex_id(&mut dm, s1.to_view(), string_view::make("https://example.com/1.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var _2 = cdm::add_task_ex_id(&mut dm, s2.to_view(), string_view::make("https://example.com/2.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var _3 = cdm::add_task_ex_id(&mut dm, s3.to_view(), string_view::make("https://example.com/3.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    app.poll()
    if(app.slot_for(&s1) != 0u32) { env.error("s1 slot"); ui_rm(dir.to_view()); return }
    if(app.slot_for(&s2) != 1u32) { env.error("s2 slot"); ui_rm(dir.to_view()); return }
    if(app.slot_for(&s3) != 2u32) { env.error("s3 slot"); ui_rm(dir.to_view()); return }
    if(app.next_slot != 3u32) { env.error("next_slot after 3"); ui_rm(dir.to_view()); return }

    cdm::remove_task(&mut dm, &s1)
    app.poll()
    if(app.slot_for(&s2) != 1u32) { env.error("s2 slot should survive removal"); ui_rm(dir.to_view()); return }
    if(app.slot_for(&s3) != 2u32) { env.error("s3 slot should survive removal"); ui_rm(dir.to_view()); return }

    var s4 = string("s-4")
    var _4 = cdm::add_task_ex_id(&mut dm, s4.to_view(), string_view::make("https://example.com/4.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    app.poll()
    if(app.slot_for(&s4) != 3u32) { env.error("slot must never be reused"); ui_rm(dir.to_view()); return }
    if(app.next_slot != 4u32) { env.error("next_slot after reuse"); ui_rm(dir.to_view()); return }
    if(!app.slot_ids.at_ref(0).equals(&s1)) { env.error("slot_ids[0] should remain s1"); ui_rm(dir.to_view()); return }

    ui_rm(dir.to_view())
}

// ---- harness-driven UI --------------------------------------------------

@test
public func CDM_UI_add_dialog_rejects_invalid_url(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("add_invalid"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    if(ui_has(&h, string_view::make("cdm_add_submit"))) { env.error("add dialog should start closed") }
    if(!ui_click(&mut h, string_view::make("cdm_header_add"))) { env.error("could not click add") }
    if(!h.app().inner.add_open) { env.error("add_open is false after clicking add") }
    if(!ui_has(&h, string_view::make("cdm_add_submit"))) { env.error("add dialog did not open") }

    // open_add() starts the edit model for the URL field, so text goes
    // straight into it through the real TextInput path.
    var _t = h.type_text(string_view::make("not a url"))
    ui_step(&mut h, 1u32)
    if(h.app().inner.add_url.size() == 0u) { env.error("typing did not reach the URL field") }
    var _s = ui_click(&mut h, string_view::make("cdm_add_submit"))
    ui_step(&mut h, 1u32)
    if(h.app().inner.add_error.size() == 0u) { env.error("invalid URL should set an error") }
    if(!h.app().inner.add_open) { env.error("dialog should stay open on invalid URL") }
    if(dm.items.size() != 0u) { env.error("invalid URL must not add an item") }

    var _x = ui_click(&mut h, string_view::make("cdm_add_cancel"))
    if(h.app().inner.add_open) { env.error("cancel should close the dialog") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_add_dialog_adds_valid_download(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("add_valid"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var _o = ui_click(&mut h, string_view::make("cdm_header_add"))
    var _t = h.type_text(string_view::make("https://example.com/file.zip"))
    ui_step(&mut h, 1u32)
    var _s = ui_click(&mut h, string_view::make("cdm_add_submit"))
    ui_step(&mut h, 2u32)

    if(h.app().inner.add_error.size() != 0u) { env.error("valid URL produced an error") }
    if(h.app().inner.add_open) { env.error("dialog should close after adding") }
    if(dm.items.size() != 1u) { env.error("valid URL should add one item") }
    if(!h.app().inner.toast_open) { env.error("add should show a toast") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("Download added")) == std::NPOS) {
        env.error("toast should say Download added")
    }
    if(!ui_has(&h, string_view::make("cdm_row_badge_0"))) { env.error("queue row did not appear") }
    if(!ui_has(&h, string_view::make("cdm_row_progress_0"))) { env.error("queue progress did not appear") }

    var shot = h.screenshot(string_view::make("/tmp/cdm_ui_added.png"))
    if(shot is Result.Err) { env.error("screenshot failed") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_item_actions_pause_resume_cancel_retry_remove(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("actions"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("act-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/act.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)
    if(ui_item_state(&dm, &id) != cdm::STATE_QUEUED) { env.error("item should start QUEUED") }

    if(!ui_click(&mut h, string_view::make("cdm_act_0_0"))) { env.error("pause button missing") }
    if(ui_item_state(&dm, &id) != cdm::STATE_PAUSED) { env.error("pause should set PAUSED") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("Paused")) == std::NPOS) { env.error("pause toast") }

    if(!ui_click(&mut h, string_view::make("cdm_act_0_1"))) { env.error("resume button missing") }
    if(ui_item_state(&dm, &id) != cdm::STATE_QUEUED) { env.error("resume should set QUEUED") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("Resumed")) == std::NPOS) { env.error("resume toast") }

    if(!ui_click(&mut h, string_view::make("cdm_act_0_2"))) { env.error("cancel button missing") }
    if(ui_item_state(&dm, &id) != cdm::STATE_CANCELLED) { env.error("cancel should set CANCELLED") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("Cancelled")) == std::NPOS) { env.error("cancel toast") }

    if(!ui_click(&mut h, string_view::make("cdm_act_0_3"))) { env.error("retry button missing") }
    if(ui_item_state(&dm, &id) != cdm::STATE_QUEUED) { env.error("retry should requeue") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("Retrying")) == std::NPOS) { env.error("retry toast") }

    if(!ui_click(&mut h, string_view::make("cdm_act_0_4"))) { env.error("remove button missing") }
    // Remove is destructive: it asks first, and cancelling keeps the item.
    if(!h.app().inner.confirm_open) { env.error("remove should open a confirmation") }
    if(dm.items.size() != 1u) { env.error("remove must not run before confirmation") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_cancel"))) { env.error("confirm cancel missing") }
    if(h.app().inner.confirm_open) { env.error("cancel should close the confirmation") }
    if(dm.items.size() != 1u) { env.error("cancelled remove must keep the item") }
    if(!ui_click(&mut h, string_view::make("cdm_act_0_4"))) { env.error("remove button missing (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_ok"))) { env.error("confirm ok missing") }
    if(dm.items.size() != 0u) { env.error("remove should drop the item after confirmation") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("Removed")) == std::NPOS) { env.error("remove toast") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_sidebar_filters_and_search(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("filters"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id1 = string("f-1")
    var id2 = string("f-2")
    var _1 = cdm::add_task_ex_id(&mut dm, id1.to_view(), string_view::make("https://example.com/alpha.bin"), string_view::make_view(&dir), string_view(), 0, cdm::Category.Video as int)
    var _2 = cdm::add_task_ex_id(&mut dm, id2.to_view(), string_view::make("https://example.com/beta.bin"), string_view::make_view(&dir), string_view(), 0, cdm::Category.Music as int)
    ui_set_item_state(&mut dm, &id2, cdm::STATE_DONE)
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    if(!ui_click(&mut h, string_view::make("cdm_nav_done"))) { env.error("done filter missing") }
    if(h.app().inner.filter != 2u8) { env.error("done filter not selected") }
    if(!ui_click(&mut h, string_view::make("cdm_nav_all"))) { env.error("all filter missing") }
    if(h.app().inner.filter != 0u8) { env.error("all filter not selected") }

    if(!ui_click(&mut h, string_view::make("cdm_cat_video"))) { env.error("video category missing") }
    if(h.app().inner.category_filter != cdm::Category.Video as int) { env.error("video category not selected") }
    if(!ui_click(&mut h, string_view::make("cdm_cat_all"))) { env.error("all category missing") }
    if(h.app().inner.category_filter != -1) { env.error("all category not selected") }

    var search_box = h.find_role(Role.SearchBox)
    if(search_box is Option.Some) {
        var Some(sn) = search_box else unsafe { unreachable }
        var _sc = h.click(sn)
    } else {
        env.error("search field missing")
    }
    var _t = h.type_text(string_view::make("alpha"))
    ui_step(&mut h, 1u32)
    if(!h.app().inner.search.equals_view("alpha")) { env.error("search text did not sync") }
    var order = h.app().inner.compute_order(&h.app().inner.items)
    if(order.size() != 1u) { env.error("search should narrow the queue") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_settings_dialog_open_validate_save(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("settings"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    settings.max_concurrent = 3
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    if(!ui_click(&mut h, string_view::make("cdm_header_settings"))) { env.error("settings button missing") }
    if(!h.app().inner.settings_open) { env.error("settings_open is false after clicking settings") }
    if(!ui_has(&h, string_view::make("cdm_settings_save"))) { env.error("settings dialog did not open") }
    if(!h.app().inner.set_concurrent.equals_view("3")) { env.error("settings fields not populated") }

    h.app_mut().inner.set_concurrent = string("0")
    if(!ui_click(&mut h, string_view::make("cdm_settings_save"))) { env.error("save button missing") }
    if(h.app().inner.set_error.size() == 0u) { env.error("invalid concurrent should error") }
    if(!h.app().inner.settings_open) { env.error("dialog should stay open on invalid value") }

    h.app_mut().inner.set_concurrent = string("4")
    if(!ui_click(&mut h, string_view::make("cdm_settings_save"))) { env.error("save button missing (2)") }
    if(h.app().inner.settings_open) { env.error("save should close the dialog") }
    if(h.app().inner.settings.max_concurrent != 4) { env.error("settings not updated") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("Settings saved")) == std::NPOS) { env.error("save toast") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_theme_toggle(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("theme"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    settings.theme = string("light")
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    if(h.app().inner.theme_dark) { env.error("should start light") }
    if(!ui_click(&mut h, string_view::make("cdm_header_theme"))) { env.error("theme button missing") }
    if(!h.app().inner.theme_dark) { env.error("first toggle should go dark") }
    if(!h.app().inner.settings.theme.equals_view("dark")) { env.error("settings theme should be dark") }
    if(!ui_click(&mut h, string_view::make("cdm_header_theme"))) { env.error("theme button missing (2)") }
    if(h.app().inner.theme_dark) { env.error("second toggle should go light") }
    if(!h.app().inner.settings.theme.equals_view("light")) { env.error("settings theme should be light") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_toast_lifecycle(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("toast"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("t-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/t.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)
    if(!ui_click(&mut h, string_view::make("cdm_act_0_0"))) { env.error("pause button missing") }
    if(!h.app().inner.toast_open) { env.error("toast should be open right after an action") }
    if(!ui_has(&h, string_view::make("cdm_toast"))) { env.error("toast node should render") }

    var _adv = h.advance(5000.0)
    if(h.app().inner.toast_open) { env.error("toast should expire after TOAST_MS") }
    if(ui_has(&h, string_view::make("cdm_toast"))) { env.error("expired toast should stop rendering") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_queue_rows_reflect_manager_snapshot(env : &mut TestEnv) {    var dir = ui_begin(string_view::make("rows"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id1 = string("r-1")
    var id2 = string("r-2")
    var _1 = cdm::add_task_ex_id(&mut dm, id1.to_view(), string_view::make("https://example.com/one.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var _2 = cdm::add_task_ex_id(&mut dm, id2.to_view(), string_view::make("https://example.com/two.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)
    if(!ui_has(&h, string_view::make("cdm_row_badge_0"))) { env.error("first row missing") }
    if(!ui_has(&h, string_view::make("cdm_row_badge_1"))) { env.error("second row missing") }

    cdm::remove_task(&mut dm, &id1)
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)
    if(ui_has(&h, string_view::make("cdm_row_badge_0"))) { env.error("removed row should disappear") }
    if(!ui_has(&h, string_view::make("cdm_row_badge_1"))) { env.error("surviving row lost its slot") }

    h.close()
    ui_rm(dir.to_view())
}

// ---- context menu / edit / change-url / segments -------------------------

@test
public func CDM_UI_row_menu_opens_and_closes(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("menu"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("menu-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/menu.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("menu button missing") }
    if(h.app().inner.menu_slot != 0u32) { env.error("menu should be open for slot 0") }
    if(!ui_has(&h, string_view::make("cdm_menu_0"))) { env.error("menu overlay did not render") }

    // Clicking the button again closes it.
    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("menu button missing (2)") }
    if(h.app().inner.menu_slot != cdm::NO_SLOT) { env.error("menu should toggle closed") }
    if(ui_has(&h, string_view::make("cdm_menu_0"))) { env.error("closed menu still renders") }

    // Escape also closes an open menu.
    var _o = ui_click(&mut h, string_view::make("cdm_menu_btn_0"))
    var mods = Modifiers { shift : false, ctrl : false, alt : false, meta : false, caps : false }
    var _k = h.key(KeyCode.Escape, mods)
    ui_step(&mut h, 1u32)
    if(h.app().inner.menu_slot != cdm::NO_SLOT) { env.error("Escape should close the menu") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_edit_dialog_prefills_and_saves(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("edit"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("edit-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/edit.bin"), string_view::make_view(&dir), string_view::make("edit.bin"), 0, cdm::Category.Documents as int)
    var idx = cdm::find_item_index(&dm, &id)
    dm.items.at_mut(idx).priority = 2
    dm.items.at_mut(idx).max_segments = 4
    dm.items.at_mut(idx).speed_limit_kbps = 128
    dm.items.at_mut(idx).state = cdm::STATE_PAUSED
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    var _m = ui_click(&mut h, string_view::make("cdm_menu_btn_0"))
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_8"))) { env.error("Edit menu item missing"); h.close(); ui_rm(dir.to_view()); return }
    if(!h.app().inner.edit_open) { env.error("edit dialog did not open") }
    if(!ui_has(&h, string_view::make("cdm_edit_submit"))) { env.error("edit dialog did not render") }
    // Prefilled from the item: nothing is reset to a hardcoded default.
    if(!h.app().inner.edit_priority.equals_view("2")) { env.error("priority not prefilled") }
    if(!h.app().inner.edit_segments.equals_view("4")) { env.error("segments not prefilled") }
    if(!h.app().inner.edit_speed.equals_view("128")) { env.error("speed not prefilled") }
    if(h.app().inner.edit_category != cdm::Category.Documents as u8) { env.error("category not prefilled") }
    if(!h.app().inner.edit_dir.equals_view(dir.to_view())) { env.error("directory not prefilled") }

    h.app_mut().inner.edit_priority = string("7")
    h.app_mut().inner.edit_speed = string("0")
    if(!ui_click(&mut h, string_view::make("cdm_edit_submit"))) { env.error("edit submit missing") }
    if(h.app().inner.edit_open) { env.error("edit dialog should close after saving") }
    var after = dm.items.at_ref(cdm::find_item_index(&dm, &id))
    if(after.priority != 7) { env.error("edit did not update priority") }
    if(after.speed_limit_kbps != 0) { env.error("edit did not update speed limit") }
    if(after.category != cdm::Category.Documents as int) { env.error("edit reset the category") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("updated")) == std::NPOS) { env.error("edit toast") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_change_url_dialog_validates_and_applies(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("change_url"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("cu-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/old.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var cuidx = cdm::find_item_index(&dm, &id)
    dm.items.at_mut(cuidx).state = cdm::STATE_PAUSED
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    var _m = ui_click(&mut h, string_view::make("cdm_menu_btn_0"))
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_9"))) { env.error("Change URL menu item missing"); h.close(); ui_rm(dir.to_view()); return }
    if(!h.app().inner.change_open) { env.error("change-url dialog did not open") }
    if(!ui_has(&h, string_view::make("cdm_change_submit"))) { env.error("change-url dialog did not render") }
    if(!h.app().inner.change_url_value.equals_view("https://example.com/old.bin")) { env.error("current url not prefilled") }

    h.app_mut().inner.change_url_value = string("not a url")
    if(!ui_click(&mut h, string_view::make("cdm_change_submit"))) { env.error("change submit missing") }
    if(h.app().inner.change_error.size() == 0u) { env.error("invalid url should error") }
    if(!h.app().inner.change_open) { env.error("dialog should stay open on invalid url") }

    h.app_mut().inner.change_url_value = string("https://example.com/new.bin")
    var _s = ui_click(&mut h, string_view::make("cdm_change_submit"))
    if(h.app().inner.change_open) { env.error("change-url dialog should close") }
    var after = dm.items.at_ref(cdm::find_item_index(&dm, &id))
    if(!after.url.equals_view("https://example.com/new.bin")) { env.error("change_url did not update the item") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_segment_bars_render_per_segment(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("segments"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("seg-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/seg.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var idx = cdm::find_item_index(&dm, &id)
    dm.items.at_mut(idx).total_bytes = 3000
    dm.items.at_mut(idx).downloaded_bytes = 1500
    dm.items.at_mut(idx).segments_json = string::make("[{\"index\":0,\"start\":0,\"end\":999,\"total\":1000,\"copied\":1000,\"done\":true},{\"index\":1,\"start\":1000,\"end\":1999,\"total\":1000,\"copied\":500,\"done\":false},{\"index\":2,\"start\":2000,\"end\":2999,\"total\":1000,\"copied\":0,\"done\":false}]")
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    var direct = cdm::parse_segments_json(dm.items.at_ref(idx).segments_json.to_view())
    if(direct.size() != 3u) {
        var emsg = string::make("parse_segments_json returned ")
        emsg.append_uinteger(direct.size() as ubigint)
        env.error(`${emsg}`)
        h.close()
        ui_rm(dir.to_view())
        return
    }
    if(!ui_has(&h, string_view::make("cdm_row_seg_0_0"))) { env.error("segment 0 bar missing") }
    if(!ui_has(&h, string_view::make("cdm_row_seg_0_1"))) { env.error("segment 1 bar missing") }
    if(!ui_has(&h, string_view::make("cdm_row_seg_0_2"))) { env.error("segment 2 bar missing") }
    if(!ui_has(&h, string_view::make("cdm_row_progress_0"))) { env.error("aggregate bar should stay") }

    // A single segment is not worth a second bar row.
    dm.items.at_mut(idx).segments_json = string::make("[{\"index\":0,\"start\":0,\"end\":2999,\"total\":3000,\"copied\":1500,\"done\":false}]")
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)
    if(ui_has(&h, string_view::make("cdm_row_seg_0_0"))) { env.error("single segment should not render separate bars") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_settings_advanced_fields_save(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("settings_adv"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    settings.user_agent = string("OldAgent/1")
    settings.connect_timeout = 12
    settings.proxy_host = string("127.0.0.1")
    settings.proxy_port = 8080
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    if(!ui_click(&mut h, string_view::make("cdm_header_settings"))) { env.error("settings button missing") }
    // General is at the top of the scrollable body.
    if(!ui_has(&h, string_view::make("cdm_settings_sec_general"))) { env.error("general section missing") }
    var body_opt = h.find_test_id(string_view::make("cdm_settings_body"))
    if(body_opt is Option.Some) {
        var Some(body_node) = body_opt else unsafe { unreachable }
        var seen_cat = false
        var seen_net = false
        var seen_lim = false
        var seen_post = false
        var seen_yt = false
        var step = 0u32
        while(step < 40u32) {
            if(ui_has(&h, string_view::make("cdm_settings_sec_categories"))) { seen_cat = true }
            if(ui_has(&h, string_view::make("cdm_settings_sec_network"))) { seen_net = true }
            if(ui_has(&h, string_view::make("cdm_settings_sec_limits"))) { seen_lim = true }
            if(ui_has(&h, string_view::make("cdm_settings_sec_post"))) { seen_post = true }
            if(ui_has(&h, string_view::make("cdm_settings_sec_youtube"))) { seen_yt = true }
            var bo = h.find_test_id(string_view::make("cdm_settings_body"))
            if(bo is Option.Some) {
                var Some(bn) = bo else unsafe { unreachable }
                var _sc = h.scroll(bn, 0.0f, 220.0f)
            } else {}
            ui_step(&mut h, 1u32)
            step = step + 1u32
        }
        if(!seen_cat) { env.error("categories section missing") }
        if(!seen_net) { env.error("network section missing") }
        if(!seen_lim) { env.error("limits section missing") }
        if(!seen_post) { env.error("post-processing section missing") }
        if(!seen_yt) { env.error("youtube section missing") }
    } else {
        env.error("settings body missing")
    }
    if(!h.app().inner.set_user_agent.equals_view("OldAgent/1")) { env.error("user agent not prefilled") }
    if(!h.app().inner.set_connect_timeout.equals_view("12")) { env.error("connect timeout not prefilled") }
    if(!h.app().inner.set_proxy_port.equals_view("8080")) { env.error("proxy port not prefilled") }

    h.app_mut().inner.set_user_agent = string("NewAgent/2")
    h.app_mut().inner.set_cookie_file = string("/tmp/ck.txt")
    h.app_mut().inner.set_connect_timeout = string("9")
    h.app_mut().inner.set_proxy_host = string("10.0.0.2")
    h.app_mut().inner.set_proxy_port = string("3128")
    h.app_mut().inner.set_max_size = string("1048576")
    h.app_mut().inner.set_min_disk = string("64")
    h.app_mut().inner.set_post_cmd = string("echo done")
    h.app_mut().inner.set_yt_quality = string("720")
    h.app_mut().inner.set_yt_max = string("5")
    h.app_mut().inner.set_cat_docs = string("DocsX")
    h.app_mut().inner.set_verify_ssl = false
    if(!ui_click(&mut h, string_view::make("cdm_settings_save"))) { env.error("settings save missing") }
    if(h.app().inner.settings_open) { env.error("settings should close after save") }

    if(!h.app().inner.settings.user_agent.equals_view("NewAgent/2")) { env.error("user agent not saved") }
    if(!h.app().inner.settings.cookie_file.equals_view("/tmp/ck.txt")) { env.error("cookie file not saved") }
    if(h.app().inner.settings.connect_timeout != 9) { env.error("connect timeout not saved") }
    if(!h.app().inner.settings.proxy_host.equals_view("10.0.0.2")) { env.error("proxy host not saved") }
    if(h.app().inner.settings.proxy_port != 3128) { env.error("proxy port not saved") }
    if(h.app().inner.settings.max_download_size != 1048576) { env.error("max download size not saved") }
    if(h.app().inner.settings.min_disk_space_mb != 64) { env.error("min disk space not saved") }
    if(!h.app().inner.settings.post_download_cmd.equals_view("echo done")) { env.error("post command not saved") }
    if(!h.app().inner.settings.yt_quality.equals_view("720")) { env.error("yt quality not saved") }
    if(h.app().inner.settings.yt_max_playlist_items != 5) { env.error("yt max items not saved") }
    if(h.app().inner.settings.verify_ssl) { env.error("verify ssl should be false") }
    var docs_key = string::make("documents")
    var docs = h.app().inner.settings.category_dirs.get(&docs_key)
    if(docs is Option.Some) {
        var Some(dv) = docs else unsafe { unreachable }
        if(!dv.equals_view("DocsX")) { env.error("category override not saved") }
    } else {
        env.error("category override missing")
    }
    if(!dm.user_agent.equals_view("NewAgent/2")) { env.error("settings not applied to manager") }
    var set_audit = h.audit()
    if(set_audit.errors > 0u) { env.error("settings audit reported errors") }

    h.close()
    ui_rm(dir.to_view())
}

// A long-lived session interns a new Style for every distinct value it paints
// (progress percentages, dynamic widths), so the style store fills up. Once it
// was full, `style_intern` silently returned the default style and the next
// dialog was laid out in-flow at (0,0): no scrim, no width cap, body not
// clipped, actions below the window. This reproduces the pressure
// deterministically instead of relying on a session running for hundreds of
// frames.
@test
public func CDM_UI_dialog_layout_under_style_pressure(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("style_pressure"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }
    h.set_size(734.0f, 397.0f)

    // More distinct styles than the old fixed 512-entry store could hold.
    var i : u32 = 0u32
    while(i < 700u32) {
        var _s = Style.new().opacity((i as float) / 1000.0f)
        i = i + 1u32
    }

    var opened = ui_click(&mut h, string_view::make("cdm_header_add"))
    if(!opened) { env.error("add button missing") }
    var submit = h.find_test_id(string_view::make("cdm_add_submit"))
    if(submit is Option.None) { env.error("add dialog did not render") } else {
        var Some(sn) = submit else unsafe { unreachable }
        var sb = h.bounds(sn)
        if(sb is Option.Some) {
            var Some(r) = sb else unsafe { unreachable }
            if(r.x <= 0.0f) { env.error("dialog actions start off-screen at x=0") }
            if(r.y + r.h > 397.0f) { env.error("dialog actions are below the window") }
        } else {
            env.error("submit bounds missing")
        }
    }
    var dlg = h.find_role(Role.Dialog)
    if(dlg is Option.Some) {
        var Some(dn) = dlg else unsafe { unreachable }
        var db = h.bounds(dn)
        if(db is Option.Some) {
            var Some(dr) = db else unsafe { unreachable }
            if(dr.x <= 0.0f) { env.error("dialog is not centered (overlay layout lost)") }
            if(dr.w >= h.size().width) { env.error("dialog is full-width (width cap lost)") }
        }
    } else {
        env.error("dialog semantics missing")
    }

    h.close()
    ui_rm(dir.to_view())
}

// Regression: the row ⋮ button used KEY_NS_ACTION + slot, the same numeric id
// as action button slot*16+action. The generic `btn_label` children then
// shared a key (same label hash + same id) and the audit reported UI-A11Y-011.
// Also checks the menu overlay paints outside the queue scroll clip: attached
// to the row card it was cut off by the scroll viewport.
@test
public func CDM_UI_row_keys_unique_and_menu_not_clipped(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("keys_menu"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }
    // h.set_size(734.0f, 460.0f)

    var ids = vector<string>()
    var i : u32 = 0u32
    while(i < 4u32) {
        var id = string("km-")
        id.append_uinteger(i as ubigint)
        var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/file.bin"), string_view::make_view(&dir), string_view(), 0, 0)
        ids.push(id)
        i = i + 1u32
    }
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    var states = vector<int>()
    states.push(cdm::STATE_QUEUED); states.push(cdm::STATE_PAUSED)
    states.push(cdm::STATE_FAILED); states.push(cdm::STATE_CANCELLED)
    var si : size_t = 0u
    while(si < states.size()) {
        ui_set_item_state(&mut dm, ids.at_ref(0), states.at(si))
        h.app_mut().inner.poll()
        ui_step(&mut h, 1u32)
        if(!ui_click(&mut h, string_view::make("cdm_menu_btn_3"))) { env.error("menu button missing") }
        var rep = h.audit()
        var fi : u32 = 0u32
        while(fi < rep.findings.size() as u32) {
            var f = rep.findings.at_ref(fi as size_t)
            if(f.code.equals(&string_view::make("UI-A11Y-011"))) { env.error("duplicate key in semantics tree") }
            if(f.code.equals(&string_view::make("UI-A11Y-012"))) { env.error("duplicate test id in semantics tree") }
            fi = fi + 1u32
        }
        if(h.app().inner.menu_slot != 3u32) { env.error("menu model did not open on slot 3") }
        if(!ui_has(&h, string_view::make("cdm_menu_3"))) { env.error("menu overlay absent") }
        var snap = h.snapshot()
        var ni : u32 = 0u32
        var menu_items = 0u32
        while(ni < snapshot_node_count(snap)) {
            var n = snapshot_node_at(snap, ni)
            if(n.test_id.starts_with(&string_view::make("cdm_menu_3_"))) {
                menu_items = menu_items + 1u32
                if(n.clipped) { env.error("menu entry is clipped by the queue scroll") }
            }
            ni = ni + 1u32
        }
        if(menu_items < 4u32) { if(si == 0u) { env.error("menu entries missing state0") } else if(si == 1u) { env.error("menu entries missing state1") } else if(si == 2u) { env.error("menu entries missing state2") } else { env.error("menu entries missing state3") } }
        var _c = ui_click(&mut h, string_view::make("cdm_menu_btn_3"))
        si = si + 1u
    }

    h.close()
    ui_rm(dir.to_view())
}

// ---- YouTube / Tools dialogs --------------------------------------------

// Synthetic yt-dlp JSON: 2 usable video formats (one combined, one
// video-only), 1 audio-only format, and one HLS manifest that must be
// filtered out. No network.
func ui_yt_video_json() : string {
    return string::make("{\"id\":\"abc\",\"title\":\"Test video\",\"duration\":125,\"webpage_url\":\"https://youtube.com/watch?v=abc\",\"formats\":[{\"format_id\":\"137\",\"ext\":\"mp4\",\"height\":1080,\"width\":1920,\"vcodec\":\"avc1\",\"acodec\":\"none\",\"protocol\":\"https\"},{\"format_id\":\"140\",\"ext\":\"m4a\",\"vcodec\":\"none\",\"acodec\":\"mp4a\",\"protocol\":\"https\"},{\"format_id\":\"18\",\"ext\":\"mp4\",\"height\":360,\"vcodec\":\"avc1\",\"acodec\":\"mp4a\",\"protocol\":\"https\"},{\"format_id\":\"hls\",\"ext\":\"mp4\",\"height\":720,\"vcodec\":\"avc1\",\"acodec\":\"none\",\"protocol\":\"m3u8_native\"}]}")
}

func ui_yt_playlist_json() : string {
    var s = string()
    s.append_string(&string::make("{\"id\":\"a\",\"title\":\"One\",\"webpage_url\":\"https://youtube.com/watch?v=a\",\"playlist\":\"My List\",\"playlist_id\":\"PL1\",\"duration\":10}\n"))
    s.append_string(&string::make("{\"id\":\"b\",\"title\":\"Two\",\"webpage_url\":\"https://youtube.com/watch?v=b\",\"playlist\":\"My List\",\"playlist_id\":\"PL1\",\"duration\":20}\n"))
    return s
}

@test
public func CDM_UI_yt_dialog_open_fetch_error_close(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("yt_dialog"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    if(ui_has(&h, string_view::make("cdm_yt_dialog"))) { env.error("yt dialog should start closed") }
    if(!ui_click(&mut h, string_view::make("cdm_header_youtube"))) { env.error("youtube header button missing") }
    if(!h.app().inner.yt_open) { env.error("yt_open should be true") }
    if(!ui_has(&h, string_view::make("cdm_yt_fetch"))) { env.error("fetch button missing") }
    if(!ui_has(&h, string_view::make("cdm_yt_url"))) { env.error("yt URL field test id missing") }

    // Fetch with an empty URL is the offline error path: no yt-dlp run.
    if(!ui_click(&mut h, string_view::make("cdm_yt_fetch"))) { env.error("fetch click failed") }
    if(h.app().inner.yt_error.size() == 0u) { env.error("empty URL should set an error") }
    if(!ui_has(&h, string_view::make("cdm_yt_error"))) { env.error("error alert did not render") }

    // Typing goes into the controlled URL field.
    var _t = h.type_text(string_view::make("https://youtube.com/watch?v=abc"))
    ui_step(&mut h, 1u32)
    if(h.app().inner.yt_url.size() == 0u) { env.error("typing did not reach the URL field") }

    var rep = h.audit()
    if(rep.errors > 0u) { env.error("yt dialog audit reported errors") }

    if(!ui_click(&mut h, string_view::make("cdm_yt_close"))) { env.error("close button missing") }
    if(h.app().inner.yt_open) { env.error("close should hide the dialog") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_yt_format_list_from_info(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("yt_formats"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var raw = ui_yt_video_json()
    h.app_mut().inner.apply_yt_info(raw.to_view(), false)
    h.app_mut().inner.yt_open = true
    ui_step(&mut h, 1u32)

    if(!h.app().inner.yt_title.equals_view("Test video")) { env.error("title not projected") }
    if(!h.app().inner.yt_duration.equals_view("2:05")) { env.error("duration not formatted") }
    if(h.app().inner.yt_video_formats.size() != 2u) { env.error("expected 2 video formats (HLS filtered)") }
    if(h.app().inner.yt_audio_formats.size() != 1u) { env.error("expected 1 audio format") }
    if(h.app().inner.yt_selected_video != -1) { env.error("best video should be the default") }
    if(h.app().inner.yt_selected_audio != -1) { env.error("best audio should be the default") }
    if(!ui_has(&h, string_view::make("cdm_yt_video_0"))) { env.error("video format row missing") }
    if(!ui_has(&h, string_view::make("cdm_yt_audio_0"))) { env.error("audio format row missing") }

    // Selecting a concrete format row updates the model.
    if(!ui_click(&mut h, string_view::make("cdm_yt_video_0"))) { env.error("video row not clickable") }
    if(h.app().inner.yt_selected_video != 0) { env.error("video selection not stored") }

    var rep = h.audit()
    if(rep.errors > 0u) { env.error("format list audit reported errors") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_yt_playlist_entry_selection_toggles(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("yt_pl_sel"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var raw = ui_yt_playlist_json()
    h.app_mut().inner.apply_yt_info(raw.to_view(), true)
    h.app_mut().inner.yt_open = true
    ui_step(&mut h, 1u32)

    if(!h.app().inner.yt_is_playlist) { env.error("playlist flag not set") }
    if(h.app().inner.yt_entries.size() != 2u) { env.error("expected 2 playlist entries") }
    if(!h.app().inner.yt_title.equals_view("My List")) { env.error("playlist title not projected") }
    if(h.app().inner.selected_yt_entry_count() != 2) { env.error("entries should start selected") }

    if(!ui_has(&h, string_view::make("cdm_yt_sel_all"))) { env.error("select-all button missing") }
    if(!ui_click(&mut h, string_view::make("cdm_yt_entry_0"))) { env.error("entry checkbox missing") }
    if(h.app().inner.selected_yt_entry_count() != 1) { env.error("toggle should deselect one") }

    if(!ui_click(&mut h, string_view::make("cdm_yt_sel_all"))) { env.error("select all missing") }
    if(h.app().inner.selected_yt_entry_count() != 2) { env.error("select all should select both") }

    if(!ui_click(&mut h, string_view::make("cdm_yt_desel_all"))) { env.error("deselect all missing") }
    if(h.app().inner.selected_yt_entry_count() != 0) { env.error("deselect all should clear") }

    var rep = h.audit()
    if(rep.errors > 0u) { ui_report_audit(env, &rep) }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_yt_empty_info_is_harmless(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("yt_empty"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = cdm::CdmUi.make(&raw mut dm, settings)

    var empty = string()
    app.apply_yt_info(empty.to_view(), false)
    if(!app.yt_has_info) { env.error("empty parse should still mark info present") }
    if(app.yt_video_formats.size() != 0u) { env.error("empty parse should have no formats") }
    if(app.yt_audio_formats.size() != 0u) { env.error("empty parse should have no audio") }
    if(app.yt_title.size() != 0u) { env.error("empty parse should have no title") }

    app.apply_yt_info(empty.to_view(), true)
    if(app.yt_entries.size() != 0u) { env.error("empty playlist should have no entries") }
    if(app.selected_yt_entry_count() != 0) { env.error("empty playlist should select nothing") }

    ui_rm(dir.to_view())
}

@test
public func CDM_UI_tools_dialog_renders_unavailable(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("tools_ui"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    if(!ui_click(&mut h, string_view::make("cdm_header_tools"))) { env.error("tools header button missing") }
    if(!h.app().inner.tools_open) { env.error("tools_open should be true") }
    if(!ui_has(&h, string_view::make("cdm_tools_dialog"))) { env.error("tools dialog test id missing") }

    // Force the unavailable state so the assertion is independent of what is
    // installed on the host.
    h.app_mut().inner.tools_yt_status = string("not_installed")
    h.app_mut().inner.tools_ff_status = string("not_installed")
    h.app_mut().inner.tools_yt_path = string()
    h.app_mut().inner.tools_ff_path = string()
    h.app_mut().inner.tools_yt_version = string()
    h.app_mut().inner.tools_ff_version = string()
    h.app_mut().inner.tools_both_ready = false
    ui_step(&mut h, 1u32)

    if(!ui_has(&h, string_view::make("cdm_tools_yt_install"))) { env.error("yt-dlp install button missing") }
    if(!ui_has(&h, string_view::make("cdm_tools_ff_install"))) { env.error("ffmpeg install button missing") }

    var rep = h.audit()
    if(rep.errors > 0u) { env.error("tools dialog audit reported errors") }

    var shot = h.screenshot(string_view::make("/tmp/cdm_ui_tools.png"))
    if(shot is Result.Err) { env.error("tools screenshot failed") }

    if(!ui_click(&mut h, string_view::make("cdm_tools_close"))) { env.error("tools close missing") }
    if(h.app().inner.tools_open) { env.error("tools should close") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_playlist_card_renders_item_rows(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("pl_card"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var cid = cdm::create_container_item(&mut dm, cdm::ITEM_TYPE_PLAYLIST,
        string_view::make("https://youtube.com/playlist?list=PL1"), string_view::make_view(&dir),
        string_view::make("My playlist"))
    if(cid.size() == 0u) { env.error("container could not be created"); h.close(); ui_rm(dir.to_view()); return }
    var pv = cdm::YtPlVideoView()
    pv.index = 0
    pv.title = string("First video")
    pv.state = string("failed")
    pv.progress = 50.0
    pv.merge_status = string("failed")
    h.app_mut().inner.yt_pl_videos.push_back(pv)
    h.app_mut().inner.yt_pl_container_id = cid.copy()
    h.app_mut().inner.yt_pl_expanded = true
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    if(!ui_has(&h, string_view::make("cdm_pl_toggle"))) { env.error("playlist toggle missing") }
    if(!ui_has(&h, string_view::make("cdm_plv_retry"))) { env.error("failed item retry missing") }
    var rep = h.audit()
    if(rep.errors > 0u) { ui_report_audit(env, &rep) }

    var shot = h.screenshot(string_view::make("/tmp/cdm_ui_playlist.png"))
    if(shot is Result.Err) { env.error("playlist screenshot failed") }

    h.close()
    ui_rm(dir.to_view())
}

// ---- Command ranges / selection mapping regressions ----------------------

@test
public func CDM_UI_command_ranges_are_disjoint(env : &mut TestEnv) {
    if(!cdm::yt_video_cmd(cdm::CMD_YT_VIDEO_BASE)) { env.error("video base should be in range") }
    if(cdm::yt_video_cmd(cdm::CMD_YT_AUDIO_BASE)) { env.error("video range must not swallow the audio base") }
    if(!cdm::yt_audio_cmd(cdm::CMD_YT_AUDIO_BASE)) { env.error("audio base should be in range") }
    if(cdm::yt_audio_cmd(cdm::CMD_YT_MINQ_BASE)) { env.error("audio range must not swallow min-quality") }
    if(!cdm::yt_entry_cmd(cdm::CMD_YT_ENTRY_BASE)) { env.error("entry base should be in range") }
    if(cdm::yt_entry_cmd(cdm::CMD_TOOLS_CLOSE)) { env.error("entry range must not swallow tools close") }
    if(!cdm::pl_retry_cmd(cdm::CMD_PL_RETRY_BASE)) { env.error("retry base should be in range") }
    if(cdm::pl_retry_cmd(cdm::CMD_PL_OPEN_BASE)) { env.error("retry range must not swallow open base") }
    if(!cdm::pl_open_cmd(cdm::CMD_PL_OPEN_BASE)) { env.error("open base should be in range") }
    // Past the documented capacity is out of range (ignored, never misrouted).
    if(cdm::yt_entry_cmd(cdm::CMD_YT_ENTRY_BASE + cdm::CMD_YT_ENTRY_CAP)) { env.error("entry past capacity must be out of range") }
    if(cdm::pl_retry_cmd(cdm::CMD_PL_RETRY_BASE + cdm::CMD_PL_ITEM_CAP)) { env.error("retry past capacity must be out of range") }
}

@test
public func CDM_UI_audio_only_uses_audio_selection(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("audio_sel"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = cdm::CdmUi.make(&raw mut dm, settings)
    var f = cdm::YtFormat()
    f.format_id = string::make("251"); f.ext = string::make("webm")
    f.acodec = string::make("opus"); f.vcodec = string::make("none")
    app.yt_audio_formats.push_back(f)
    app.yt_selected_audio = 0
    app.yt_format_mode = 2u8
    var sel = app.yt_format_selector()
    if(!sel.equals_view("251")) { env.error("audio-only mode must use the selected audio format") }
    app.yt_selected_audio = -1
    var best = app.yt_format_selector()
    if(!best.equals_view("best")) { env.error("unselected audio should fall back to best") }
    cdm::shutdown(&mut dm)
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_tool_install_success_is_per_tool(env : &mut TestEnv) {
    // ffmpeg present must not mask a failed yt-dlp install.
    if(cdm::tool_install_succeeded(0, string_view::make("not_installed"), string_view::make("installed"))) { env.error("yt-dlp failure reported as success because ffmpeg is installed") }
    if(!cdm::tool_install_succeeded(0, string_view::make("installed"), string_view::make("not_installed"))) { env.error("yt-dlp installed should be success") }
    if(!cdm::tool_install_succeeded(1, string_view::make("not_installed"), string_view::make("installed"))) { env.error("ffmpeg installed should be success") }
}

// ---- destructive-action confirmations, bulk clear, settings parity --------

@test
public func CDM_UI_remove_file_from_disk_requires_confirmation(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("rmfile"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("rf-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/payload.bin"), string_view::make_view(&dir), string_view::make("payload.bin"), 0, 0)
    var idx = cdm::find_item_index(&dm, &id)
    dm.items.at_mut(idx).state = cdm::STATE_DONE
    var fpath = dir.copy()
    fpath.append('/')
    fpath.append_view("payload.bin")
    unsafe {
        var f = fopen(fpath.data(), "wb")
        if(f != null) {
            var payload = string::make("payload-bytes")
            var _w = fwrite(payload.data() as *mut u8, 1, payload.size(), f)
            fclose(f)
        }
    }
    if(!ui_path_exists(fpath.to_view())) { env.error("setup file was not created") }
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("menu button missing") }
    if(!ui_has(&h, string_view::make("cdm_menu_0_11"))) { env.error("remove-file menu entry missing") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_11"))) { env.error("remove-file entry not clickable") }
    if(!h.app().inner.confirm_open) { env.error("remove file should ask first") }
    if(!ui_has(&h, string_view::make("cdm_confirm_dialog"))) { env.error("confirm dialog did not render") }
    if(!ui_path_exists(fpath.to_view())) { env.error("file deleted before confirmation") }

    if(!ui_click(&mut h, string_view::make("cdm_confirm_cancel"))) { env.error("confirm cancel missing") }
    if(h.app().inner.confirm_open) { env.error("cancel should close the confirmation") }
    if(!ui_path_exists(fpath.to_view())) { env.error("cancel must keep the file") }
    if(dm.items.size() != 1u) { env.error("cancel must keep the item") }

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("menu button missing (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_11"))) { env.error("remove-file entry not clickable (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_ok"))) { env.error("confirm ok missing") }
    if(ui_path_exists(fpath.to_view())) { env.error("confirmed remove should delete the file") }
    if(dm.items.size() != 0u) { env.error("confirmed remove should drop the item") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("File deleted")) == std::NPOS) { env.error("remove-file toast") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_restart_requires_confirmation(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("restart"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var id = string("rs-1")
    var _a = cdm::add_task_ex_id(&mut dm, id.to_view(), string_view::make("https://example.com/rs.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var idx = cdm::find_item_index(&dm, &id)
    dm.items.at_mut(idx).state = cdm::STATE_FAILED
    dm.items.at_mut(idx).downloaded_bytes = 10
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("menu button missing") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_7"))) { env.error("restart entry missing") }
    if(!h.app().inner.confirm_open) { env.error("restart should ask first") }
    if(dm.items.at_ref(cdm::find_item_index(&dm, &id)).downloaded_bytes != 10) { env.error("restart ran before confirmation") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_cancel"))) { env.error("restart cancel missing") }
    if(dm.items.at_ref(cdm::find_item_index(&dm, &id)).downloaded_bytes != 10) { env.error("cancelled restart must not reset progress") }

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("menu button missing (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_7"))) { env.error("restart entry missing (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_ok"))) { env.error("restart confirm missing") }
    if(dm.items.at_ref(cdm::find_item_index(&dm, &id)).downloaded_bytes != 0) { env.error("confirmed restart should reset progress") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_clear_finished_bulk_action(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("clear_finished"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var idd = string("cf-done")
    var idc = string("cf-cancel")
    var idq = string("cf-queued")
    var _1 = cdm::add_task_ex_id(&mut dm, idd.to_view(), string_view::make("https://example.com/done.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var _2 = cdm::add_task_ex_id(&mut dm, idc.to_view(), string_view::make("https://example.com/cancel.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    var _3 = cdm::add_task_ex_id(&mut dm, idq.to_view(), string_view::make("https://example.com/queued.bin"), string_view::make_view(&dir), string_view(), 0, 0)
    ui_set_item_state(&mut dm, &idd, cdm::STATE_DONE)
    ui_set_item_state(&mut dm, &idc, cdm::STATE_CANCELLED)
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    if(!ui_click(&mut h, string_view::make("cdm_clear_finished"))) { env.error("clear finished button missing") }
    if(!h.app().inner.confirm_open) { env.error("clear finished should ask first") }
    if(dm.items.size() != 3u) { env.error("clear finished ran before confirmation") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_cancel"))) { env.error("clear cancel missing") }
    if(dm.items.size() != 3u) { env.error("cancelled clear must keep the items") }

    if(!ui_click(&mut h, string_view::make("cdm_clear_finished"))) { env.error("clear finished button missing (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_ok"))) { env.error("clear confirm missing") }
    if(dm.items.size() != 1u) { env.error("clear finished should remove done/cancelled only") }
    if(!dm.items.at_ref(0u).id.equals(&idq)) { env.error("clear finished removed the queued item") }
    if(h.app().inner.toast_text.find_or_npos(string_view::make("cleared")) == std::NPOS) { env.error("clear finished toast") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_settings_every_field_saves_and_reloads(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("settings_all"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    if(!ui_click(&mut h, string_view::make("cdm_header_settings"))) { env.error("settings button missing") }
    if(!ui_has(&h, string_view::make("cdm_set_min_segment"))) { env.error("min segment control missing") }
    if(!ui_has(&h, string_view::make("cdm_settings_enable_resume"))) { env.error("enable-resume switch missing") }
    // Switches dispatch their command like any other control.
    if(!ui_click_visible_in_settings(&mut h, string_view::make("cdm_settings_enable_resume"))) { env.error("enable-resume switch not clickable") }
    if(h.app().inner.set_enable_resume) { env.error("enable-resume switch did not toggle") }
    if(!ui_click_visible_in_settings(&mut h, string_view::make("cdm_settings_allow_segments"))) { env.error("allow-segments switch not clickable") }
    if(h.app().inner.set_allow_segments) { env.error("allow-segments switch did not toggle") }

    h.app_mut().inner.set_min_segment = string("131072")
    h.app_mut().inner.set_temp_folder = string("/tmp/cdm_tmpdir")
    h.app_mut().inner.set_referer = string("https://ref.example.com")
    h.app_mut().inner.set_auth = string("Bearer tok")
    h.app_mut().inner.set_filename_template = string("{name}.{ext}")
    h.app_mut().inner.set_checksum = string("sha256:abc")
    h.app_mut().inner.set_language = string("en")
    h.app_mut().inner.set_max_history = string("50")
    h.app_mut().inner.set_sched_start = string("01:00")
    h.app_mut().inner.set_sched_end = string("07:00")
    h.app_mut().inner.set_per_limit = string("128")
    h.app_mut().inner.set_yt_output = string("%(title)s.%(ext)s")
    h.app_mut().inner.set_yt_audio_format = string("mp3")
    h.app_mut().inner.set_yt_audio_quality = string("5")
    h.app_mut().inner.set_yt_recode = string("mp4")
    h.app_mut().inner.set_yt_merge = string("mkv")
    h.app_mut().inner.set_yt_sub_langs = string("en,ja")
    h.app_mut().inner.set_yt_convert_subs = string("srt")
    h.app_mut().inner.set_yt_pl_start = string("2")
    h.app_mut().inner.set_yt_pl_end = string("8")
    h.app_mut().inner.set_yt_pl_items = string("1,2,5-10")
    h.app_mut().inner.set_yt_geo_country = string("US")
    h.app_mut().inner.set_yt_extractor_retries = string("5")
    h.app_mut().inner.set_yt_socket_timeout = string("45")
    h.app_mut().inner.set_yt_username = string("user")
    h.app_mut().inner.set_yt_password = string("pass")
    h.app_mut().inner.set_yt_exec = string("echo {}")
    h.app_mut().inner.set_yt_ffmpeg = string("/usr/bin/ffmpeg")
    h.app_mut().inner.set_yt_sb_mark = string("sponsor")
    h.app_mut().inner.set_yt_source_addr = string("127.0.0.1")
    h.app_mut().inner.set_yt_trim = string("120")
    h.app_mut().inner.set_ff_vcodec = string("h264")
    h.app_mut().inner.set_ff_acodec = string("aac")
    h.app_mut().inner.set_ff_abitrate = string("192K")
    h.app_mut().inner.set_move_completed = string("/tmp/cdm_done")
    h.app_mut().inner.set_enable_resume = false
    h.app_mut().inner.set_allow_segments = false
    h.app_mut().inner.set_use_categories = false
    h.app_mut().inner.set_force_ipv4 = true
    h.app_mut().inner.set_notifications = false
    h.app_mut().inner.set_clipboard = true
    h.app_mut().inner.set_scheduler = true
    h.app_mut().inner.set_yt_write_subs = true
    h.app_mut().inner.set_yt_write_auto_subs = true
    h.app_mut().inner.set_yt_embed_subs = true
    h.app_mut().inner.set_yt_embed_metadata = false
    h.app_mut().inner.set_yt_embed_thumbnail = true
    h.app_mut().inner.set_yt_write_description = true
    h.app_mut().inner.set_yt_write_info_json = true
    h.app_mut().inner.set_yt_write_comments = true
    h.app_mut().inner.set_yt_restrict_filenames = true
    h.app_mut().inner.set_yt_no_overwrites = false
    h.app_mut().inner.set_yt_geo_bypass = true
    h.app_mut().inner.set_yt_netrc = true
    h.app_mut().inner.set_yt_remove_sponsorblock = true
    h.app_mut().inner.set_yt_legacy_connect = true
    h.app_mut().inner.set_yt_no_check_certs = true
    h.app_mut().inner.set_auto_rename = true

    if(!ui_click(&mut h, string_view::make("cdm_settings_save"))) { env.error("settings save missing") }
    if(h.app().inner.settings_open) { env.error("settings should close after save") }
    if(h.app().inner.set_error.size() != 0u) { env.error("valid settings produced a validation error") }

    // In-memory model updated.
    if(h.app().inner.settings.min_segment_size != 131072) { env.error("min segment not stored") }
    if(h.app().inner.settings.enable_resume) { env.error("enable_resume should be false") }
    if(h.app().inner.settings.move_completed_to.size() == 0u) { env.error("move-completed not stored") }
    if(!h.app().inner.settings.download_scheduler_enabled) { env.error("scheduler not stored") }
    if(!h.app().inner.settings.yt_write_subs) { env.error("yt subs not stored") }
    if(h.app().inner.settings.yt_embed_metadata) { env.error("embed metadata should be false") }

    // Applied to the live manager.
    if(dm.min_segment_size != 131072) { env.error("min segment not applied to manager") }
    if(dm.enable_resume) { env.error("enable_resume not applied") }
    if(!dm.force_ipv4) { env.error("force_ipv4 not applied") }
    if(dm.notifications_enabled) { env.error("notifications not applied") }
    if(!dm.yt_write_subs) { env.error("yt_write_subs not applied") }
    if(!dm.move_completed_to.equals_view("/tmp/cdm_done")) { env.error("move_completed_to not applied") }

    // Saved to disk and parsed back by load_settings.
    var loaded = cdm::CdmSettings()
    if(!cdm::load_settings(&raw mut loaded)) { env.error("load_settings failed") }
    if(loaded.min_segment_size != 131072) { env.error("disk min segment") }
    if(!loaded.temporary_folder.equals_view("/tmp/cdm_tmpdir")) { env.error("disk temporary folder") }
    if(!loaded.referer_header.equals_view("https://ref.example.com")) { env.error("disk referer") }
    if(!loaded.auth_header.equals_view("Bearer tok")) { env.error("disk auth") }
    if(!loaded.filename_template.equals_view("{name}.{ext}")) { env.error("disk filename template") }
    if(!loaded.checksum.equals_view("sha256:abc")) { env.error("disk checksum") }
    if(!loaded.language.equals_view("en")) { env.error("disk language") }
    if(loaded.max_history != 50) { env.error("disk max history") }
    if(!loaded.download_scheduler_start.equals_view("01:00")) { env.error("disk scheduler start") }
    if(!loaded.download_scheduler_end.equals_view("07:00")) { env.error("disk scheduler end") }
    if(loaded.bandwidth_limit_per != 128) { env.error("disk per-download limit") }
    if(!loaded.yt_output_template.equals_view("%(title)s.%(ext)s")) { env.error("disk yt output") }
    if(!loaded.yt_audio_format.equals_view("mp3")) { env.error("disk yt audio format") }
    if(loaded.yt_audio_quality != 5) { env.error("disk yt audio quality") }
    if(!loaded.yt_recode_video.equals_view("mp4")) { env.error("disk yt recode") }
    if(!loaded.yt_merge_output_format.equals_view("mkv")) { env.error("disk yt merge") }
    if(!loaded.yt_sub_langs.equals_view("en,ja")) { env.error("disk yt sub langs") }
    if(!loaded.yt_convert_subs.equals_view("srt")) { env.error("disk yt convert subs") }
    if(loaded.yt_playlist_start != 2) { env.error("disk yt playlist start") }
    if(loaded.yt_playlist_end != 8) { env.error("disk yt playlist end") }
    if(!loaded.yt_playlist_items.equals_view("1,2,5-10")) { env.error("disk yt playlist items") }
    if(!loaded.yt_geo_bypass_country.equals_view("US")) { env.error("disk yt geo country") }
    if(loaded.yt_extractor_retries != 5) { env.error("disk yt extractor retries") }
    if(loaded.yt_socket_timeout != 45) { env.error("disk yt socket timeout") }
    if(!loaded.yt_username.equals_view("user")) { env.error("disk yt username") }
    if(!loaded.yt_exec_cmd.equals_view("echo {}")) { env.error("disk yt exec") }
    if(!loaded.yt_ffmpeg_location.equals_view("/usr/bin/ffmpeg")) { env.error("disk yt ffmpeg") }
    if(!loaded.yt_sponsorblock_mark.equals_view("sponsor")) { env.error("disk yt sponsorblock mark") }
    if(!loaded.yt_source_address.equals_view("127.0.0.1")) { env.error("disk yt source address") }
    if(loaded.yt_trim_filenames != 120) { env.error("disk yt trim") }
    if(!loaded.ffmpeg_video_codec.equals_view("h264")) { env.error("disk ffmpeg video") }
    if(!loaded.ffmpeg_audio_codec.equals_view("aac")) { env.error("disk ffmpeg audio") }
    if(!loaded.ffmpeg_audio_bitrate.equals_view("192K")) { env.error("disk ffmpeg bitrate") }
    if(!loaded.move_completed_to.equals_view("/tmp/cdm_done")) { env.error("disk move completed") }
    if(loaded.enable_resume) { env.error("disk enable resume") }
    if(loaded.allow_segments) { env.error("disk allow segments") }
    if(loaded.use_categories) { env.error("disk use categories") }
    if(!loaded.force_ipv4) { env.error("disk force ipv4") }
    if(loaded.notifications_enabled) { env.error("disk notifications") }
    if(!loaded.clipboard_monitor) { env.error("disk clipboard") }
    if(!loaded.download_scheduler_enabled) { env.error("disk scheduler enabled") }
    if(!loaded.yt_write_subs) { env.error("disk yt write subs") }
    if(!loaded.yt_write_auto_subs) { env.error("disk yt auto subs") }
    if(!loaded.yt_embed_subs) { env.error("disk yt embed subs") }
    if(loaded.yt_embed_metadata) { env.error("disk yt embed metadata") }
    if(!loaded.yt_embed_thumbnail) { env.error("disk yt embed thumbnail") }
    if(!loaded.yt_write_description) { env.error("disk yt write description") }
    if(!loaded.yt_write_info_json) { env.error("disk yt write info") }
    if(!loaded.yt_write_comments) { env.error("disk yt write comments") }
    if(!loaded.yt_restrict_filenames) { env.error("disk yt restrict") }
    if(loaded.yt_no_overwrites) { env.error("disk yt no overwrites") }
    if(!loaded.yt_geo_bypass) { env.error("disk yt geo bypass") }
    if(!loaded.yt_netrc) { env.error("disk yt netrc") }
    if(!loaded.yt_remove_sponsorblock) { env.error("disk yt sponsorblock") }
    if(!loaded.yt_legacy_server_connect) { env.error("disk yt legacy") }
    if(!loaded.yt_no_check_certificates) { env.error("disk yt no check certs") }
    if(!loaded.auto_rename_duplicates) { env.error("disk auto rename") }

    var set_audit = h.audit()
    if(set_audit.errors > 0u) { ui_report_audit(env, &set_audit) }

    h.close()
    ui_rm(dir.to_view())
}

// ---- playlist container card menu, settings export/import, serializer ------

@test
public func CDM_UI_playlist_card_menu_actions(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("pl_menu"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var cid = cdm::create_container_item(&mut dm, cdm::ITEM_TYPE_PLAYLIST,
        string_view::make("https://youtube.com/playlist?list=PL1"), string_view::make_view(&dir),
        string_view::make("Menu playlist"))
    if(cid.size() == 0u) { env.error("container could not be created"); h.close(); ui_rm(dir.to_view()); return }
    h.app_mut().inner.poll()
    ui_step(&mut h, 1u32)

    if(!ui_click(&mut h, string_view::make("cdm_pl_menu_btn_0"))) { env.error("playlist menu button missing") }
    if(h.app().inner.menu_slot != 0u32) { env.error("playlist menu did not open on slot 0") }
    if(!ui_has(&h, string_view::make("cdm_pl_menu_0"))) { env.error("playlist menu overlay missing") }
    if(!ui_has(&h, string_view::make("cdm_menu_0_6"))) { env.error("open-folder entry missing") }
    if(!ui_has(&h, string_view::make("cdm_menu_0_7"))) { env.error("restart entry missing") }
    if(!ui_has(&h, string_view::make("cdm_menu_0_4"))) { env.error("remove entry missing") }

    // Remove asks first; cancelling keeps the container.
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_4"))) { env.error("remove entry not clickable") }
    if(!h.app().inner.confirm_open) { env.error("playlist remove should ask first") }
    if(dm.items.size() != 1u) { env.error("playlist remove ran before confirmation") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_cancel"))) { env.error("confirm cancel missing") }
    if(dm.items.size() != 1u) { env.error("cancelled playlist remove must keep the container") }

    // Restart has the same confirmation gate.
    if(!ui_click(&mut h, string_view::make("cdm_pl_menu_btn_0"))) { env.error("playlist menu button missing (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_7"))) { env.error("restart entry not clickable") }
    if(!h.app().inner.confirm_open) { env.error("playlist restart should ask first") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_cancel"))) { env.error("restart cancel missing") }

    // Confirmed remove drops the container from the queue.
    if(!ui_click(&mut h, string_view::make("cdm_pl_menu_btn_0"))) { env.error("playlist menu button missing (3)") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_4"))) { env.error("remove entry not clickable (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_ok"))) { env.error("remove confirm missing") }
    if(dm.items.size() != 0u) { env.error("confirmed playlist remove should drop the container") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_settings_export_import_roundtrip(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("settings_io"))
    var dm = cdm::DownloadManager()
    dm.download_dir = dir.copy()
    dm.max_concurrent = 6
    dm.download_scheduler_enabled = true
    dm.download_scheduler_start = string("02:30")
    dm.download_scheduler_end = string("06:15")
    dm.user_agent = string("ExportUA/1")
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var file = dir.copy()
    file.append_view("/settings-export.json")
    if(!h.app_mut().inner.export_settings_to(file.to_view())) { env.error("export failed") }
    if(!ui_path_exists(file.to_view())) { env.error("export file missing") }

    // Mutate the in-memory model, then import the exported file back.
    h.app_mut().inner.settings.max_concurrent = 1
    h.app_mut().inner.settings.download_scheduler_enabled = false
    h.app_mut().inner.settings.download_scheduler_start = string()
    if(!h.app_mut().inner.import_settings_from(file.to_view())) { env.error("import failed") }
    if(h.app().inner.settings.max_concurrent != 6) { env.error("import did not restore max concurrent") }
    if(!h.app().inner.settings.download_scheduler_enabled) { env.error("import did not restore scheduler enabled") }
    if(!h.app().inner.settings.download_scheduler_start.equals_view("02:30")) { env.error("import did not restore scheduler start") }
    if(!h.app().inner.settings.download_scheduler_end.equals_view("06:15")) { env.error("import did not restore scheduler end") }
    if(!h.app().inner.settings.user_agent.equals_view("ExportUA/1")) { env.error("import did not restore user agent") }
    // The import is applied to the live manager and re-populates the dialog.
    if(!dm.download_scheduler_end.equals_view("06:15")) { env.error("import not applied to live manager") }
    if(!h.app().inner.set_concurrent.equals_view("6")) { env.error("import did not repopulate dialog fields") }

    // A non-JSON file is rejected with an inline error and leaves settings alone.
    var bad = dir.copy()
    bad.append_view("/bad.json")
    unsafe {
        var f = fopen(bad.data(), "w")
        if(f != null) {
            var payload = string::make("not a settings file")
            var _w = fwrite(payload.data() as *mut u8, 1, payload.size(), f)
            fclose(f)
        }
    }
    if(h.app_mut().inner.import_settings_from(bad.to_view())) { env.error("non-JSON import should fail") }
    if(h.app().inner.set_error.size() == 0u) { env.error("failed import should report an inline error") }
    if(h.app().inner.settings.max_concurrent != 6) { env.error("failed import must not change settings") }

    h.close()
    ui_rm(dir.to_view())
}

@test
public func CDM_UI_settings_string_serializer_carries_scheduler(env : &mut TestEnv) {
    var s = cdm::CdmSettings()
    s.download_scheduler_enabled = true
    s.download_scheduler_start = string("02:30")
    s.download_scheduler_end = string("06:15")
    var text = cdm::save_settings_to_string(&s)
    if(text.find_or_npos(string_view::make("schedulerEnabled")) == std::NPOS) { env.error("serializer missing schedulerEnabled") }
    if(text.find_or_npos(string_view::make("schedulerStart")) == std::NPOS) { env.error("serializer missing schedulerStart") }
    if(text.find_or_npos(string_view::make("schedulerEnd")) == std::NPOS) { env.error("serializer missing schedulerEnd") }
    var back = cdm::parse_settings_string(text.to_view())
    if(!back.download_scheduler_enabled) { env.error("scheduler enabled did not round-trip") }
    if(!back.download_scheduler_start.equals_view("02:30")) { env.error("scheduler start did not round-trip") }
    if(!back.download_scheduler_end.equals_view("06:15")) { env.error("scheduler end did not round-trip") }
}

// The Ledger layout has to stay usable when the window is narrow. Regression
// for the QA findings A11Y-004/A11Y-013: rows used to overflow at 1024 and 800
// (actions clipped, badge painted over the name) and the header/filter row ran
// past the viewport. Exact sizes come from the harness viewport.
func ui_rect_right_over(r : Rect, limit : float) : bool { return r.x + r.w > limit + 0.5f }

func <A> ui_check_node_inside(env : &mut TestEnv, h : &UiHarness<A>, tid : string_view, limit : float) where A : Application {
    var found = h.find_test_id(tid)
    if(found is Option.None) { env.error("missing node"); return } else {}
    var Some(n) = found else unsafe { unreachable }
    var bo = h.bounds(n)
    if(bo is Option.None) { env.error("missing bounds"); return } else {}
    var Some(r) = bo else unsafe { unreachable }
    if(ui_rect_right_over(r, limit)) { env.error("node escapes the viewport") }
}

@test
public func CDM_UI_responsive_layout_fits_narrow_windows(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("responsive"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var ids = vector<string>()
    var urls = vector<string>()
    ids.push(string("r-0")); urls.push(string("https://example.com/a-really-long-filename-that-should-be-ellipsized-in-the-queue-row-0123456789-abcdefghij.iso"))
    ids.push(string("r-1")); urls.push(string("https://example.com/ubuntu-24.04-desktop-amd64.iso"))
    ids.push(string("r-2")); urls.push(string("https://example.com/report.pdf"))
    ids.push(string("r-3")); urls.push(string("https://example.com/photo.jpg"))
    var ai : size_t = 0u
    while(ai < ids.size()) {
        var idv = ids.at_ref(ai)
        var uv = urls.at_ref(ai)
        var _a = cdm::add_task_ex_id(&mut dm, idv.to_view(), uv.to_view(), string_view::make_view(&dir), string_view(), 0, 0)
        ai = ai + 1u
    }
    ui_set_item_state(&mut dm, ids.at_ref(0u), cdm::STATE_PAUSED)
    ui_set_item_state(&mut dm, ids.at_ref(1u), cdm::STATE_DONE)
    ui_set_item_state(&mut dm, ids.at_ref(2u), cdm::STATE_FAILED)
    ui_set_item_state(&mut dm, ids.at_ref(3u), cdm::STATE_FAILED)
    h.app_mut().inner.poll()
    ui_step(&mut h, 2u32)

    var widths = vector<float>(); widths.push(1280.0f); widths.push(1024.0f); widths.push(800.0f); widths.push(700.0f)
    var heights = vector<float>(); heights.push(800.0f); heights.push(700.0f); heights.push(600.0f); heights.push(500.0f)
    var si : size_t = 0u
    while(si < widths.size()) {
        var vw = widths.at(si)
        var vh = heights.at(si)
        h.set_size(vw, vh)
        ui_step(&mut h, 2u32)

        var rep = h.audit()
        if(rep.errors > 0u) { ui_report_audit(env, &rep) }

        // Chrome must not run past the viewport.
        var of = h.overflow_findings()
        var fi : size_t = 0u
        while(fi < of.size()) {
            var f = unsafe { of.get_ptr(fi) }
            var tid = unsafe { f.test_id }
            if(tid.starts_with(&string_view::make("cdm_header"))) { env.error("header control overflows the viewport") } else {}
            if(tid.starts_with(&string_view::make("cdm_clear"))) { env.error("clear finished overflows the viewport") } else {}
            fi = fi + 1u
        }

        // Row actions and the row menu stay inside the window at every size.
        ui_check_node_inside(env, &h, string_view::make("cdm_act_0_1"), vw)
        ui_check_node_inside(env, &h, string_view::make("cdm_menu_btn_0"), vw)
        ui_check_node_inside(env, &h, string_view::make("cdm_header_settings"), vw)

        // The name column ends before the badge starts (the old bug painted
        // the badge over the name).
        var name_id = h.find_test_id(string_view::make("cdm_row_name_0"))
        var badge_id = h.find_test_id(string_view::make("cdm_row_badge_0"))
        if(name_id is Option.Some && badge_id is Option.Some) {
            var Some(nn) = name_id else unsafe { unreachable }
            var Some(bn) = badge_id else unsafe { unreachable }
            var nbo = h.bounds(nn)
            var bbo = h.bounds(bn)
            if(nbo is Option.Some && bbo is Option.Some) {
                var Some(nr) = nbo else unsafe { unreachable }
                var Some(br) = bbo else unsafe { unreachable }
                if(nr.x + nr.w > br.x + 0.5f) { env.error("name overlaps the status badge") }
            }
        }

        // Sidebar: icon rail below 720 px, a 132 px labeled column until
        // 1000 px, then the full 216 px column.
        var side_id = h.find_test_id(string_view::make("cdm_sidebar"))
        if(side_id is Option.Some) {
            var Some(sn) = side_id else unsafe { unreachable }
            var sbo = h.bounds(sn)
            if(sbo is Option.Some) {
                var Some(sr) = sbo else unsafe { unreachable }
                if(vw < 720.0f && sr.w > 60.0f) { env.error("sidebar should collapse to the rail") }
                if(vw >= 720.0f && vw < 1000.0f && (sr.w < 120.0f || sr.w > 150.0f)) { env.error("sidebar should be the compact labeled column") }
                if(vw >= 1000.0f && sr.w < 200.0f) { env.error("sidebar should be full width") }
            }
        }

        // Clear finished is reachable at every size (head on wide, footer on narrow).
        if(!ui_has(&h, string_view::make("cdm_clear_finished"))) { env.error("clear finished missing") }
        // Settings is reachable at every size.
        if(!ui_has(&h, string_view::make("cdm_header_settings"))) { env.error("settings button missing") }

        // Exact-size proof (long name shows "..."; no row is clipped).
        var shot_path = string::make("/tmp/cdm_responsive_")
        shot_path.append_uinteger(vw as ubigint)
        shot_path.append_view(".png")
        var shot = h.screenshot(shot_path.to_view())
        if(shot is Result.Err) { env.error("responsive screenshot failed") }
        si = si + 1u
    }

    h.close()
    ui_rm(dir.to_view())
}

// Every surface at the reference desktop size (1280x800), rendered at scale 1
// so the PNGs are small enough to review: main (light/dark), Add, Settings
// (top / middle / backup), YouTube, Tools, Edit, Change URL and the
// destructive confirmation.
@test
public func CDM_UI_surfaces_at_1280x800(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("surfaces_1280"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }

    var ids = vector<string>()
    var urls = vector<string>()
    ids.push(string("r-0")); urls.push(string("https://example.com/ubuntu-24.04-desktop-amd64.iso"))
    ids.push(string("r-1")); urls.push(string("https://cdn.example.org/album-track-01.flac"))
    ids.push(string("r-2")); urls.push(string("https://example.com/annual-report-2026.pdf"))
    ids.push(string("r-3")); urls.push(string("https://example.com/tutorial.mp4"))
    var ai : size_t = 0u
    while(ai < ids.size()) {
        var idv = ids.at_ref(ai)
        var uv = urls.at_ref(ai)
        var _a = cdm::add_task_ex_id(&mut dm, idv.to_view(), uv.to_view(), string_view::make_view(&dir), string_view(), 0, 0)
        ai = ai + 1u
    }
    ui_set_item_state(&mut dm, ids.at_ref(0u), cdm::STATE_PAUSED)
    ui_set_item_state(&mut dm, ids.at_ref(1u), cdm::STATE_DONE)
    ui_set_item_state(&mut dm, ids.at_ref(2u), cdm::STATE_FAILED)
    ui_set_item_state(&mut dm, ids.at_ref(3u), cdm::STATE_CANCELLED)
    h.app_mut().inner.poll()
    h.set_size(1280.0f, 800.0f)
    ui_step(&mut h, 2u32)

    var shot = h.screenshot(string_view::make("/tmp/cdm_1280_main_light.png"))
    if(shot is Result.Err) { env.error("main screenshot failed") }

    if(!ui_click(&mut h, string_view::make("cdm_header_add"))) { env.error("add button missing") }
    var a_rep = h.audit()
    if(a_rep.errors > 0u) { ui_report_audit(env, &a_rep) }
    var a_shot = h.screenshot(string_view::make("/tmp/cdm_1280_add.png"))
    if(a_shot is Result.Err) { env.error("add screenshot failed") }
    if(!ui_click(&mut h, string_view::make("cdm_add_cancel"))) { env.error("add cancel missing") }

    if(!ui_click(&mut h, string_view::make("cdm_header_settings"))) { env.error("settings button missing") }
    var s_rep = h.audit()
    if(s_rep.errors > 0u) { ui_report_audit(env, &s_rep) }
    var s_shot = h.screenshot(string_view::make("/tmp/cdm_1280_settings_top.png"))
    if(s_shot is Result.Err) { env.error("settings screenshot failed") }
    var body = h.find_test_id(string_view::make("cdm_settings_body"))
    if(body is Option.Some) {
        var Some(bn) = body else unsafe { unreachable }
        var _sc = h.scroll(bn, 0.0f, 900.0f)
        ui_step(&mut h, 2u32)
        var m_shot = h.screenshot(string_view::make("/tmp/cdm_1280_settings_mid.png"))
        if(m_shot is Result.Err) { env.error("settings mid screenshot failed") }
        var _sc2 = h.scroll(bn, 0.0f, 4000.0f)
        ui_step(&mut h, 2u32)
        var bk_shot = h.screenshot(string_view::make("/tmp/cdm_1280_settings_backup.png"))
        if(bk_shot is Result.Err) { env.error("settings backup screenshot failed") }
    } else { env.error("settings body missing") }
    if(!ui_click(&mut h, string_view::make("cdm_settings_cancel"))) { env.error("settings cancel missing") }

    if(!ui_click(&mut h, string_view::make("cdm_header_youtube"))) { env.error("youtube button missing") }
    var y_shot = h.screenshot(string_view::make("/tmp/cdm_1280_youtube.png"))
    if(y_shot is Result.Err) { env.error("youtube screenshot failed") }
    if(!ui_click(&mut h, string_view::make("cdm_yt_close"))) { env.error("youtube close missing") }

    if(!ui_click(&mut h, string_view::make("cdm_header_tools"))) { env.error("tools button missing") }
    var t_shot = h.screenshot(string_view::make("/tmp/cdm_1280_tools.png"))
    if(t_shot is Result.Err) { env.error("tools screenshot failed") }
    if(!ui_click(&mut h, string_view::make("cdm_tools_close"))) { env.error("tools close missing") }

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("row menu missing") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_8"))) { env.error("edit entry missing") }
    var e_shot = h.screenshot(string_view::make("/tmp/cdm_1280_edit.png"))
    if(e_shot is Result.Err) { env.error("edit screenshot failed") }
    if(!ui_click(&mut h, string_view::make("cdm_edit_cancel"))) { env.error("edit cancel missing") }

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("row menu missing (2)") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_9"))) { env.error("change url entry missing") }
    var c_shot = h.screenshot(string_view::make("/tmp/cdm_1280_change.png"))
    if(c_shot is Result.Err) { env.error("change url screenshot failed") }
    if(!ui_click(&mut h, string_view::make("cdm_change_cancel"))) { env.error("change url cancel missing") }

    if(!ui_click(&mut h, string_view::make("cdm_menu_btn_0"))) { env.error("row menu missing (3)") }
    if(!ui_click(&mut h, string_view::make("cdm_menu_0_4"))) { env.error("remove entry missing") }
    var d_shot = h.screenshot(string_view::make("/tmp/cdm_1280_confirm.png"))
    if(d_shot is Result.Err) { env.error("confirm screenshot failed") }
    var d_rep = h.audit()
    if(d_rep.errors > 0u) { ui_report_audit(env, &d_rep) }
    if(!ui_click(&mut h, string_view::make("cdm_confirm_cancel"))) { env.error("confirm cancel missing") }

    if(!ui_click(&mut h, string_view::make("cdm_header_theme"))) { env.error("theme toggle missing") }
    ui_step(&mut h, 2u32)
    var dk_shot = h.screenshot(string_view::make("/tmp/cdm_1280_main_dark.png"))
    if(dk_shot is Result.Err) { env.error("dark main screenshot failed") }

    h.close()
    ui_rm(dir.to_view())
}

// Dialogs at a small window: the body must stay scrollable with a visible
// affordance instead of silently clipping fields. 800x600 is the QA size.
@test
public func CDM_UI_dialogs_scroll_at_800x600(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("dialogs_small"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }
    h.set_size(800.0f, 600.0f)
    ui_step(&mut h, 2u32)

    if(!ui_click(&mut h, string_view::make("cdm_header_add"))) { env.error("add button missing at 800") }
    if(!ui_has(&h, string_view::make("cdm_add_dialog"))) { env.error("add dialog missing") }
    if(!ui_has(&h, string_view::make("cdm_add_url"))) { env.error("add URL field missing") }
    // The body scrolls; the ui library paints the overlay scrollbar itself, so
    // the old chevron affordance is gone. Prove the body really scrolls.
    var add_body = h.by_key(key_of(string_view::make("cdm_dlg_body"), 111u64))
    if(add_body is Option.None) { env.error("add dialog body missing") }
    else {
        var Some(ab) = add_body else unsafe { unreachable }
        if(h.scroll(ab, 0.0f, 40.0f) is Result.Err) { env.error("add dialog body does not scroll") }
        ui_step(&mut h, 1u32)
    }
    var add_rep = h.audit()
    if(add_rep.errors > 0u) { ui_report_audit(env, &add_rep) }
    var add_shot = h.screenshot(string_view::make("/tmp/cdm_dialog_add_800.png"))
    if(add_shot is Result.Err) { env.error("add dialog screenshot failed") }
    if(!ui_click(&mut h, string_view::make("cdm_add_cancel"))) { env.error("add cancel missing") }

    if(!ui_click(&mut h, string_view::make("cdm_header_settings"))) { env.error("settings button missing at 800") }
    if(!ui_has(&h, string_view::make("cdm_settings_body"))) { env.error("settings body missing") }
    var set_body = h.by_key(key_of(string_view::make("cdm_dlg_body"), 117u64))
    if(set_body is Option.None) { env.error("settings dialog body missing") }
    else {
        var Some(sb) = set_body else unsafe { unreachable }
        if(h.scroll(sb, 0.0f, 60.0f) is Result.Err) { env.error("settings dialog body does not scroll") }
        ui_step(&mut h, 1u32)
    }
    var set_rep = h.audit()
    if(set_rep.errors > 0u) { ui_report_audit(env, &set_rep) }
    var set_shot = h.screenshot(string_view::make("/tmp/cdm_dialog_settings_800.png"))
    if(set_shot is Result.Err) { env.error("settings dialog screenshot failed") }

    h.close()
    ui_rm(dir.to_view())
}

// Empty state: the copy block must have a bounded width with slack, and a
// wrapped body must be measured with all its lines so the Add button starts
// below it. Regression for an intrinsic-width block: at a fractional device
// scale the text wrapped during rasterization while layout reserved one line,
// and the button painted over the second line.
@test
public func CDM_UI_empty_state_body_has_slack_and_no_overlap(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("empty_overlap"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var o = ui_options()
    o.width = 1280
    o.height = 800
    var h_r = make_harness(&mut app, o)
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }
    ui_step(&mut h, 1u32)

    var body_n = h.find_name(string_view::make("Add a download or drop a link to get started."))
    var add_n = h.find_test_id(string_view::make("cdm_empty_add"))
    if(body_n is Option.None || add_n is Option.None) { env.error("empty state nodes missing") }
    else {
        var Some(bn) = body_n else unsafe { unreachable }
        var Some(an) = add_n else unsafe { unreachable }
        var bb = h.bounds(bn)
        var ab = h.bounds(an)
        if(bb is Option.None || ab is Option.None) { env.error("empty state bounds missing") }
        else {
            var Some(br) = bb else unsafe { unreachable }
            var Some(ar) = ab else unsafe { unreachable }
            // Intrinsic sizing made the body exactly as wide as its text, leaving
            // zero slack for device-scale rounding.
            if(br.w < 300.0f) { env.error("empty body has no width slack") }
            if(ar.y < br.y + br.h) { env.error("Add download overlaps the empty body") }
        }
    }

    // Narrow: the longer category copy wraps, and the measured height must
    // cover both lines.
    h.set_size(320.0f, 400.0f)
    h.app_mut().inner.category_filter = 1
    ui_step(&mut h, 1u32)
    var cat_body = h.find_name(string_view::make("Downloads in this category will appear here."))
    var cat_add = h.find_test_id(string_view::make("cdm_empty_add"))
    if(cat_body is Option.None || cat_add is Option.None) { env.error("narrow empty state nodes missing") }
    else {
        var Some(cbn) = cat_body else unsafe { unreachable }
        var Some(can) = cat_add else unsafe { unreachable }
        var cbb = h.bounds(cbn)
        var cab = h.bounds(can)
        if(cbb is Option.None || cab is Option.None) { env.error("narrow empty state bounds missing") }
        else {
            var Some(cbr) = cbb else unsafe { unreachable }
            var Some(car) = cab else unsafe { unreachable }
            if(cbr.h < 30.0f) { env.error("wrapped body was measured as one line") }
            if(car.y < cbr.y + cbr.h) { env.error("Add download overlaps the wrapped body") }
        }
    }
    h.close()
    ui_rm(dir.to_view())
}

// ---- design tour ---------------------------------------------------------
// Renders every surface at the 734x397 review size in both themes and saves
// the PNGs under design/screenshots/ so the founder can compare the native UI
// with design/cdm-main.html. Not a golden test: it asserts the render and the
// audit stay clean, and writes the artifacts.
func <A> ui_tour_shot(env : &mut TestEnv, h : &mut UiHarness<A>, name : string_view) where A : Application {
    var p = string::make("design/screenshots/")
    p.append_view(&name)
    p.append_view(".png")
    var shot = h.screenshot(p.to_view())
    if(shot is Result.Err) { env.error("design tour screenshot failed") }
    var rep = h.audit()
    if(rep.errors > 0u) { ui_report_audit(env, &rep) }
}

func ui_tour_name(base : string_view, theme : string_view) : string {
    var s = string()
    s.append_view(&base)
    s.append('_')
    s.append_view(&theme)
    return s
}

func <A> ui_tour_dialogs(env : &mut TestEnv, h : &mut UiHarness<A>, theme : string_view) where A : Application {
    var n = ui_tour_name(string_view::make("add"), theme)
    if(!ui_click(h, string_view::make("cdm_header_add"))) { env.error("tour: add button missing") }
    ui_tour_shot(env, h, n.to_view())
    if(!ui_click(h, string_view::make("cdm_add_cancel"))) { env.error("tour: add cancel missing") }

    n = ui_tour_name(string_view::make("settings"), theme)
    if(!ui_click(h, string_view::make("cdm_header_settings"))) { env.error("tour: settings button missing") }
    ui_tour_shot(env, h, n.to_view())
    if(!ui_click(h, string_view::make("cdm_settings_cancel"))) { env.error("tour: settings cancel missing") }

    n = ui_tour_name(string_view::make("youtube"), theme)
    if(!ui_click(h, string_view::make("cdm_header_youtube"))) { env.error("tour: youtube button missing") }
    ui_tour_shot(env, h, n.to_view())
    if(!ui_click(h, string_view::make("cdm_yt_close"))) { env.error("tour: yt close missing") }

    n = ui_tour_name(string_view::make("tools"), theme)
    if(!ui_click(h, string_view::make("cdm_header_tools"))) { env.error("tour: tools button missing") }
    ui_tour_shot(env, h, n.to_view())
    if(!ui_click(h, string_view::make("cdm_tools_close"))) { env.error("tour: tools close missing") }
}

@test
public func CDM_UI_design_tour_734x397(env : &mut TestEnv) {
    var dir = ui_begin(string_view::make("design_tour"))
    ui_mkdir(string_view::make("design/screenshots"))
    var dm = cdm::DownloadManager()
    dm.max_concurrent = 0
    dm.download_dir = dir.copy()
    var settings = cdm::CdmSettings()
    settings.download_dir = dir.copy()
    var app = UiTestApp { inner : cdm::CdmUi.make(&raw mut dm, settings) }
    var h_r = make_harness(&mut app, ui_options())
    if(h_r is Result.Err) { env.error("harness could not start"); ui_rm(dir.to_view()); return }
    var Ok(h) = h_r else unsafe { unreachable }
    h.set_size(734.0f, 397.0f)
    ui_step(&mut h, 2u32)

    // Empty state first: nothing queued yet.
    ui_tour_shot(env, &mut h, string_view::make("empty_light"))

    var ids = vector<string>()
    var urls = vector<string>()
    ids.push(string("d-0")); urls.push(string("https://example.com/ubuntu-24.04-desktop-amd64.iso"))
    ids.push(string("d-1")); urls.push(string("https://cdn.example.org/album-track-01.flac"))
    ids.push(string("d-2")); urls.push(string("https://example.com/annual-report-2026.pdf"))
    ids.push(string("d-3")); urls.push(string("https://example.com/tutorial.mp4"))
    var ai : size_t = 0u
    while(ai < ids.size()) {
        var idv = ids.at_ref(ai)
        var uv = urls.at_ref(ai)
        var _a = cdm::add_task_ex_id(&mut dm, idv.to_view(), uv.to_view(), string_view::make_view(&dir), string_view(), 0, 0)
        ai = ai + 1u
    }
    ui_set_item_state(&mut dm, ids.at_ref(0u), cdm::STATE_PAUSED)
    ui_set_item_state(&mut dm, ids.at_ref(1u), cdm::STATE_DONE)
    ui_set_item_state(&mut dm, ids.at_ref(2u), cdm::STATE_FAILED)
    ui_set_item_state(&mut dm, ids.at_ref(3u), cdm::STATE_CANCELLED)
    h.app_mut().inner.poll()
    ui_step(&mut h, 2u32)

    ui_tour_shot(env, &mut h, string_view::make("main_light"))
    ui_tour_dialogs(env, &mut h, string_view::make("light"))

    // Dark theme: the app's own toggle drives both its flag and the host theme.
    if(!ui_click(&mut h, string_view::make("cdm_header_theme"))) { env.error("tour: theme toggle missing") }
    ui_step(&mut h, 2u32)
    ui_tour_shot(env, &mut h, string_view::make("main_dark"))
    ui_tour_dialogs(env, &mut h, string_view::make("dark"))

    // Empty state in dark: drop the queued items and repoll.
    var ri : size_t = 0u
    while(ri < ids.size()) {
        cdm::remove_task(&mut dm, ids.at_ref(ri))
        ri = ri + 1u
    }
    h.app_mut().inner.poll()
    ui_step(&mut h, 2u32)
    ui_tour_shot(env, &mut h, string_view::make("empty_dark"))

    // Overflow proof: enough rows to exceed the queue viewport, in both
    // themes, so the library's overlay scrollbar is visible in the screenshots.
    if(!ui_click(&mut h, string_view::make("cdm_header_theme"))) { env.error("tour: theme toggle missing (2)") }
    ui_step(&mut h, 2u32)
    var oids = vector<string>()
    var oi : size_t = 0u
    while(oi < 12u) {
        var oid = string::make("o-")
        oid.append_uinteger(oi as ubigint)
        var ourl = string::make("https://example.com/archive-file-")
        ourl.append_uinteger(oi as ubigint)
        ourl.append_view(".zip")
        var _o = cdm::add_task_ex_id(&mut dm, oid.to_view(), ourl.to_view(), string_view::make_view(&dir), string_view(), 0, 0)
        oids.push(oid)
        oi = oi + 1u
    }
    h.app_mut().inner.poll()
    ui_step(&mut h, 2u32)
    ui_tour_shot(env, &mut h, string_view::make("queue_overflow_light"))
    if(!ui_click(&mut h, string_view::make("cdm_header_theme"))) { env.error("tour: theme toggle missing (3)") }
    ui_step(&mut h, 2u32)
    ui_tour_shot(env, &mut h, string_view::make("queue_overflow_dark"))

    h.close()
    ui_rm(dir.to_view())
}
