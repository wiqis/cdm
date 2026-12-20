// ChemicalDM — download engine. Runs tasks on worker threads. Each task first
// probes the resource, then either streams it in one connection or splits the
// byte range into N parallel segments (one thread per segment, each writing a
// .part file) and assembles the parts when every segment finishes. Pause,
// cancel, retries and resume are all handled; progress is published under a
// per-task mutex so the UI thread never races the workers.

public namespace cdm {

using std::string;
using std::string_view;
using std::mutex;
using std::Result;
using std::vector;

    public comptime const STREAM_BUF_SIZE : usize = 128u * 1024u
    public const SPEED_SAMPLE_MS : i64 = 500
    public const PAUSE_POLL_MS : ulong = 150

    // Cross-thread progress snapshot.
    public struct TaskProgress {
        var total_bytes : i64
        var downloaded_bytes : i64
        var speed_bytes_per_sec : i64
        var state : int
        var error : string

        @constructor func constructor() {
            unsafe {
            return TaskProgress {
                total_bytes = -1,
                downloaded_bytes = 0,
                speed_bytes_per_sec = 0,
                state = STATE_QUEUED,
                error = string()
            }
            }
        }

        public func copy(&self) : TaskProgress {
            unsafe {
            var p = TaskProgress()
            p.total_bytes = self.total_bytes
            p.downloaded_bytes = self.downloaded_bytes
            p.speed_bytes_per_sec = self.speed_bytes_per_sec
            p.state = self.state
            p.error = self.error.copy()
            return p
            }
        }
    }

    // Per-task runtime state, heap-allocated and owned by the manager.
    public struct TaskRuntime {
        var id : string
        var info_mutex : mutex
        var progress : TaskProgress
        var pause_requested : bool
        var cancel_requested : bool
        var running : bool
        var thread : std::concurrent.Thread
        var thread_started : bool
        var segments : vector<SegmentState>
        var segmented : bool
        var speed_limit_kbps : i64    // 0 = unlimited
        var part_dir : string
        var allow_segments : bool
        var max_segments : int
        var supports_resume : bool
        var enable_resume : bool
        var retry_policy : RetryPolicy
        var manager : *mut DownloadManager
        var post_download_cmd : string
        var user_agent : string
        var connect_timeout : int
        var referer_header : string
        var auth_header : string
        var force_ipv4 : bool
        var force_ipv6 : bool
        var filename_template : string
        var checksum : string
        var proxy_host : string
        var proxy_port : int

        @constructor func constructor(id_ : string) {
            unsafe {
            return TaskRuntime {
                id = id_,
                info_mutex = mutex(),
                progress = TaskProgress(),
                pause_requested = false,
                cancel_requested = false,
                running = false,
                thread = unsafe(std::concurrent.Thread.from_raw(0)),
                thread_started = false,
                segments = vector<SegmentState>(),
                segmented = false,
                speed_limit_kbps = 0,
                part_dir = string(),
                allow_segments = true,
                max_segments = DEFAULT_MAX_SEGMENTS,
                supports_resume = false,
                enable_resume = true,
                retry_policy = RetryPolicy(),
                manager = null,
                post_download_cmd = string(),
                user_agent = string(),
                connect_timeout = 30,
                referer_header = string(),
                auth_header = string(),
                force_ipv4 = false,
                force_ipv6 = false,
                filename_template = string(),
                checksum = string(),
                proxy_host = string(),
                proxy_port = 0
            }
            }
        }
    }

    // One byte range of a segmented download. Coordinates are absolute in the
    // final file. `copied` is how many bytes have already been written for this
    // segment; `total` is the full range size.
    public struct SegmentState {
        var index : int
        var start : i64
        var end : i64     // inclusive
        var total : i64
        var copied : i64
        var done : bool
        var part_file : string

        @constructor func constructor() {
            unsafe {
            return SegmentState {
                index = 0,
                start = 0,
                end = -1,
                total = 0,
                copied = 0,
                done = false,
                part_file = string()
            }
            }
        }
    }

    // Arguments for a segment worker thread. Only primitive fields (no strings
    // that could be aliased across threads); the worker builds its own part
    // file path from the URL/dir/filename.
    public struct SegmentJob {
        var rt : *mut TaskRuntime
        var url : string
        var dir : string
        var filename : string
        var index : int
        var start : i64
        var end : i64
        var total : i64
        var copied : i64

        @constructor func constructor(rt_ : *mut TaskRuntime, url_ : string_view, dir_ : string_view, filename_ : string_view, index_ : int, start_ : i64, end_ : i64, total_ : i64, copied_ : i64) {
            unsafe {
            return SegmentJob {
                rt = rt_,
                url = string(url_.data(), url_.size()),
                dir = string(dir_.data(), dir_.size()),
                filename = string(filename_.data(), filename_.size()),
                index = index_,
                start = start_,
                end = end_,
                total = total_,
                copied = copied_
            }
            }
        }
    }

    // Arguments for a task worker thread (non-segmented download).
    public struct DownloadJob {
        var rt : *mut TaskRuntime
        var url : string
        var dir : string
        var filename : string

        @constructor func constructor(rt_ : *mut TaskRuntime, url_ : string_view, dir_ : string_view, filename_ : string_view) {
            unsafe {
            return DownloadJob {
                rt = rt_,
                url = string(url_.data(), url_.size()),
                dir = string(dir_.data(), dir_.size()),
                filename = string(filename_.data(), filename_.size())
            }
            }
        }
    }

