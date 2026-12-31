const std = @import("std");
const u = @import("common.zig");
const c = u.c;
const Str = u.Str;
const fmt = u.fmt;
pub var db: ?*c.sqlite3 = null;
pub const batch = 400;
pub const Note = struct {
    seq: i64 = 0,
    uid: Str,
    stamp: i64,
    scope: Str,
    source: Str,
    host: Str,
    kind: Str,
    body: Str,
    pub fn display(self: Note, limit: usize) Str {
        const title = if (u.eq(self.scope, u.global)) "global" else self.kind;
        var tm: c.struct_tm = undefined;
        var time: c.time_t = self.stamp;
        _ = c.localtime_r(&time, &tm);
        var date: [32]u8 = undefined;
        const n = c.strftime(&date, date.len, "%Y-%m-%d", &tm);
        const text = u.prefix(self.body, limit);
        return fmt("{s} {s} {s}@{s} {s} {s}{s}", .{ self.uid[0..10], date[0..n], self.source, self.host, title, text, if (text.len < self.body.len) @as(Str, "…") else "" });
    }
};
pub const fields = "n.seq,n.uid,n.stamp,n.scope,n.source,n.host,n.kind,n.body";
pub const live = " (n.kind='note' OR (n.kind='handoff' AND n.stamp>=?1)) AND (?2='' OR n.scope=?2 OR n.scope='@global') ";
pub const Statement = struct {
    p: ?*c.sqlite3_stmt,
    pub fn close(self: Statement) void {
        _ = c.sqlite3_finalize(self.p);
    }
    pub fn next(self: Statement) !bool {
        return switch (c.sqlite3_step(self.p)) {
            c.SQLITE_ROW => true,
            c.SQLITE_DONE => false,
            else => failure(),
        };
    }
    pub fn int(self: Statement, i: c_int) i64 {
        return c.sqlite3_column_int64(self.p, i);
    }
    pub fn bytes(self: Statement, i: c_int) Str {
        const ptr = c.sqlite3_column_text(self.p, i) orelse return "";
        return ptr[0..@intCast(c.sqlite3_column_bytes(self.p, i))];
    }
    pub fn text(self: Statement, i: c_int) Str {
        return u.z(self.bytes(i));
    }
    pub fn note(self: Statement) Note {
        return .{ .seq = self.int(0), .uid = self.text(1), .stamp = self.int(2), .scope = self.text(3), .source = self.text(4), .host = self.text(5), .kind = self.text(6), .body = self.text(7) };
    }
};
fn failure() error{Database} {
    if (db != null) u.warn(std.mem.span(c.sqlite3_errmsg(db)));
    return error.Database;
}
pub const Blob = struct { data: Str };
pub fn query(sql: Str, params: anytype) !Statement {
    var stmt = Statement{ .p = null };
    if (c.sqlite3_prepare_v2(db, sql.ptr, @intCast(sql.len), &stmt.p, null) != c.SQLITE_OK) return failure();
    errdefer stmt.close();
    inline for (params, 1..) |arg, i| {
        const rc = if (@TypeOf(arg) == Blob) c.sqlite3_bind_blob(stmt.p, i, arg.data.ptr, @intCast(arg.data.len), null) else switch (@typeInfo(@TypeOf(arg))) {
            .int, .comptime_int => c.sqlite3_bind_int64(stmt.p, i, @intCast(arg)),
            else => blk: {
                const val: Str = arg;
                break :blk c.sqlite3_bind_text(stmt.p, i, if (val.len == 0) "".ptr else val.ptr, @intCast(val.len), null);
            },
        };
        if (rc != c.SQLITE_OK) return failure();
    }
    return stmt;
}
pub fn exec(sql: Str, params: anytype) !void {
    const s = try query(sql, params);
    defer s.close();
    while (try s.next()) {}
}
pub fn multi(sql: [:0]const u8) !void {
    if (c.sqlite3_exec(db, sql.ptr, null, null, null) != c.SQLITE_OK) return failure();
}
pub fn rollback() void {
    multi("ROLLBACK") catch {};
}
pub fn scalar(sql: Str, params: anytype) !Str {
    const s = try query(sql, params);
    defer s.close();
    return if (try s.next()) s.text(0) else "";
}
pub fn state(key: Str) !Str {
    return scalar("SELECT v FROM state WHERE k=?", .{key});
}
pub fn set(key: Str, val: anytype) !void {
    try exec("INSERT OR REPLACE INTO state VALUES(?,?)", .{ key, val });
}
pub fn counter(key: Str) !i64 {
    return std.fmt.parseInt(i64, try state(key), 10) catch 0;
}
pub fn open() !void {
    try u.mkdir(u.root);
    if (c.sqlite3_open(u.path(".local/share/amem/notes.sqlite3").ptr, &db) != c.SQLITE_OK) return failure();
    _ = c.sqlite3_busy_timeout(db, 4000);
    try multi(
        \\PRAGMA journal_mode=WAL;
        \\CREATE TABLE IF NOT EXISTS notes(
        \\ seq INTEGER PRIMARY KEY AUTOINCREMENT, uid TEXT UNIQUE NOT NULL, stamp INTEGER NOT NULL,
        \\ scope TEXT NOT NULL, source TEXT NOT NULL, host TEXT NOT NULL, kind TEXT NOT NULL, body TEXT NOT NULL);
        \\CREATE INDEX IF NOT EXISTS recent ON notes(scope,kind,stamp DESC);
        \\CREATE VIRTUAL TABLE IF NOT EXISTS words USING fts5(body,content=notes,content_rowid=seq);
        \\CREATE TRIGGER IF NOT EXISTS ins AFTER INSERT ON notes BEGIN
        \\ INSERT INTO words(rowid,body) VALUES(new.seq,new.body);
        \\END;
        \\CREATE TRIGGER IF NOT EXISTS del AFTER DELETE ON notes BEGIN
        \\ INSERT INTO words(words,rowid,body) VALUES('delete',old.seq,old.body);
        \\END;
        \\CREATE TABLE IF NOT EXISTS potion8(seq INTEGER PRIMARY KEY,embedding BLOB NOT NULL);
        \\CREATE TRIGGER IF NOT EXISTS drop_vector AFTER DELETE ON notes BEGIN
        \\ DELETE FROM potion8 WHERE seq=old.seq;
        \\END;
        \\CREATE TABLE IF NOT EXISTS state(k TEXT PRIMARY KEY, v TEXT NOT NULL);
    );
    if ((try state("id")).len == 0) try multi("INSERT OR IGNORE INTO state VALUES('id',lower(hex(randomblob(16))))");
    if (try counter("cleanup") < u.now() - 86400) {
        try exec("DELETE FROM notes WHERE kind='handoff' AND stamp<?", .{u.now() - u.lifetime});
        try set("cleanup", u.now());
    }
}
pub fn close() void {
    _ = c.sqlite3_close(db);
    db = null;
}
pub fn addNote(r: Note) !void {
    try exec("INSERT INTO notes(uid,stamp,scope,source,host,kind,body) VALUES(?,?,?,?,?,?,?)", .{ r.uid, r.stamp, r.scope, r.source, r.host, r.kind, r.body });
}
pub fn erase(uid: Str) !void {
    try exec("DELETE FROM notes WHERE uid=?", .{uid});
    try exec("INSERT INTO notes(uid,stamp,scope,source,host,kind,body) VALUES(?,0,'','','','deleted','')", .{uid});
}
pub fn validId(s: Str) bool {
    for (s) |b| if (!std.ascii.isHex(b) or std.ascii.isUpper(b)) return false;
    return s.len >= 8 and s.len <= 32;
}
pub fn forget(scope: Str, id: Str) !void {
    if (!validId(id)) return error.BadId;
    try multi("BEGIN IMMEDIATE");
    errdefer rollback();
    const uid = try scalar("SELECT CASE WHEN count(*)=1 THEN min(uid) END FROM notes WHERE scope=? AND kind!='deleted' AND uid LIKE ?", .{ scope, fmt("{s}%", .{id}) });
    if (uid.len == 0) return error.NoUniqueMatchInScope;
    try erase(uid);
    try multi("COMMIT");
    u.touch();
}
pub fn save(scope: Str, source: Str, body: Str, handoff: bool) !Str {
    const kind: Str = if (handoff) "handoff" else "note";
    if (body.len > 1024 * 1024) return error.TooLarge;
    const normalized = try u.clean(body);
    if (u.sensitive(normalized)) return error.PossibleSecret;
    var text = normalized;
    if (handoff) {
        var it = std.mem.splitScalar(u8, body, '\n');
        while (it.next()) |raw| {
            const l = std.mem.trimStart(u8, raw, " \t");
            if (std.mem.startsWith(u8, l, "\x60\x60\x60") or std.mem.startsWith(u8, l, "~~~")) {
                text = try u.clean(body[0 .. @intFromPtr(raw.ptr) - @intFromPtr(body.ptr)]);
                break;
            }
        }
        if ((try std.unicode.utf8CountCodepoints(text)) < 35) return "";
        text = u.prefix(text, 800);
        // Decide before taking SQLite's write lock. Explicit saves never depend on inference.
        const jev = @import("jev.zig");
        if (jev.enabled("classify") and !u.contains(u.get(u.cfg, "exclude"), scope) and jev.eligible(normalized) and !jev.retain(text)) return "";
    }
    if (text.len == 0 or u.prefix(text, 4000).len != text.len) return error.BadNoteLength;
    try multi("BEGIN IMMEDIATE");
    errdefer rollback();
    var uid = try scalar("SELECT uid FROM notes WHERE scope=? AND kind=? AND body=? LIMIT 1", .{ scope, kind, text });
    if (uid.len == 0) {
        uid = try scalar("SELECT lower(hex(randomblob(16)))", .{});
        try addNote(.{ .uid = uid, .stamp = u.now(), .scope = scope, .source = source, .host = u.host(), .kind = kind, .body = text });
    }
    try multi("COMMIT");
    u.touch();
    return uid[0..10];
}
pub fn list(sql: Str, params: anytype) ![]Note {
    const s = try query(sql, params);
    defer s.close();
    var out: std.ArrayList(Note) = .empty;
    while (try s.next()) try out.append(u.mem, s.note());
    return out.items;
}
pub fn recent(scope: Str, kind: Str, n: usize) ![]Note {
    return list("SELECT " ++ fields ++ " FROM notes n WHERE " ++ live ++ " AND (?3='' OR kind=?3) ORDER BY stamp DESC,seq DESC LIMIT ?4", .{ u.now() - u.lifetime, scope, kind, n });
}
pub fn status() !void {
    const s = try query("SELECT kind, count(*) FROM notes WHERE kind!='deleted' GROUP BY kind", .{});
    defer s.close();
    while (try s.next()) u.line(fmt("{s} {d}", .{ s.bytes(0), s.int(1) }));
    u.line(fmt("Vectors {s}", .{try scalar("SELECT count(*) FROM potion8", .{})}));
    const stamp = try scalar("SELECT datetime(v,'unixepoch','localtime') FROM state WHERE k='last_sync'", .{});
    u.line(fmt("Last exchange {s}", .{if (stamp.len == 0) "never" else stamp}));
}
