// ChemicalDM — download-oriented HTTP client.
//
// This is a small streaming HTTP/1.1 client built directly on the PUBLIC
// primitives of the Chemical network stack (`http::URL`, `net::TcpStream`,
// `tls::connect`, `http::RequestBuilder`, `http::Stream`) instead of the
// http library's `Client.request()`. The library client buffers the whole
// response body into `http::ResponseBody`; a download manager must never do
// that, so the connection is owned here and the body is pulled incrementally
// (Content-Length, chunked, or connection-close framing).
//
// Requests have no body, follow redirects, and expose the metadata a download
// engine needs (total size, resume support, filename).

public namespace cdm {

using std::string;
using std::string_view;
using std::Option;
using std::Result;
using std::vector;

    // Configurable HTTP options for all request types.
    // Use defaults() to get production defaults; callers override specific fields.
    public struct HttpOptions {
        var user_agent : string
        var timeout_secs : int
        var referer : string
        var auth : string
        var force_ipv4 : bool
        var force_ipv6 : bool
        var cookie_file : string
        var verify_ssl : bool
        var proxy_host : string
        var proxy_port : int

        @constructor func constructor() {
            unsafe {
            return HttpOptions {
                user_agent = string(),
                timeout_secs = 30,
                referer = string(),
                auth = string(),
                force_ipv4 = false,
                force_ipv6 = false,
                cookie_file = string(),
                verify_ssl = true,
                proxy_host = string(),
                proxy_port = 0
            }
            }
        }

        public func copy(&self) : HttpOptions {
            var o = HttpOptions()
            o.user_agent = self.user_agent.copy()
            o.timeout_secs = self.timeout_secs
            o.referer = self.referer.copy()
            o.auth = self.auth.copy()
            o.force_ipv4 = self.force_ipv4
            o.force_ipv6 = self.force_ipv6
            o.cookie_file = self.cookie_file.copy()
            o.verify_ssl = self.verify_ssl
            o.proxy_host = self.proxy_host.copy()
            o.proxy_port = self.proxy_port
            return o
        }

        public func defaults() : HttpOptions {
            unsafe {
            return HttpOptions()
            }
        }
    }

    // Metadata captured during a probe request.
    public struct CdProbe {
        var ok : bool
        var status : uint
        var total_bytes : i64           // -1 when unknown
        var supports_resume : bool
        var filename : string           // suggested file name
        var error : string

        @constructor func constructor() {
            unsafe {
            return CdProbe {
                ok = false,
                status = 0u,
                total_bytes = -1,
                supports_resume = false,
                filename = string(),
                error = string()
            }
            }
        }
    }

    public func parse_content_length(svc : &string) : i64 {
        unsafe {
        if(svc.size() == 0) { return -1 }
        var val : i64 = 0
        var started = false
        var i : usize = 0
        // Content-Length must be non-negative. Leading '-' makes the whole value invalid.
        if(svc.at(0) == '-') { return -1 }
        while(i < svc.size()) {
            var c = svc.at(i)
            if(c >= '0' && c <= '9') {
                var digit = c as i64 - '0' as i64
                // Reject values that would overflow i64 instead of wrapping.
                if(val > (9223372036854775807i64 - digit) / 10i64) { return -1 }
                val = val * 10 + digit
                started = true
            } else if(started) {
                break
            }
            i = i + 1u
        }
        if(!started) { return -1 }
        return val
        }
    }

    // HeaderMap yields string_view; the pure parsers take &string.
    public func parse_content_length_view(v : string_view) : i64 {
        var s = string()
        s.append_view(&v)
        return parse_content_length(&s)
    }

    public func parse_content_range_total_view(v : string_view) : i64 {
        var s = string()
        s.append_view(&v)
        return parse_content_range_total(&s)
    }

    // Parse "bytes 0-0/total" (or trailing part after '/') into a total.
    // total may be "*" (unknown).
    public func parse_content_range_total(svc : &string) : i64 {
        unsafe {
        // find last '/'
        var idx = svc.size()
        var found = false
        for(var i = 0u; i < svc.size(); i++) {
            if(svc.at(i) == '/') { idx = i; found = true }
        }
        var total : i64 = -1
        var any_digit = false
        if(found) {
            var j = idx + 1u
            while(j < svc.size()) {
                var c = svc.at(j)
                if(c >= '0' && c <= '9') {
                    var digit = c as i64 - '0' as i64
                    if(total < 0) { total = 0 }
                    // Reject values that would overflow i64 instead of wrapping.
                    if(total > (9223372036854775807i64 - digit) / 10i64) { return -1 }
                    total = total * 10 + digit
                    any_digit = true
                }
                j = j + 1u
            }
        }
        if(!found || !any_digit) { return -1 }
        return total
        }
    }