    public func now_millis() : i64 {
        unsafe {
        var st = std::chrono::SystemTime::now()
        return st.as_unix_epoch_nanos() / 1000000
        }
    }

    public func request_pause(rt : *mut TaskRuntime) {
        unsafe {
        rt.info_mutex.lock()
        rt.pause_requested = true
        rt.info_mutex.unlock()
        }
    }

    public func request_cancel(rt : *mut TaskRuntime) {
        unsafe {
        rt.info_mutex.lock()
        rt.cancel_requested = true
        rt.pause_requested = false
        rt.info_mutex.unlock()
        }
    }

    public func resume_runtime(rt : *mut TaskRuntime) {
        unsafe {
        rt.info_mutex.lock()
        rt.pause_requested = false
        rt.info_mutex.unlock()
        }
    }

    public func snapshot_progress_into(rt : *mut TaskRuntime, out : &mut TaskProgress) {
        unsafe {
        rt.info_mutex.lock()
        out.total_bytes = rt.progress.total_bytes
        out.downloaded_bytes = rt.progress.downloaded_bytes
        out.speed_bytes_per_sec = rt.progress.speed_bytes_per_sec
        out.state = rt.progress.state
        out.error = rt.progress.error.copy()
        rt.info_mutex.unlock()
        }
    }

    // Serialize the live segment array under the lock. Returns an empty
    // string when the download is not segmented (no segments vector).
    public func snapshot_segments_json(rt : *mut TaskRuntime) : string {
        unsafe {
        rt.info_mutex.lock()
        if(rt.segments.empty()) {
            rt.info_mutex.unlock()
            return string()
        }
        var out = string::make_no_len("[")
        for(var i = 0u; i < rt.segments.size(); i++) {
            var s = rt.segments.get_ptr(i)
            if(i > 0u) { out.append(',') }
            out.append_string(&string::make_no_len("{\"index\":"))
            out.append_integer(s.index as bigint)
            out.append_string(&string::make_no_len(",\"start\":"))
            out.append_integer(s.start as bigint)
            out.append_string(&string::make_no_len(",\"end\":"))
            out.append_integer(s.end as bigint)
            out.append_string(&string::make_no_len(",\"total\":"))
            out.append_integer(s.total as bigint)
            out.append_string(&string::make_no_len(",\"copied\":"))
            out.append_integer(s.copied as bigint)
            out.append_string(&string::make_no_len(",\"done\":"))
            if(s.done) { out.append_string(&string::make_no_len("true")) } else { out.append_string(&string::make_no_len("false")) }
            out.append('}')
        }
        out.append(']')
        rt.info_mutex.unlock()
        return out
        }
    }

    // ---- task thread (internals) ----

    func locked_set_state(rt : *mut TaskRuntime, state : int) {
        unsafe {
        rt.info_mutex.lock()
        rt.progress.state = state
        rt.info_mutex.unlock()
        }
    }

    func locked_set_error(rt : *mut TaskRuntime, err : &string) {
        unsafe {
        rt.info_mutex.lock()
        rt.progress.error = err.copy()
        rt.info_mutex.unlock()
        }
    }

    func locked_set_total(rt : *mut TaskRuntime, total : i64) {
        unsafe {
        rt.info_mutex.lock()
        rt.progress.total_bytes = total
        rt.info_mutex.unlock()
        }
    }

    func locked_get_downloaded(rt : *mut TaskRuntime) : i64 {
        unsafe {
        rt.info_mutex.lock()
        var v = rt.progress.downloaded_bytes
        rt.info_mutex.unlock()
        return v
        }
    }

    func locked_get_total(rt : *mut TaskRuntime) : i64 {
        unsafe {
        rt.info_mutex.lock()
        var v = rt.progress.total_bytes
        rt.info_mutex.unlock()
        return v
        }
    }

    func locked_add_downloaded(rt : *mut TaskRuntime, n : i64) : i64 {
        unsafe {
        rt.info_mutex.lock()
        rt.progress.downloaded_bytes = rt.progress.downloaded_bytes + n
        var v = rt.progress.downloaded_bytes
        rt.info_mutex.unlock()
        return v
        }
    }

    func locked_set_downloaded(rt : *mut TaskRuntime, n : i64) {
        unsafe {
        rt.info_mutex.lock()
        rt.progress.downloaded_bytes = n
        rt.info_mutex.unlock()
        }
    }

    func locked_set_speed(rt : *mut TaskRuntime, speed : i64) {
        unsafe {
        rt.info_mutex.lock()
        rt.progress.speed_bytes_per_sec = speed
        rt.info_mutex.unlock()
        }
    }

    func should_cancel(rt : *mut TaskRuntime) : bool {
        unsafe {
        rt.info_mutex.lock()
        var v = rt.cancel_requested
        rt.info_mutex.unlock()
        return v
        }
    }

    func should_pause(rt : *mut TaskRuntime) : bool {
        unsafe {
        rt.info_mutex.lock()
        var v = rt.pause_requested && !rt.cancel_requested
        rt.info_mutex.unlock()
        return v
        }
    }

