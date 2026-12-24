// SPDX-License-Identifier: GPL-2.0-or-later
//! One-line descriptions of pages (the NAME section), for `-f` (whatis) and
//! `-k` (apropos), and a cache of them so that listing is quick.
//!
//! The index is a text file: a first line `dkman-whatis 3 FINGERPRINT`, then
//! one line `name TAB section TAB path TAB keys TAB description` per page. As
//! in man-db, a page is listed under its file's name; the names its NAME line
//! declares are further keys a search can find it by (not for a page that is
//! a link or a `.so` stub to another file: its text is the target's). The fingerprint changes when a manual directory is added to or
//! removed from, which is what makes the cache stale.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const paths = @import("paths.zig");
const page_mod = @import("page.zig");
const render = @import("render.zig");
const regex = @import("regex");
const glob = @import("glob.zig");
const console = @import("console.zig");

pub const Entry = struct {
    /// The name the page is listed under.
    name: []const u8,
    section: []const u8,
    path: []const u8,
    /// Every name a search can find the page by, separated by commas.
    keys: []const u8 = "",
    /// Empty when the page has no NAME section to read.
    description: []const u8,
};

/// Names and description of a NAME section's text.
pub const Parsed = struct {
    names: []const []const u8,
    description: []const u8,
};

const name_headings = [_][]const u8{ "NAME", "NOM", "NOMBRE", "NOME", "NAMN", "NAAM", "NAZWA", "NIMI", "NAVN", "NUME", "JMÉNO", "NÉV", "ИМЯ", "НАЗВАНИЕ", "名前", "名称", "名字", "이름", "NAME/NAMEN", "BEZEICHNUNG" };

fn isHeading(line: []const u8) bool {
    const t = std.mem.trim(u8, line, " \t\r");
    if (t.len == 0 or line[0] == ' ' or line[0] == '\t') return false;
    for (name_headings) |h| if (std.ascii.eqlIgnoreCase(t, h)) return true;
    return false;
}

fn hasSeparator(s: []const u8) bool {
    for (separators) |sep| if (std.mem.find(u8, s, sep) != null) return true;
    return false;
}

/// The text of the NAME section of rendered plain text: the lines after the
/// `NAME` heading (in a few languages; failing that, the heading after the
/// title line) up to the first blank line or the next heading. Wrapped lines
/// are joined with single spaces; a line with its own `names - description`
/// starts a new entry, separated from the one before by a newline. Null when
/// there is none.
pub fn nameSection(arena: Allocator, text: []const u8) Allocator.Error!?[]const u8 {
    var lines = std.mem.splitScalar(u8, text, '\n');
    var found = false;
    var unindented: usize = 0;
    const saved = lines;
    while (lines.next()) |raw| {
        if (isHeading(raw)) {
            found = true;
            break;
        }
    }
    if (!found) {
        // Heading in an unknown language: the second unindented line (the
        // first is the page title).
        lines = saved;
        while (lines.next()) |raw| {
            if (raw.len == 0 or raw[0] == ' ' or raw[0] == '\t') continue;
            unindented += 1;
            if (unindented == 2) {
                found = true;
                break;
            }
        }
    }
    if (!found) return null;
    var out: std.ArrayList(u8) = .empty;
    var started = false;
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0) {
            if (started) break;
            continue;
        }
        // The next heading: not indented, and shouting.
        if (started and raw[0] != ' ' and raw[0] != '\t' and std.ascii.isUpper(raw[0])) break;
        if (started) {
            const entry_start = if (std.mem.findScalarLast(u8, out.items, '\n')) |i| i + 1 else 0;
            const new_entry = hasSeparator(out.items[entry_start..]) and hasSeparator(line);
            try out.append(arena, if (new_entry) '\n' else ' ');
        }
        started = true;
        // A no-break space (roff's `\~`) is an ordinary space in a description.
        var rest = line;
        while (std.mem.find(u8, rest, "\u{a0}")) |at| {
            try out.appendSlice(arena, rest[0..at]);
            try out.append(arena, ' ');
            rest = rest[at + 2 ..];
        }
        try out.appendSlice(arena, rest);
    }
    if (out.items.len == 0) return null;
    return out.items;
}

/// Removes the Markdown that would clutter a one-line description: emphasis
/// markers, backticks, and links keep only their text.
fn plainText(arena: Allocator, text: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        const c = text[i];
        if (c == '*' or c == '`' or c == '\\') continue;
        if (c == '[') {
            // [text](url): keep the text.
            if (std.mem.findScalarPos(u8, text, i, ']')) |close| {
                if (close + 1 < text.len and text[close + 1] == '(') {
                    if (std.mem.findScalarPos(u8, text, close, ')')) |end| {
                        try out.appendSlice(arena, text[i + 1 .. close]);
                        i = end;
                        continue;
                    }
                }
            }
        }
        try out.append(arena, if (c == '\n' or c == '\r' or c == '\t') ' ' else c);
    }
    return std.mem.trim(u8, out.items, " ");
}

/// The first sentence of a paragraph, as one line.
fn firstSentence(arena: Allocator, paragraph: []const u8) Allocator.Error![]const u8 {
    const plain = try plainText(arena, paragraph);
    var end = plain.len;
    var from: usize = 0;
    while (std.mem.findPos(u8, plain, from, ". ")) |dot| {
        // Not an abbreviation such as `e.g. ` or `i.e. `.
        if (dot >= 2 and plain[dot - 2] == '.') {
            from = dot + 2;
            continue;
        }
        end = dot + 1;
        break;
    }
    return charPrefix(plain[0..end], 200);
}

