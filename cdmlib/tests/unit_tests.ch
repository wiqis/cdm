// ChemicalDM — unit tests for the pure parsing/formatting helpers.
//
// These are synchronous, no-network tests: they exercise the string, URL,
// content-length/range, content-disposition, JSON and formatter logic used by
// the engine. They run under the `@test` harness (`--test` on the CLI, or via
// the build.lab test runner).

using std::string;
using std::string_view;
using std::Option;
using std::Result;

// Ensure two strings are equal; report through the test env.
func cdm_expect_eq(env : &mut TestEnv, label : *char, got : &string, want : &string) {
    unsafe {
    if(!got.equals(want)) {
        env.error("cdm unit: ")
        test_env_error_cstr(env, label)
        env.error(" got=")
        test_env_error_cstr(env, got.data())
        env.error(" want=")
        test_env_error_cstr(env, want.data())
    }
    }
}

func cdm_expect_true(env : &mut TestEnv, label : *char, ok : bool) {
    unsafe {
    if(!ok) {
        env.error("cdm unit: ")
        test_env_error_cstr(env, label)
        env.error(" failed")
    }
    }
}

// ─── Content-Length parsing ───────────────────────────────────────────

@test
public func CDM_cl_parse_basic(env : &mut TestEnv) {
    unsafe {
    var a = string::make_no_len("1024")
    if(cdm::parse_content_length(&a) != 1024) { env.error("parse_content_length(1024)"); return }
    var b = string::make_no_len("0")
    if(cdm::parse_content_length(&b) != 0) { env.error("parse_content_length(0)"); return }
    var empty = string()
    if(cdm::parse_content_length(&empty) != -1) { env.error("parse_content_length(empty)"); return }
    var junk = string::make_no_len("abc")
    if(cdm::parse_content_length(&junk) != -1) { env.error("parse_content_length(junk)"); return }
    var neg = string::make_no_len("-5")
    if(cdm::parse_content_length(&neg) != -1) { env.error("parse_content_length(-5)"); return }
    }
}

@test
public func CDM_cl_parse_overflow(env : &mut TestEnv) {
    unsafe {
    // The largest i64 is still valid...
    var maxok = string::make_no_len("9223372036854775807")
    if(cdm::parse_content_length(&maxok) != 9223372036854775807i64) {
        env.error("parse_content_length rejected i64 max"); return
    }
    // ...but one past it must be rejected instead of wrapping negative.
    var over = string::make_no_len("9223372036854775808")
    if(cdm::parse_content_length(&over) != -1) {
        env.error("parse_content_length accepted i64 max+1"); return
    }
    var huge = string::make_no_len("999999999999999999999999999999")
    if(cdm::parse_content_length(&huge) != -1) {
        env.error("parse_content_length accepted an overflowing value"); return
    }
    // Overflow checking must not change the normal "stop at junk" behavior.
    var trailing = string::make_no_len("12x")
    if(cdm::parse_content_length(&trailing) != 12) {
        env.error("parse_content_length no longer stops at junk"); return
    }
    }
}

@test
public func CDM_cl_parse_embedded(env : &mut TestEnv) {
    unsafe {
    var s = string::make_no_len("   12345")
    if(cdm::parse_content_length(&s) != 12345) { env.error("parse_content_length embedded 12345"); return }
    var big = string::make_no_len("999999999999")
    if(cdm::parse_content_length(&big) != 999999999999) { env.error("parse_content_length big"); return }
    }
}

// ─── Content-Range total parsing ─────────────────────────────────────

@test
public func CDM_cr_parse(env : &mut TestEnv) {
    unsafe {
    var a = string::make_no_len("bytes 0-99/1000")
    if(cdm::parse_content_range_total(&a) != 1000) { env.error("cr total 1000"); return }
    var wild = string::make_no_len("bytes 0-9/*")
    if(cdm::parse_content_range_total(&wild) != -1) { env.error("cr wild should be -1"); return }
    var no_slash = string::make_no_len("bytes 0-99")
    if(cdm::parse_content_range_total(&no_slash) != -1) { env.error("cr no slash"); return }
    var multi = string::make_no_len("bytes 0-499/5000")
    if(cdm::parse_content_range_total(&multi) != 5000) { env.error("cr total 5000"); return }
    }
}