    // Enforce a per-task speed limit. Bytes flowing through a segment are
    // throttled against rt.speed_limit_kbps (KB/s). Each call block briefly.
    func throttle(rt : *mut TaskRuntime, bytes : i64) {
        unsafe {
        rt.info_mutex.lock()
        var kbps = rt.speed_limit_kbps
        rt.info_mutex.unlock()
        if(kbps <= 0) { return }
        // time_budget_ms = bytes / (kbps * 1024 bytes/s) * 1000 = bytes/kbps
        var budget_ms = bytes / kbps
        if(budget_ms > 0) {
            std::concurrent.sleep_ms(budget_ms as ulong)
        }
        }
    }

    // Wait until the pause is lifted or the task is cancelled.
    func wait_resume_or_cancel(rt : *mut TaskRuntime) {
        unsafe {
        while(true) {
            if(should_cancel(rt)) { return }
            rt.info_mutex.lock()
            var paused = rt.pause_requested
            rt.info_mutex.unlock()
            if(!paused) { return }
            std::concurrent.sleep_ms(PAUSE_POLL_MS)
        }
        }
    }

    // Open the output file, truncating on a fresh start or opening in place
    // at `resume_from` for resumable sessions. Ensures parent directory exists.
    func open_output(path : *char, resume_from : i64) : *mut FILE {
        unsafe {
        // Ensure the parent directory exists (handles deleted dirs between sessions).
        ensure_parent_dir(path)
        if(resume_from <= 0) {
            return fopen(path, "wb")
        }
        var f = fopen(path, "r+b")
        if(f != null) {
            fseek(f, resume_from, SEEK_SET)
        }
        return f
        }
    }

    // Create parent directory of a file path if it doesn't exist.
    public func ensure_parent_dir(path : *char) {
        unsafe {
        // Find the last '/' in the path.
        var p = string(path)
        var last_slash : usize = 0
        var found = false
        for(var i = 0u; i < p.size(); i++) {
            if(p.at(i) == '/') { last_slash = i; found = true }
        }
        if(!found || last_slash == 0u) { return }
        var dir = p.substring(0u, last_slash)
        cdm_create_dir_all(string_view::make_view(&dir))
        }
    }

    // Compute the number of segments for a file of `total` bytes given the
    // configured maximum and the minimum segment size. Returns 0 when the file
    // is too small or unknown.
    public func compute_segment_count(total : i64, max_segments : int, min_size : i64) : int {
        unsafe {
        if(total <= 0) { return 0 }
        if(max_segments <= 1) { return 0 }
        var per = total / (max_segments as i64)
        if(per < min_size) {
            // Too small for N segments: use as many as the min size allows.
            var n = (total / min_size) as int
            if(n < 2) { return 0 }
            if(n > max_segments) { n = max_segments }
            return n
        }
        return max_segments
        }
    }

    // Split [0, total) into `count` contiguous segments.
    public func build_segments(fname : string_view, count : int, total : i64, part_dir : string_view) : vector<SegmentState> {
        unsafe {
        var out = vector<SegmentState>()
        if(count <= 0) { return out }
        var base = total / (count as i64)
        var rem = total % (count as i64)
        var pos : i64 = 0
        for(var i = 0; i < count; i++) {
            var seg = SegmentState()
            seg.index = i
            seg.start = pos
            var extra : i64 = 0
            if(rem > 0 && i < (rem as int)) { extra = 1 }
            var len = base + extra
            seg.end = pos + len - 1
            seg.total = len
            seg.copied = 0
            seg.done = false
            seg.part_file = segment_part_path(part_dir, fname, i)
            out.push_back(seg)
            pos = pos + len
        }
        return out
        }
    }

    // Sum up the current byte counts of all segment part files so a resumed
    // session does not re-download already-written bytes. Updates the runtime
    // segments in place (no vector copy).
    func load_segment_state(rt : *mut TaskRuntime) {
        unsafe {
        var total_copied : i64 = 0
        rt.info_mutex.lock()
        for(var i = 0u; i < rt.segments.size(); i++) {
            var seg = rt.segments.get_ptr(i)
            seg.copied = segment_copied_from_disk(seg.part_file.data(), seg.total)
            if(seg.copied >= seg.total && seg.total > 0) { seg.done = true }
            total_copied = total_copied + seg.copied
        }
        if(total_copied > rt.progress.downloaded_bytes) {
            rt.progress.downloaded_bytes = total_copied
        }
        rt.info_mutex.unlock()
        }
    }

