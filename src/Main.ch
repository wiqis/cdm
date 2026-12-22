// ChemicalDM entry point.
//
// Desktop app: the native Chemical UI (ui + ui_kit, hosted by ui_host/GTK)
// talks to the download engine directly through the DownloadManager public
// API. There is no webview, no HTML and no JS bridge anymore.

using std::string;
using std::string_view;
using std::Result;

public func main(argc : int, argv : **char) : int {
    unsafe {
    fflush(null)

    // Test mode: when launched with --test/--test-id/--comm-id the process is a
    // child of the test runner. Dispatch to the shared test_runner before any
    // other CLI handling so `./scripts/test.sh` can drive the suite.
    var is_test = false
    for(var i = 1; i < argc; i++) {
        var a = argv[i]
        if(a == null) { continue }
        var h = fnv1_hash(a)
        if(h == comptime_fnv1_hash("--test") || h == comptime_fnv1_hash("--test-id") || h == comptime_fnv1_hash("--comm-id") || h == comptime_fnv1_hash("--test-ids") || h == comptime_fnv1_hash("--test-names")) {
            is_test = true
            break
        }
    }
    if(is_test) {
        fflush(null)
        return test_runner(argc, argv)
    }

    // Native host flags (--ui-headless, --ui-debug-port=..., --ui-width=...,
    // --ui-height=...) are parsed by gui_options for ui_host::run_with. Detect
    // them before parse_cli (which would reject them as unknown) and go straight
    // to the GUI.
    if(has_ui_flag(argc, argv)) {
        return run_gui(argc, argv)
    }

    // Parse command-line arguments. Anything other than plain URLs opts into
    // headless mode; "cdm" with no arguments opens the GUI.
    var opts = cdm::CliOptions()
    var parse_err = cdm::parse_cli(argc, argv, &mut opts)
    if(parse_err != null) {
        printf("cdm: %s\n", parse_err)
        cdm::print_help()
        return 1
    }

    if(opts.show_help) {
        cdm::print_help()
        return 0
    }
    if(opts.show_version) {
        printf("ChemicalDM %s\n", cdm::CDM_VERSION)
        return 0
    }

    var should_run_gui = opts.gui_forced || (opts.urls.size() == 0u && opts.batch_file.size() == 0u)
    if(should_run_gui) {
        return run_gui(argc, argv)
    }

    return cdm::run_headless(&opts)
    }
}

func has_ui_flag(argc : int, argv : **char) : bool {
    unsafe {
    var i = 1
    while(i < argc) {
        var a = argv[i]
        if(a != null) {
            var sv = string_view::make_no_len(a)
            var prefix = string_view::make("--ui-")
            if(sv.starts_with(&prefix)) { return true }
        }
        i = i + 1
    }
    return false
    }
}

// Build the native host options, clamping the window to the monitor so it
// never launches larger than the screen. GDK reports the monitor geometry in
// device pixels here (the window size is logical), so it is divided by the
// monitor scale; on a scale-1 display this is a no-op.
func gui_options(argc : int, argv : **char, title : string_view) : Options {
    var options = Options.make()
    options.title = title
    options.headless = false
    options.max_frames = 0u32
    options.width = 1200
    options.height = 820
    options.min_width = 320
    options.min_height = 240
    unsafe {
        // Explicit flags (tests, automation) win over the fitted default.
        var i = 1
        while(i < argc) {
            var arg = string_view::make_no_len(argv[i])
            if(arg.equals_with_len("--ui-headless", 13u)) {
                options.headless = true
                options.max_frames = 1u32
            } else if(arg.starts_with(&string_view::make("--ui-debug-port="))) {
                options.debug_port = debug_port_from_arg(arg)
            } else if(arg.starts_with(&string_view::make("--ui-width="))) {
                options.width = int_arg_tail(arg, 11u)
            } else if(arg.starts_with(&string_view::make("--ui-height="))) {
                options.height = int_arg_tail(arg, 12u)
            } else { }
            i = i + 1
        }
        // Monitor queries initialize GTK, which must not happen in headless
        // mode (CI has no display).
        if(!options.headless) {
            var count = window::raw::window_monitor_count()
            if(count > 0) {
                var bounds = window::raw::window_monitor_bounds(0)
                var scale = window::raw::window_monitor_scale(0)
                if(scale < 1.0) { scale = 1.0 }
                var logical_w = (bounds.width as double) / scale
                var logical_h = (bounds.height as double) / scale
                var fit_w = logical_w - 48.0
                var fit_h = logical_h - 96.0
                if(fit_w < 320.0) { fit_w = 320.0 }
                if(fit_h < 240.0) { fit_h = 240.0 }
                if(options.width as double > fit_w) { options.width = fit_w as int }
                if(options.height as double > fit_h) { options.height = fit_h as int }
            }
        }
    }
    return options
}

// Open the native desktop GUI.
func run_gui(argc : int, argv : **char) : int {
    unsafe {
    // The download manager lives for the whole run; the UI holds a pointer.
    var dm = cdm::DownloadManager()
    var dmp = &raw mut dm

    // Apply persisted settings (download dir, concurrency, speed, categories,
    // duplicate policy) so a restart keeps the user's choices.
    var settings = cdm::CdmSettings()
    if(cdm::load_settings(&raw mut settings)) {
        cdm::apply_settings_to_dm(&mut dm, &settings)
    }

    // Ensure the root download directory exists before any task is added.
    var dl_pb = path::PathBuf.from(string_view::make_view(&dm.download_dir))
    var _mk = fs::create_dir_all(&dl_pb.as_path())

    // Set up periodic progress persistence for crash recovery.
    dm.progress_file_path = cdm::progress_file()

    // Restore previously queued downloads so a restart resumes them.
    var restored = cdm::restore_queue(&mut dm)
    if(restored > 0) {
        printf("ChemicalDM: restored %d pending downloads\n", restored)
    }

    // Overlay the latest progress from progress.txt (crash recovery).
    var progress_path = cdm::progress_file()
    var progress_restored = cdm::restore_progress(&mut dm, string_view::make_view(&progress_path))
    if(progress_restored > 0) {
        printf("ChemicalDM: restored progress for %d items\n", progress_restored)
    }

    // Re-queue downloads that were interrupted by the previous shutdown (they
    // restore as FAILED + was_interrupted) so they resume from disk instead of
    // sitting Failed. poll_auto_resume also kicks the scheduler.
    var resumed = cdm::poll_auto_resume(&mut dm)
    if(resumed > 0) {
        printf("ChemicalDM: auto-resumed %d interrupted downloads\n", resumed)
    }

    // All items and progress restored: start the scheduler once.
    cdm::start_pending(&mut dm)

    // Refresh stored YouTube media URLs that may have expired while closed.
    cdm::refresh_stale_yt_links(&raw mut dm)

    var app = cdm::CdmUi.make(dmp, settings)
    var title = string_view::make_no_len(cdm::CDM_NAME)
    var code = 1
    var host_result = run_with(&mut app, gui_options(argc, argv, title))
    if(host_result is Result.Ok) { code = 0 }

    cdm::shutdown(&mut dm)
    cdm::save_queue(&mut dm)
    return code
    }
}