    // Extract a file name from a Content-Disposition header value.
    public func parse_content_disposition_name(cdv : &string) : Option<string> {
        unsafe {
        // Look for filename= or filename*= at the end of the header.
        var i : usize = 0
        var best = string()
        var found = false
        while(i + 8 < cdv.size()) {
            // case-insensitive "filename="
            var c0 = cdv.at(i)
            var c1 = cdv.at(i + 1u)
            var c2 = cdv.at(i + 2u)
            var c3 = cdv.at(i + 3u)
            var c4 = cdv.at(i + 4u)
            var c5 = cdv.at(i + 5u)
            var c6 = cdv.at(i + 6u)
            var c7 = cdv.at(i + 7u)
            var c8 = cdv.at(i + 8u)
            var lower0 = c0
            var lower1 = c1
            var lower2 = c2
            var lower3 = c3
            var lower4 = c4
            var lower5 = c5
            var lower6 = c6
            var lower7 = c7
            if(lower0 >= 'A' && lower0 <= 'Z') { lower0 = (lower0 + 32) as char }
            if(lower1 >= 'A' && lower1 <= 'Z') { lower1 = (lower1 + 32) as char }
            if(lower2 >= 'A' && lower2 <= 'Z') { lower2 = (lower2 + 32) as char }
            if(lower3 >= 'A' && lower3 <= 'Z') { lower3 = (lower3 + 32) as char }
            if(lower4 >= 'A' && lower4 <= 'Z') { lower4 = (lower4 + 32) as char }
            if(lower5 >= 'A' && lower5 <= 'Z') { lower5 = (lower5 + 32) as char }
            if(lower6 >= 'A' && lower6 <= 'Z') { lower6 = (lower6 + 32) as char }
            if(lower7 >= 'A' && lower7 <= 'Z') { lower7 = (lower7 + 32) as char }
            if(lower0 == 'f' && lower1 == 'i' && lower2 == 'l' && lower3 == 'e' &&
               lower4 == 'n' && lower5 == 'a' && lower6 == 'm' && lower7 == 'e') {
                // note: index i+8 is '=' when plain filename=; for filename*= it
                // is '*' then '='. Accept either.
                if(c8 == '=' || c8 == '*') {
                    var vstart = i + 9u
                    if(c8 == '*') { vstart = i + 10u }
                    // skip spaces / possible quotes
                    while(vstart < cdv.size() && (cdv.at(vstart) == ' ' || cdv.at(vstart) == '"')) {
                        vstart = vstart + 1u
                    }
                    var val = string()
                    var ended = false
                    while(vstart < cdv.size()) {
                        var cc = cdv.at(vstart)
                        if(cc == '"' || cc == ';' || cc == '\r' || cc == '\n') { ended = true; break }
                        val.append(cc)
                        vstart = vstart + 1u
                    }
                    if(!ended && val.size() > 0) {
                        // no terminator; keep whatever we collected (already appended all)
                    }
                    if(val.size() > 0) {
                        best = val
                        found = true
                        i = vstart
                        continue
                    }
                }
            }
            i = i + 1u
        }
        if(found) { return Option.Some<string>(best) }
        return Option.None<string>()
        }
    }

    // -----------------------------------------------------------------------
    // Streaming transport
    // -----------------------------------------------------------------------

    // Body framing modes.
    const CD_BODY_NONE : int = 0
    const CD_BODY_LENGTH : int = 1
    const CD_BODY_CHUNKED : int = 2
    const CD_BODY_CLOSE : int = 3

    // Returned by CdBody.read() when the connection is still alive but no
    // bytes arrived within one short retry slice (CD_READ_SLICE_MS).
    //
    // Contract for every caller of CdBody.read():
    //   - >0 : that many bytes were written to the output buffer.
    //   -  0 : the body ended (clean framing end, or close-delimited EOF).
    //   - -1 : hard error (socket error, truncated body, bad chunk framing).
    //   - -2 : CD_READ_RETRY. NOT an error and NOT EOF. The socket is still
    //          open; one slice elapsed without data (or without a complete
    //          framing line). The caller MUST poll its own pause/cancel
    //          flags, enforce its own overall deadline, and call read()
    //          again. Treating -2 as 0 silently truncates a download;
    //          treating it as -1 aborts a slow-but-alive one.
    // This sentinel is deliberately an int (a variant/enum result would
    // allocate on every slice) and is part of the public API: -2 is returned
    // by read_some, read_length, read_close and read_chunked, including while
    // reading chunk-size, CRLF and trailer framing lines.
    public const CD_READ_RETRY : int = -2

    // One retry slice: the socket read timeout and the slice deadline are kept
    // this short so a pause/cancel is observed promptly instead of after the
    // full timeout_secs. Data that arrives slowly is still retried until the
    // overall deadline.
    const CD_READ_SLICE_MS : i64 = 250

    func cd_is_transient(e : std::io::IoError) : bool {
        unsafe {
        var kind = e.kind()
        if(kind is std::io::IoErrorKind.WouldBlock) { return true }
        if(kind is std::io::IoErrorKind.TimedOut) { return true }
        if(kind is std::io::IoErrorKind.Interrupted) { return true }
        return false
        }
    }

    // The parsed response head.
    public struct CdHead {
        var status : uint
        var headers : http::HeaderMap

        @constructor func constructor() {
            unsafe {
            return CdHead {
                status = 0u,
                headers = http::HeaderMap()
            }
            }
        }
    }

    // An owning, incrementally-readable response body. Holds the connection
    // (`http::Stream`) plus any bytes already read past the head, and frames
    // the payload itself so a download never buffers a whole file.
    @direct_init
    public struct CdBody {
        var stream : http::Stream
        var buf : net::Buffer
        var mode : int
        var remaining : i64        // Content-Length mode: bytes left
        var chunk_remaining : i64  // chunked mode: bytes left in current chunk
        var need_crlf : bool       // chunked mode: chunk data ended, CRLF pending
        var trailers_pending : bool // chunked mode: terminating chunk seen, trailers pending
        var done : bool
        var closed : bool
        var timeout_ms : i64

        @constructor func constructor() {
            return CdBody {
                stream : http::Stream.Tcp(net::TcpStream()),
                buf : net::Buffer(),
                mode : CD_BODY_NONE,
                remaining : 0,
                chunk_remaining : 0,
                need_crlf : false,
                trailers_pending : false,
                done : true,
                closed : true,
                timeout_ms : 0
            }
        }

        // Pull one line terminated by CRLF (or a bare LF, which some
        // non-compliant servers emit) out of `buf`, reading more as needed.
        //
        // This is a NON-BLOCKING framing read: it never retries to a deadline.
        // Return contract:
        //    1 -> a line was read; *out is Some(line)
        //    0 -> clean EOF before any line; *out is None
        //   -1 -> hard error (socket failure, or the line exceeded `limit`)
        //   -2 -> CD_READ_RETRY: one short socket slice elapsed without data
        //         (or without a complete line). The caller must poll its
        //         pause/cancel flags and call again; the overall deadline is
        //         the caller's responsibility.
        func take_line(&mut self, limit : usize, out : *mut Option<string>) : int {
            unsafe {
            while(true) {
                var n = self.buf.len()
                var i = 0u
                while(i < n) {
                    if(self.buf.get_byte(i) == '\n' as u8) {
                        var len = i
                        if(len > 0u && self.buf.get_byte(len - 1u) == '\r' as u8) { len = len - 1u }
                        // Enforce the limit on the ACTUAL line length, not on
                        // how much happens to be buffered.
                        if(len > limit) { return -1 }
                        var line = string()
                        line.append_with_len(self.buf.as_ptr() as *char, len)
                        self.buf.consume(i + 1u)
                        *out = Option.Some<string>(line)
                        return 1
                    }
                    i = i + 1u
                }
                // No newline yet; cap unbounded growth of an over-long line.
                if(n > limit) { return -1 }
                var filled = self.fill()
                if(filled == CD_READ_RETRY) { return CD_READ_RETRY }
                if(filled < 0) { return -1 }
                if(filled == 0) {
                    *out = Option.None<string>()
                    return 0
                }
            }
            return -1
            }
        }