    // Stream the response body to `ofile`, respecting byte limits, pause and
    // cancel. Returns: 1 complete, 2 paused, 0 error (retryable).
    // When max_bytes >= 0, stops after that many bytes have been written.
    // When written_out != null, updates it with bytes written (for segment progress).
    func stream_body(rt : *mut TaskRuntime, body : &mut CdBody, ofile : *mut FILE, max_bytes : i64, written_out : *mut i64) : int {
        unsafe {
        var buf : [128u * 1024u]u8
        var sample_start = now_millis()
        var sample_bytes : i64 = 0
        var written : i64 = 0
        var consecutive_errors = 0
        // The body reader returns CD_READ_RETRY every short slice instead of
        // blocking to a deadline, so the engine owns the overall timeout: a
        // retry is only tolerated while this deadline has not passed, and any
        // byte received pushes it forward (slow-but-alive downloads survive).
        var stall_deadline = now_millis() + body.timeout_ms

        while(true) {
            if(should_cancel(rt)) {
                locked_set_state(rt, STATE_CANCELLED)
                return 0
            }
            if(should_pause(rt)) {
                locked_set_state(rt, STATE_PAUSED)
                body.close_socket()
                fflush(ofile)
                return 2
            }

            var want = STREAM_BUF_SIZE
            if(max_bytes >= 0 && (max_bytes - written) < (want as i64)) {
                want = (max_bytes - written) as usize
                if(want == 0u) {
                    fflush(ofile)
                    return 1
                }
            }

            var n = body.read(&raw mut buf[0], want)
            if(n == CD_READ_RETRY) {
                // One short slice elapsed with no data; the connection is still
                // alive. Poll pause/cancel now instead of waiting for the full
                // socket timeout, then keep reading until the engine deadline.
                if(should_cancel(rt)) {
                    locked_set_state(rt, STATE_CANCELLED)
                    body.close_socket()
                    fflush(ofile)
                    return 0
                }
                if(should_pause(rt)) {
                    locked_set_state(rt, STATE_PAUSED)
                    body.close_socket()
                    fflush(ofile)
                    return 2
                }
                if(now_millis() >= stall_deadline) {
                    fprintf(stderr, "[CDM] stream_body: read timed out\n")
                    fflush(ofile)
                    return 0
                }
                continue
            }
            if(n < 0) {
                consecutive_errors = consecutive_errors + 1
                fprintf(stderr, "[CDM] stream_body: read error (consecutive=%d)\n", consecutive_errors)
                // socket error / truncated body — keep whatever we have; caller will retry
                fflush(ofile)
                return 0
            }
            if(n == 0) {
                // End of body. For a bounded read, ending before max_bytes means
                // the peer truncated the response: that is a failure, not a
                // successful completion.
                if(max_bytes >= 0 && written < max_bytes) {
                    var msg = string::make_no_len("server closed connection early (")
                    var w_s = string()
                    w_s.append_integer(written as bigint)
                    msg.append_string(&w_s)
                    msg.append('/')
                    var m_s = string()
                    m_s.append_integer(max_bytes as bigint)
                    msg.append_string(&m_s)
                    msg.append_string(&string::make_no_len(" bytes)"))
                    locked_set_error(rt, &msg)
                    fprintf(stderr, "[CDM] stream_body: truncated body\n")
                    fflush(ofile)
                    return 0
                }
                // clean end of body
                fflush(ofile)
                return 1
            }
            consecutive_errors = 0
            // Data arrived: the peer is alive, so grant a fresh timeout window.
            stall_deadline = now_millis() + body.timeout_ms

            var wrote = fwrite(&raw mut buf[0], 1, n as usize, ofile)
            if(wrote < (n as usize)) {
                // disk full / write error — permanent, not retryable
                fprintf(stderr, "[CDM] stream_body: disk write error (wrote=%zu wanted=%d)\n", wrote, n)
                locked_set_error(rt, &string::make_no_len("disk write error — check free space"))
                return 0
            }

            written = written + n
            sample_bytes = sample_bytes + n
            var now = now_millis()
            if(now - sample_start >= SPEED_SAMPLE_MS) {
                var dt = now - sample_start
                if(dt > 0) {
                    var speed = (sample_bytes * 1000) / dt
                    locked_set_speed(rt, speed)
                }
                sample_start = now
                sample_bytes = 0
            }
            locked_add_downloaded(rt, n)
            if(written_out != null) { *written_out = *written_out + n }
            throttle(rt, n)
            if(max_bytes >= 0 && written >= max_bytes) {
                fflush(ofile)
                return 1
            }
        }
        return 0
        }
    }

    // ---- segment worker threads ----

    // Build a segment's dedicated part-file path on the target directory.
    func segment_part_path(dir : string_view, filename : string_view, index : int) : string {
        unsafe {
        var pf = string(dir.data(), dir.size())
        pf.append('/')
        pf.append_with_len(filename.data(), filename.size())
        var idxs = string()
        idxs.append_integer(index as bigint)
        pf.append('.')
        pf.append_with_len(idxs.data(), idxs.size())
        var ext = string::make_no_len(".part")
        pf.append_with_len(ext.data(), ext.size())
        return pf
        }
    }

    // Copy an already-downloaded segment's byte count (based on its part file
    // size) so a resumed session does not re-download written bytes.
    func segment_copied_from_disk(path : *char, total : i64) : i64 {
        unsafe {
        var f = fopen(path, "rb")
        if(f == null) { return 0 }
        fseek(f, 0, SEEK_END)
        var sz = ftell(f)
        fclose(f)
        if(sz <= 0) { return 0 }
        var copied = sz as i64
        if(copied > total) { copied = total }
        return copied
        }
    }

    // Build HttpOptions from TaskRuntime fields.
    func build_http_opts(rt : *mut TaskRuntime) : HttpOptions {
        unsafe {
        var opts = HttpOptions()
        opts.user_agent = rt.user_agent.copy()
        opts.timeout_secs = rt.connect_timeout
        opts.referer = rt.referer_header.copy()
        opts.auth = rt.auth_header.copy()
        opts.force_ipv4 = rt.force_ipv4
        opts.force_ipv6 = rt.force_ipv6
        opts.proxy_host = rt.proxy_host.copy()
        opts.proxy_port = rt.proxy_port
        return opts
        }
    }