@test
public func CDM_cr_parse_overflow(env : &mut TestEnv) {
    unsafe {
    // The largest i64 is still valid...
    var maxok = string::make_no_len("bytes 0-0/9223372036854775807")
    if(cdm::parse_content_range_total(&maxok) != 9223372036854775807i64) {
        env.error("cr total rejected i64 max"); return
    }
    // ...but one past it must be rejected instead of wrapping negative.
    var over = string::make_no_len("bytes 0-0/9223372036854775808")
    if(cdm::parse_content_range_total(&over) != -1) {
        env.error("cr total accepted i64 max+1"); return
    }
    var huge = string::make_no_len("bytes 0-0/999999999999999999999999999999")
    if(cdm::parse_content_range_total(&huge) != -1) {
        env.error("cr total accepted an overflowing value"); return
    }
    }
}

// ─── Suggested filename from URL ──────────────────────────────────────

@test
public func CDM_suggested_filename(env : &mut TestEnv) {
    unsafe {
    var want = string::make_no_len("file.zip")
    var got = cdm::suggested_filename(string_view::make_no_len("https://example.com/dir/file.zip?x=1"))
    cdm_expect_eq(env, "suggested simple", &got, &want)

    var want2 = string::make_no_len("download")
    var got2 = cdm::suggested_filename(string_view::make_no_len("https://example.com/"))
    cdm_expect_eq(env, "suggested empty", &got2, &want2)

    var want3 = string::make_no_len("report")
    var got3 = cdm::suggested_filename(string_view::make_no_len("https://example.com/a/b/c/report"))
    cdm_expect_eq(env, "suggested noext", &got3, &want3)
    }
}

// ─── sanitize_filename ────────────────────────────────────────────────

@test
public func CDM_sanitize_filename(env : &mut TestEnv) {
    unsafe {
    // sanitize keeps only the last path segment and strips unsafe characters.
    var want = string::make_no_len("b")
    var got = cdm::sanitize_filename(string_view::make_no_len("a/b\\?*:|\"<>"))
    cdm_expect_eq(env, "sanitize unsafe", &got, &want)

    var want_dir = string::make_no_len("final.txt")
    var got_dir = cdm::sanitize_filename(string_view::make_no_len("dir1/dir2/final.txt"))
    cdm_expect_eq(env, "sanitize path", &got_dir, &want_dir)
    }
}

// ─── Content-Disposition filename ────────────────────────────────────

@test
public func CDM_cd_parse(env : &mut TestEnv) {
    unsafe {
    var a = string::make_no_len("attachment; filename=\"data.bin\"")
    var oa = cdm::parse_content_disposition_name(&a)
    if(oa is Option.None) { env.error("cd(a) none"); return }
    var Some(x) = oa else unreachable
    var want = string::make_no_len("data.bin")
    cdm_expect_eq(env, "cd quoted", &x, &want)

    var b = string::make_no_len("inline; filename=report.pdf")
    var ob = cdm::parse_content_disposition_name(&b)
    if(ob is Option.None) { env.error("cd(b) none"); return }
    var Some(y) = ob else unreachable
    var want2 = string::make_no_len("report.pdf")
    cdm_expect_eq(env, "cd unquoted", &y, &want2)
    }
}

// ─── Redirect Location resolution ────────────────────────────────────