        // One socket read attempt into `buf`. Returns bytes read (>0), 0 at
        // EOF, -1 on a hard error, or CD_READ_RETRY when this slice timed out.
        // It never loops: prompt pause/cancel is the caller's job and the
        // engine owns the overall deadline.
        func fill(&mut self) : int {
            unsafe {
            var tmp : [8192]u8
            var span = unsafe(std::mut_span<u8>(&raw mut tmp[0], 8192 as size_t))
            var r = self.stream.read_bytes(span)
            if(r is Result.Ok) {
                var Ok(n) = r else unsafe { unreachable }
                if(n > 0u) {
                    self.buf.append(unsafe(std::span<u8>(&raw mut tmp[0], n)))
                }
                return n as int
            }
            var Err(e) = r else unsafe { unreachable }
            if(cd_is_transient(e)) { return CD_READ_RETRY }
            return -1
            }
        }

        // Read up to `want` bytes, preferring buffered bytes, then one socket
        // attempt. Returns >0 bytes, 0 at EOF, -1 on a hard error, or
        // CD_READ_RETRY when this slice timed out. No internal deadline: the
        // engine owns the overall timeout and polls its flags on each retry.
        func read_some(&mut self, out : *mut u8, want : usize) : int {
            unsafe {
            if(want == 0u) { return 0 }
            if(self.buf.len() > 0u) {
                var take = self.buf.len()
                if(take > want) { take = want }
                unsafe { memcpy(out, self.buf.as_ptr(), take) }
                self.buf.consume(take)
                return take as int
            }
            var span = unsafe(std::mut_span<u8>(out, want))
            var r = self.stream.read_bytes(span)
            if(r is Result.Ok) {
                var Ok(n) = r else unsafe { unreachable }
                return n as int
            }
            var Err(e) = r else unsafe { unreachable }
            if(cd_is_transient(e)) { return CD_READ_RETRY }
            return -1
            }
        }

        // Parse the status line + headers, skipping interim 1xx responses.
        func read_head(&mut self) : Result<CdHead, string> {
            unsafe {
            // Head reads own their deadline: take_line returns CD_READ_RETRY
            // every short slice, and we keep retrying until timeout_ms.
            var deadline = now_millis() + self.timeout_ms
            while(true) {
                var lo = Option.None<string>()
                var lr = self.take_line(65536u, &raw mut lo)
                if(lr == CD_READ_RETRY) {
                    if(now_millis() >= deadline) {
                        return Result.Err<CdHead, string>(string::make_no_len("read timed out"))
                    }
                    continue
                }
                if(lr < 0) {
                    return Result.Err<CdHead, string>(string::make_no_len("socket read error"))
                }
                if(lr == 0) {
                    return Result.Err<CdHead, string>(string::make_no_len("connection closed before response"))
                }
                var Some(line) = lo else unsafe { unreachable }
                if(line.empty()) { continue }

                var status = cd_parse_status_line(&line)
                var headers = http::HeaderMap()
                while(true) {
                    var ho = Option.None<string>()
                    var hr = self.take_line(65536u, &raw mut ho)
                    if(hr == CD_READ_RETRY) {
                        if(now_millis() >= deadline) {
                            return Result.Err<CdHead, string>(string::make_no_len("read timed out"))
                        }
                        continue
                    }
                    if(hr < 0) {
                        return Result.Err<CdHead, string>(string::make_no_len("socket read error"))
                    }
                    if(hr == 0) { break }
                    var Some(hline) = ho else unsafe { unreachable }
                    if(hline.empty()) { break }
                    cd_parse_header_line(&mut headers, &hline)
                }

                if(status >= 100u && status <= 199u && status != 101u) {
                    continue
                }
                var head = CdHead()
                head.status = status
                head.headers = std::replace(&mut headers, http::HeaderMap())
                return Result.Ok<CdHead, string>(std::replace(&mut head, CdHead()))
            }
            return Result.Err<CdHead, string>(string::make_no_len("no response"))
            }
        }

        // Read the next piece of the body into `out`.
        // Returns bytes read (>0), 0 at end of body, -1 on a socket error or a
        // truncated body, or CD_READ_RETRY when a short slice elapsed with no
        // data (poll pause/cancel and retry).
        public func read(&mut self, out : *mut u8, want : usize) : int {
            unsafe {
            if(self.done || self.closed || want == 0u) { return 0 }
            if(self.mode == CD_BODY_LENGTH) { return self.read_length(out, want) }
            if(self.mode == CD_BODY_CHUNKED) { return self.read_chunked(out, want) }
            if(self.mode == CD_BODY_CLOSE) { return self.read_close(out, want) }
            return 0
            }
        }

        func read_length(&mut self, out : *mut u8, want : usize) : int {
            unsafe {
            if(self.remaining <= 0) {
                self.done = true
                return 0
            }
            var take = want
            if((self.remaining as usize) < take) { take = self.remaining as usize }
            var n = self.read_some(out, take)
            // -2 is a slice retry, not an error: pass it through so the
            // caller can poll pause/cancel and enforce its deadline.
            if(n == CD_READ_RETRY) { return CD_READ_RETRY }
            if(n < 0) {
                self.done = true
                return -1
            }
            if(n == 0) {
                // The peer closed before delivering the declared length:
                // this is a truncated body, not a successful end.
                self.done = true
                return -1
            }
            self.remaining = self.remaining - (n as i64)
            if(self.remaining <= 0) { self.done = true }
            return n
            }
        }