    // Worker for one byte range. Opens a bounded range request covering exactly
    // [start, end] and streams the partial content into the segment's .part
    // file. Returns 1 on completion, 2 on pause, 0 on failure.
    // seg_copied_out, when non-null, is updated with bytes written so the
    // segment's progress is visible in the UI during download.
    func raw_download_segment(rt : *mut TaskRuntime, url : string_view, part_path : *char, start : i64, end : i64, total : i64, copied_in : i64, seg_copied_out : *mut i64) : int {
        unsafe {
        var resume_from = start + copied_in
        var res = open_download_range(url, resume_from, end, build_http_opts(rt))
        if(res is Result.Err) {
            var Err(e) = res else unreachable
            fprintf(stderr, "[CDM] segment %d: connection failed: %s\n", start as int, e.data())
            locked_set_error(rt, &e)
            return 0
        }
        var Ok(rep) = res else unreachable
        var st = rep.status

        if(st == 200u) {
            // Server ignored our Range. Only valid for the first segment.
            if(resume_from != 0) {
                rep.body.close_socket()
                var msg = string::make_no_len("server does not support range requests for resume")
                locked_set_error(rt, &msg)
                return 0
            }
            var ofile = open_output(part_path, 0)
            if(ofile == null) {
                rep.body.close_socket()
                var msg = string::make_no_len("cannot open part file: ")
                msg.append_char_ptr(part_path)
                locked_set_error(rt, &msg)
                return 0
            }
            var code = stream_body(rt, &mut rep.body, ofile, -1, seg_copied_out)
            fclose(ofile)
            rep.body.close_socket()
            if(code == 1) {
                return 1
            }
            return code
        }

        if(st != 206u) {
            rep.body.close_socket()
            var msg = string::make_no_len("unexpected HTTP status ")
            msg.append_uinteger(st as ubigint)
            msg.append_string(&string::make_no_len(" in segment request"))
            locked_set_error(rt, &msg)
            return 0
        }

        var ofile = open_output(part_path, copied_in)
        if(ofile == null) {
            rep.body.close_socket()
            var msg = string::make_no_len("cannot open part file for resume: ")
            msg.append_char_ptr(part_path)
            locked_set_error(rt, &msg)
            return 0
        }
        var remaining = end - resume_from + 1
        if(remaining < 0) { remaining = 0 }
        var code = stream_body(rt, &mut rep.body, ofile, remaining, seg_copied_out)
        fclose(ofile)
        rep.body.close_socket()
        if(code == 1) {
            return 1
        }
        return code
        }
    }

    // Thread entry for a segment worker. Publishes the segment's completion
    // back into the runtime (held under the same mutex).
    func segment_entry(arg : *void) : *void {
        unsafe {
        var job = arg as *mut SegmentJob
        var part = segment_part_path(string_view::make_view(&job.dir),
                                     string_view::make_view(&job.filename), job.index)
        var copied = job.copied
        // Locate the segment state so we can track progress live.
        var seg_ptr : *mut SegmentState = null
        job.rt.info_mutex.lock()
        for(var i = 0u; i < job.rt.segments.size(); i++) {
            var s = job.rt.segments.get_ptr(i)
            if(s.index == job.index) {
                seg_ptr = s
                break
            }
        }
        job.rt.info_mutex.unlock()
        // Pass a pointer to seg.copied so stream_body updates it during download.
        var seg_copied_out : *mut i64 = null
        if(seg_ptr != null) {
            seg_copied_out = &raw mut seg_ptr.copied
        }
        var res = raw_download_segment(job.rt, string_view::make_view(&job.url),
                                       part.data(), job.start, job.end, job.total, copied, seg_copied_out)
        if(res == 1) {
            job.rt.info_mutex.lock()
            for(var i = 0u; i < job.rt.segments.size(); i++) {
                var s = job.rt.segments.get_ptr(i)
                if(s.index == job.index) {
                    s.copied = job.total
                    s.done = true
                    break
                }
            }
            job.rt.info_mutex.unlock()
        } else if(res == 2) {
            // paused: record whatever made it to disk
            var sz = segment_copied_from_disk(part.data(), job.total)
            job.rt.info_mutex.lock()
            for(var i = 0u; i < job.rt.segments.size(); i++) {
                var s = job.rt.segments.get_ptr(i)
                if(s.index == job.index) {
                    s.copied = sz
                    break
                }
            }
            job.rt.info_mutex.unlock()
        }
        delete job
        return null
        }
    }

    // Concatenate the .part files in order into the final output file.
    func assemble_segments(rt : *mut TaskRuntime, dir : *char, filename : *char) : bool {
        unsafe {
        var dest = string(dir)
        dest.append('/')
        dest.append_char_ptr(filename)

        ensure_parent_dir(dest.data())
        var out = fopen(dest.data(), "wb")
        if(out == null) { return false }
        var buf : [1024u * 1024u]u8

        // Sort segments by index (they are built in order, so just iterate).
        // Iterate the runtime's segments under the lock.
        rt.info_mutex.lock()
        var seg_count = rt.segments.size()
        for(var i = 0u; i < seg_count; i++) {
            var seg = rt.segments.get_ptr(i)
            var f = fopen(seg.part_file.data(), "rb")
            if(f == null) { rt.info_mutex.unlock(); fclose(out); return false }
            while(true) {
                var n = fread(&raw mut buf[0], 1, 1024u * 1024u, f)
                if(n == 0u) { break }
                var w = fwrite(&raw mut buf[0], 1, n, out)
                if(w != n) { fclose(f); fclose(out); rt.info_mutex.unlock(); return false }
            }
            fclose(f)
        }
        rt.info_mutex.unlock()
        fclose(out)

        // Clean up part files (paths are stable; read again under lock).
        rt.info_mutex.lock()
        seg_count = rt.segments.size()
        for(var i = 0u; i < seg_count; i++) {
            var seg = rt.segments.get_ptr(i)
            remove(seg.part_file.data())
        }
        rt.info_mutex.unlock()
        return true
        }
    }