/// A short description for a Markdown page without a NAME section (the
/// documentation sets from `--fetch-docs`): the paragraph under a SYNOPSIS
/// heading, else the `description:` of the front matter, else the page's
/// first paragraph.
pub fn docSummary(arena: Allocator, markdown: []const u8) Allocator.Error!?[]const u8 {
    var body = markdown;
    var front: ?[]const u8 = null;
    if (std.mem.startsWith(u8, markdown, "---")) {
        front = @import("docsets.zig").frontMatterValue(markdown, "description");
        // Skip the front matter block.
        var pos: usize = 0;
        var fences: usize = 0;
        while (pos < markdown.len) {
            const end = std.mem.findScalarPos(u8, markdown, pos, '\n') orelse markdown.len;
            const line = std.mem.trim(u8, markdown[pos..end], " \t\r");
            pos = end + 1;
            if (std.mem.eql(u8, line, "---") or std.mem.eql(u8, line, "...")) {
                fences += 1;
                if (fences == 2) break;
            }
        }
        body = if (pos <= markdown.len) markdown[pos..] else "";
    }
    // Paragraphs: the text between blank lines, headings starting new ones.
    var after_synopsis = false;
    var first: ?[]const u8 = null;
    var para: std.ArrayList(u8) = .empty;
    var in_code = false;
    var lines = std.mem.splitScalar(u8, body, '\n');
    while (true) {
        const raw = lines.next();
        const line = if (raw) |r| std.mem.trim(u8, r, " \t\r") else "";
        if (raw != null and std.mem.startsWith(u8, line, "```")) {
            in_code = !in_code;
            continue;
        }
        const ends = raw == null or (!in_code and (line.len == 0 or line[0] == '#'));
        if (ends and para.items.len > 0) {
            if (after_synopsis) return try firstSentence(arena, para.items);
            if (first == null) first = try arena.dupe(u8, para.items);
            para.clearRetainingCapacity();
        }
        if (raw == null) break;
        if (in_code or line.len == 0) continue;
        if (line[0] == '#') {
            var h = std.mem.trimStart(u8, line, "# ");
            h = std.mem.trimEnd(u8, h, " #");
            after_synopsis = std.ascii.eqlIgnoreCase(h, "SYNOPSIS");
            continue;
        }
        // Not prose: tables, HTML, images, quotes, notes, lists.
        if (line[0] == '|' or line[0] == '<' or line[0] == '!' or line[0] == '>' or line[0] == '-' or line[0] == '*' or line[0] == '[' and std.mem.startsWith(u8, line, "[!")) continue;
        if (para.items.len > 0) try para.append(arena, ' ');
        try para.appendSlice(arena, line);
    }
    if (front) |f| return try firstSentence(arena, f);
    if (first) |f| return try firstSentence(arena, f);
    return null;
}

/// Roff source up to (not including) the second section heading: the
/// preamble and the first section, which is the NAME section. Rendering only
/// that is much faster than rendering a whole page. Other text is returned
/// unchanged.
pub fn head(bytes: []const u8, fmt: @import("format.zig").Format) []const u8 {
    const macro = switch (fmt) {
        .man => ".SH",
        .mdoc => ".Sh",
        else => return bytes,
    };
    var seen: usize = 0;
    var pos: usize = 0;
    while (pos < bytes.len) {
        const end = std.mem.findScalarPos(u8, bytes, pos, '\n') orelse bytes.len;
        const line = bytes[pos..end];
        if (std.mem.startsWith(u8, line, macro) and (line.len == macro.len or line[macro.len] == ' ' or line[macro.len] == '\t')) {
            seen += 1;
            if (seen == 2) return bytes[0..pos];
        }
        pos = end + 1;
    }
    return bytes;
}

const separators = [_][]const u8{ " - ", " \u{2014} ", " \u{2013} ", " \\- ", " -- " };

/// Splits `ls, dir - list directory contents` into the names and the text
/// after the dash.
pub fn splitNameLine(arena: Allocator, line: []const u8) Allocator.Error!Parsed {
    var cut: ?usize = null;
    var cut_len: usize = 0;
    for (separators) |sep| {
        if (std.mem.find(u8, line, sep)) |i| {
            if (cut == null or i < cut.?) {
                cut = i;
                cut_len = sep.len;
            }
        }
    }
    // No dash: not a "names - description" line; there is nothing to learn.
    if (cut == null) return .{ .names = &.{}, .description = "" };
    const left = line[0..cut.?];
    const desc = if (cut) |i| std.mem.trim(u8, line[i + cut_len ..], " \t") else "";
    var names: std.ArrayList([]const u8) = .empty;
    var it = std.mem.splitScalar(u8, left, ',');
    while (it.next()) |n| {
        const t = std.mem.trim(u8, n, " \t");
        if (t.len > 0) try names.append(arena, t);
    }
    return .{ .names = names.items, .description = desc };
}

fn fingerprint(io: Io, dirs: []const []const u8, loose: ?Loose) u64 {
    var h = std.hash.Wyhash.init(0x646b6d616e);
    for (dirs) |d| {
        h.update(d);
        var base = Io.Dir.cwd().openDir(io, d, .{ .iterate = true }) catch continue;
        defer base.close(io);
        if (base.stat(io)) |st| h.update(std.mem.asBytes(&st.mtime.nanoseconds)) else |_| {}
        var it = base.iterate();
        while (it.next(io) catch null) |e| {
            if (!std.mem.startsWith(u8, e.name, "man")) continue;
            h.update(e.name);
            if (base.statFile(io, e.name, .{})) |st| h.update(std.mem.asBytes(&st.mtime.nanoseconds)) else |_| {}
        }
    }
    // The user's folder: a file added in it or in one of its folders changes
    // the times seen here. Deeper changes need `--update-index` (walking the
    // whole tree at every search would be slow on a USB drive).
    if (loose) |l| {
        h.update(l.root);
        for (l.skip) |s| h.update(s);
        var base = Io.Dir.cwd().openDir(io, l.root, .{ .iterate = true }) catch return h.final();
        defer base.close(io);
        if (base.stat(io)) |st| h.update(std.mem.asBytes(&st.mtime.nanoseconds)) else |_| {}
        var it = base.iterate();
        while (it.next(io) catch null) |e| {
            if (e.kind != .directory or e.name[0] == '.') continue;
            h.update(e.name);
            if (base.statFile(io, e.name, .{})) |st| h.update(std.mem.asBytes(&st.mtime.nanoseconds)) else |_| {}
        }
    }
    return h.final();
}

/// The user's own documentation folder, read for loose pages
/// (`paths.scanLoose`): its root and the folders below it to leave out.
pub const Loose = struct {
    root: []const u8,
    skip: []const []const u8 = &.{},
};

/// `keys` with the folders of `rel` (a loose page's path below the user's
/// folder) added, so that `-k ripgrep` finds `ripgrep/GUIDE.md`.
fn withFolderKeys(arena: Allocator, keys: []const u8, rel: []const u8) Allocator.Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(arena, keys);
    const parent = std.fs.path.dirname(rel) orelse return out.items;
    var parts = std.mem.tokenizeAny(u8, parent, "/\\");
    while (parts.next()) |part| {
        try out.append(arena, ',');
        for (part) |c| try out.append(arena, if (c == ',' or c == '\t' or c == '\n' or c == '\r') ' ' else c);
    }
    return out.items;
}

