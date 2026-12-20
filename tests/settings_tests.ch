// ChemicalDM — tests for settings persistence and expand_home logic.

using std::string;
using std::string_view;
using std::Option;
using std::Result;

// The bridge-era json_int_field helper is gone; the json module is the
// current parser. This returns the raw number token for a top-level key so
// the negative-number regressions below stay covered.
func json_number_text(text : string_view, key : string_view) : string {
    var parsed = json::parse_with_limit(text, 1048576)
    if(parsed is Result.Err) { return string() } else {}
    var Ok(root) = parsed else unsafe { unreachable }
    if(root is JsonValue.Object) {
        var Object(map) = root else unsafe { unreachable }
        var k = key.to_string()
        var vp = map.get(&k)
        if(vp is Option.Some) {
            var Some(v) = vp else unsafe { unreachable }
            if(v is JsonValue.Number) {
                var Number(n) = v else unsafe { unreachable }
                return n.copy()
            } else {}
        } else {}
    } else {}
    return string()
}

@test
public func CDM_expand_home(env : &mut TestEnv) {
    // ~ is expanded to $HOME.
    var e1 = cdm::expand_home(string_view::make("~/Downloads"))
    if(e1.size() <= 1) { env.error("expand_home should expand ~"); return }
    if(e1.at(0) == '~') { env.error("~ should not remain"); return }

    // Non-tilde path is returned as-is.
    var e2 = cdm::expand_home(string_view::make("/tmp/out"))
    if(!e2.equals_view("/tmp/out")) { env.error("non-tilde unchanged"); return }

    // Empty path.
    var e3 = cdm::expand_home(string_view::make(""))
    if(!e3.empty()) { env.error("empty -> empty"); return }

    // Just ~.
    var e4 = cdm::expand_home(string_view::make("~"))
    if(e4.size() <= 1) { env.error("just ~ should expand"); return }
    if(e4.at(0) == '~') { env.error("~ should not remain"); return }
}

@test
public func CDM_parse_bool(env : &mut TestEnv) {
    var t = string::make("true")
    if(!cdm::parse_bool(&t)) { env.error("true"); return }

    var f = string::make("false")
    if(cdm::parse_bool(&f)) { env.error("false"); return }

    var one = string::make("1")
    if(!cdm::parse_bool(&one)) { env.error("1"); return }

    var zero = string::make("0")
    if(cdm::parse_bool(&zero)) { env.error("0"); return }

    var yes = string::make("yes")
    if(!cdm::parse_bool(&yes)) { env.error("yes"); return }

    var no = string::make("no")
    if(cdm::parse_bool(&no)) { env.error("no"); return }

    var garbage = string::make("abc")
    if(cdm::parse_bool(&garbage)) { env.error("garbage"); return }
}

@test
public func CDM_parse_int_opt(env : &mut TestEnv) {
    var p1 = string::make("123")
    var v1 = cdm::parse_int_opt(p1.data())
    if(v1 != 123) { env.error("123"); return }

    var p2 = string::make("0")
    var v2 = cdm::parse_int_opt(p2.data())
    if(v2 != 0) { env.error("0"); return }

    var p3 = string::make("-1")
    var v3 = cdm::parse_int_opt(p3.data())
    if(v3 != -1) { env.error("-1"); return }

    var p4 = string::make("abc")
    var v4 = cdm::parse_int_opt(p4.data())
    if(v4 != -1) { env.error("non-number"); return }

    var p5 = string::make("12.5")
    var v5 = cdm::parse_int_opt(p5.data())
    if(v5 != -1) { env.error("decimal"); return }

    var p6 = string::make("")
    var v6 = cdm::parse_int_opt(p6.data())
    if(v6 != -1) { env.error("empty"); return }
}

@test
public func CDM_retry_policy_default(env : &mut TestEnv) {
    var rp = cdm::RetryPolicy()
    if(rp.max_retries != cdm::DEFAULT_MAX_RETRIES) { env.error("default max_retries"); return }
    if(rp.delay_ms != cdm::DEFAULT_RETRY_DELAY_MS) { env.error("default delay_ms"); return }
    // should_retry with default policy (3 retries): attempt 0..3 should be true.
    if(!rp.should_retry(0)) { env.error("attempt 0"); return }
    if(!rp.should_retry(3)) { env.error("attempt 3"); return }
    if(rp.should_retry(4)) { env.error("attempt 4 should not retry"); return }
}

@test
public func CDM_retry_policy_infinite(env : &mut TestEnv) {
    var rp = cdm::RetryPolicy()
    rp.max_retries = -1
    // Infinite retries: always returns true.
    if(!rp.should_retry(0)) { env.error("inf attempt 0"); return }
    if(!rp.should_retry(100)) { env.error("inf attempt 100"); return }
    if(!rp.should_retry(999999)) { env.error("inf attempt 999999"); return }
}

