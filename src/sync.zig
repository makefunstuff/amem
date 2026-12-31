//! Two peers exchange incremental batches over a user-configured SSH login.
//! Each local insertion has its own sequence number. The stable UID crosses
//! machines, including when a deletion arrives before the original note.
const std = @import("std");
const u = @import("common.zig");
const c = u.c;
const db = @import("db.zig");
const vector = @import("vector.zig");
const Str = u.Str;
const Request = struct { peer: Str, received: i64, rows: []const db.Note };
const Reply = struct { peer: Str, count: usize, rows: []const db.Note };
const max_message = 32 * 1024 * 1024;

fn shareable(r: db.Note) bool {
    if (!db.validId(r.uid) or r.uid.len != 32) return false;
    if (u.eq(r.kind, "deleted")) return r.body.len == 0 and r.source.len == 0 and r.scope.len == 0 and r.host.len == 0;
    if (u.contains(u.get(u.cfg, "exclude"), r.scope) or !u.validSource(r.source)) return false;
    const auto = u.eq(r.kind, "handoff");
    if (auto and r.stamp < u.now() - u.lifetime) return false;
    if (!auto and !u.eq(r.kind, "note")) return false;
    const chars = std.unicode.utf8CountCodepoints(r.body) catch return false;
    if (chars == 0 or chars > 4000 or (auto and (chars < 35 or chars > 800))) return false;
    return !u.sensitive(r.body) and !u.sensitive(r.scope) and !u.sensitive(r.host);
}
fn changes(since: i64) ![]const db.Note {
    // Apply the sender's filters before serialization. Scan past skipped
    // entries so that a full page of local-only notes cannot stall sync.
    const s = try db.query("SELECT " ++ db.fields ++ " FROM notes n WHERE seq>? ORDER BY seq", .{since});
    defer s.close();
    var out: std.ArrayList(db.Note) = .empty;
    while (out.items.len < db.batch and try s.next()) {
        const r = s.note();
        if (shareable(r)) try out.append(u.mem, r);
    }
    return out.items;
}
fn merge(rows: []const db.Note) !usize {
    if (rows.len > db.batch) return error.InvalidBatch;
    var count: usize = 0;
    var prev: i64 = 0;
    for (rows) |r| {
        if (!db.validId(r.uid) or r.uid.len != 32 or r.seq <= prev) return error.InvalidEntry;
        prev = r.seq;
        const old = try db.scalar("SELECT kind FROM notes WHERE uid=?", .{r.uid});
        if (u.eq(r.kind, "deleted")) {
            if (!u.eq(old, "deleted")) {
                try db.erase(r.uid);
                count += 1;
            }
        } else if (old.len == 0) {
            const auto = u.eq(r.kind, "handoff");
            if ((!auto and !u.eq(r.kind, "note")) or !u.validSource(r.source) or r.body.len == 0 or
                (try std.unicode.utf8CountCodepoints(r.body)) > 4000 or r.scope.len == 0 or r.scope.len > 8192 or r.host.len > 255 or
                r.stamp < 0 or r.stamp > 253402300799) return error.InvalidEntry;
            if (!shareable(r)) continue;
            try db.addNote(r);
            count += 1;
        }
    }
    return count;
}
pub fn exchange() !void {
    const req = try std.json.parseFromSliceLeaky(Request, u.mem, try u.readFd(0, max_message), .{});
    const id = try db.state("id");
    const since = if (u.eq(id, req.peer)) req.received else 0;
    try db.multi("BEGIN IMMEDIATE");
    errdefer db.rollback();
    const rows = try changes(since);
    const count = try merge(req.rows);
    try db.set("last_sync", u.now());
    try db.multi("COMMIT");
    if (count > 0) _ = try vector.index(count);
    u.line(try u.json(Reply{ .peer = id, .rows = rows, .count = count }));
}

fn request(target: Str, req: Request) !Reply {
    // Keep notebook contents out of the command line. The anonymous file
    // also avoids deadlocking if both sides send more than a pipe buffer.
    const tmp = c.tmpfile() orelse return error.TemporaryFile;
    defer _ = c.fclose(tmp);
    const fd = c.fileno(tmp);
    var bytes = try u.json(req);
    while (bytes.len != 0) {
        const n = c.write(fd, bytes.ptr, bytes.len);
        if (n <= 0) return error.Write;
        bytes = bytes[@intCast(n)..];
    }
    if (c.lseek(fd, 0, c.SEEK_SET) != 0) return error.Seek;
    const saved = c.dup(0);
    if (saved < 0) return error.Dup;
    defer _ = c.close(saved);
    if (c.dup2(fd, 0) < 0) return error.Dup;
    defer _ = c.dup2(saved, 0);
    const cmd = u.fmt("/usr/bin/ssh -T -oBatchMode=yes -oStrictHostKeyChecking=yes -oConnectTimeout=5 -oIdentitiesOnly=yes -oServerAliveInterval=10 -oServerAliveCountMax=4 {s} 'exec \"$HOME/.local/bin/amem\" exchange'", .{u.shellQuote(target)});
    const data = try u.run(cmd, max_message);
    const res = try std.json.parseFromSliceLeaky(Reply, u.mem, data, .{});
    if (res.peer.len != 32 or !db.validId(res.peer) or res.count > req.rows.len) return error.BadPeer;
    return res;
}
pub fn sync() !void {
    const target = u.str(u.cfg, "ssh");
    if (target.len == 0) return error.NoSshPeerConfigured;
    if (target[0] == '-') return error.InvalidTarget;
    for (target) |b| if (!std.ascii.isAlphanumeric(b) and std.mem.indexOfScalar(u8, ".@_-", b) == null) return error.InvalidTarget;
    const fd = c.open(u.path(".local/share/amem/sync.lock").ptr, c.O_WRONLY | c.O_CREAT, @as(c_int, 0o600));
    if (fd < 0) return error.Lock;
    defer _ = c.close(fd);
    if (c.flock(fd, c.LOCK_EX | c.LOCK_NB) != 0) return u.line("Sync already running.");
    var sent: usize = 0;
    var got: usize = 0;
    for (0..30) |_| {
        var scratch = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer scratch.deinit();
        const original = u.mem;
        u.mem = scratch.allocator();
        defer u.mem = original;
        const peer = try db.state("peer");
        const batch = try changes(try db.counter("sent"));
        const res = try request(target, .{ .peer = peer, .rows = batch, .received = try db.counter("received") });
        const changed = !u.eq(peer, res.peer);
        try db.multi("BEGIN IMMEDIATE");
        errdefer db.rollback();
        got += try merge(res.rows);
        sent += res.count;
        if (changed) {
            try db.set("peer", res.peer);
            try db.set("sent", 0);
            try db.set("received", 0);
        }
        if (res.rows.len > 0) try db.set("received", res.rows[res.rows.len - 1].seq);
        if (batch.len > 0 and (!changed or peer.len == 0)) try db.set("sent", batch[batch.len - 1].seq);
        try db.set("last_sync", u.now());
        try db.multi("COMMIT");
        if (changed and peer.len > 0) continue;
        if (@max(batch.len, res.rows.len) < db.batch) break;
    } else u.warn("Batch limit reached. Run sync again to continue.");
    if (got > 0) {
        while (try vector.index(db.batch) == db.batch) {}
    }
    u.line(u.fmt("Sent {d}, received {d} changes.", .{ sent, got }));
}