/// A NAME section can hold several `names - description` entries, one per
/// line (`dot - ...`, `neato - ...`). Returns the entry that declares
/// `file_name`, else the first one; `all_names` gets every name declared.
fn pickEntry(arena: Allocator, lines: []const u8, file_name: []const u8, all_names: *std.ArrayList([]const u8)) Allocator.Error!Parsed {
    var chosen: ?Parsed = null;
    var first: ?Parsed = null;
    var it = std.mem.splitScalar(u8, lines, '\n');
    while (it.next()) |line| {
        const p = try splitNameLine(arena, line);
        try all_names.appendSlice(arena, p.names);
        if (first == null) first = p;
        if (chosen == null) for (p.names) |n| if (std.mem.eql(u8, n, file_name)) {
            chosen = p;
        };
    }
    return chosen orelse first orelse .{ .names = &.{}, .description = "" };
}

/// Reads every page and gathers the names and descriptions. Slow (it renders
/// every page): prefer `load`, which caches. A downloaded documentation set
/// keeps its own entries (`set_index_name`), so it is read once, not at every
/// rebuild. `gpa` owns the result's text.
pub fn build(gpa: Allocator, arena: Allocator, io: Io, dirs: []const []const u8, loose: ?Loose) Allocator.Error![]Entry {
    var progress: Progress = .{ .io = io, .tty = console.stderr().isTty(io) catch false };
    var out: std.ArrayList(Entry) = .empty;
    for (dirs) |dir| {
        if (isDocSet(io, dir)) {
            try out.appendSlice(arena, try setEntries(gpa, arena, io, dirs, dir, &progress));
            continue;
        }
        const pages = try paths.scan(arena, io, &.{dir}, null, null, false);
        progress.start(std.fs.path.basename(dir), pages.len);
        for (pages) |pg| {
            try out.append(arena, try describe(gpa, arena, io, dirs, pg));
            progress.step();
        }
        progress.finish();
    }
    if (loose) |l| {
        const pages = try paths.scanLoose(arena, io, l.root, l.skip);
        progress.start(std.fs.path.basename(l.root), pages.len);
        for (pages) |pg| {
            var e = try describe(gpa, arena, io, dirs, pg);
            e.keys = try withFolderKeys(arena, e.keys, relativeTo(l.root, pg.path));
            try out.append(arena, e);
            progress.step();
        }
        progress.finish();
    }
    std.mem.sort(Entry, out.items, {}, entryLess);
    return out.items;
}

/// The index entry of one page. `dirs` resolve `.so` redirects.
fn describe(gpa: Allocator, arena: Allocator, io: Io, dirs: []const []const u8, pg: paths.Page) Allocator.Error!Entry {
    var scratch_state = std.heap.ArenaAllocator.init(gpa);
    defer scratch_state.deinit();
    const scratch = scratch_state.allocator();
    var parsed: Parsed = .{ .names = &.{}, .description = "" };
    var all_names: std.ArrayList([]const u8) = .empty;
    // A page that is a link or a `.so` stub to another file is listed under
    // its own name only; its text is the target's.
    var is_alias = !std.mem.eql(u8, try paths.followLinks(scratch, io, pg.path), pg.path);
    if (page_mod.load(gpa, scratch, io, dirs, pg.path)) |loaded| {
        defer loaded.deinit(gpa);
        if (!std.mem.eql(u8, loaded.path, pg.path)) is_alias = true;
        // Only roff and Markdown have a NAME section to read.
        if (loaded.format != .plain) {
            if (render.render(gpa, loaded.format, head(loaded.bytes, loaded.format), .{ .width = 0 })) |text| {
                defer gpa.free(text);
                if (try nameSection(scratch, text)) |lines| {
                    parsed = try pickEntry(scratch, lines, pg.name, &all_names);
                }
            } else |_| {}
        }
        // Documentation sets have no NAME section: summarize the text.
        if (parsed.description.len == 0 and loaded.format == .markdown) {
            if (try docSummary(scratch, loaded.bytes)) |d| parsed.description = d;
        }
    } else |_| {}
    // Listed under the file's name, as in man-db; the names the NAME line
    // declares are further keys to find it by.
    var keys: std.ArrayList(u8) = .empty;
    try keys.appendSlice(arena, pg.name);
    if (!is_alias) for (all_names.items) |n| {
        if (std.mem.eql(u8, n, pg.name)) continue;
        try keys.append(arena, ',');
        try keys.appendSlice(arena, n);
    };
    return .{
        .name = try arena.dupe(u8, pg.name),
        .section = pg.section,
        .path = pg.path,
        .keys = keys.items,
        // A tab or newline would break the index's lines.
        .description = try oneLine(arena, parsed.description),
    };
}

/// `s` with tabs and line breaks turned into spaces, in `arena`.
fn oneLine(arena: Allocator, s: []const u8) Allocator.Error![]const u8 {
    const out = try arena.dupe(u8, s);
    for (out) |*c| {
        if (c.* == '\t' or c.* == '\n' or c.* == '\r') c.* = ' ';
    }
    return out;
}

/// Reports a long index build on standard error, so that reading a hundred
/// thousand pages from a slow USB drive does not look like a hang: a line
/// naming the directory, and on a terminal a running count.
const Progress = struct {
    io: Io,
    tty: bool,
    label: []const u8 = "",
    total: usize = 0,
    done: usize = 0,
    shown: bool = false,

    /// Directories smaller than this are quick; they are not reported.
    const threshold = 1000;

    fn start(p: *Progress, label: []const u8, total: usize) void {
        p.* = .{ .io = p.io, .tty = p.tty, .label = label, .total = total, .shown = total >= threshold };
        if (p.shown and !p.tty) p.say("dkman: indexing {s} ({d} pages)...\n", .{ label, total });
    }

    fn step(p: *Progress) void {
        p.done += 1;
        if (p.shown and p.tty and (p.done % 100 == 0 or p.done == p.total))
            p.say("\rdkman: indexing {s}: {d}/{d} pages", .{ p.label, p.done, p.total });
    }

    fn finish(p: *Progress) void {
        if (p.shown and p.tty) p.say("\n", .{});
        p.shown = false;
    }

    fn say(p: *Progress, comptime fmt: []const u8, args: anytype) void {
        var buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, fmt, args) catch return;
        console.stderr().writeStreamingAll(p.io, msg) catch {};
    }
};