@test
public func CDM_retry_policy_zero(env : &mut TestEnv) {
    var rp = cdm::RetryPolicy()
    rp.max_retries = 0
    // 0 retries: only attempt 0 should pass.
    if(!rp.should_retry(0)) { env.error("zero attempt 0"); return }
    if(rp.should_retry(1)) { env.error("zero attempt 1"); return }
}

@test
public func CDM_settings_persistence(env : &mut TestEnv) {
    // Create a settings, serialize, parse back.
    var s = cdm::CdmSettings()
    s.download_dir = string::make("/tmp/test_cdm")
    s.max_concurrent = 5
    s.max_segments = 8
    s.speed_limit_kbps = 500
    s.enable_resume = false
    s.allow_segments = false
    s.use_categories = true
    s.duplicate_action = 1
    s.auto_resume_failed = true
    s.max_retries = 7
    s.retry_delay_ms = 2000

    var serialized = cdm::save_settings_to_string(&s)
    // Verify key fields are present.
    if(serialized.find_or_npos(string_view::make("downloadFolder")) == std::NPOS) { env.error("missing downloadFolder"); return }
    if(serialized.find_or_npos(string_view::make("parallelDownloads")) == std::NPOS) { env.error("missing parallelDownloads"); return }
    if(serialized.find_or_npos(string_view::make("maxRetries")) == std::NPOS) { env.error("missing maxRetries"); return }
    if(serialized.find_or_npos(string_view::make("retryDelayMs")) == std::NPOS) { env.error("missing retryDelayMs"); return }

    // Parse back.
    var parsed = cdm::parse_settings_string(string_view::make_view(&serialized))
    if(!parsed.download_dir.equals_view("/tmp/test_cdm")) { env.error("parsed download_dir"); return }
    if(parsed.max_concurrent != 5) { env.error("parsed max_concurrent"); return }
    if(parsed.max_segments != 8) { env.error("parsed max_segments"); return }
    if(parsed.speed_limit_kbps != 500) { env.error("parsed speed_limit_kbps"); return }
    if(parsed.enable_resume) { env.error("parsed enable_resume should be false"); return }
    if(parsed.allow_segments) { env.error("parsed allow_segments should be false"); return }
    if(!parsed.use_categories) { env.error("parsed use_categories should be true"); return }
    if(parsed.duplicate_action != 1) { env.error("parsed duplicate_action"); return }
    if(!parsed.auto_resume_failed) { env.error("parsed auto_resume_failed"); return }
    if(parsed.max_retries != 7) { env.error("parsed max_retries"); return }
    if(parsed.retry_delay_ms != 2000) { env.error("parsed retry_delay_ms"); return }
}

@test
public func CDM_settings_disk_roundtrip(env : &mut TestEnv) {
    // Isolate the config directory so the test doesn't touch the user's home.
    var cfg_dir = string::make("/tmp/cdm_cfg_test_")
    var uuid_res = uuid::v4()
    if(uuid_res is std::Result.Err) { env.error("uuid generation failed"); return } else {}
    var Ok(uid) = uuid_res else unsafe { unreachable }
    var uid_str = uid.to_string()
    cfg_dir.append_string(&uid_str)
    var set_res = unsafe { environment::set(string_view::make("CDM_CONFIG_DIR"), string_view::make_view(&cfg_dir)) }
    if(set_res is std::Result.Err) { env.error("cannot set CDM_CONFIG_DIR"); return }

    var s = cdm::CdmSettings()
    s.download_dir = string::make("/home/me/Downloads")
    s.max_concurrent = 6
    s.max_segments = 9
    s.speed_limit_kbps = 750
    s.enable_resume = false
    s.allow_segments = false
    s.use_categories = true
    s.duplicate_action = 2
    s.auto_resume_failed = true
    s.max_retries = 11
    s.retry_delay_ms = 1500

    if(!cdm::save_settings(&s)) { env.error("save_settings failed"); return }

    // A fresh struct should be populated from disk.
    var loaded = cdm::CdmSettings()
    if(!cdm::load_settings(&raw mut loaded)) { env.error("load_settings failed"); return }
    if(!loaded.download_dir.equals_view("/home/me/Downloads")) { env.error("disk download_dir"); return }
    if(loaded.max_concurrent != 6) { env.error("disk max_concurrent"); return }
    if(loaded.max_segments != 9) { env.error("disk max_segments"); return }
    if(loaded.speed_limit_kbps != 750) { env.error("disk speed_limit_kbps"); return }
    if(loaded.enable_resume) { env.error("disk enable_resume"); return }
    if(loaded.allow_segments) { env.error("disk allow_segments"); return }
    if(!loaded.use_categories) { env.error("disk use_categories"); return }
    if(loaded.duplicate_action != 2) { env.error("disk duplicate_action"); return }
    if(!loaded.auto_resume_failed) { env.error("disk auto_resume_failed"); return }
    if(loaded.max_retries != 11) { env.error("disk max_retries"); return }
    if(loaded.retry_delay_ms != 1500) { env.error("disk retry_delay_ms"); return }

    // Clean up the test config directory.
    var cfg_path = path::PathBuf.from_view(cfg_dir.to_view())
    var _rm = fs::remove_dir_all(&cfg_path.as_path())
}

