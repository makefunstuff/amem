//! Optional local Potion embeddings. The two files are pinned in model.sh.
//! The table is mapped read-only. Only vectors go into SQLite.
const std = @import("std");
const u = @import("common.zig");
const c = u.c;
const db = @import("db.zig");
const Str = u.Str;
pub const Vec = [256]f32;
const header = "{\"embeddings\":{\"dtype\":\"F32\",\"shape\":[29528,256],\"data_offsets\":[0,30236672]}}  ";
const size = 8 + header.len + 29528 * @sizeOf(Vec);
var table: ?[*]align(1) const Vec = null;
var vocab: u.Value = .null;
var attempted = false;

fn load() !void {
    if (@import("builtin").cpu.arch.endian() != .little) return error.UnsupportedEndian;
    const fd = c.open(u.path(".local/share/amem/model/model.safetensors").ptr, c.O_RDONLY);
    if (fd < 0) return error.NoModel;
    defer _ = c.close(fd);
    if (c.lseek(fd, 0, c.SEEK_END) != size) return error.BadModel;
    const ptr = c.mmap(null, size, c.PROT_READ, c.MAP_PRIVATE, fd, 0);
    if (ptr == c.MAP_FAILED or ptr == null) return error.BadModel;
    errdefer _ = c.munmap(ptr, size);
    const bytes: [*]const u8 = @ptrCast(ptr.?);
    if (std.mem.readInt(u64, bytes[0..8], .little) != header.len or !u.eq(bytes[8 .. 8 + header.len], header)) return error.BadModel;
    const tok = try u.parse(try u.read(u.path(".local/share/amem/model/tokenizer.json"), 1024 * 1024));
    vocab = u.get(u.get(tok, "model"), "vocab");
    if (vocab != .object or vocab.object.count() != 29528) return error.BadTokenizer;
    table = @ptrCast(bytes + 8 + header.len);
}
pub fn available() bool {
    if (!attempted) {
        attempted = true;
        load() catch |err| {
            if (err != error.NoModel) u.warn("Cannot load embedding model. Check model.sh.");
        };
    }
    return table != null;
}
fn pieces(word: Str, sum: *[256]f64) void {
    if (word.len > 100) return;
    var ids: [100]usize = undefined;
    var count: usize = 0;
    var key: [102]u8 = undefined;
    key[0..2].* = "##".*;
    var start: usize = 0;
    while (start < word.len) {
        const off: usize = if (start == 0) 0 else 2;
        @memcpy(key[off..][0 .. word.len - start], word[start..]);
        var end = word.len;
        while (end > start) : (end -= 1) {
            if (vocab.object.get(key[0 .. off + end - start])) |val| {
                if (val != .integer or val.integer < 0 or val.integer >= 29528) return;
                ids[count] = @intCast(val.integer);
                count += 1;
                start = end;
                break;
            }
        } else return; // Discard the whole word if a piece is unknown.
    }
    for (ids[0..count]) |id| {
        const v = &table.?[id];
        for (sum, v) |*x, y| x.* += y;
    }
}
pub fn encode(text: Str) Vec {
    var sum: [256]f64 = @splat(0);
    var buf: [101]u8 = undefined;
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        const b = text[i];
        const len: usize = std.unicode.utf8ByteSequenceLength(b) catch 1;
        if (i + len > text.len) break;
        const p = text[i .. i + len];
        i += len;
        const cp = std.unicode.utf8Decode(p) catch continue;
        if (cp >= 0x300 and cp <= 0x36f) continue;
        if (std.ascii.isAlphanumeric(b) or (b >= 128 and !(cp >= 0x3400 and cp <= 0x9fff) and !(cp >= 0x2000 and cp <= 0x206f))) {
            if (n + len <= buf.len) {
                @memcpy(buf[n..][0..len], p);
                buf[n] = std.ascii.toLower(b);
            }
            n += len;
        } else {
            if (n > 0 and n <= 100) pieces(buf[0..n], &sum);
            n = 0;
            if (!std.ascii.isWhitespace(b)) pieces(p, &sum);
        }
    }
    if (n > 0 and n <= 100) pieces(buf[0..n], &sum);
    var sq: f64 = 0;
    for (sum) |v| sq += v * v;
    var out: Vec = @splat(0);
    if (sq > 0) {
        const norm = @sqrt(sq);
        for (&out, sum) |*x, v| x.* = @floatCast(v / norm);
    }
    return out;
}
pub fn index(limit: usize) !usize {
    if (!available()) return 0;
    const s = try db.query("SELECT n.seq,n.body FROM notes n LEFT JOIN potion8 v ON n.seq=v.seq WHERE v.seq IS NULL AND n.kind IN ('note','handoff') ORDER BY n.seq DESC LIMIT ?", .{limit});
    defer s.close();
    const Item = struct { seq: i64, vec: Vec };
    var batch: std.ArrayList(Item) = .empty;
    defer batch.deinit(std.heap.page_allocator);
    while (try s.next()) try batch.append(std.heap.page_allocator, .{ .seq = s.int(0), .vec = encode(s.bytes(1)) });
    if (batch.items.len == 0) return 0;
    try db.multi("BEGIN IMMEDIATE");
    errdefer db.rollback();
    for (batch.items) |*r| try db.exec("INSERT OR IGNORE INTO potion8(seq,embedding) SELECT seq,? FROM notes WHERE seq=?", .{ db.Blob{ .data = std.mem.asBytes(&r.vec) }, r.seq });
    try db.multi("COMMIT");
    return batch.items.len;
}