@test
public func CDM_resolve_location(env : &mut TestEnv) {
    unsafe {
    var base = string::make_no_len("http://example.com/dir/page.html?x=1")
    var bv = string_view::make_view(&base)

    var r1 = cdm::cd_resolve_location(bv, string_view::make_no_len("/final"))
    var w1 = string::make_no_len("http://example.com/final")
    cdm_expect_eq(env, "resolve root-relative", &r1, &w1)

    var r2 = cdm::cd_resolve_location(bv, string_view::make_no_len("//cdn.example.org/a/b"))
    var w2 = string::make_no_len("http://cdn.example.org/a/b")
    cdm_expect_eq(env, "resolve scheme-relative", &r2, &w2)

    var r3 = cdm::cd_resolve_location(bv, string_view::make_no_len("?q=2"))
    var w3 = string::make_no_len("http://example.com/dir/page.html?q=2")
    cdm_expect_eq(env, "resolve query-only", &r3, &w3)

    var r4 = cdm::cd_resolve_location(bv, string_view::make_no_len("https://other.com/z"))
    var w4 = string::make_no_len("https://other.com/z")
    cdm_expect_eq(env, "resolve absolute", &r4, &w4)

    var r5 = cdm::cd_resolve_location(bv, string_view::make_no_len("sub/x.bin"))
    var w5 = string::make_no_len("http://example.com/dir/sub/x.bin")
    cdm_expect_eq(env, "resolve relative", &r5, &w5)

    var r6 = cdm::cd_resolve_location(bv, string_view::make_no_len("../up.bin"))
    var w6 = string::make_no_len("http://example.com/up.bin")
    cdm_expect_eq(env, "resolve dot-dot", &r6, &w6)

    var base2 = string::make_no_len("http://example.com:8080/a/b/c")
    var r7 = cdm::cd_resolve_location(string_view::make_view(&base2), string_view::make_no_len("d.bin"))
    var w7 = string::make_no_len("http://example.com:8080/a/b/d.bin")
    cdm_expect_eq(env, "resolve keeps port", &r7, &w7)

    // A relative Location whose path/query merely CONTAINS "://" is not
    // absolute: only a scheme prefix makes it so.
    var r8 = cdm::cd_resolve_location(bv, string_view::make_no_len("/cb?next=http://other/x"))
    var w8 = string::make_no_len("http://example.com/cb?next=http://other/x")
    cdm_expect_eq(env, "resolve path with embedded ://", &r8, &w8)

    var r9 = cdm::cd_resolve_location(bv, string_view::make_no_len("?next=http://other/x"))
    var w9 = string::make_no_len("http://example.com/dir/page.html?next=http://other/x")
    cdm_expect_eq(env, "resolve query with embedded ://", &r9, &w9)

    // An explicit scheme is still absolute (case-insensitive scheme letters).
    var r10 = cdm::cd_resolve_location(bv, string_view::make_no_len("HTTP://other.com/z"))
    var w10 = string::make_no_len("HTTP://other.com/z")
    cdm_expect_eq(env, "resolve uppercase absolute", &r10, &w10)
    }
}

@test
public func CDM_host_equals(env : &mut TestEnv) {
    unsafe {
    var lower = string::make_no_len("localhost")
    var upper = string::make_no_len("LOCALHOST")
    var mixed = string::make_no_len("LocalHost")
    var other = string::make_no_len("example.com")
    var longer = string::make_no_len("localhostx")
    cdm_expect_true(env, "host equals lowercase", cdm::cd_host_equals(&lower, &lower))
    cdm_expect_true(env, "host equals uppercase", cdm::cd_host_equals(&lower, &upper))
    cdm_expect_true(env, "host equals mixed", cdm::cd_host_equals(&upper, &mixed))
    cdm_expect_true(env, "host differs", !cdm::cd_host_equals(&lower, &other))
    cdm_expect_true(env, "host differs by length", !cdm::cd_host_equals(&lower, &longer))
    }
}

@test
public func CDM_status_has_body(env : &mut TestEnv) {
    unsafe {
    cdm_expect_true(env, "200 has body", cdm::cd_status_has_body(200u))
    cdm_expect_true(env, "404 has body", cdm::cd_status_has_body(404u))
    cdm_expect_true(env, "101 has no body", !cdm::cd_status_has_body(101u))
    cdm_expect_true(env, "204 has no body", !cdm::cd_status_has_body(204u))
    cdm_expect_true(env, "205 has no body", !cdm::cd_status_has_body(205u))
    cdm_expect_true(env, "304 has no body", !cdm::cd_status_has_body(304u))
    }
}

// NOTE: Category classification (category_for_extension, categorize_path)
// lives in the APP (src/core/Categories.ch), not in cdmlib. Those tests are
// in the app suite: tests/segment_tests.ch and tests/format_tests.ch.

// NOTE: Formatters (format_bytes/format_state/...), json_escape and the
// settings save/load round-trip live in the APP (src/core/) — they are
// covered by the app suites: tests/format_tests.ch, tests/json_tests.ch and
// tests/settings_tests.ch. cdmlib only owns parsing/engine/queue behavior.