/// A documentation set's own index, kept in the set's directory (see `build`).
pub const set_index_name = "dkman-index";
/// Changes when what is recorded for a page changes, so old files are rebuilt.
const set_index_version = "1";

/// A directory installed by `--fetch-docs` (it has a manifest).
fn isDocSet(io: Io, dir: []const u8) bool {
    var d = Io.Dir.cwd().openDir(io, dir, .{}) catch return false;
    defer d.close(io);
    _ = d.statFile(io, @import("docsets.zig").manifest_name, .{}) catch return false;
    return true;
}

/// The entries of the documentation set in `dir`: from its own index when
/// that is current, otherwise read from the pages and saved there (best
/// effort: the directory may be read-only). A set never changes once
/// installed (a new download replaces the whole directory, index included),
/// so the file is current when its format version is.
fn setEntries(gpa: Allocator, arena: Allocator, io: Io, dirs: []const []const u8, dir: []const u8, progress: *Progress) Allocator.Error![]const Entry {
    const file = try std.fs.path.join(arena, &.{ dir, set_index_name });
    if (Io.Dir.cwd().readFileAlloc(io, file, arena, .limited(256 * 1024 * 1024))) |text| {
        if (try parseSetIndex(arena, text, dir)) |entries| return entries;
    } else |_| {}

    const pages = try paths.scan(arena, io, &.{dir}, null, null, false);
    var out: std.ArrayList(Entry) = try .initCapacity(arena, pages.len);
    progress.start(std.fs.path.basename(dir), pages.len);
    for (pages) |pg| {
        out.appendAssumeCapacity(try describe(gpa, arena, io, dirs, pg));
        progress.step();
    }
    progress.finish();

    const data = try serializeSet(arena, out.items, dir);
    const tmp = try std.fmt.allocPrint(arena, "{s}.tmp", .{file});
    if (Io.Dir.cwd().writeFile(io, .{ .sub_path = tmp, .data = data })) {
        Io.Dir.rename(Io.Dir.cwd(), tmp, Io.Dir.cwd(), file, io) catch {
            Io.Dir.cwd().deleteFile(io, tmp) catch {};
        };
    } else |_| {}
    return out.items;
}

/// A set's index: `dkman-setindex VERSION`, then one line per page as in the
/// main index, the path relative to the set's directory and written with `/`
/// (the set may be on a drive moved between systems or drive letters).
fn serializeSet(arena: Allocator, entries: []const Entry, dir: []const u8) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(arena, "dkman-setindex {s}\n", .{set_index_version});
    for (entries) |e| {
        const rel = try arena.dupe(u8, relativeTo(dir, e.path));
        for (rel) |*c| {
            if (c.* == '\\') c.* = '/';
        }
        try out.print(arena, "{s}\t{s}\t{s}\t{s}\t{s}\n", .{ e.name, e.section, rel, e.keys, e.description });
    }
    return out.items;
}

/// `path` below `dir` (as `paths.scan` joins them), else `path` itself.
fn relativeTo(dir: []const u8, path: []const u8) []const u8 {
    if (path.len > dir.len and std.mem.startsWith(u8, path, dir) and std.fs.path.isSep(path[dir.len])) return path[dir.len + 1 ..];
    return path;
}

/// Parses a set's index (slices borrowed from `text`, paths made full below
/// `dir`). Null when the header is not the current one.
fn parseSetIndex(arena: Allocator, text: []const u8, dir: []const u8) Allocator.Error!?[]const Entry {
    var lines = std.mem.splitScalar(u8, text, '\n');
    const first = std.mem.trimEnd(u8, lines.next() orelse return null, "\r");
    if (!std.mem.eql(u8, first, "dkman-setindex " ++ set_index_version)) return null;
    var out: std.ArrayList(Entry) = .empty;
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (line.len == 0) continue;
        var f = std.mem.splitScalar(u8, line, '\t');
        const name = f.next() orelse continue;
        const section = f.next() orelse continue;
        const rel = try arena.dupe(u8, f.next() orelse continue);
        const keys = f.next() orelse continue;
        for (rel) |*c| {
            if (c.* == '/') c.* = std.fs.path.sep;
        }
        try out.append(arena, .{
            .name = name,
            .section = section,
            .path = try std.fs.path.join(arena, &.{ dir, rel }),
            .keys = keys,
            .description = f.rest(),
        });
    }
    return out.items;
}

/// For a listing: keeps the first entry of each name and section (the entries
/// are sorted by name, section and path), as man-db's database has one record
/// for each. Pages that only differ in the path say the same thing.
pub fn oneEach(arena: Allocator, sorted: []const Entry) Allocator.Error![]Entry {
    var out: std.ArrayList(Entry) = .empty;
    for (sorted) |e| {
        if (out.items.len > 0) {
            const p = out.items[out.items.len - 1];
            if (std.mem.eql(u8, p.name, e.name) and std.mem.eql(u8, p.section, e.section)) continue;
        }
        try out.append(arena, e);
    }
    return out.items;
}

fn entryLess(_: void, a: Entry, b: Entry) bool {
    const c = std.mem.order(u8, a.name, b.name);
    if (c != .eq) return c == .lt;
    const s = std.mem.order(u8, a.section, b.section);
    if (s != .eq) return s == .lt;
    return std.mem.lessThan(u8, a.path, b.path);
}

fn serialize(arena: Allocator, entries: []const Entry, print: u64) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.print(arena, "dkman-whatis 4 {x}\n", .{print});
    for (entries) |e| {
        try out.print(arena, "{s}\t{s}\t{s}\t{s}\t{s}\n", .{ e.name, e.section, e.path, e.keys, e.description });
    }
    // The end mark says the file was written whole: a cut-off cache is rebuilt, not trusted.
    try out.print(arena, "end {d}\n", .{entries.len});
    return out.items;
}

