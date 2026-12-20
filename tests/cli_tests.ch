// ChemicalDM — app-level unit tests (CLI parsing, headless plumbing). The
// engine itself is tested in the cdmlib module; these cover pieces that only
// exist in the application (command line handling).

using std::string;
using std::string_view;

@test
public func CDM_cli_parse(env : &mut TestEnv) {
    unsafe {
    var opts = cdm::CliOptions()
    var arg0 = string::make("cdm")
    var arg1 = string::make("https://a.com/f.bin")
    var arg2 = string::make("--dir")
    var arg3 = string::make("/tmp/out")

    var argv : [4]*char
    argv[0] = arg0.data()
    argv[1] = arg1.data()
    argv[2] = arg2.data()
    argv[3] = arg3.data()

    var err = cdm::parse_cli(4, &raw mut argv[0], &mut opts)
    if(err != null) {
        env.error("cli parse returned error")
        return
    }
    if(opts.urls.size() != 1u) { env.error("cli urls size"); return }
    var got_url = opts.urls.at_ref(0).copy()
    var want_url = string::make("https://a.com/f.bin")
    var want_dir = string::make("/tmp/out")
    if(!got_url.equals(&want_url)) { env.error("cli url mismatch"); return }
    if(!opts.download_dir.equals(&want_dir)) { env.error("cli dir mismatch"); return }
    }
}

@test
public func CDM_cli_priority(env : &mut TestEnv) {
    unsafe {
    var opts = cdm::CliOptions()
    var arg0 = string::make("cdm")
    var arg1 = string::make("--priority")
    var arg2 = string::make("2")
    var arg3 = string::make("https://a.com/f.bin")

    var argv : [4]*char
    argv[0] = arg0.data()
    argv[1] = arg1.data()
    argv[2] = arg2.data()
    argv[3] = arg3.data()

    var err = cdm::parse_cli(4, &raw mut argv[0], &mut opts)
    if(err != null) { env.error("cli priority parse error"); return }
    if(opts.priority != 2) { env.error("priority not set"); return }
    if(opts.urls.size() != 1u) { env.error("cli urls size"); return }
    }
}

@test
public func CDM_cli_category_flag(env : &mut TestEnv) {
    unsafe {
    var opts = cdm::CliOptions()
    var arg0 = string::make("cdm")
    var arg1 = string::make("--category")
    var arg2 = string::make("Video")
    var arg3 = string::make("https://a.com/m.mp4")

    var argv : [4]*char
    argv[0] = arg0.data()
    argv[1] = arg1.data()
    argv[2] = arg2.data()
    argv[3] = arg3.data()

    var err = cdm::parse_cli(4, &raw mut argv[0], &mut opts)
    if(err != null) { env.error("cli category parse error"); return }
    if(!opts.category.equals_view("Video")) { env.error("category flag not set"); return }
    if(opts.urls.size() != 1u) { env.error("cli urls size"); return }
    }
}

@test
public func CDM_cli_categories_flag(env : &mut TestEnv) {
    unsafe {
    var opts = cdm::CliOptions()
    var arg0 = string::make("cdm")
    var arg1 = string::make("--categories")
    var arg2 = string::make("https://a.com/m.mp4")

    var argv : [3]*char
    argv[0] = arg0.data()
    argv[1] = arg1.data()
    argv[2] = arg2.data()

    var err = cdm::parse_cli(3, &raw mut argv[0], &mut opts)
    if(err != null) { env.error("cli categories parse error"); return }
    if(!opts.use_categories) { env.error("--categories not set"); return }
    }
}

@test
public func CDM_cli_no_category_flag(env : &mut TestEnv) {
    unsafe {
    var opts = cdm::CliOptions()
    // Simulate a previously forced category, then cleared.
    opts.category = string::make("Music")
    var arg0 = string::make("cdm")
    var arg1 = string::make("--no-category")
    var arg2 = string::make("https://a.com/m.mp4")

    var argv : [3]*char
    argv[0] = arg0.data()
    argv[1] = arg1.data()
    argv[2] = arg2.data()

    var err = cdm::parse_cli(3, &raw mut argv[0], &mut opts)
    if(err != null) { env.error("cli no-category parse error"); return }
    if(opts.category.size() != 0u) { env.error("--no-category should clear category"); return }
    }
}