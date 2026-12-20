using std::string;
using std::vector;
using std::Result;

@test
public func CDM_process_exec_basic(env : &mut TestEnv) {
    var prog = string::make("echo")
    var arg = string::make("proc_test_ok")
    var cmd = process::Command.new(std::str::make_string(&prog))
    var _a = cmd.arg(std::str::make_string(&arg))
    var res = cmd.output()
    if(res is Result.Err) { env.error("execute errored"); return } else {}
    var Ok(out) = res else unsafe { unreachable }
    if(!out.success()) { env.error("echo should succeed"); return }
}