/// Parses an index file's text. Slices are borrowed from `text`. Null when the
/// header is wrong or the fingerprint differs from `print`.
pub fn parseIndex(arena: Allocator, text: []const u8, print: u64) Allocator.Error!?[]Entry {
    var lines = std.mem.splitScalar(u8, text, '\n');
    const first = lines.next() orelse return null;
    var words = std.mem.splitScalar(u8, first, ' ');
    if (!std.mem.eql(u8, words.next() orelse "", "dkman-whatis")) return null;
    if (!std.mem.eql(u8, words.next() orelse "", "4")) return null;
    const got = std.fmt.parseInt(u64, words.next() orelse "", 16) catch return null;
    if (got != print) return null;
    var out: std.ArrayList(Entry) = .empty;
    var complete = false;
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        if (std.mem.startsWith(u8, line, "end ")) {
            const n = std.fmt.parseInt(usize, line[4..], 10) catch return null;
            if (n != out.items.len) return null;
            complete = true;
            break;
        }
        var f = std.mem.splitScalar(u8, line, '\t');
        const name = f.next() orelse continue;
        const section = f.next() orelse continue;
        const path = f.next() orelse continue;
        const keys = f.next() orelse continue;
        try out.append(arena, .{ .name = name, .section = section, .path = path, .keys = keys, .description = f.rest() });
    }
    if (!complete) return null;
    return out.items;
}

pub const Loaded = struct {
    entries: []Entry,
    /// The cache file the index was written to, when it had to be built.
    written_to: ?[]const u8 = null,
};

/// The index for `dirs`: read from the first of `cache_files` that is current
/// (a system-wide cache first, then the user's), otherwise built and written
/// to the first of them that can be written. `force` rebuilds. `notice` is
/// written to standard error before a slow build starts.
pub fn load(gpa: Allocator, arena: Allocator, io: Io, dirs: []const []const u8, loose: ?Loose, cache_files: []const []const u8, force: bool, notice: ?[]const u8) Allocator.Error!Loaded {
    const print = fingerprint(io, dirs, loose);
    if (!force) for (cache_files) |cf| {
        if (Io.Dir.cwd().readFileAlloc(io, cf, arena, .limited(256 * 1024 * 1024))) |text| {
            if (try parseIndex(arena, text, print)) |entries| return .{ .entries = entries };
        } else |_| {}
    };
    if (notice) |msg| console.stderr().writeStreamingAll(io, msg) catch {};
    const entries = try build(gpa, arena, io, dirs, loose);
    if (cache_files.len == 0) return .{ .entries = entries };
    // Taken again: writing a set's own index changed its directory's time.
    const data = try serialize(arena, entries, fingerprint(io, dirs, loose));
    for (cache_files) |cf| {
        if (std.fs.path.dirname(cf)) |d| Io.Dir.cwd().createDirPath(io, d) catch continue;
        // Written under another name first, so a reader never sees half a file.
        // The name is different for each run (the address varies), so two runs never write the same file.
        const tmp = try std.fmt.allocPrint(arena, "{s}.tmp{x}-{x}", .{ cf, print, @intFromPtr(data.ptr) });
        Io.Dir.cwd().writeFile(io, .{ .sub_path = tmp, .data = data }) catch continue;
        Io.Dir.rename(Io.Dir.cwd(), tmp, Io.Dir.cwd(), cf, io) catch {
            Io.Dir.cwd().deleteFile(io, tmp) catch {};
            continue;
        };
        return .{ .entries = entries, .written_to = cf };
    }
    return .{ .entries = entries };
}

/// Width of the `name (section)` column in a listing: man-db pads to 20.
const name_column = 20;

/// Number of characters (UTF-8 code points) in `s`.
fn charCount(s: []const u8) usize {
    var n: usize = 0;
    for (s) |c| {
        if (c & 0xc0 != 0x80) n += 1;
    }
    return n;
}

/// The longest prefix of `s` with at most `max` characters.
fn charPrefix(s: []const u8, max: usize) []const u8 {
    var n: usize = 0;
    for (s, 0..) |c, i| {
        if (c & 0xc0 != 0x80) {
            if (n == max) return s[0..i];
            n += 1;
        }
    }
    return s;
}

/// `name (section)      - description`, the way whatis(1) prints it. A line
/// longer than `width` characters ends in `...` unless `width` is 0.
pub fn formatEntry(gpa: Allocator, e: Entry, width: usize) Allocator.Error![]u8 {
    var line: std.ArrayList(u8) = .empty;
    errdefer line.deinit(gpa);
    try line.print(gpa, "{s} ({s})", .{ e.name, e.section });
    var cols = charCount(line.items);
    while (cols < name_column) : (cols += 1) try line.append(gpa, ' ');
    try line.appendSlice(gpa, " - ");
    try line.appendSlice(gpa, if (e.description.len > 0) e.description else "(unknown subject)");
    if (width > 3 and charCount(line.items) > width) {
        const kept = charPrefix(line.items, width - 3).len;
        line.shrinkRetainingCapacity(kept);
        try line.appendSlice(gpa, "...");
    }
    try line.append(gpa, '\n');
    return line.toOwnedSlice(gpa);
}

/// The listing for `-f`/`-k`: one line for each of `entries`. `width` is the
/// line length to cut at (0: never).
pub fn listing(gpa: Allocator, entries: []const Entry, width: usize) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    for (entries) |e| {
        const line = try formatEntry(gpa, e, width);
        defer gpa.free(line);
        try out.appendSlice(gpa, line);
    }
    return out.toOwnedSlice(gpa);
}

/// How a search word is compared.
pub const Mode = enum {
    /// The whole name (or, for descriptions, a whole word) is equal.
    exact,
    /// A regular expression (regex-zig, POSIX extended syntax) found anywhere. The command line
    /// rejects an invalid one (`validPattern`); `Matcher` itself searches for it literally.
    regex,
    /// A shell wildcard matching the whole name (or a whole word).
    wildcard,
};

/// Whether `word` is a valid POSIX extended expression that regex-zig can compile.
pub fn validPattern(arena: Allocator, word: []const u8) bool {
    _ = regex.Regex.compile(arena, word, .{ .dialect = .posix_ere, .ignore_case = true }, null) catch return false;
    return true;
}

/// The index when one that is current already exists, without building one: null otherwise.
pub fn loadCached(arena: Allocator, io: Io, dirs: []const []const u8, loose: ?Loose, cache_files: []const []const u8) Allocator.Error!?[]Entry {
    const print = fingerprint(io, dirs, loose);
    for (cache_files) |cf| {
        if (Io.Dir.cwd().readFileAlloc(io, cf, arena, .limited(256 * 1024 * 1024))) |text| {
            if (try parseIndex(arena, text, print)) |entries| return entries;
        } else |_| {}
    }
    return null;
}

