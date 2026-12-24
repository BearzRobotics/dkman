// SPDX-License-Identifier: GPL-2.0-or-later
//! Terminal escape sequences, for code that filters or measures styled text.

/// Appends `s` cut to `max` visible columns. Escape sequences are copied but
/// not counted, tabs become spaces and other control characters are dropped.
/// Ends with a style reset when `s` held any escape.
/// The length of the escape sequence at the start of `s` (which begins with ESC): a CSI sequence up to its
/// final byte, an OSC or similar string up to BEL or ST, or just ESC and the byte after it.
pub fn escapeLength(s: []const u8) usize {
    if (s.len < 2) return s.len;
    var j: usize = 2;
    switch (s[1]) {
        '[' => {
            while (j < s.len and s[j] >= 0x20 and s[j] <= 0x3f) j += 1;
            if (j < s.len) j += 1;
        },
        ']', 'P', 'X', '^', '_' => {
            while (j < s.len) : (j += 1) {
                if (s[j] == 0x07) return j + 1;
                if (s[j] == 0x1b and j + 1 < s.len and s[j + 1] == '\\') return j + 2;
            }
        },
        else => {},
    }
    return j;
}
