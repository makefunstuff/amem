const std = @import("std");
const u = @import("common.zig");
const db = @import("db.zig");
const sync = @import("sync.zig");
const hooks = @import("hooks.zig");
const vector = @import("vector.zig");
const search = @import("search.zig");
const jev = @import("jev.zig");
const Str = u.Str;
const eq = u.eq;
const usage =
    \\amem — shared project memory
    \\  scope | scopes | status | index | jev-check
    \\  context | hook SOURCE | sync | exchange
    \\  add [--global] [--from SOURCE] 'note'
    \\  forget [--global] ID
    \\  recent [--global] [-n COUNT]
    \\  search [--all | --global] [--keyword | --semantic] [-n COUNT] 'query'
    \\Use - for a note or query from stdin.
;
fn run(args: []const [*:0]const u8) !void {
    if (args.len == 0 or eq(std.mem.span(args[0]), "--help") or eq(std.mem.span(args[0]), "help")) return u.line(usage);
    try u.start();
    const cmd = std.mem.span(args[0]);
    if (eq(cmd, "hook") and args.len == 2) return hooks.run(std.mem.span(args[1]));
    if (eq(cmd, "jev-check") and args.len == 1) return jev.check();
    const add = eq(cmd, "add");
    const find = eq(cmd, "search");
    const recent = eq(cmd, "recent");
    const forget = eq(cmd, "forget");
    var shared = false;
    var all = false;
    var mode: search.Mode = .hybrid;
    var n: usize = 10;
    var source: Str = "manual";
    var arg: ?Str = null;
    var i: usize = 1;
    var options = true;
    while (i < args.len) : (i += 1) {
        const a = std.mem.span(args[i]);
        if (options and std.mem.startsWith(u8, a, "-") and a.len > 1) {
            if (eq(a, "--")) {
                options = false;
                continue;
            }
            if ((add or find or recent or forget) and eq(a, "--global") and !all) {
                shared = true;
                continue;
            }
            if (find and eq(a, "--all") and !shared) {
                all = true;
                continue;
            }
            if (find and eq(a, "--keyword") and mode == .hybrid) {
                mode = .keyword;
                continue;
            }
            if (find and eq(a, "--semantic") and mode == .hybrid) {
                mode = .semantic;
                continue;
            }
            if ((find or recent) and eq(a, "-n") and i + 1 < args.len) {
                i += 1;
                n = std.math.clamp(try std.fmt.parseInt(usize, std.mem.span(args[i]), 10), 1, 100);
                continue;
            }
            if (add and eq(a, "--from") and i + 1 < args.len) {
                i += 1;
                source = std.mem.span(args[i]);
                if (!u.validSource(source)) return error.UnknownSource;
                continue;
            }
            return error.BadOption;
        }
        if (arg != null) return error.ExpectedOneArgument;
        arg = a;
    }
    if ((add or find or forget) != (arg != null)) return error.BadArguments;
    const value: Str = if (arg) |val| if (eq(val, "-")) std.mem.trim(u8, try u.readFd(0, 1024 * 1024), " \t\r\n") else val else "";
    if (arg != null and std.mem.trim(u8, value, " \t\r\n").len == 0) return error.EmptyInput;
    const project = if (all) "" else if (shared) u.global else u.scope(try u.cwd());
    if (eq(cmd, "scope")) return u.line(project);
    try db.open();
    defer db.close();
    if (eq(cmd, "sync")) return sync.sync();
    if (eq(cmd, "exchange")) return sync.exchange();
    if (eq(cmd, "context")) return u.line(try hooks.context(project, ""));
    if (eq(cmd, "scopes")) {
        const s = try db.query("SELECT scope,count(*) FROM notes WHERE kind!='deleted' GROUP BY scope ORDER BY 2 DESC", .{});
        defer s.close();
        while (try s.next()) u.line(u.fmt("{d} {s}", .{ s.int(1), s.bytes(0) }));
    } else if (eq(cmd, "status")) {
        u.line(u.fmt("Scope {s}", .{project}));
        try db.status();
        u.line(u.fmt("Jev handoffs {s}, search reranking {s}", .{ if (jev.enabled("classify")) "on" else "off", if (jev.enabled("rerank")) "on" else "off" }));
        u.line(if (vector.available()) "Model Potion 8M (256 dimensions)" else "Model unavailable (keyword search only)");
    } else if (eq(cmd, "index")) {
        if (!vector.available()) return error.ModelUnavailable;
        var count: usize = 0;
        while (true) {
            const k = try vector.index(db.batch);
            count += k;
            if (k < db.batch) break;
        }
        u.line(u.fmt("Indexed {d} new vectors", .{count}));
    } else if (add) {
        const id = try db.save(project, source, value, false);
        _ = try vector.index(10);
        u.line(id);
    } else if (forget) {
        try db.forget(project, value);
    } else if (find or recent) {
        const rows = if (find) try search.lookup(project, value, n, mode) else try db.recent(project, "", n);
        for (rows) |r| {
            if (all) u.print(u.fmt("{s} ", .{r.scope}));
            u.line(r.display(4000));
        }
    } else return error.UnknownCommand;
}
pub export fn main(argc: c_int, argv: [*][*:0]const u8) c_int {
    defer u.arena.deinit();
    run(argv[1..@intCast(argc)]) catch |err| {
        u.warn(u.fmt("amem: {s}", .{@errorName(err)}));
        return if (argc > 1 and eq(std.mem.span(argv[1]), "hook")) 0 else 1;
    };
    return 0;
}