/// One search word, prepared for matching against many entries. The compiled
/// expression lives in the arena given to `init`; there is nothing to free.
pub const Matcher = struct {
    word: []const u8,
    mode: Mode,
    searcher: ?regex.Searcher = null,
    /// For `exact` names: compare ignoring ASCII case.
    ignore_case: bool = true,

    /// A word that is not a valid expression (or too big for regex-zig's
    /// limits) is searched for literally.
    pub fn init(arena: Allocator, word: []const u8, mode: Mode, ignore_case: bool) Allocator.Error!Matcher {
        var m: Matcher = .{ .word = word, .mode = mode, .ignore_case = ignore_case };
        if (mode == .regex) {
            const re = try arena.create(regex.Regex);
            if (regex.Regex.compile(arena, word, .{ .dialect = .posix_ere, .ignore_case = true }, null)) |compiled| {
                re.* = compiled;
                // regex-zig may give up building its matcher; search literally then.
                m.searcher = re.searcher(arena) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => null,
                };
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            }
        }
        return m;
    }

    fn contains(m: *Matcher, text: []const u8) bool {
        if (m.searcher) |*s| {
            // A pattern that runs out of its step budget counts as no match.
            const found = s.find(text, 0) catch return false;
            return found != null;
        }
        return std.ascii.findIgnoreCase(text, m.word) != null;
    }

    /// Does the page name match?
    pub fn name(m: *Matcher, text: []const u8) bool {
        return switch (m.mode) {
            .exact => if (m.ignore_case) std.ascii.eqlIgnoreCase(text, m.word) else std.mem.eql(u8, text, m.word),
            .regex => m.contains(text),
            .wildcard => glob.glob(m.word, text),
        };
    }

    /// Does the page match by name: the one it is listed under, or any other
    /// name it declares?
    pub fn entryName(m: *Matcher, e: Entry) bool {
        if (m.name(e.name)) return true;
        var keys = std.mem.splitScalar(u8, e.keys, ',');
        while (keys.next()) |k| if (k.len > 0 and m.name(k)) return true;
        return false;
    }

    /// Does the description match?
    pub fn description(m: *Matcher, text: []const u8) bool {
        switch (m.mode) {
            .regex => return m.contains(text),
            .exact, .wildcard => {
                var words = std.mem.tokenizeAny(u8, text, " \t,.;:()\"'");
                while (words.next()) |w| {
                    const hit = if (m.mode == .exact) std.ascii.eqlIgnoreCase(w, m.word) else glob.glob(m.word, w);
                    if (hit) return true;
                }
                return false;
            },
        }
    }
};

/// The name of the page file an entry comes from (`printf` for `printf.3.gz`).
fn fileName(e: Entry) []const u8 {
    const parts = paths.splitFileName(std.fs.path.basename(e.path)) orelse return e.name;
    return parts.name;
}

/// Entries whose name matches `word` (whatis). When a page *file* is called
/// exactly `word`, in a section, it stands for the name there and the pages
/// that merely declare the name in their NAME line are left out (`dprintf`
/// is the link `dprintf.3`, not `printf.3` which also declares it).
pub fn lookup(arena: Allocator, entries: []const Entry, word: []const u8, mode: Mode, ignore_case: bool, sections: []const []const u8) Allocator.Error![]Entry {
    var m = try Matcher.init(arena, word, mode, ignore_case);
    var hits: std.ArrayList(Entry) = .empty;
    for (entries) |e| {
        if (!inSections(e, sections)) continue;
        if (m.entryName(e)) try hits.append(arena, e);
    }
    if (mode != .exact) return hits.items;
    var out: std.ArrayList(Entry) = .empty;
    for (hits.items) |e| {
        var file_wins = false;
        for (hits.items) |o| {
            if (std.mem.eql(u8, o.section, e.section) and m.name(fileName(o))) file_wins = true;
        }
        if (!file_wins or m.name(fileName(e))) try out.append(arena, e);
    }
    return out.items;
}

/// Entries whose name or description matches a word (apropos). With `all`,
/// every word must match; otherwise any one.
pub fn keywords(arena: Allocator, entries: []const Entry, words: []const []const u8, all: bool, mode: Mode, sections: []const []const u8) Allocator.Error![]Entry {
    const matchers = try arena.alloc(Matcher, words.len);
    for (words, matchers) |w, *m| m.* = try Matcher.init(arena, w, mode, true);
    var out: std.ArrayList(Entry) = .empty;
    for (entries) |e| {
        if (!inSections(e, sections)) continue;
        var hits: usize = 0;
        for (matchers) |*m| {
            if (m.entryName(e) or m.description(e.description)) hits += 1;
        }
        if (if (all) hits == words.len else hits > 0) try out.append(arena, e);
    }
    return out.items;
}

fn inSections(e: Entry, sections: []const []const u8) bool {
    if (sections.len == 0) return true;
    for (sections) |s| if (std.mem.startsWith(u8, e.section, s)) return true;
    return false;
}

test "nameSection reads the paragraph after the heading" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const text = "LS(1)\n\nNAME\n\n       ls - list directory\n       contents\n\nSYNOPSIS\n\n       ls\n";
    try std.testing.expectEqualStrings("ls - list directory contents", (try nameSection(a, text)).?);
    try std.testing.expect((try nameSection(a, "no heading here\n")) == null);
    // Without the blank line after the paragraph, the next heading ends it.
    try std.testing.expectEqualStrings("x - y", (try nameSection(a, "NAME\n  x - y\nSYNOPSIS\n  x\n")).?);
}

test "splitNameLine" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const p = try splitNameLine(a, "ls, dir, vdir - list directory contents");
    try std.testing.expectEqual(@as(usize, 3), p.names.len);
    try std.testing.expectEqualStrings("dir", p.names[1]);
    try std.testing.expectEqualStrings("list directory contents", p.description);
    const m = try splitNameLine(a, "a \u{2014} a thing");
    try std.testing.expectEqualStrings("a", m.names[0]);
    try std.testing.expectEqualStrings("a thing", m.description);
    const n = try splitNameLine(a, "lonely");
    try std.testing.expectEqualStrings("", n.description);
    try std.testing.expectEqual(@as(usize, 0), n.names.len);
}