        func read_close(&mut self, out : *mut u8, want : usize) : int {
            unsafe {
            var n = self.read_some(out, want)
            // -2 is a slice retry, not an error: pass it through so the
            // caller can poll pause/cancel and enforce its deadline.
            if(n == CD_READ_RETRY) { return CD_READ_RETRY }
            if(n < 0) {
                // Timeout/socket error: do NOT report this as clean EOF.
                self.done = true
                return -1
            }
            if(n == 0) {
                // A genuine peer close is the normal end of a close-delimited body.
                self.done = true
                return 0
            }
            return n
            }
        }

        func read_chunked(&mut self, out : *mut u8, want : usize) : int {
            unsafe {
            var produced : usize = 0u
            while(produced < want) {
                // Trailers after the terminating chunk are read across calls:
                // a stalled peer returns CD_READ_RETRY instead of blocking.
                if(self.trailers_pending) {
                    var to = Option.None<string>()
                    var tr = self.take_line(8192u, &raw mut to)
                    if(tr == CD_READ_RETRY) { return CD_READ_RETRY }
                    if(tr < 0) { self.done = true; return -1 }
                    if(tr == 0) {
                        // EOF with no pending bytes is a clean end at the
                        // terminating-chunk boundary; a partial trailer line
                        // left in the buffer is a truncation.
                        if(self.buf.len() > 0u) { self.done = true; return -1 }
                        self.done = true
                        break
                    }
                    var Some(tl) = to else unsafe { unreachable }
                    if(tl.empty()) { self.done = true; break }
                    continue
                }
                if(self.chunk_remaining == 0) {
                    // Finish the current chunk lazily so a boundary never
                    // blocks a read that already has data to return.
                    if(produced > 0u) { return produced as int }
                    if(self.need_crlf) {
                        var co = Option.None<string>()
                        var cr = self.take_line(8192u, &raw mut co)
                        if(cr == CD_READ_RETRY) { return CD_READ_RETRY }
                        if(cr < 0) { self.done = true; return -1 }
                        if(cr == 0) {
                            // Mid-CRLF EOF: the chunk framing is incomplete.
                            self.done = true
                            return -1
                        }
                        self.need_crlf = false
                    }
                    var so = Option.None<string>()
                    var sr = self.take_line(8192u, &raw mut so)
                    if(sr == CD_READ_RETRY) { return CD_READ_RETRY }
                    if(sr < 0) { self.done = true; return -1 }
                    if(sr == 0) { self.done = true; return -1 }
                    var Some(size_line) = so else unsafe { unreachable }
                    var size = cd_parse_hex(&size_line)
                    if(size < 0) { self.done = true; return -1 }
                    if(size == 0) {
                        // Terminating chunk: trailers follow on later passes.
                        self.trailers_pending = true
                        continue
                    }
                    self.chunk_remaining = size
                }
                var take = want - produced
                if((self.chunk_remaining as usize) < take) { take = self.chunk_remaining as usize }
                var n = self.read_some(unsafe(out + produced), take)
                if(n == CD_READ_RETRY) {
                    if(produced > 0u) { return produced as int }
                    return CD_READ_RETRY
                }
                if(n < 0) {
                    self.done = true
                    return -1
                }
                if(n == 0) {
                    // EOF in the middle of a chunk is truncation, never a
                    // clean end. Return what we already have first so the
                    // caller writes it; the next call reports the error.
                    if(produced > 0u) { return produced as int }
                    self.done = true
                    return -1
                }
                produced = produced + (n as usize)
                self.chunk_remaining = self.chunk_remaining - (n as i64)
                if(self.chunk_remaining == 0) { self.need_crlf = true }
            }
            return produced as int
            }
        }

        // Close the connection politely and mark the body finished. Idempotent.
        public func close_socket(&mut self) {
            unsafe {
            if(self.closed) { return }
            var _ = self.stream.shutdown()
            self.closed = true
            self.done = true
            }
        }
    }

    // A fully-parsed response whose body streams off the live connection.
    public struct CdResponse {
        var status : uint
        var headers : http::HeaderMap
        var body : CdBody

        @constructor func constructor() {
            unsafe {
            var tcp = net::TcpStream()
            return CdResponse {
                status = 0u,
                headers = http::HeaderMap(),
                body : CdBody {
                    stream : http::Stream.Tcp(tcp),
                    buf : net::Buffer(),
                    mode : CD_BODY_NONE,
                    remaining : 0,
                    chunk_remaining : 0,
                    need_crlf : false,
                    trailers_pending : false,
                    done : true,
                    closed : true,
                    timeout_ms : 0
                }
            }
            }
        }
    }

    // --- small head parsers -------------------------------------------------

    func cd_parse_status_line(line : &string) : uint {
        unsafe {
        var i = 0u
        while(i < line.size() && line.at(i) != ' ') { i = i + 1u }
        while(i < line.size() && line.at(i) == ' ') { i = i + 1u }
        var code : uint = 0u
        while(i < line.size()) {
            var c = line.at(i)
            if(c < '0' || c > '9') { break }
            code = code * 10u + ((c as uint) - ('0' as uint))
            i = i + 1u
        }
        return code
        }
    }

    func cd_parse_header_line(headers : &mut http::HeaderMap, line : &string) {
        unsafe {
        var colon : usize = line.size()
        for(var i = 0u; i < line.size(); i++) {
            if(line.at(i) == ':') { colon = i; break }
        }
        if(colon >= line.size()) { return }
        var name = string()
        for(var i = 0u; i < colon; i++) { name.append(line.at(i)) }
        var vstart = colon + 1u
        while(vstart < line.size() && (line.at(vstart) == ' ' || line.at(vstart) == '\t')) {
            vstart = vstart + 1u
        }
        var value = string()
        while(vstart < line.size()) {
            value.append(line.at(vstart))
            vstart = vstart + 1u
        }
        headers.append(name, value)
        }
    }

