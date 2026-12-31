const std = @import("std");
const u = @import("common.zig");
const db = @import("db.zig");
const vector = @import("vector.zig");
const Str = u.Str;
pub const Mode = enum { hybrid, semantic, keyword };

pub fn terms(query: Str, prompt: bool) !Str {
    var out: u.Buf = .empty;
    var count: usize = 0;
    var i: usize = 0;
    while (i < query.len and count < 24) {
        const start = i;
        while (i < query.len and (query[i] >= 128 or std.ascii.isAlphanumeric(query[i]))) : (i += 1) {}
        const word = query[start..i];
        i += 1;
        if (word.len == 0 or (prompt and word.len < 4)) continue;
        if (prompt) {
            const skip = for ([_]Str{ "please", "this", "from", "what", "with", "that", "have", "want", "your" }) |s| {
                if (std.ascii.eqlIgnoreCase(word, s)) break true;
            } else false;
            if (skip) continue;
        }
        if (count > 0) try out.appendSlice(u.mem, if (prompt) " " else " OR ");
        if (!prompt) try out.append(u.mem, '"');
        try out.appendSlice(u.mem, word);
        if (!prompt) try out.append(u.mem, '"');
        count += 1;
    }
    return out.items;
}
fn keyword(scope: Str, q: Str, n: usize) ![]db.Note {
    const expr = try terms(q, false);
    if (expr.len == 0) return &.{};
    return db.list("SELECT " ++ db.fields ++ " FROM notes n JOIN words ON n.seq=words.rowid WHERE " ++ db.live ++ " AND words MATCH ?3 ORDER BY rank,n.stamp DESC,n.seq DESC LIMIT ?4", .{ u.now() - u.lifetime, scope, expr, n });
}
const Hit = struct {
    seq: i64,
    score: f64,
    stamp: i64,
    fn better(_: void, a: Hit, b: Hit) bool {
        if (a.score != b.score) return a.score > b.score;
        if (a.stamp != b.stamp) return a.stamp > b.stamp;
        return a.seq > b.seq;
    }
};
fn nearest(scope: Str, q: Str, n: usize) ![]Hit {
    _ = try vector.index(10);
    const v = vector.encode(q);
    for (v) |x| {
        if (x != 0) break;
    } else return &.{};
    const s = try db.query("SELECT n.seq,n.stamp,v.embedding FROM notes n JOIN potion8 v ON n.seq=v.seq WHERE " ++ db.live, .{ u.now() - u.lifetime, scope });
    defer s.close();
    var hits: std.ArrayList(Hit) = .empty;
    while (try s.next()) {
        if (u.c.sqlite3_column_bytes(s.p, 2) != @sizeOf(vector.Vec)) continue;
        const row: *align(1) const vector.Vec = @ptrCast(u.c.sqlite3_column_blob(s.p, 2) orelse continue);
        var score: f64 = 0;
        for (v, row) |a, b| score += @as(f64, a) * b;
        if (std.math.isFinite(score)) try hits.append(u.mem, .{ .seq = s.int(0), .stamp = s.int(1), .score = score });
    }
    std.mem.sort(Hit, hits.items, {}, Hit.better);
    return hits.items[0..@min(n, hits.items.len)];
}
pub fn lookup(scope: Str, query: Str, n: usize, mode: Mode) ![]db.Note {
    const jev = @import("jev.zig");
    const q = try u.clean(query);
    if (mode != .hybrid or !jev.enabled("rerank") or !jev.eligible(q)) return localLookup(scope, q, n, mode);
    const rows = try localLookup(scope, q, @max(n, jev.count), mode);
    jev.rerank(scope, q, rows);
    return rows[0..@min(rows.len, n)];
}
// Prompt-derived terms must stay local, including when hosted ranking is enabled.
pub fn localLookup(scope: Str, query: Str, n: usize, mode: Mode) ![]db.Note {
    const q = u.prefix(try u.clean(query), 4000);
    if (mode == .keyword or !vector.available()) {
        if (mode == .semantic) return error.ModelUnavailable;
        return keyword(scope, q, n);
    }
    const limit = @max(n * 2, 20);
    const best = try nearest(scope, q, limit);
    var hits: std.ArrayList(Hit) = .empty;
    if (mode == .semantic) {
        try hits.appendSlice(u.mem, best);
    } else {
        // Reciprocal rank fusion gives exact terms and related concepts a vote.
        for (try keyword(scope, q, limit), 8..) |note, i| try hits.append(u.mem, .{ .seq = note.seq, .stamp = note.stamp, .score = 1.0 / @as(f64, @floatFromInt(i)) });
        for (best, 8..) |hit, i| {
            if (hit.score < 0.24) continue;
            const score = (0.65 + hit.score) / @as(f64, @floatFromInt(i));
            for (hits.items) |*existing| {
                if (existing.seq == hit.seq) {
                    existing.score += score;
                    break;
                }
            } else try hits.append(u.mem, .{ .seq = hit.seq, .stamp = hit.stamp, .score = score });
        }
        std.mem.sort(Hit, hits.items, {}, Hit.better);
    }
    var out: std.ArrayList(db.Note) = .empty;
    for (hits.items[0..@min(n, hits.items.len)]) |hit| {
        const s = try db.query("SELECT " ++ db.fields ++ " FROM notes n WHERE n.seq=?", .{hit.seq});
        defer s.close();
        if (try s.next()) try out.append(u.mem, s.note());
    }
    return out.items;
}