@test
public func CDM_settings_json_advanced_fields(env : &mut TestEnv) {
    // Regression: settings_json must produce valid JSON for all advanced fields.
    // Previously every advanced field prefix had an extra " producing ""value"".
    var dm = cdm::DownloadManager()
    dm.connect_timeout = 15
    dm.auth_header = string::make("Bearer tok123")
    dm.referer_header = string::make("https://ref.example.com")
    dm.user_agent = string::make("TestAgent/1.0")
    dm.cookie_file = string::make("/tmp/cookies.txt")
    dm.verify_ssl = false
    dm.force_ipv4 = true
    dm.force_ipv6 = false

    var s = cdm::settings_json(&dm)
    // Verify the JSON starts with { and ends with }.
    if(s.at(0) != '{') { env.error("settings_json not JSON object"); return }
    var last = s.at(s.size() - 1)
    if(last != '}') { env.error("settings_json not closed"); return }

    // Verify key advanced fields are present with correct values.
    if(s.find_or_npos(string_view::make("connect_timeout")) == std::NPOS) { env.error("missing connect_timeout key"); return }
    if(s.find_or_npos(string_view::make("auth_header")) == std::NPOS) { env.error("missing auth_header key"); return }
    if(s.find_or_npos(string_view::make("referer_header")) == std::NPOS) { env.error("missing referer_header key"); return }
    if(s.find_or_npos(string_view::make("verify_ssl")) == std::NPOS) { env.error("missing verify_ssl key"); return }
    if(s.find_or_npos(string_view::make("force_ipv4")) == std::NPOS) { env.error("missing force_ipv4 key"); return }
}

@test
public func CDM_settings_get_returns_valid_json(env : &mut TestEnv) {
    // Regression: settings_json must return a string starting with { and ending with }
    // with no unclosed strings.
    var dm = cdm::DownloadManager()
    var result = cdm::settings_json(&dm)
    if(result.size() < 2) { env.error("settings_get too short"); return }
    if(result.at(0) != '{') { env.error("settings_get not JSON object"); return }
    var last = result.at(result.size() - 1)
    if(last != '}') { env.error("settings_get not closed"); return }
}

@test
public func CDM_json_int_field_negative(env : &mut TestEnv) {
    // Regression: json_int_field must handle negative values like -1.
    // Previously the negative sign was dropped.
    var j = string::make("{\"max_retries\":-1,\"delay\":5000}")
    var retries = json_number_text(string_view::make_view(&j), string_view::make("max_retries"))
    if(!retries.equals_view("-1")) { env.error("max_retries should be -1"); return }
    var delay = json_number_text(string_view::make_view(&j), string_view::make("delay"))
    if(!delay.equals_view("5000")) { env.error("delay should be 5000"); return }
}

@test
public func CDM_json_int_field_negative_large(env : &mut TestEnv) {
    var j = string::make("{\"val\":-999,\"zero\":0}")
    var val = json_number_text(string_view::make_view(&j), string_view::make("val"))
    if(!val.equals_view("-999")) { env.error("-999"); return }
    var zero = json_number_text(string_view::make_view(&j), string_view::make("zero"))
    if(!zero.equals_view("0")) { env.error("0"); return }
}

@test
public func CDM_json_int_field_missing(env : &mut TestEnv) {
    var j = string::make("{\"a\":1}")
    var val = json_number_text(string_view::make_view(&j), string_view::make("b"))
    if(!val.empty()) { env.error("missing field should yield no number"); return }
}