    func cd_parse_hex(line : &string) : i64 {
        unsafe {
        var val : i64 = 0
        var seen = false
        for(var i = 0u; i < line.size(); i++) {
            var c = line.at(i)
            if(c == ' ' || c == '\t') { continue }
            if(c == ';') { break }  // chunk extension
            var digit : i64 = -1
            if(c >= '0' && c <= '9') { digit = c as i64 - '0' as i64 }
            else if(c >= 'a' && c <= 'f') { digit = c as i64 - 'a' as i64 + 10 }
            else if(c >= 'A' && c <= 'F') { digit = c as i64 - 'A' as i64 + 10 }
            if(digit < 0) { return -1 }
            // Reject values that would overflow i64 instead of wrapping.
            if(val > (9223372036854775807i64 - digit) / 16i64) { return -1 }
            val = val * 16 + digit
            seen = true
        }
        if(!seen) { return -1 }
        return val
        }
    }

    func cd_has_chunked(v : string_view) : bool {
        unsafe {
        var target = string::make_no_len("chunked")
        var i = 0u
        while(i + 7u <= v.size()) {
            var ok = true
            for(var k = 0u; k < 7u; k++) {
                var c = v.at(i + k)
                if(c >= 'A' && c <= 'Z') { c = (c + 32) as char }
                if(c != target.at(k)) { ok = false; break }
            }
            if(ok) { return true }
            i = i + 1u
        }
        return false
        }
    }

    // 1xx, 204, 205 and 304 responses never carry a body (RFC 9110 §6.4.1).
    public func cd_status_has_body(status : uint) : bool {
        unsafe {
        if(status >= 100u && status <= 199u) { return false }
        if(status == 204u || status == 205u || status == 304u) { return false }
        return true
        }
    }

    func cd_method_is_head(method : string_view) : bool {
        unsafe {
        if(method.size() != 4u) { return false }
        var c0 = method.at(0u)
        var c1 = method.at(1u)
        var c2 = method.at(2u)
        var c3 = method.at(3u)
        if(c0 >= 'a' && c0 <= 'z') { c0 = (c0 - 32) as char }
        if(c1 >= 'a' && c1 <= 'z') { c1 = (c1 - 32) as char }
        if(c2 >= 'a' && c2 <= 'z') { c2 = (c2 - 32) as char }
        if(c3 >= 'a' && c3 <= 'z') { c3 = (c3 - 32) as char }
        return c0 == 'H' && c1 == 'E' && c2 == 'A' && c3 == 'D'
        }
    }

    // Remove "." and ".." segments from an absolute URL path.
    func cd_normalize_path(path : string_view) : string {
        unsafe {
        var out = string()
        var i = 0u
        while(i < path.size()) {
            while(i < path.size() && path.at(i) == '/') { i = i + 1u }
            var start = i
            while(i < path.size() && path.at(i) != '/') { i = i + 1u }
            var seg = path.subview(start, i)
            if(seg.size() == 0u || (seg.size() == 1u && seg.at(0u) == '.')) {
                // empty or "." segment: skip
            } else if(seg.size() == 2u && seg.at(0u) == '.' && seg.at(1u) == '.') {
                var last = out.find_last_or_npos("/")
                if(last != std::NPOS) { out = out.substring(0u, last) }
            } else {
                out.append('/')
                out.append_view(&seg)
            }
        }
        if(out.size() == 0u) { out.append('/') }
        if(path.size() > 0u && path.at(path.size() - 1u) == '/' && out.at(out.size() - 1u) != '/') {
            out.append('/')
        }
        return out
        }
    }

    // True only when `lv` starts with a real scheme (`[A-Za-z][A-Za-z0-9+.-]*://`).
    // A relative reference whose path or query merely CONTAINS "://" (e.g.
    // `/cb?next=http://other/x`) is not absolute: the "://" must belong to a
    // scheme prefix that appears before any '/', '?' or '#'.
    func cd_location_is_absolute(lv : string_view) : bool {
        unsafe {
        var sep = lv.find_or_npos("://")
        if(sep == std::NPOS) { return false }
        for(var i = 0u; i < sep; i++) {
            var c = lv.at(i)
            if(c == '/' || c == '?' || c == '#') { return false }
        }
        if(sep == 0u) { return false }
        var first = lv.at(0u)
        var first_ok = (first >= 'A' && first <= 'Z') || (first >= 'a' && first <= 'z')
        if(!first_ok) { return false }
        for(var i = 1u; i < sep; i++) {
            var c = lv.at(i)
            var ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                     (c >= '0' && c <= '9') || c == '+' || c == '-' || c == '.'
            if(!ok) { return false }
        }
        return true
        }
    }

    // Resolve a redirect Location against the URL that produced it. Handles
    // absolute, scheme-relative (`//host/path`), root-relative (`/path`),
    // query-only (`?q=1`) and plain relative (`a/b`, `../x`) forms.
    public func cd_resolve_location(base : string_view, loc : string_view) : string {
        unsafe {
        // Trim surrounding whitespace the header parser may have left.
        var lstart = 0u
        var lend = loc.size()
        while(lstart < lend && (loc.at(lstart) == ' ' || loc.at(lstart) == '\t')) { lstart = lstart + 1u }
        while(lend > lstart && (loc.at(lend - 1u) == ' ' || loc.at(lend - 1u) == '\t' || loc.at(lend - 1u) == '\r' || loc.at(lend - 1u) == '\n')) { lend = lend - 1u }
        var lv = loc.subview(lstart, lend)
        if(lv.size() == 0u) { return string(base.data(), base.size()) }
        // Fragments are never sent on the wire; drop them.
        var hash = lv.find_or_npos("#")
        if(hash != std::NPOS) { lv = lv.subview(0u, hash) }
        if(lv.size() == 0u) { return string(base.data(), base.size()) }

        // Absolute URL (any scheme) is used as-is.
        if(cd_location_is_absolute(lv)) {
            return string(lv.data(), lv.size())
        }

        var bopt = http::URL::parse(&base)
        if(bopt is Option.None) { return string(lv.data(), lv.size()) }
        var Some(bu) = bopt else unsafe { unreachable }

        var out = string()
        out.append_string(&bu.scheme)
        out.append(':')
        if(lv.size() >= 2u && lv.at(0u) == '/' && lv.at(1u) == '/') {
            out.append_view(&lv)
            return cd_normalize_url(out)
        }
        out.append_string(&string::make_no_len("//"))
        out.append_string(&bu.host)
        if(bu.has_explicit_port()) {
            out.append(':')
            out.append_uinteger(bu.port as ubigint)
        }
        if(lv.at(0u) == '/') {
            out.append_view(&lv)
        } else if(lv.at(0u) == '?') {
            out.append_string(&bu.path)
            out.append_view(&lv)
        } else {
            var slash = bu.path.find_last_or_npos("/")
            if(slash == std::NPOS) {
                out.append('/')
            } else {
                out.append_with_len(bu.path.data(), slash + 1u)
            }
            out.append_view(&lv)
        }
        return cd_normalize_url(out)
        }
    }