    // The download runner: probe, choose segmented vs single-stream, then
    // download all segments in parallel and assemble.
    public func run_download_task(rt : *mut TaskRuntime, url : string_view, dir : string_view, filename : string_view) {
        unsafe {
        locked_set_state(rt, STATE_DOWNLOADING)
        var empty_err = string()
        locked_set_error(rt, &empty_err)

        var retries = 0
        var done = false

        // Probe for size/resume if we don't already have progress.
        var downloaded0 = locked_get_downloaded(rt)
        var total0 = locked_get_total(rt)
        if(total0 <= 0 && downloaded0 <= 0) {
            var p = probe(url, filename, build_http_opts(rt))
            if(p.ok) {
                if(p.total_bytes > 0) { locked_set_total(rt, p.total_bytes) }
                if(p.supports_resume) {
                    rt.info_mutex.lock()
                    rt.supports_resume = true
                    rt.info_mutex.unlock()
                }
            } else if(!p.error.empty()) {
                // Probe failed (non-retryable HTTP error, DNS, etc.).
                fprintf(stderr, "[CDM] probe FAILED\n")
                locked_set_error(rt, &p.error)
                locked_set_state(rt, STATE_FAILED)
                return
            } else {
                var msg = string::make_no_len("probe failed with status ")
                msg.append_uinteger(p.status as ubigint)
                locked_set_error(rt, &msg)
                locked_set_state(rt, STATE_FAILED)
                return
            }
        }
        total0 = locked_get_total(rt)

        // Decide whether to use segments. Only when the server supports Range,
        // the configured max allows it, and the file is big enough.
        var use_segments = false
        var seg_count = 0
        rt.info_mutex.lock()
        var allow_segments = rt.allow_segments
        var max_segments = rt.max_segments
        var supports_resume = rt.supports_resume
        rt.info_mutex.unlock()
        if(total0 > 0 && downloaded0 < total0 && rt.segments.empty()) {
            if(allow_segments && supports_resume) {
                seg_count = compute_segment_count(total0, max_segments, DEFAULT_MIN_SEGMENT_SIZE)
                use_segments = seg_count > 1
            }
        } else if(!rt.segments.empty()) {
            // Resume from a previous segmented download (parts exist on disk).
            use_segments = true
            seg_count = rt.segments.size() as int
            load_segment_state(rt)
        }

        if(use_segments && seg_count > 0 && rt.segments.empty()) {
            rt.info_mutex.lock()
            rt.segments = build_segments(filename, seg_count, total0, dir)
            rt.segmented = true
            rt.info_mutex.unlock()
            load_segment_state(rt)
        }

        while(!done && rt.retry_policy.should_retry(retries)) {
            if(should_cancel(rt)) {
                locked_set_state(rt, STATE_CANCELLED)
                return
            }
            if(should_pause(rt)) {
                locked_set_state(rt, STATE_PAUSED)
                wait_resume_or_cancel(rt)
                if(should_cancel(rt)) {
                    locked_set_state(rt, STATE_CANCELLED)
                    return
                }
                locked_set_state(rt, STATE_DOWNLOADING)
            }

            var resume_from = locked_get_downloaded(rt)
            var total = locked_get_total(rt)
            if(total > 0 && resume_from >= total) {
                var seg_part_exists = false
                if(rt.segmented && !rt.segments.empty()) {
                    seg_part_exists = cdm_path_exists(string_view::make_view(&rt.segments.get_ptr(0).part_file))
                }
                if(seg_part_exists) {
                    if(assemble_segments(rt, dir.data(), filename.data())) {
                        locked_set_state(rt, STATE_DONE)
                        return
                    }
                    // assembly failed: fall through to retry
                } else {
                    locked_set_state(rt, STATE_DONE)
                    return
                }
            }

            if(rt.segmented && !rt.segments.empty()) {
                // Download each unfinished segment in parallel.
                var threads = vector<std::concurrent.Thread>()
                var jobs = vector<*mut SegmentJob>()

                // Build the worker jobs under the lock (reading segment args),
                // then spawn them outside it.
                rt.info_mutex.lock()
                var any_started = false
                for(var i = 0u; i < rt.segments.size(); i++) {
                    var seg = rt.segments.get_ptr(i)
                    if(seg.done) { continue }
                    var job = new SegmentJob(rt, url, dir, filename,
                                             seg.index, seg.start, seg.end, seg.total, seg.copied)
                    if(job == null) { continue }
                    jobs.push_back(job)
                    any_started = true
                }
                rt.info_mutex.unlock()

                for(var i = 0u; i < jobs.size(); i++) {
                    var j = jobs.get_ptr(i)
                    threads.push_back(std::concurrent::spawn(segment_entry, (*j) as *void))
                }

                if(!any_started) {
                    // All segments are done; assemble.
                    if(assemble_segments(rt, dir.data(), filename.data())) {
                        locked_set_state(rt, STATE_DONE)
                        done = true
                        break
                    }
                    var msg = string::make_no_len("failed to assemble segments")
                    locked_set_error(rt, &msg)
                    retries = retries + 1
                    if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                    continue
                }

                // Join all workers.
                for(var i = 0u; i < threads.size(); i++) {
                    var t = threads.get_ptr(i)
                    t.join()
                }

                // Check results.
                var all_done = true
                var total_copied : i64 = 0
                rt.info_mutex.lock()
                for(var i = 0u; i < rt.segments.size(); i++) {
                    var s = rt.segments.get_ptr(i)
                    total_copied = total_copied + s.copied
                    if(!s.done) { all_done = false }
                }
                rt.progress.downloaded_bytes = total_copied
                rt.info_mutex.unlock()

                if(all_done) {
                    if(assemble_segments(rt, dir.data(), filename.data())) {
                        locked_set_state(rt, STATE_DONE)
                        done = true
                        break
                    }
                    var msg = string::make_no_len("failed to assemble segments")
                    locked_set_error(rt, &msg)
                    retries = retries + 1
                    if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                    continue
                }

                if(should_cancel(rt)) {
                    locked_set_state(rt, STATE_CANCELLED)
                    return
                }
                if(should_pause(rt)) {
                    locked_set_state(rt, STATE_PAUSED)
                    // Loop again; the pause check at loop top waits.
                    continue
                }
                if(threads.size() == 0u) {
                    var msg = string::make_no_len("no segment started")
                    locked_set_error(rt, &msg)
                    retries = retries + 1
                    if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                    continue
                }
                // A segment failed (connection dropped) — retry the unfinished ones.
                retries = retries + 1
                if(rt.retry_policy.should_retry(retries)) {
                    // refresh segments' copied from disk (in case of partial writes)
                    load_segment_state(rt)
                    rt.retry_policy.sleep_between_retries()
                }
                continue
            }

            // ---- non-segmented path ----
            var res = open_download(url, resume_from, build_http_opts(rt))
            if(res is Result.Err) {
                var Err(e) = res else unreachable
                locked_set_error(rt, &e)
                retries = retries + 1
                if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                continue
            }

            // Build the destination path.
            var path = string(dir.data(), dir.size())
            path.append('/')
            var fname = string(filename.data(), filename.size())
            path.append_string(&fname)

            var Ok(rep) = res else unreachable
            var st = rep.status

            if(st == 200u && resume_from > 0) {
                // Server ignored our Range and restarted at byte 0; truncate the
                // file and reset progress so the file stays consistent.
                resume_from = 0
                locked_set_downloaded(rt, 0)
            }

            if(st == 200u || st == 206u) {
                var cl_opt = rep.headers.get("Content-Length")
                if(cl_opt is std::Option.Some) {
                    var Some(cl) = cl_opt else unreachable
                    var clen = parse_content_length_view(cl)
                    if(clen > 0) {
                        // For a 206 the Content-Length may only cover the
                        // remaining range; keep the original total unless we
                        // have none yet. For a 200 it is the whole file.
                        if(st == 200u) {
                            locked_set_total(rt, clen)
                        } else if(locked_get_total(rt) <= 0) {
                            var cr_opt = rep.headers.get("Content-Range")
                            if(cr_opt is std::Option.Some) {
                                var Some(cr) = cr_opt else unreachable
                                var t = parse_content_range_total_view(cr)
                                if(t > 0) { locked_set_total(rt, t) }
                            } else {
                                locked_set_total(rt, clen)
                            }
                        }
                    }
                }

                var ofile = open_output(path.data(), resume_from)
                if(ofile == null && resume_from > 0) {
                    // Output file missing — cannot resume from a non-existent file.
                    // Reset progress and try a fresh download from byte 0.
                    fprintf(stderr, "[CDM] output file missing for resume, starting fresh: %s\n", path.data())
                    locked_set_downloaded(rt, 0)
                    resume_from = 0
                    // Rebuild the output file (truncating).
                    ofile = fopen(path.data(), "wb")
                }
                if(ofile == null) {
                    var msg = string::make_no_len("cannot open output file: ")
                    msg.append_string(&path)
                    locked_set_error(rt, &msg)
                    rep.body.close_socket()
                    retries = retries + 1
                    if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                    continue
                }

                var code = stream_body(rt, &mut rep.body, ofile, -1, null)
                fclose(ofile)
                if(code == 1) {
                    // Verify completeness: if the server reported a total and
                    // we received fewer bytes, the connection was truncated.
                    var dl_final = locked_get_downloaded(rt)
                    var tot_final = locked_get_total(rt)
                    if(tot_final > 0 && dl_final < tot_final) {
                            var msg = string::make_no_len("server closed connection early (")
                        var dl_s = string()
                        dl_s.append_integer(dl_final as bigint)
                        msg.append_string(&dl_s)
                        msg.append('/')
                        var tot_s = string()
                        tot_s.append_integer(tot_final as bigint)
                        msg.append_string(&tot_s)
                        msg.append_string(&string::make_no_len(" bytes)"))
                        locked_set_error(rt, &msg)
                        retries = retries + 1
                        if(rt.retry_policy.should_retry(retries)) {
                            rt.retry_policy.sleep_between_retries()
                        }
                        continue
                    }
                    locked_set_state(rt, STATE_DONE)
                    // Run post-download command if configured.
                    var post_cmd = rt.post_download_cmd.copy()
                    if(post_cmd.size() > 0) {
                        // Replace {} with the output file path.
                        var final_cmd = string()
                        var j : usize = 0
                        while(j < post_cmd.size()) {
                            var c = post_cmd.at(j)
                            if(c == '{' && j + 1u < post_cmd.size() && post_cmd.at(j + 1u) == '}') {
                                final_cmd.append_string(&path)
                                j = j + 2u
                            } else {
                                final_cmd.append(c)
                                j = j + 1u
                            }
                        }
                        fprintf(stderr, "[CDM] running post-download command: %s\n", final_cmd.data())
                        system(final_cmd.data())
                    }
                    done = true
                    break
                } else if(code == 2) {
                    // Paused — reconnect on the next loop iteration (no retry cost).
                    continue
                } else {
                    if(should_cancel(rt)) {
                        return
                    }
                    var dl = locked_get_downloaded(rt)
                    var tot = locked_get_total(rt)
                    var msg = string::make_no_len("connection lost (")
                    var dl_s = string()
                    dl_s.append_integer(dl as bigint)
                    msg.append_string(&dl_s)
                    msg.append('/')
                    var tot_s = string()
                    tot_s.append_integer(tot as bigint)
                    msg.append_string(&tot_s)
                    msg.append_string(&string::make_no_len(" bytes)"))
                    locked_set_error(rt, &msg)
                    retries = retries + 1
                    fprintf(stderr, "[CDM] connection lost, retry %d/%d\n", retries, rt.retry_policy.max_retries)
                    if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                    continue
                }
            } else if(st == 416u) {
                var total_after = locked_get_total(rt)
                var served = locked_get_downloaded(rt)
                if(total_after > 0 && served >= total_after) {
                    locked_set_state(rt, STATE_DONE)
                    done = true
                    break
                }
                var msg = string::make_no_len("server rejected range request (416)")
                locked_set_error(rt, &msg)
                rep.body.close_socket()
                retries = retries + 1
                if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                continue
            } else {
                var msg = string::make_no_len("unexpected HTTP status ")
                msg.append_uinteger(st as ubigint)
                locked_set_error(rt, &msg)
                rep.body.close_socket()
                // Permanent client errors (4xx except 429 rate-limit) are not
                // recoverable; fail immediately instead of retrying.
                if(st >= 400u && st < 500u && st != 429u) {
                    locked_set_state(rt, STATE_FAILED)
                    fprintf(stderr, "[CDM] permanent HTTP error %u\n", st)
                    return
                }
                retries = retries + 1
                fprintf(stderr, "[CDM] HTTP %u, retry %d/%d\n", st, retries, rt.retry_policy.max_retries)
                if(rt.retry_policy.should_retry(retries)) { rt.retry_policy.sleep_between_retries() }
                continue
            }
        }

        if(!done) {
            var final_total = locked_get_total(rt)
            var final_dl = locked_get_downloaded(rt)
            if(final_total > 0 && final_dl >= final_total) {
                var seg_part_exists2 = false
                if(rt.segmented && !rt.segments.empty()) {
                    seg_part_exists2 = cdm_path_exists(string_view::make_view(&rt.segments.get_ptr(0).part_file))
                }
                if(seg_part_exists2) {
                    if(assemble_segments(rt, dir.data(), filename.data())) {
                        locked_set_state(rt, STATE_DONE)
                        return
                    }
                } else {
                    locked_set_state(rt, STATE_DONE)
                    return
                }
            }
            if(!should_cancel(rt)) {
                locked_set_state(rt, STATE_FAILED)
            }
        }
        }
    }