@test
public func CDM_settings_advanced_disk_roundtrip(env : &mut TestEnv) {
    var cfg_dir = string::make("/tmp/cdm_cfg_adv_")
    var uuid_res = uuid::v4()
    if(uuid_res is std::Result.Err) { env.error("uuid generation failed"); return } else {}
    var Ok(uid) = uuid_res else unsafe { unreachable }
    var uid_str = uid.to_string()
    cfg_dir.append_string(&uid_str)
    var set_res = unsafe { environment::set(string_view::make("CDM_CONFIG_DIR"), string_view::make_view(&cfg_dir)) }
    if(set_res is std::Result.Err) { env.error("cannot set CDM_CONFIG_DIR"); return }

    var s = cdm::CdmSettings()
    s.download_dir = string::make("/tmp/adv_dl")
    s.user_agent = string::make("AgentX/1")
    s.cookie_file = string::make("/tmp/cookies.txt")
    s.verify_ssl = false
    s.connect_timeout = 7
    s.proxy_host = string::make("1.2.3.4")
    s.proxy_port = 9999
    s.max_download_size = 123456
    s.min_disk_space_mb = 42
    s.post_download_cmd = string::make("echo hi")
    s.yt_quality = string::make("480")
    s.yt_format = string::make("bestvideo")
    s.yt_audio_only = true
    s.yt_max_playlist_items = 3
    s.yt_proxy = string::make("socks5://x:1")
    s.theme = string::make("dark")
    var doc_key = string::make("documents")
    s.category_dirs.insert(doc_key.copy(), string::make("DocDir"))

    if(!cdm::save_settings(&s)) { env.error("save_settings failed"); return }
    var loaded = cdm::CdmSettings()
    if(!cdm::load_settings(&raw mut loaded)) { env.error("load_settings failed"); return }
    if(!loaded.user_agent.equals_view("AgentX/1")) { env.error("user_agent"); return }
    if(!loaded.cookie_file.equals_view("/tmp/cookies.txt")) { env.error("cookie_file"); return }
    if(loaded.verify_ssl) { env.error("verify_ssl"); return }
    if(loaded.connect_timeout != 7) { env.error("connect_timeout"); return }
    if(!loaded.proxy_host.equals_view("1.2.3.4")) { env.error("proxy_host"); return }
    if(loaded.proxy_port != 9999) { env.error("proxy_port"); return }
    if(loaded.max_download_size != 123456) { env.error("max_download_size"); return }
    if(loaded.min_disk_space_mb != 42) { env.error("min_disk_space_mb"); return }
    if(!loaded.post_download_cmd.equals_view("echo hi")) { env.error("post_download_cmd"); return }
    if(!loaded.yt_quality.equals_view("480")) { env.error("yt_quality"); return }
    if(!loaded.yt_format.equals_view("bestvideo")) { env.error("yt_format"); return }
    if(!loaded.yt_audio_only) { env.error("yt_audio_only"); return }
    if(loaded.yt_max_playlist_items != 3) { env.error("yt_max_playlist_items"); return }
    if(!loaded.yt_proxy.equals_view("socks5://x:1")) { env.error("yt_proxy"); return }
    if(!loaded.theme.equals_view("dark")) { env.error("theme"); return }
    var doc_opt = loaded.category_dirs.get(&doc_key)
    if(doc_opt is Option.Some) {
        var Some(dv) = doc_opt else unsafe { unreachable }
        if(!dv.equals_view("DocDir")) { env.error("category override"); return }
    } else {
        env.error("category override missing"); return
    }

    // Clearing a field must persist as cleared, not resurrect the old value.
    s.user_agent = string()
    s.cookie_file = string()
    s.post_download_cmd = string()
    s.max_download_size = 0
    s.min_disk_space_mb = 0
    s.yt_quality = string()
    s.yt_proxy = string()
    if(!cdm::save_settings(&s)) { env.error("save_settings (clear) failed"); return }
    var loaded2 = cdm::CdmSettings()
    loaded2.user_agent = string::make("stale")
    loaded2.max_download_size = 999
    if(!cdm::load_settings(&raw mut loaded2)) { env.error("load_settings (clear) failed"); return }
    if(loaded2.user_agent.size() != 0u) { env.error("user_agent not cleared"); return }
    if(loaded2.cookie_file.size() != 0u) { env.error("cookie_file not cleared"); return }
    if(loaded2.post_download_cmd.size() != 0u) { env.error("post_download_cmd not cleared"); return }
    if(loaded2.max_download_size != 0) { env.error("max_download_size not cleared"); return }
    if(loaded2.min_disk_space_mb != 0) { env.error("min_disk_space_mb not cleared"); return }
    if(loaded2.yt_quality.size() != 0u) { env.error("yt_quality not cleared"); return }
    if(loaded2.yt_proxy.size() != 0u) { env.error("yt_proxy not cleared"); return }

    var cfg_path = path::PathBuf.from_view(cfg_dir.to_view())
    var _rm = fs::remove_dir_all(&cfg_path.as_path())
}
