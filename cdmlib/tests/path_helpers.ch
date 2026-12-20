// Test helpers: fs now takes a borrowed path::Path instead of a C string.

using std::string;
using std::string_view;
using std::Result;

func test_path_exists(p : *char) : bool {
    unsafe {
        var s = string(p)
        var pb = path::PathBuf.from(string_view::make_view(&s))
        return fs::exists(&pb.as_path())
    }
}

func test_create_dir_all(p : *char) : bool {
    unsafe {
        var s = string(p)
        var pb = path::PathBuf.from(string_view::make_view(&s))
        var r = fs::create_dir_all(&pb.as_path())
        return r is Result.Ok
    }
}

func test_create_dir(p : *char) {
    unsafe {
        var s = string(p)
        var pb = path::PathBuf.from(string_view::make_view(&s))
        var _ = fs::create_dir(&pb.as_path())
    }
}

func test_remove_dir_all_recursive(p : *char) {
    unsafe {
        var s = string(p)
        var pb = path::PathBuf.from(string_view::make_view(&s))
        var _ = fs::remove_dir_all(&pb.as_path())
    }
}

// TestEnv.error takes an expressive string (a template literal), so a
// runtime C string is interpolated into one.
func test_env_error_cstr(env : &mut TestEnv, p : *char) {
    unsafe {
        var s = string(p)
        env.error(`${s}`)
    }
}