    // Split an assembled URL into path and query, normalize the path, rejoin.
    func cd_normalize_url(url : string) : string {
        unsafe {
        var opt = http::URL::parse(&string_view::make_view(&url))
        if(opt is Option.None) { return url }
        var Some(u) = opt else unsafe { unreachable }
        var out = string()
        out.append_string(&u.scheme)
        out.append_string(&string::make_no_len("://"))
        out.append_string(&u.host)
        if(u.has_explicit_port()) {
            out.append(':')
            out.append_uinteger(u.port as ubigint)
        }
        var np = cd_normalize_path(string_view::make_view(&u.path))
        out.append_string(&np)
        if(u.query.size() > 0u) {
            out.append('?')
            out.append_string(&u.query)
        }
        return out
        }
    }

    // ASCII case-insensitive host equality. http::URL::parse preserves host
    // case, but DNS names are case-insensitive (RFC 3986 §3.2.2), so
    // LOCALHOST and localhost are the same origin.
    public func cd_host_equals(a : &string, b : &string) : bool {
        unsafe {
        if(a.size() != b.size()) { return false }
        for(var i = 0u; i < a.size(); i++) {
            var ca = a.at(i)
            var cb = b.at(i)
            if(ca >= 'A' && ca <= 'Z') { ca = (ca + 32) as char }
            if(cb >= 'A' && cb <= 'Z') { cb = (cb + 32) as char }
            if(ca != cb) { return false }
        }
        return true
        }
    }

    // --- one request on a fresh connection ----------------------------------

    // Open the socket/TLS stream for `u`. Plain HTTP through a proxy is fine
    // (the request target becomes absolute-form); HTTPS through a proxy needs
    // TLS wrapped over an existing tunnel socket, which the public TLS surface
    // does not expose, so it is a clear error instead of a silent bypass.
    // std::str is the UTF-8-validated view the network APIs take.
    func cdm_str(v : string_view) : std::str {
        unsafe {
        return std::str.make_view(v)
        }
    }

    func cd_open_stream(u : &http::URL, opts : &HttpOptions) : Result<http::Stream, string> {
        unsafe {
        var use_proxy = opts.proxy_host.size() > 0 && opts.proxy_port > 0
        var is_https = u.is_https()
        if(use_proxy) {
            if(is_https) {
                return Result.Err<http::Stream, string>(string::make_no_len("https through a proxy is not supported by cdmlib"))
            }
            var phost = std::str.make_view(opts.proxy_host.to_view())
            var pr = net::TcpStream.connect(phost, opts.proxy_port as u16)
            if(pr is Result.Err) {
                return Result.Err<http::Stream, string>(string::make_no_len("failed to connect to proxy"))
            }
            var Ok(pt) = pr else unsafe { unreachable }
            return Result.Ok<http::Stream, string>(http::Stream.Tcp(pt))
        }
        var host = std::str.make_view(u.host.to_view())
        if(is_https) {
            var tr = Result.Err<tls::TlsStream, tls::TlsError>(tls::TlsError.Other(string()))
            if(opts.verify_ssl) {
                tr = tls::connect(host, u.port as u16)
            } else {
                tr = tls::connect_insecure(host, u.port as u16)
            }
            if(tr is Result.Err) {
                var Err(te) = tr else unsafe { unreachable }
                var msg = string::make_no_len("TLS connection failed: ")
                msg.append_view(&te.message())
                return Result.Err<http::Stream, string>(msg)
            }
            var Ok(ts) = tr else unsafe { unreachable }
            return Result.Ok<http::Stream, string>(http::Stream.TlsClient(ts))
        }
        var cr = net::TcpStream.connect(host, u.port as u16)
        if(cr is Result.Err) {
            return Result.Err<http::Stream, string>(string::make_no_len("failed to connect"))
        }
        var Ok(tcp) = cr else unsafe { unreachable }
        return Result.Ok<http::Stream, string>(http::Stream.Tcp(tcp))
        }
    }

