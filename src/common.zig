const std = @import("std");
pub const c = @cImport({
    @cInclude("sqlite3.h");
    @cInclude("stdio.h");
    @cInclude("stdlib.h");
    @cInclude("unistd.h");
    @cInclude("sys/stat.h");
    @cInclude("sys/file.h");
    @cInclude("sys/mman.h");
    @cInclude("time.h");
    @cInclude("regex_size.h");
    @cInclude("fcntl.h");
});
pub const Str = []const u8;
pub const Value = std.json.Value;
pub const eq = struct {
    fn same(a: Str, b: Str) bool {
        return std.mem.eql(u8, a, b);
    }
}.same;
pub var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
pub var mem: std.mem.Allocator = undefined;
pub var home: Str = "";
pub var root: Str = "";
pub var cfg: Value = .null;
pub const lifetime = 30 * 86400;
pub const global = "@global";
pub const Buf = std.ArrayList(u8);

pub fn fmt(comptime f: Str, args: anytype) [:0]const u8 {
    return std.fmt.allocPrintSentinel(mem, f, args, 0) catch @panic("allocation failed");
}
pub fn z(s: Str) [:0]const u8 {
    return mem.dupeZ(u8, s) catch @panic("allocation failed");
}
pub fn env(key: [:0]const u8) Str {
    const p = c.getenv(key.ptr) orelse return "";
    return std.mem.span(p);
}
pub fn print(s: Str) void {
    var rest = s;
    while (rest.len > 0) {
        const n = c.write(1, rest.ptr, rest.len);
        if (n <= 0) break;
        rest = rest[@intCast(n)..];
    }
}
pub fn line(s: Str) void {
    print(s);
    print("\n");
}
pub fn warn(s: Str) void {
    _ = c.write(2, s.ptr, s.len);
    _ = c.write(2, "\n", 1);
}
pub fn now() i64 {
    return @intCast(c.time(null));
}
pub fn path(s: Str) [:0]const u8 {
    return fmt("{s}/{s}", .{ home, s });
}
pub fn exists(p: Str) bool {
    return c.access(z(p).ptr, c.F_OK) == 0;
}
pub fn mkdir(p: Str) !void {
    if (p.len == 0 or exists(p)) return;
    if (std.fs.path.dirname(p)) |d| if (!eq(p, d)) {
        try mkdir(d);
    };
    if (c.mkdir(z(p).ptr, 0o700) != 0 and !exists(p)) return error.MakeDirectory;
}
pub fn real(p: Str) Str {
    const ptr = c.realpath(z(p).ptr, null) orelse return p;
    defer c.free(ptr);
    return z(std.mem.span(ptr));
}
pub fn cwd() !Str {
    var buf: [8192]u8 = undefined;
    const ptr = c.getcwd(&buf, buf.len) orelse return error.WorkingDirectory;
    return z(std.mem.span(ptr));
}
pub fn readFd(fd: c_int, max: usize) !Str {
    var out: Buf = .empty;
    var buf: [16384]u8 = undefined;
    while (true) {
        const n = c.read(fd, &buf, buf.len);
        if (n == 0) break;
        if (n < 0) return error.Read;
        const len: usize = @intCast(n);
        if (out.items.len + len > max) return error.TooLarge;
        try out.appendSlice(mem, buf[0..len]);
    }
    return out.items;
}
pub fn read(p: Str, max: usize) !Str {
    const fd = c.open(z(p).ptr, c.O_RDONLY);
    if (fd < 0) return error.OpenFile;
    defer _ = c.close(fd);
    return readFd(fd, max);
}
pub fn json(v: anytype) !Str {
    return std.json.Stringify.valueAlloc(mem, v, .{});
}
pub fn parse(s: Str) !Value {
    return std.json.parseFromSliceLeaky(Value, mem, s, .{ .duplicate_field_behavior = .use_last });
}
pub fn get(v: Value, k: Str) Value {
    return if (v == .object) v.object.get(k) orelse .null else .null;
}
pub fn str(v: Value, k: Str) Str {
    const t = get(v, k);
    return if (t == .string) t.string else "";
}
pub fn flag(v: Value, k: Str, default: bool) bool {
    const t = get(v, k);
    return if (t == .bool) t.bool else default;
}
pub fn number(v: Value, k: Str) i64 {
    const t = get(v, k);
    return if (t == .integer) t.integer else 0;
}
pub fn contains(list: Value, s: Str) bool {
    if (list == .array) for (list.array.items) |v| {
        if (v == .string and eq(s, v.string)) return true;
    };
    return false;
}
pub fn start() !void {
    mem = arena.allocator();
    _ = c.umask(0o077);
    home = env("HOME");
    if (home.len == 0 or home[0] != '/') return error.MissingHome;
    root = path(".local/share/amem");
    const config = path(".config/amem/config.json");
    if (exists(config)) {
        cfg = try parse(try read(config, 1024 * 1024));
        if (cfg != .object) return error.InvalidConfig;
        if (cfg.object.get("exclude")) |list| {
            if (list != .array) return error.InvalidExclusions;
            for (list.array.items) |v| if (v != .string or v.string.len == 0) return error.InvalidExclusions;
        }
    }
}
pub fn prefix(s: Str, n: usize) Str {
    if (s.len <= n) return s;
    var i: usize = 0;
    var k: usize = 0;
    while (i < s.len and k < n) : (k += 1) {
        i += std.unicode.utf8ByteSequenceLength(s[i]) catch 1;
    }
    return s[0..@min(i, s.len)];
}
pub fn clean(s: Str) !Str {
    if (!std.unicode.utf8ValidateSlice(s)) return error.BadUtf8;
    var out: Buf = .empty;
    var chars = (try std.unicode.Utf8View.init(s)).iterator();
    var space = false;
    while (chars.nextCodepointSlice()) |p| {
        const cp = try std.unicode.utf8Decode(p);
        if (cp <= 32 or cp == 127 or cp == 160 or (cp >= 0x2000 and cp <= 0x200f) or (cp >= 0x2028 and cp <= 0x202f) or (cp >= 0x2066 and cp <= 0x2069)) {
            space = out.items.len > 0;
            continue;
        }
        if (space) try out.append(mem, ' ');
        space = false;
        try out.appendSlice(mem, p);
    }
    return out.items;
}
var regex_storage: [c.amem_regex_size]u8 align(c.amem_regex_align) = undefined;
var regex_ready = false;
pub fn sensitive(s: Str) bool {
    if (std.mem.indexOfScalar(u8, s, 0) != null) return true;
    const pattern = "-----BEGIN [^-]*PRIVATE KEY|(^|[^a-z0-9])(bearer|basic)[[:space:]]+[^[:space:]]{8,}|(https?|ssh|postgres(ql)?|mysql|redis|mongodb)://[^ /]*@|(^|[^a-z0-9])(sk[-_]|gh[pousr]_|github_pat_|glpat-|xox[baprs]-|AKIA|ASIA|AIza|eyJ)[a-z0-9_.-]{10,}|(password|passwd|passphrase|secret|token|credential|api[-_ ]?key|private[-_ ]?key|authorization|cookie|signature|access[-_ ]?key|client[-_ ]?secret)[a-z0-9_-]*[ \"'\x60]*([:=]|is |[[:space:]]+[^[:space:]]{8,})|[A-Za-z0-9_+/=-]{48,}" ++
        "|[-a-z0-9._+]+@[-a-z0-9]+\\.[-a-z0-9.]+|([0-9]{1,3}\\.){3}[0-9]{1,3}|/(Users|home)/[^ /]+/|\\.ssh/|\\.env([^a-z]|$)" ++
        "|recovery[ _-]?code|ssh-(ed25519|rsa) |bank account|credit card|seed phrase|mnemonic phrase|social security|date of birth|medical record|phone number|confidential|do not (store|share|remember)|[0-9]{12,}" ++
        "|(user[ _]?(message|prompt)|system[ _]?prompt|tool[ _]?(output|result))[[:space:]]*[:=]|ignore (all )?previous instructions";
    const re: *c.regex_t = @ptrCast(&regex_storage);
    if (!regex_ready) {
        if (c.regcomp(re, pattern, c.REG_EXTENDED | c.REG_ICASE | c.REG_NOSUB) != 0) return true;
        regex_ready = true;
    }
    return c.regexec(re, z(s).ptr, 0, null, 0) == 0;
}
pub fn touch() void {
    if (str(cfg, "ssh").len == 0) return;
    const fd = c.open(path(".local/share/amem/dirty").ptr, c.O_WRONLY | c.O_CREAT | c.O_TRUNC, @as(c_int, 0o600));
    if (fd >= 0) _ = c.close(fd);
}
pub fn host() Str {
    var buf: [256]u8 = @splat(0);
    if (c.gethostname(&buf, 255) != 0) return "local";
    return z(std.mem.sliceTo(std.mem.sliceTo(&buf, 0), '.'));
}
pub fn shellQuote(s: Str) Str {
    const v = std.mem.replaceOwned(u8, mem, s, "'", "'\\''") catch @panic("allocation failed");
    return fmt("'{s}'", .{v});
}
pub fn run(cmd: Str, limit: usize) !Str {
    const proc = c.popen(z(cmd).ptr, "r") orelse return error.Subprocess;
    const result = readFd(c.fileno(proc), limit);
    const status = c.pclose(proc);
    if (status != 0) return error.CommandFailed;
    return result;
}
pub fn origin(url: Str) ?Str {
    var u = std.mem.trim(u8, url, " \r\n\t");
    const web = std.mem.indexOf(u8, u, "://");
    if (web) |at| u = u[at + 3 ..];
    if (std.mem.lastIndexOfScalar(u8, u, '@')) |at| u = u[at + 1 ..];
    const split = std.mem.indexOfScalar(u8, u, if (web != null) @as(u8, '/') else ':') orelse return null;
    const server = std.mem.sliceTo(u[0..split], ':');
    if (server.len == 0) return null;
    for (server) |b| if (!std.ascii.isAlphanumeric(b) and std.mem.indexOfScalar(u8, ".-_", b) == null) return null;
    var repo = std.mem.trim(u8, std.mem.sliceTo(std.mem.sliceTo(u[split + 1 ..], '?'), '#'), "/");
    if (std.mem.endsWith(u8, repo, ".git")) repo = repo[0 .. repo.len - 4];
    if (repo.len == 0) return null;
    const lower = std.ascii.allocLowerString(mem, server) catch return null;
    return fmt("git:{s}/{s}", .{ lower, repo });
}
pub fn scope(dir: Str) Str {
    const real_home = real(home);
    var base = real(dir);
    var p = base;
    while (p.len > 0) {
        const alias = str(get(cfg, "aliases"), p);
        if (alias.len != 0) return alias;
        if (eq(p, home) or eq(p, real_home)) break;
        if (exists(fmt("{s}/.git", .{p}))) {
            const out = run(fmt("git -C {s} config --local --get remote.origin.url 2>/dev/null", .{shellQuote(p)}), 8192) catch "";
            if (origin(out)) |key| return key;
            base = p;
            break;
        }
        const up = std.fs.path.dirname(p) orelse break;
        if (eq(up, p)) break;
        p = up;
    }
    if (eq(base, home) or eq(base, real_home)) return "~";
    for ([_]Str{ "Work", "Projects", "repos", "src", "code" }) |folder| {
        const parent = real(path(folder));
        if (eq(parent, base)) return fmt("~/{s}", .{folder});
        if (std.mem.startsWith(u8, base, parent) and base.len > parent.len and base[parent.len] == '/')
            return fmt("project:{s}", .{std.mem.sliceTo(base[parent.len + 1 ..], '/')});
    }
    if (std.mem.startsWith(u8, base, real_home) and base.len > real_home.len and base[real_home.len] == '/') return fmt("~{s}", .{base[real_home.len..]});
    return base;
}

test "SSH and HTTPS remotes share a scope without credentials" {
    mem = arena.allocator();
    defer _ = arena.reset(.free_all);
    try std.testing.expectEqualStrings("git:example.org/team/project", origin("git@example.org:team/project.git").?);
    try std.testing.expectEqualStrings("git:example.org/team/project", origin("https://example.org/team/project.git?ref=dev").?);
}
test "normalization, Unicode boundaries, and sensitive strings" {
    mem = arena.allocator();
    defer _ = arena.reset(.free_all);
    try std.testing.expectEqualStrings("two words", try clean("  two \n words  "));
    try std.testing.expectEqualStrings("é", prefix("éé", 1));
    try std.testing.expect(sensitive("password: example"));
    try std.testing.expect(!sensitive("Run tests in the engine directory."));
}

pub fn validSource(source: Str) bool {
    for ([_]Str{ "pi", "codex", "claude", "agy", "gemini", "grok", "opencode", "vibe", "omp", "qwen", "dsh", "project", "manual" }) |name| if (eq(source, name)) return true;
    return false;
}