    // Worker entry point (matches std::concurrent::spawn signature).
    func download_entry(arg : *void) : *void {
        unsafe {
        var job = arg as *mut DownloadJob
        // Capture the manager pointer up front, while `rt` is guaranteed alive.
        // The app may detach+delete `rt` the moment the download finishes (e.g. the
        // playlist merge monitor frees completed video/audio tasks), so we must NOT
        // dereference `job.rt` after run_download_task returns — doing so is a
        // use-after-free that corrupts the heap ("double free or corruption").
        var mgr = job.rt.manager
        run_download_task(job.rt, string_view::make_view(&job.url),
                          string_view::make_view(&job.dir),
                          string_view::make_view(&job.filename))
        // When the task finishes, re-run the scheduler so any queued task past
        // max_concurrent gets a chance to start. Without this, queued tasks beyond
        // max_concurrent stay Queued forever. count_active() counts via runtime
        // progress, so no item-state bookkeeping is needed here.
        if(mgr != null) {
            unsafe { cdm::start_pending(&mut *mgr) }
        }
        // The job was heap-allocated by the manager; free it here.
        delete job
        return null
        }
    }

    // Spawn the worker thread for a ready-to-run task.
    public func start_task(rt : *mut TaskRuntime, url : string_view, dir : string_view, filename : string_view) : bool {
        unsafe {
        var job = new DownloadJob(rt, url, dir, filename)
        if(job == null) { return false }
        rt.info_mutex.lock()
        if(rt.running) {
            rt.info_mutex.unlock()
            delete job
            return false
        }
        rt.running = true
        rt.thread_started = true
        if(rt.progress.state == STATE_QUEUED) {
            rt.progress.state = STATE_DOWNLOADING
        }
        rt.info_mutex.unlock()

        rt.thread = std::concurrent::spawn(download_entry, job as *void)
        return true
        }
    }

    public func join_task(rt : *mut TaskRuntime) {
        unsafe {
        rt.info_mutex.lock()
        var has = rt.thread_started
        rt.info_mutex.unlock()
        if(has) {
            rt.thread.join()
        }
        rt.info_mutex.lock()
        rt.running = false
        rt.info_mutex.unlock()
        }
    }

} // end namespace cdm