test "index round trip and search" {
    const t = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const entries = [_]Entry{
        .{ .name = "ls", .section = "1", .path = "/m/man1/ls.1", .keys = "ls,dir", .description = "list directory contents" },
        .{ .name = "open", .section = "2", .path = "/m/man2/open.2", .keys = "open", .description = "open a file" },
    };
    const text = try serialize(a, &entries, 0xabc);
    try t.expect((try parseIndex(a, text, 0xabd)) == null);
    const back = (try parseIndex(a, text, 0xabc)).?;
    try t.expectEqual(@as(usize, 2), back.len);
    try t.expectEqualStrings("open a file", back[1].description);

    try t.expectEqual(@as(usize, 1), (try lookup(a, back, "ls", .exact, true, &.{})).len);
    // A page is found by any name it declares, and listed under its own.
    const by_alias = try lookup(a, back, "dir", .exact, true, &.{});
    try t.expectEqual(@as(usize, 1), by_alias.len);
    try t.expectEqualStrings("ls", by_alias[0].name);
    try t.expectEqual(@as(usize, 1), (try lookup(a, back, "LS", .exact, true, &.{})).len);
    try t.expectEqual(@as(usize, 0), (try lookup(a, back, "LS", .exact, false, &.{})).len);
    try t.expectEqual(@as(usize, 0), (try lookup(a, back, "ls", .exact, true, &.{"2"})).len);
    try t.expectEqual(@as(usize, 1), (try lookup(a, back, "o*", .wildcard, true, &.{})).len);
    try t.expectEqual(@as(usize, 1), (try lookup(a, back, "^l", .regex, true, &.{})).len);
    try t.expectEqual(@as(usize, 1), (try keywords(a, back, &.{ "FILE", "zzz" }, false, .regex, &.{})).len);
    try t.expectEqual(@as(usize, 0), (try keywords(a, back, &.{ "file", "zzz" }, true, .regex, &.{})).len);
    try t.expectEqual(@as(usize, 2), (try keywords(a, back, &.{"o"}, true, .regex, &.{})).len);
    // Regex, a bad regex taken literally, whole words, wildcards.
    try t.expectEqual(@as(usize, 1), (try keywords(a, back, &.{"^open|^zz"}, false, .regex, &.{})).len);
    try t.expectEqual(@as(usize, 0), (try keywords(a, back, &.{"(open"}, false, .regex, &.{})).len);
    try t.expectEqual(@as(usize, 1), (try keywords(a, back, &.{"director*"}, false, .wildcard, &.{})).len);
    try t.expectEqual(@as(usize, 0), (try keywords(a, back, &.{"direct"}, false, .exact, &.{})).len);
    try t.expectEqual(@as(usize, 1), (try keywords(a, back, &.{"directory"}, false, .exact, &.{})).len);
}

test "listing lines" {
    const t = std.testing;
    const e = [_]Entry{
        .{ .name = "ls", .section = "1", .path = "p", .description = "list" },
        .{ .name = "archive_entry_perms", .section = "3", .path = "q", .description = "functions for manipulating ownership and permissions" },
        .{ .name = "x", .section = "1", .path = "r", .description = "" },
    };
    // The name column is 20 wide (more for a long name), long lines end in "...".
    const out = try listing(t.allocator, &e, 60);
    defer t.allocator.free(out);
    try t.expectEqualStrings(
        "ls (1)               - list\n" ++
            "archive_entry_perms (3) - functions for manipulating owne...\n" ++
            "x (1)                - (unknown subject)\n",
        out,
    );
    const whole = try listing(t.allocator, e[1..2], 0);
    defer t.allocator.free(whole);
    try t.expect(std.mem.endsWith(u8, whole, "ownership and permissions\n"));
}

test "oneEach keeps the first of each name and section" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const e = [_]Entry{
        .{ .name = "ls", .section = "1", .path = "a", .description = "one" },
        .{ .name = "ls", .section = "1", .path = "b", .description = "two" },
        .{ .name = "ls", .section = "8", .path = "c", .description = "three" },
    };
    const out = try oneEach(arena_state.allocator(), &e);
    try std.testing.expectEqual(@as(usize, 2), out.len);
    try std.testing.expectEqualStrings("one", out[0].description);
}

test "head cuts after the first section" {
    const t = std.testing;
    const src = ".TH A 1\n.SH NAME\na \\- b\n.SH SYNOPSIS\na\n";
    try t.expectEqualStrings(".TH A 1\n.SH NAME\na \\- b\n", head(src, .man));
    try t.expectEqualStrings("x\n.Sh A\n", head("x\n.Sh A\n", .mdoc));
    try t.expectEqualStrings("# A\n# B\n", head("# A\n# B\n", .markdown));
}

test "nameSection in another language and through a roff head" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try std.testing.expectEqualStrings("a - b", (try nameSection(a, "A(1)\n\nBEZEICHNUNG\n\n       a - b\n")).?);
    try std.testing.expectEqualStrings("a - b", (try nameSection(a, "A(1)\n\nUNBEKANNT\n\n       a - b\n")).?);
    const text = try render.render(std.testing.allocator, .man, head(".TH A 1\n.SH NAME\na \\- b\n.SH X\nz\n", .man), .{ .width = 0 });
    defer std.testing.allocator.free(text);
    try std.testing.expectEqualStrings("a - b", (try nameSection(a, text)).?);
}

test "a page file called exactly the name wins over pages that declare it" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const e = [_]Entry{
        .{ .name = "dprintf", .section = "3", .path = "/m/man3/dprintf.3.gz", .keys = "dprintf", .description = "formatted output" },
        .{ .name = "printf", .section = "3", .path = "/m/man3/printf.3.gz", .keys = "printf,dprintf", .description = "formatted output" },
        .{ .name = "printf", .section = "1", .path = "/m/man1/printf.1.gz", .keys = "printf", .description = "format data" },
    };
    const d = try lookup(a, &e, "dprintf", .exact, true, &.{});
    try std.testing.expectEqual(@as(usize, 1), d.len);
    try std.testing.expectEqualStrings("/m/man3/dprintf.3.gz", d[0].path);
    try std.testing.expectEqual(@as(usize, 2), (try lookup(a, &e, "printf", .exact, true, &.{})).len);
    // No file of that name: the declaring page answers.
    const only = [_]Entry{e[1]};
    try std.testing.expectEqual(@as(usize, 1), (try lookup(a, &only, "dprintf", .exact, true, &.{})).len);
}