    // Perform one request (no redirect handling) and return the parsed head
    // with a streaming body attached.
    func cd_perform_once(method : string_view, url_str : string_view,
                         range_start : i64, range_end : i64,
                         opts : &HttpOptions) : Result<CdResponse, string> {
        unsafe {
        var url_opt = http::URL::parse(&url_str)
        if(url_opt is Option.None) {
            var msg = string::make_no_len("invalid URL: ")
            msg.append_view(&url_str)
            return Result.Err<CdResponse, string>(msg)
        }
        var Some(u) = url_opt else unsafe { unreachable }

        var stream_r = cd_open_stream(&u, opts)
        if(stream_r is Result.Err) {
            var Err(se) = stream_r else unsafe { unreachable }
            return Result.Err<CdResponse, string>(se)
        }
        var Ok(stream) = stream_r else unsafe { unreachable }

        var timeout_ms : i64 = (opts.timeout_secs as i64) * 1000
        if(timeout_ms <= 0) { timeout_ms = 30000 }

        var use_proxy = opts.proxy_host.size() > 0 && opts.proxy_port > 0
        var rb = http::RequestBuilder(method.data(), std::replace(&mut u, http::URL()))
        rb.timeout(opts.timeout_secs as long)
        var ua_val = string_view::make_no_len("ChemicalDM/0.1")
        if(opts.user_agent.size() > 0) { ua_val = string_view::make_view(&opts.user_agent) }
        rb.header("User-Agent", cdm_str(ua_val))
        rb.header("Accept", "*/*")
        rb.header("Accept-Encoding", "identity")
        if(opts.referer.size() > 0) { rb.header("Referer", cdm_str(string_view::make_view(&opts.referer))) }
        if(opts.auth.size() > 0) { rb.header("Authorization", cdm_str(string_view::make_view(&opts.auth))) }
        if(range_start >= 0) {
            var rh = string::make_no_len("bytes=")
            rh.append_integer(range_start as bigint)
            rh.append('-')
            if(range_end >= 0) {
                rh.append_integer(range_end as bigint)
            }
            rb.header("Range", cdm_str(string_view::make_view(&rh)))
        }

        // `build(absolute)` emits origin-form normally, absolute-form for a
        // plain-HTTP proxy request.
        var req_data = rb.build(use_proxy && !stream.is_tls())
        var req_span = unsafe(std::span<u8>(req_data.data() as *u8, req_data.size()))
        var wr = stream.write_all_bytes(req_span)
        if(wr is Result.Err) {
            return Result.Err<CdResponse, string>(string::make_no_len("failed to send request"))
        }

        var body = CdBody {
            stream : stream,
            buf : net::Buffer(),
            mode : CD_BODY_NONE,
            remaining : 0,
            chunk_remaining : 0,
            need_crlf : false,
            trailers_pending : false,
            done : false,
            closed : false,
            timeout_ms : timeout_ms
        }

        var _head_to = body.stream.set_read_timeout(timeout_ms as u64)
        var head_r = body.read_head()
        if(head_r is Result.Err) {
            var Err(he) = head_r else unsafe { unreachable }
            body.close_socket()
            return Result.Err<CdResponse, string>(he)
        }
        var Ok(head) = head_r else unsafe { unreachable }

        // Frame the body from the head. Chunked wins over Content-Length, as
        // in HTTP/1.1. A response with neither runs until the peer closes.
        var no_body = cd_method_is_head(method) || !cd_status_has_body(head.status)
        if(no_body) {
            body.mode = CD_BODY_NONE
            body.done = true
        } else {
            var te = head.headers.get("Transfer-Encoding")
            var chunked = false
            if(te is Option.Some) {
                var Some(tev) = te else unsafe { unreachable }
                chunked = cd_has_chunked(tev)
            }
            if(chunked) {
                body.mode = CD_BODY_CHUNKED
            } else {
                var cl_opt = head.headers.get("Content-Length")
                if(cl_opt is Option.Some) {
                    var Some(clv) = cl_opt else unsafe { unreachable }
                    var cls = string()
                    cls.append_view(&clv)
                    var clen = parse_content_length(&cls)
                    if(clen >= 0) {
                        body.mode = CD_BODY_LENGTH
                        body.remaining = clen
                    } else {
                        body.mode = CD_BODY_CLOSE
                    }
                } else {
                    body.mode = CD_BODY_CLOSE
                }
            }
        }

        // The socket timeout for body reads is kept short so pause/cancel are
        // noticed promptly: each slice returns CD_READ_RETRY and the engine
        // owns the overall deadline (it resets it whenever data arrives).
        var body_timeout : u64 = CD_READ_SLICE_MS as u64
        if(timeout_ms < CD_READ_SLICE_MS) { body_timeout = timeout_ms as u64 }
        var _body_to = body.stream.set_read_timeout(body_timeout)

        var rep = CdResponse()
        rep.status = head.status
        rep.headers = std::replace(&mut head.headers, http::HeaderMap())
        rep.body = std::replace(&mut body, CdBody())
        return Result.Ok<CdResponse, string>(std::replace(&mut rep, CdResponse()))
        }
    }

    // Perform a request with redirect following. Returns the final response
    // (status, headers, streaming body). max_redirects guards against loops.
    // range_start < 0 means no Range header. range_end < 0 means an open-ended
    // range from range_start to EOF (`bytes=N-`). When range_end >= 0 an exact
    // bounded range is requested (`bytes=N-M`) — used by the segmented engine.
    public func request(method : string_view, url_str : string_view, range_start : i64, range_end : i64, opts : HttpOptions) : Result<CdResponse, string> {
        unsafe {
        var current = string(url_str.data(), url_str.size())
        var redirects = 0
        // Authorization is scoped to the ORIGIN (RFC 9110): scheme + host +
        // port. A redirect that changes any of them (https->http downgrade,
        // another host, or the same host on a different port) must not
        // receive the credentials meant for the first origin.
        var origin_scheme = string()
        var origin_host = string()
        var origin_port : uint = 0u
        var have_origin = false
        var origin_opt = http::URL::parse(&string_view::make_view(&current))
        if(origin_opt is Option.Some) {
            var Some(ou) = origin_opt else unsafe { unreachable }
            origin_scheme = ou.scheme.copy()
            origin_host = ou.host.copy()
            origin_port = ou.port
            have_origin = true
        }
        while(redirects <= MAX_REDIRECTS) {
            var current_view = string_view::make_view(&current)
            var req_opts = opts.copy()
            if(have_origin) {
                var cur_opt = http::URL::parse(&current_view)
                if(cur_opt is Option.Some) {
                    var Some(cu) = cur_opt else unsafe { unreachable }
                    var same_origin = cd_host_equals(&cu.host, &origin_host) &&
                                      cu.port == origin_port &&
                                      cu.scheme.equals(&origin_scheme)
                    if(!same_origin) { req_opts.auth = string() }
                }
            }
            var res = cd_perform_once(method, current_view, range_start, range_end, &req_opts)
            if(res is Result.Err) {
                var Err(e) = res else unsafe { unreachable }
                // Wrap the library error with the URL for context.
                var msg = string::make_no_len("network error: ")
                msg.append_string(&e)
                msg.append_string(&string::make_no_len(" ("))
                msg.append_view(&current_view)
                msg.append(')')
                return Result.Err<CdResponse, string>(msg)
            }
            var Ok(rep) = res else unsafe { unreachable }

            var st = rep.status
            if(st == 301u || st == 302u || st == 303u || st == 307u || st == 308u) {
                var loc_opt = rep.headers.get("Location")
                if(loc_opt is Option.Some) {
                    var Some(loc) = loc_opt else unsafe { unreachable }
                    var next = cd_resolve_location(string_view::make_view(&current), loc)
                    rep.body.close_socket()
                    redirects = redirects + 1
                    if(redirects > MAX_REDIRECTS) {
                        var msg = string::make_no_len("too many redirects (>")
                        var r = string()
                        r.append_integer(MAX_REDIRECTS as bigint)
                        msg.append_string(&r)
                        msg.append_string(&string::make_no_len(")"))
                        return Result.Err<CdResponse, string>(msg)
                    }
                    current = next
                    continue
                }
                // Redirect without Location: treat as the final response.
            }
            return Result.Ok<CdResponse, string>(std::replace(&mut rep, CdResponse()))
        }
        var msg = string::make_no_len("too many redirects (>")
        var r = string()
        r.append_integer(MAX_REDIRECTS as bigint)
        msg.append_string(&r)
        msg.append_string(&string::make_no_len(")"))
        return Result.Err<CdResponse, string>(msg)
        }
    }