test "a NAME section with one entry per line" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const text = "X(1)\n\nNAME\n       dot - filter for drawing\n       directed graphs\n       neato - filter for drawing undirected graphs\n\nSYNOPSIS\n";
    const lines = (try nameSection(a, text)).?;
    try std.testing.expectEqualStrings("dot - filter for drawing directed graphs\nneato - filter for drawing undirected graphs", lines);
    var names: std.ArrayList([]const u8) = .empty;
    const neato = try pickEntry(a, lines, "neato", &names);
    try std.testing.expectEqualStrings("filter for drawing undirected graphs", neato.description);
    try std.testing.expectEqual(@as(usize, 2), names.items.len);
    var names2: std.ArrayList([]const u8) = .empty;
    const other = try pickEntry(a, lines, "gvpr", &names2);
    try std.testing.expectEqualStrings("filter for drawing directed graphs", other.description);
}

test "no-break spaces in NAME become spaces" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    try std.testing.expectEqualStrings("a - ISO/IEC 8859-9 set", (try nameSection(a, "NAME\n  a - ISO/IEC\u{a0}8859-9 set\n")).?);
}

test "docSummary prefers SYNOPSIS, then the front matter, then the first paragraph" {
    const t = std.testing;
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const cmdlet = "---\nmodule: x\n---\n# Get-Thing\n\n## SYNOPSIS\n\nGets the **things** in a [place](a.md). More text.\n\n## SYNTAX\n\n```\nGet-Thing\n```\n";
    try t.expectEqualStrings("Gets the things in a place.", (try docSummary(a, cmdlet)).?);
    const tool = "---\ntitle: PsExec\ndescription: Execute processes on remote systems.\n---\n\n# PsExec v2.44\n\n**By Mark**\n";
    try t.expectEqualStrings("Execute processes on remote systems.", (try docSummary(a, tool)).?);
    const plain = "# dir\n\nDisplays a list of a directory's files, e.g. text. It also shows sizes.\n\n## Syntax\n";
    try t.expectEqualStrings("Displays a list of a directory's files, e.g. text.", (try docSummary(a, plain)).?);
    try t.expect((try docSummary(a, "# only a title\n")) == null);
}

test "a documentation set keeps its own index and is not read again" {
    const t = std.testing;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "docs/cmd/mancmd");
    try tmp.dir.writeFile(io, .{ .sub_path = "docs/cmd/dkman-set", .data = "id=cmd\npages=1\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "docs/cmd/mancmd/robocopy.cmd.md", .data = "---\ndescription: Copies files\tquickly.\n---\n# robocopy\n\nCopies file data.\n" });
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const set = try std.fs.path.join(a, &.{ try tmp.dir.realPathFileAlloc(io, ".", a), "docs", "cmd" });

    const first = try build(t.allocator, a, io, &.{set}, null);
    try t.expectEqual(@as(usize, 1), first.len);
    try t.expectEqualStrings("robocopy", first[0].name);
    try t.expect(std.mem.findScalar(u8, first[0].description, '\t') == null);
    // The set's index was written; the page itself is no longer needed.
    _ = try tmp.dir.statFile(io, "docs/cmd/" ++ set_index_name, .{});
    try tmp.dir.deleteFile(io, "docs/cmd/mancmd/robocopy.cmd.md");
    const again = try build(t.allocator, a, io, &.{set}, null);
    try t.expectEqual(@as(usize, 1), again.len);
    try t.expectEqualStrings(first[0].path, again[0].path);
    try t.expectEqualStrings(first[0].description, again[0].description);
    try t.expectEqualStrings("cmd", again[0].section);
}

test "the index written after indexing a set is current on the next load" {
    const t = std.testing;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "docs/wsl/manwsl");
    try tmp.dir.writeFile(io, .{ .sub_path = "docs/wsl/dkman-set", .data = "id=wsl\npages=1\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "docs/wsl/manwsl/install.wsl.md", .data = "# Install\n\nInstall WSL.\n" });
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    const set = try std.fs.path.join(a, &.{ root, "docs", "wsl" });
    const cache = try std.fs.path.join(a, &.{ root, "cache", "whatis" });
    const first = try load(t.allocator, a, io, &.{set}, null, &.{cache}, false, null);
    try t.expect(first.written_to != null);
    const second = try load(t.allocator, a, io, &.{set}, null, &.{cache}, false, null);
    try t.expect(second.written_to == null);
    try t.expectEqual(@as(usize, 1), second.entries.len);
}

test "loose pages are indexed with their folders as keys" {
    const t = std.testing;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "docs/ripgrep");
    try tmp.dir.writeFile(io, .{ .sub_path = "docs/ripgrep/GUIDE.md", .data = "# Guide\n\nHow to search with rg.\n" });
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const root = try tmp.dir.realPathFileAlloc(io, "docs", a);
    const entries = try build(t.allocator, a, io, &.{}, .{ .root = root });
    try t.expectEqual(@as(usize, 1), entries.len);
    const hits = try keywords(a, entries, &.{"ripgrep"}, false, .regex, &.{});
    try t.expectEqual(@as(usize, 1), hits.len);
    try t.expectEqual(@as(usize, 1), (try lookup(a, entries, "GUIDE", .exact, true, &.{})).len);
}

test "an index cut short is not trusted" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    const entries = [_]Entry{
        .{ .name = "a", .section = "1", .path = "/p/a.1", .keys = "a", .description = "first" },
        .{ .name = "b", .section = "1", .path = "/p/b.1", .keys = "b", .description = "second" },
    };
    const text = try serialize(a, &entries, 0x1);
    try std.testing.expect((try parseIndex(a, text, 0x1)) != null);
    // The file as a crashed write would leave it: the last entry and the end mark are gone.
    const cut = std.mem.lastIndexOf(u8, text[0 .. text.len - 1], "\n").?;
    try std.testing.expect((try parseIndex(a, text[0 .. cut + 1], 0x1)) == null);
}

test "a pattern that is not an expression is recognised" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    try std.testing.expect(validPattern(arena_state.allocator(), "^ls.*"));
    try std.testing.expect(!validPattern(arena_state.allocator(), "(["));
}