    // Probe a URL for downloadability without downloading the body:
    // issue GET with Range: bytes=0-0. 206 -> resume + total; 200 -> no
    // resume, total from Content-Length; 416 -> total from Content-Range.
    public func probe(url_str : string_view, filename_hint : string_view, opts : HttpOptions) : CdProbe {
        unsafe {
        var probe = CdProbe()
        if(filename_hint.size() > 0) {
            probe.filename = sanitize_filename(filename_hint)
        }

        // Retry probe up to 3 times on network errors (transient failures).
        var last_err = string()
        var attempt = 0
        while(attempt < 3) {
            var res = request("GET", url_str, 0, 0, opts.copy())
            if(res is Result.Ok) {
                last_err = string()
                var Ok(rep) = res else unsafe { unreachable }
                probe.status = rep.status

                if(rep.status == 206u) {
                    probe.ok = true
                    probe.supports_resume = true
                    // Content-Range: bytes <start>-<end>/<total>
                    var cr_opt = rep.headers.get("Content-Range")
                    if(cr_opt is Option.Some) {
                        var Some(cr) = cr_opt else unsafe { unreachable }
                        probe.total_bytes = parse_content_range_total_view(cr)
                    }
                } else if(rep.status == 200u) {
                    probe.ok = true
                    probe.supports_resume = false
                    var cl_opt = rep.headers.get("Content-Length")
                    if(cl_opt is Option.Some) {
                        var Some(cl) = cl_opt else unsafe { unreachable }
                        probe.total_bytes = parse_content_length_view(cl)
                    }
                } else if(rep.status == 416u) {
                    // Range not satisfiable — server usually gives total via Content-Range.
                    probe.ok = true
                    probe.supports_resume = false
                    var cr_opt = rep.headers.get("Content-Range")
                    if(cr_opt is Option.Some) {
                        var Some(cr) = cr_opt else unsafe { unreachable }
                        probe.total_bytes = parse_content_range_total_view(cr)
                    }
                } else {
                    probe.error = string::make_no_len("server returned HTTP ")
                    probe.error.append_uinteger(rep.status as ubigint)
                    if(rep.status == 403u) {
                        probe.error.append_string(&string::make_no_len(" (access denied)") )
                    } else if(rep.status == 404u) {
                        probe.error.append_string(&string::make_no_len(" (not found)"))
                    } else if(rep.status == 429u) {
                        probe.error.append_string(&string::make_no_len(" (rate limited — try again later)"))
                    } else if(rep.status >= 500u) {
                        probe.error.append_string(&string::make_no_len(" (server error)"))
                    }
                }

                // Filename from Content-Disposition, falling back to the URL path.
                var cd_opt = rep.headers.get("Content-Disposition")
                if(cd_opt is Option.Some) {
                    var Some(cd) = cd_opt else unsafe { unreachable }
                    var cd_s = string()
                    cd_s.append_view(&cd)
                    var nm_opt = parse_content_disposition_name(&cd_s)
                    if(nm_opt is Option.Some) {
                        var Some(nm) = nm_opt else unsafe { unreachable }
                        probe.filename = sanitize_filename(string_view::make_view(&nm))
                    }
                }
                if(probe.filename.empty()) {
                    probe.filename = suggested_filename(url_str)
                }

                // Abandon the connection — only headers were needed.
                rep.body.close_socket()
                return probe
            } else {
                var Err(e) = res else unsafe { unreachable }
                last_err = e.copy()
            }
            attempt = attempt + 1
            if(attempt < 3) {
                std::concurrent.sleep_ms(200u)
            }
        }
        probe.error = last_err.copy()
        return probe
        }
    }

    // Open a resumable download stream starting at `resume_from` bytes
    // (0 = beginning). The caller pulls from response.body.read().
    public func open_download(url_str : string_view, resume_from : i64, opts : HttpOptions) : Result<CdResponse, string> {
        unsafe {
        return request("GET", url_str, resume_from, -1, opts)
        }
    }

    // Open a bounded download stream covering exactly [start, end] (inclusive).
    // Used by the segmented engine so each segment only pulls its own bytes and
    // a server that streams the whole file cannot wedge the connection.
    public func open_download_range(url_str : string_view, start : i64, end : i64, opts : HttpOptions) : Result<CdResponse, string> {
        unsafe {
        return request("GET", url_str, start, end, opts)
        }
    }

} // end namespace cdm
