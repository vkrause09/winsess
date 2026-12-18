const std = @import("std");

pub const Color = union(enum) {
    default,
    index: u8,
    rgb: struct { r: u8, g: u8, b: u8 },
};

pub const Attrs = packed struct {
    bold: bool = false,
    dim: bool = false,
    italic: bool = false,
    underline: bool = false,
    blink: bool = false,
    reverse: bool = false,
    hidden: bool = false,
    strike: bool = false,
};

pub const Cell = struct {
    ch: u21 = ' ',
    fg: Color = .default,
    bg: Color = .default,
    attrs: Attrs = .{},
    /// 0 = continuation of the wide cell to the left, 1 = normal, 2 = wide base.
    width: u2 = 1,
    /// Combining marks attached to the base character.
    comb: [4]u21 = .{ 0, 0, 0, 0 },
    comb_len: u3 = 0,
};

const Range = struct { lo: u21, hi: u21 };

/// Sorted ranges of zero-width code points (combining marks, ZWJ, selectors, etc.).
const zero_width = [_]Range{
    .{ .lo = 0x0300, .hi = 0x036f }, .{ .lo = 0x0483, .hi = 0x0489 },
    .{ .lo = 0x0591, .hi = 0x05bd }, .{ .lo = 0x05bf, .hi = 0x05bf },
    .{ .lo = 0x05c1, .hi = 0x05c2 }, .{ .lo = 0x05c4, .hi = 0x05c5 },
    .{ .lo = 0x05c7, .hi = 0x05c7 }, .{ .lo = 0x0610, .hi = 0x061a },
    .{ .lo = 0x064b, .hi = 0x065f }, .{ .lo = 0x0670, .hi = 0x0670 },
    .{ .lo = 0x06d6, .hi = 0x06dc }, .{ .lo = 0x06df, .hi = 0x06e4 },
    .{ .lo = 0x06e7, .hi = 0x06e8 }, .{ .lo = 0x06ea, .hi = 0x06ed },
    .{ .lo = 0x0711, .hi = 0x0711 }, .{ .lo = 0x0730, .hi = 0x074a },
    .{ .lo = 0x07a6, .hi = 0x07b0 }, .{ .lo = 0x07eb, .hi = 0x07f3 },
    .{ .lo = 0x0816, .hi = 0x0819 }, .{ .lo = 0x081b, .hi = 0x0823 },
    .{ .lo = 0x0825, .hi = 0x0827 }, .{ .lo = 0x0829, .hi = 0x082d },
    .{ .lo = 0x0859, .hi = 0x085b }, .{ .lo = 0x08d3, .hi = 0x08e1 },
    .{ .lo = 0x08e3, .hi = 0x0902 }, .{ .lo = 0x093a, .hi = 0x093a },
    .{ .lo = 0x093c, .hi = 0x093c }, .{ .lo = 0x0941, .hi = 0x0948 },
    .{ .lo = 0x094d, .hi = 0x094d }, .{ .lo = 0x0951, .hi = 0x0957 },
    .{ .lo = 0x0962, .hi = 0x0963 }, .{ .lo = 0x0981, .hi = 0x0981 },
    .{ .lo = 0x09bc, .hi = 0x09bc }, .{ .lo = 0x09c1, .hi = 0x09c4 },
    .{ .lo = 0x09cd, .hi = 0x09cd }, .{ .lo = 0x09e2, .hi = 0x09e3 },
    .{ .lo = 0x0a01, .hi = 0x0a02 }, .{ .lo = 0x0a3c, .hi = 0x0a3c },
    .{ .lo = 0x0a41, .hi = 0x0a42 }, .{ .lo = 0x0a47, .hi = 0x0a48 },
    .{ .lo = 0x0a4b, .hi = 0x0a4d }, .{ .lo = 0x0a51, .hi = 0x0a51 },
    .{ .lo = 0x0a70, .hi = 0x0a71 }, .{ .lo = 0x0a75, .hi = 0x0a75 },
    .{ .lo = 0x0a81, .hi = 0x0a82 }, .{ .lo = 0x0abc, .hi = 0x0abc },
    .{ .lo = 0x0ac1, .hi = 0x0ac5 }, .{ .lo = 0x0ac7, .hi = 0x0ac8 },
    .{ .lo = 0x0acd, .hi = 0x0acd }, .{ .lo = 0x0ae2, .hi = 0x0ae3 },
    .{ .lo = 0x0b01, .hi = 0x0b01 }, .{ .lo = 0x0b3c, .hi = 0x0b3c },
    .{ .lo = 0x0b3f, .hi = 0x0b3f }, .{ .lo = 0x0b41, .hi = 0x0b44 },
    .{ .lo = 0x0b4d, .hi = 0x0b4d }, .{ .lo = 0x0b56, .hi = 0x0b56 },
    .{ .lo = 0x0b62, .hi = 0x0b63 }, .{ .lo = 0x0b82, .hi = 0x0b82 },
    .{ .lo = 0x0bc0, .hi = 0x0bc0 }, .{ .lo = 0x0bcd, .hi = 0x0bcd },
    .{ .lo = 0x0c00, .hi = 0x0c00 }, .{ .lo = 0x0c3e, .hi = 0x0c40 },
    .{ .lo = 0x0c46, .hi = 0x0c48 }, .{ .lo = 0x0c4a, .hi = 0x0c4d },
    .{ .lo = 0x0c55, .hi = 0x0c56 }, .{ .lo = 0x0c62, .hi = 0x0c63 },
    .{ .lo = 0x0c81, .hi = 0x0c81 }, .{ .lo = 0x0cbc, .hi = 0x0cbc },
    .{ .lo = 0x0cbf, .hi = 0x0cbf }, .{ .lo = 0x0cc6, .hi = 0x0cc6 },
    .{ .lo = 0x0ccc, .hi = 0x0ccd }, .{ .lo = 0x0ce2, .hi = 0x0ce3 },
    .{ .lo = 0x0d01, .hi = 0x0d01 }, .{ .lo = 0x0d41, .hi = 0x0d44 },
    .{ .lo = 0x0d4d, .hi = 0x0d4d }, .{ .lo = 0x0d62, .hi = 0x0d63 },
    .{ .lo = 0x0dca, .hi = 0x0dca }, .{ .lo = 0x0dd2, .hi = 0x0dd4 },
    .{ .lo = 0x0dd6, .hi = 0x0dd6 }, .{ .lo = 0x0e31, .hi = 0x0e31 },
    .{ .lo = 0x0e34, .hi = 0x0e3a }, .{ .lo = 0x0e47, .hi = 0x0e4e },
    .{ .lo = 0x0eb1, .hi = 0x0eb1 }, .{ .lo = 0x0eb4, .hi = 0x0eb9 },
    .{ .lo = 0x0ebb, .hi = 0x0ebc }, .{ .lo = 0x0ec8, .hi = 0x0ecd },
    .{ .lo = 0x0f18, .hi = 0x0f19 }, .{ .lo = 0x0f35, .hi = 0x0f35 },
    .{ .lo = 0x0f37, .hi = 0x0f37 }, .{ .lo = 0x0f39, .hi = 0x0f39 },
    .{ .lo = 0x0f71, .hi = 0x0f7e }, .{ .lo = 0x0f80, .hi = 0x0f84 },
    .{ .lo = 0x0f86, .hi = 0x0f87 }, .{ .lo = 0x0f8d, .hi = 0x0f97 },
    .{ .lo = 0x0f99, .hi = 0x0fbc }, .{ .lo = 0x0fc6, .hi = 0x0fc6 },
    .{ .lo = 0x102d, .hi = 0x1030 }, .{ .lo = 0x1032, .hi = 0x1037 },
    .{ .lo = 0x1039, .hi = 0x103a }, .{ .lo = 0x103d, .hi = 0x103e },
    .{ .lo = 0x1058, .hi = 0x1059 }, .{ .lo = 0x105e, .hi = 0x1060 },
    .{ .lo = 0x1071, .hi = 0x1074 }, .{ .lo = 0x1082, .hi = 0x1082 },
    .{ .lo = 0x1085, .hi = 0x1086 }, .{ .lo = 0x108d, .hi = 0x108d },
    .{ .lo = 0x109d, .hi = 0x109d }, .{ .lo = 0x135d, .hi = 0x135f },
    .{ .lo = 0x1712, .hi = 0x1714 }, .{ .lo = 0x1732, .hi = 0x1734 },
    .{ .lo = 0x1752, .hi = 0x1753 }, .{ .lo = 0x1772, .hi = 0x1773 },
    .{ .lo = 0x17b4, .hi = 0x17b5 }, .{ .lo = 0x17b7, .hi = 0x17bd },
    .{ .lo = 0x17c6, .hi = 0x17c6 }, .{ .lo = 0x17c9, .hi = 0x17d3 },
    .{ .lo = 0x17dd, .hi = 0x17dd }, .{ .lo = 0x180b, .hi = 0x180d },
    .{ .lo = 0x18a9, .hi = 0x18a9 }, .{ .lo = 0x1920, .hi = 0x1922 },
    .{ .lo = 0x1927, .hi = 0x1928 }, .{ .lo = 0x1932, .hi = 0x1932 },
    .{ .lo = 0x1939, .hi = 0x193b }, .{ .lo = 0x1a17, .hi = 0x1a18 },
    .{ .lo = 0x1a1b, .hi = 0x1a1b }, .{ .lo = 0x1a56, .hi = 0x1a56 },
    .{ .lo = 0x1a58, .hi = 0x1a5e }, .{ .lo = 0x1a60, .hi = 0x1a60 },
    .{ .lo = 0x1a62, .hi = 0x1a62 }, .{ .lo = 0x1a65, .hi = 0x1a6c },
    .{ .lo = 0x1a73, .hi = 0x1a7c }, .{ .lo = 0x1a7f, .hi = 0x1a7f },
    .{ .lo = 0x1ab0, .hi = 0x1ac0 }, .{ .lo = 0x1b00, .hi = 0x1b03 },
    .{ .lo = 0x1b34, .hi = 0x1b34 }, .{ .lo = 0x1b36, .hi = 0x1b3a },
    .{ .lo = 0x1b3c, .hi = 0x1b3c }, .{ .lo = 0x1b42, .hi = 0x1b42 },
    .{ .lo = 0x1b6b, .hi = 0x1b73 }, .{ .lo = 0x1b80, .hi = 0x1b81 },
    .{ .lo = 0x1ba2, .hi = 0x1ba5 }, .{ .lo = 0x1ba8, .hi = 0x1ba9 },
    .{ .lo = 0x1bab, .hi = 0x1bad }, .{ .lo = 0x1be6, .hi = 0x1be6 },
    .{ .lo = 0x1be8, .hi = 0x1be9 }, .{ .lo = 0x1bed, .hi = 0x1bed },
    .{ .lo = 0x1bef, .hi = 0x1bf1 }, .{ .lo = 0x1c2c, .hi = 0x1c33 },
    .{ .lo = 0x1c36, .hi = 0x1c37 }, .{ .lo = 0x1cd0, .hi = 0x1cd2 },
    .{ .lo = 0x1cd4, .hi = 0x1ce0 }, .{ .lo = 0x1ce2, .hi = 0x1ce8 },
    .{ .lo = 0x1ced, .hi = 0x1ced }, .{ .lo = 0x1cf4, .hi = 0x1cf4 },
    .{ .lo = 0x1cf8, .hi = 0x1cf9 }, .{ .lo = 0x1dc0, .hi = 0x1df9 },
    .{ .lo = 0x1dfb, .hi = 0x1dff }, .{ .lo = 0x200b, .hi = 0x200f },
    .{ .lo = 0x202a, .hi = 0x202e }, .{ .lo = 0x2060, .hi = 0x2064 },
    .{ .lo = 0x2066, .hi = 0x206f }, .{ .lo = 0x20d0, .hi = 0x20f0 },
    .{ .lo = 0x2cef, .hi = 0x2cf1 }, .{ .lo = 0x2d7f, .hi = 0x2d7f },
    .{ .lo = 0x2de0, .hi = 0x2dff }, .{ .lo = 0x302a, .hi = 0x302d },
    .{ .lo = 0x3099, .hi = 0x309a }, .{ .lo = 0xa66f, .hi = 0xa66f },
    .{ .lo = 0xa674, .hi = 0xa67d }, .{ .lo = 0xa69e, .hi = 0xa69f },
    .{ .lo = 0xa6f0, .hi = 0xa6f1 }, .{ .lo = 0xa802, .hi = 0xa802 },
    .{ .lo = 0xa806, .hi = 0xa806 }, .{ .lo = 0xa80b, .hi = 0xa80b },
    .{ .lo = 0xa825, .hi = 0xa826 }, .{ .lo = 0xa8c4, .hi = 0xa8c5 },
    .{ .lo = 0xa8e0, .hi = 0xa8f1 }, .{ .lo = 0xa926, .hi = 0xa92d },
    .{ .lo = 0xa947, .hi = 0xa951 }, .{ .lo = 0xa980, .hi = 0xa982 },
    .{ .lo = 0xa9b3, .hi = 0xa9b3 }, .{ .lo = 0xa9b6, .hi = 0xa9b9 },
    .{ .lo = 0xa9bc, .hi = 0xa9bd }, .{ .lo = 0xa9e5, .hi = 0xa9e5 },
    .{ .lo = 0xaa29, .hi = 0xaa2e }, .{ .lo = 0xaa31, .hi = 0xaa32 },
    .{ .lo = 0xaa35, .hi = 0xaa36 }, .{ .lo = 0xaa43, .hi = 0xaa43 },
    .{ .lo = 0xaa4c, .hi = 0xaa4c }, .{ .lo = 0xaa7c, .hi = 0xaa7c },
    .{ .lo = 0xaab0, .hi = 0xaab0 }, .{ .lo = 0xaab2, .hi = 0xaab4 },
    .{ .lo = 0xaab7, .hi = 0xaab8 }, .{ .lo = 0xaabe, .hi = 0xaabf },
    .{ .lo = 0xaac1, .hi = 0xaac1 }, .{ .lo = 0xaaec, .hi = 0xaaed },
    .{ .lo = 0xaaf6, .hi = 0xaaf6 }, .{ .lo = 0xabe5, .hi = 0xabe5 },
    .{ .lo = 0xabe8, .hi = 0xabe8 }, .{ .lo = 0xabed, .hi = 0xabed },
    .{ .lo = 0xfb1e, .hi = 0xfb1e }, .{ .lo = 0xfe00, .hi = 0xfe0f },
    .{ .lo = 0xfe20, .hi = 0xfe2f }, .{ .lo = 0x101fd, .hi = 0x101fd },
    .{ .lo = 0x102e0, .hi = 0x102e0 }, .{ .lo = 0x10376, .hi = 0x1037a },
    .{ .lo = 0x10a01, .hi = 0x10a03 }, .{ .lo = 0x10a05, .hi = 0x10a06 },
    .{ .lo = 0x10a0c, .hi = 0x10a0f }, .{ .lo = 0x10a38, .hi = 0x10a3a },
    .{ .lo = 0x10a3f, .hi = 0x10a3f }, .{ .lo = 0x10ae5, .hi = 0x10ae6 },
    .{ .lo = 0x10d24, .hi = 0x10d27 }, .{ .lo = 0x10eab, .hi = 0x10eac },
    .{ .lo = 0x10f46, .hi = 0x10f50 }, .{ .lo = 0x11001, .hi = 0x11001 },
    .{ .lo = 0x11038, .hi = 0x11046 }, .{ .lo = 0x1107f, .hi = 0x11081 },
    .{ .lo = 0x110b3, .hi = 0x110b6 }, .{ .lo = 0x110b9, .hi = 0x110ba },
    .{ .lo = 0x11100, .hi = 0x11102 }, .{ .lo = 0x11127, .hi = 0x1112b },
    .{ .lo = 0x1112d, .hi = 0x11134 }, .{ .lo = 0x11173, .hi = 0x11173 },
    .{ .lo = 0x11180, .hi = 0x11181 }, .{ .lo = 0x111b6, .hi = 0x111be },
    .{ .lo = 0x111c9, .hi = 0x111cc }, .{ .lo = 0x1122f, .hi = 0x11231 },
    .{ .lo = 0x11234, .hi = 0x11234 }, .{ .lo = 0x11236, .hi = 0x11237 },
    .{ .lo = 0x1123e, .hi = 0x1123e }, .{ .lo = 0x112df, .hi = 0x112df },
    .{ .lo = 0x112e3, .hi = 0x112ea }, .{ .lo = 0x11300, .hi = 0x11301 },
    .{ .lo = 0x1133b, .hi = 0x1133c }, .{ .lo = 0x11340, .hi = 0x11340 },
    .{ .lo = 0x11366, .hi = 0x1136c }, .{ .lo = 0x11370, .hi = 0x11374 },
    .{ .lo = 0x11438, .hi = 0x1143f }, .{ .lo = 0x11442, .hi = 0x11444 },
    .{ .lo = 0x11446, .hi = 0x11446 }, .{ .lo = 0x1145e, .hi = 0x1145e },
    .{ .lo = 0x114b3, .hi = 0x114b8 }, .{ .lo = 0x114ba, .hi = 0x114ba },
    .{ .lo = 0x114bf, .hi = 0x114c0 }, .{ .lo = 0x114c2, .hi = 0x114c3 },
    .{ .lo = 0x115b2, .hi = 0x115b5 }, .{ .lo = 0x115bc, .hi = 0x115bd },
    .{ .lo = 0x115bf, .hi = 0x115c0 }, .{ .lo = 0x115dc, .hi = 0x115dd },
    .{ .lo = 0x11633, .hi = 0x1163a }, .{ .lo = 0x1163d, .hi = 0x1163d },
    .{ .lo = 0x1163f, .hi = 0x11640 }, .{ .lo = 0x116ab, .hi = 0x116ab },
    .{ .lo = 0x116ad, .hi = 0x116ad }, .{ .lo = 0x116b0, .hi = 0x116b5 },
    .{ .lo = 0x116b7, .hi = 0x116b7 }, .{ .lo = 0x1171d, .hi = 0x1171f },
    .{ .lo = 0x11722, .hi = 0x11725 }, .{ .lo = 0x11727, .hi = 0x1172b },
    .{ .lo = 0x1182f, .hi = 0x11837 }, .{ .lo = 0x11839, .hi = 0x1183a },
    .{ .lo = 0x1193b, .hi = 0x1193c }, .{ .lo = 0x1193e, .hi = 0x1193e },
    .{ .lo = 0x11943, .hi = 0x11943 }, .{ .lo = 0x119d4, .hi = 0x119d7 },
    .{ .lo = 0x119da, .hi = 0x119db }, .{ .lo = 0x119e0, .hi = 0x119e0 },
    .{ .lo = 0x11a01, .hi = 0x11a0a }, .{ .lo = 0x11a33, .hi = 0x11a38 },
    .{ .lo = 0x11a3b, .hi = 0x11a3e }, .{ .lo = 0x11a47, .hi = 0x11a47 },
    .{ .lo = 0x11a51, .hi = 0x11a56 }, .{ .lo = 0x11a59, .hi = 0x11a5b },
    .{ .lo = 0x11a8a, .hi = 0x11a96 }, .{ .lo = 0x11a98, .hi = 0x11a99 },
    .{ .lo = 0x11c30, .hi = 0x11c36 }, .{ .lo = 0x11c38, .hi = 0x11c3d },
    .{ .lo = 0x11c3f, .hi = 0x11c3f }, .{ .lo = 0x11c92, .hi = 0x11ca7 },
    .{ .lo = 0x11caa, .hi = 0x11cb0 }, .{ .lo = 0x11cb2, .hi = 0x11cb3 },
    .{ .lo = 0x11cb5, .hi = 0x11cb6 }, .{ .lo = 0x11d31, .hi = 0x11d36 },
    .{ .lo = 0x11d3a, .hi = 0x11d3a }, .{ .lo = 0x11d3c, .hi = 0x11d3d },
    .{ .lo = 0x11d3f, .hi = 0x11d45 }, .{ .lo = 0x11d47, .hi = 0x11d47 },
    .{ .lo = 0x11d90, .hi = 0x11d91 }, .{ .lo = 0x11d95, .hi = 0x11d95 },
    .{ .lo = 0x11d97, .hi = 0x11d97 }, .{ .lo = 0x11ef3, .hi = 0x11ef4 },
    .{ .lo = 0x16af0, .hi = 0x16af4 }, .{ .lo = 0x16b30, .hi = 0x16b36 },
    .{ .lo = 0x16f4f, .hi = 0x16f4f }, .{ .lo = 0x16f8f, .hi = 0x16f92 },
    .{ .lo = 0x16fe4, .hi = 0x16fe4 }, .{ .lo = 0x1bc9d, .hi = 0x1bc9e },
    .{ .lo = 0x1d165, .hi = 0x1d169 }, .{ .lo = 0x1d16d, .hi = 0x1d172 },
    .{ .lo = 0x1d17b, .hi = 0x1d182 }, .{ .lo = 0x1d185, .hi = 0x1d18b },
    .{ .lo = 0x1d1aa, .hi = 0x1d1ad }, .{ .lo = 0x1d242, .hi = 0x1d244 },
    .{ .lo = 0x1da00, .hi = 0x1da36 }, .{ .lo = 0x1da3b, .hi = 0x1da6c },
    .{ .lo = 0x1da75, .hi = 0x1da75 }, .{ .lo = 0x1da84, .hi = 0x1da84 },
    .{ .lo = 0x1da9b, .hi = 0x1da9f }, .{ .lo = 0x1daa1, .hi = 0x1daaf },
    .{ .lo = 0x1e000, .hi = 0x1e006 }, .{ .lo = 0x1e008, .hi = 0x1e018 },
    .{ .lo = 0x1e01b, .hi = 0x1e021 }, .{ .lo = 0x1e023, .hi = 0x1e024 },
    .{ .lo = 0x1e026, .hi = 0x1e02a }, .{ .lo = 0x1e130, .hi = 0x1e136 },
    .{ .lo = 0x1e2ec, .hi = 0x1e2ef }, .{ .lo = 0x1e8d0, .hi = 0x1e8d6 },
    .{ .lo = 0x1e944, .hi = 0x1e94a }, .{ .lo = 0xe0100, .hi = 0xe01ef },
    .{ .lo = 0x1f3fb, .hi = 0x1f3ff },
};

/// Sorted ranges of double-width code points.
const wide = [_]Range{
    .{ .lo = 0x1100, .hi = 0x115f }, .{ .lo = 0x231a, .hi = 0x231b },
    .{ .lo = 0x2329, .hi = 0x232a }, .{ .lo = 0x23e9, .hi = 0x23ec },
    .{ .lo = 0x23f0, .hi = 0x23f0 }, .{ .lo = 0x23f3, .hi = 0x23f3 },
    .{ .lo = 0x25fd, .hi = 0x25fe }, .{ .lo = 0x2614, .hi = 0x2615 },
    .{ .lo = 0x2648, .hi = 0x2653 }, .{ .lo = 0x267f, .hi = 0x267f },
    .{ .lo = 0x2693, .hi = 0x2693 }, .{ .lo = 0x26a1, .hi = 0x26a1 },
    .{ .lo = 0x26aa, .hi = 0x26ab }, .{ .lo = 0x26bd, .hi = 0x26be },
    .{ .lo = 0x26c4, .hi = 0x26c5 }, .{ .lo = 0x26ce, .hi = 0x26ce },
    .{ .lo = 0x26d4, .hi = 0x26d4 }, .{ .lo = 0x26ea, .hi = 0x26ea },
    .{ .lo = 0x26f2, .hi = 0x26f3 }, .{ .lo = 0x26f5, .hi = 0x26f5 },
    .{ .lo = 0x26fa, .hi = 0x26fa }, .{ .lo = 0x26fd, .hi = 0x26fd },
    .{ .lo = 0x2705, .hi = 0x2705 }, .{ .lo = 0x270a, .hi = 0x270b },
    .{ .lo = 0x2728, .hi = 0x2728 }, .{ .lo = 0x274c, .hi = 0x274c },
    .{ .lo = 0x274e, .hi = 0x274e }, .{ .lo = 0x2753, .hi = 0x2755 },
    .{ .lo = 0x2757, .hi = 0x2757 }, .{ .lo = 0x2795, .hi = 0x2797 },
    .{ .lo = 0x27b0, .hi = 0x27b0 }, .{ .lo = 0x27bf, .hi = 0x27bf },
    .{ .lo = 0x2b1b, .hi = 0x2b1c }, .{ .lo = 0x2b50, .hi = 0x2b50 },
    .{ .lo = 0x2b55, .hi = 0x2b55 }, .{ .lo = 0x2e80, .hi = 0x2e99 },
    .{ .lo = 0x2e9b, .hi = 0x2ef3 }, .{ .lo = 0x2f00, .hi = 0x2fd5 },
    .{ .lo = 0x2ff0, .hi = 0x2ffb }, .{ .lo = 0x3000, .hi = 0x303e },
    .{ .lo = 0x3041, .hi = 0x3096 }, .{ .lo = 0x3099, .hi = 0x30ff },
    .{ .lo = 0x3105, .hi = 0x312f }, .{ .lo = 0x3131, .hi = 0x318e },
    .{ .lo = 0x3190, .hi = 0x31e3 }, .{ .lo = 0x31f0, .hi = 0x321e },
    .{ .lo = 0x3220, .hi = 0x3247 }, .{ .lo = 0x3250, .hi = 0x4dbf },
    .{ .lo = 0x4e00, .hi = 0xa48c }, .{ .lo = 0xa490, .hi = 0xa4c6 },
    .{ .lo = 0xa960, .hi = 0xa97c }, .{ .lo = 0xac00, .hi = 0xd7a3 },
    .{ .lo = 0xf900, .hi = 0xfaff }, .{ .lo = 0xfe10, .hi = 0xfe19 },
    .{ .lo = 0xfe30, .hi = 0xfe52 }, .{ .lo = 0xfe54, .hi = 0xfe66 },
    .{ .lo = 0xfe68, .hi = 0xfe6b }, .{ .lo = 0xff01, .hi = 0xff60 },
    .{ .lo = 0xffe0, .hi = 0xffe6 }, .{ .lo = 0x16fe0, .hi = 0x16fe4 },
    .{ .lo = 0x16ff0, .hi = 0x16ff1 }, .{ .lo = 0x17000, .hi = 0x187f7 },
    .{ .lo = 0x18800, .hi = 0x18cd5 }, .{ .lo = 0x18d00, .hi = 0x18d08 },
    .{ .lo = 0x1b000, .hi = 0x1b11e }, .{ .lo = 0x1b150, .hi = 0x1b152 },
    .{ .lo = 0x1b164, .hi = 0x1b167 }, .{ .lo = 0x1b170, .hi = 0x1b2fb },
    .{ .lo = 0x1f004, .hi = 0x1f004 }, .{ .lo = 0x1f0cf, .hi = 0x1f0cf },
    .{ .lo = 0x1f18e, .hi = 0x1f18e }, .{ .lo = 0x1f191, .hi = 0x1f19a },
    .{ .lo = 0x1f200, .hi = 0x1f202 }, .{ .lo = 0x1f210, .hi = 0x1f23b },
    .{ .lo = 0x1f240, .hi = 0x1f248 }, .{ .lo = 0x1f250, .hi = 0x1f251 },
    .{ .lo = 0x1f260, .hi = 0x1f265 }, .{ .lo = 0x1f300, .hi = 0x1f320 },
    .{ .lo = 0x1f32d, .hi = 0x1f335 }, .{ .lo = 0x1f337, .hi = 0x1f37c },
    .{ .lo = 0x1f37e, .hi = 0x1f393 }, .{ .lo = 0x1f3a0, .hi = 0x1f3ca },
    .{ .lo = 0x1f3cf, .hi = 0x1f3d3 }, .{ .lo = 0x1f3e0, .hi = 0x1f3f0 },
    .{ .lo = 0x1f3f4, .hi = 0x1f3f4 }, .{ .lo = 0x1f3f8, .hi = 0x1f43e },
    .{ .lo = 0x1f440, .hi = 0x1f440 }, .{ .lo = 0x1f442, .hi = 0x1f4fc },
    .{ .lo = 0x1f4ff, .hi = 0x1f53d }, .{ .lo = 0x1f54b, .hi = 0x1f54e },
    .{ .lo = 0x1f550, .hi = 0x1f567 }, .{ .lo = 0x1f57a, .hi = 0x1f57a },
    .{ .lo = 0x1f595, .hi = 0x1f596 }, .{ .lo = 0x1f5a4, .hi = 0x1f5a4 },
    .{ .lo = 0x1f5fb, .hi = 0x1f64f }, .{ .lo = 0x1f680, .hi = 0x1f6c5 },
    .{ .lo = 0x1f6cc, .hi = 0x1f6cc }, .{ .lo = 0x1f6d0, .hi = 0x1f6d2 },
    .{ .lo = 0x1f6d5, .hi = 0x1f6d7 }, .{ .lo = 0x1f6eb, .hi = 0x1f6ec },
    .{ .lo = 0x1f6f4, .hi = 0x1f6fc }, .{ .lo = 0x1f7e0, .hi = 0x1f7eb },
    .{ .lo = 0x1f90c, .hi = 0x1f93a }, .{ .lo = 0x1f93c, .hi = 0x1f945 },
    .{ .lo = 0x1f947, .hi = 0x1f978 }, .{ .lo = 0x1f97a, .hi = 0x1f9cb },
    .{ .lo = 0x1f9cd, .hi = 0x1f9ff }, .{ .lo = 0x1fa70, .hi = 0x1fa74 },
    .{ .lo = 0x1fa78, .hi = 0x1fa7a }, .{ .lo = 0x1fa80, .hi = 0x1fa86 },
    .{ .lo = 0x1fa90, .hi = 0x1faa8 }, .{ .lo = 0x1fab0, .hi = 0x1fab6 },
    .{ .lo = 0x1fac0, .hi = 0x1fac2 }, .{ .lo = 0x1fad0, .hi = 0x1fad6 },
    .{ .lo = 0x20000, .hi = 0x2fffd }, .{ .lo = 0x30000, .hi = 0x3fffd },
};

fn inRanges(cp: u21, ranges: []const Range) bool {
    var lo: usize = 0;
    var hi: usize = ranges.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (cp < ranges[mid].lo) {
            hi = mid;
        } else if (cp > ranges[mid].hi) {
            lo = mid + 1;
        } else {
            return true;
        }
    }
    return false;
}

pub fn charWidth(cp: u21) u2 {
    if (cp == 0) return 0;
    if (cp < 0x20 or (cp >= 0x7f and cp < 0xa0)) return 0;
    // Fast paths: no zero-width or wide range starts below 0x300, and
    // printable ASCII is always width 1 — skip both binary searches.
    if (cp < 0x300) return 1;
    if (inRanges(cp, zero_width[0..])) return 0;
    if (cp >= 0x1100 and inRanges(cp, wide[0..])) return 2;
    return 1;
}

pub const Screen = struct {
    gpa: std.mem.Allocator,
    cols: u16,
    rows: u16,
    cells: []Cell,
    /// Inactive buffer (main while alt is active, alt while main is active).
    backup: []Cell = &.{},
    using_alt: bool = false,
    cursor_visible: bool = true,
    cx: u16 = 0,
    cy: u16 = 0,
    fg: Color = .default,
    bg: Color = .default,
    attrs: Attrs = .{},
    parser: Parser = .{},
    scroll_top: u16 = 0,
    scroll_bottom: u16 = 0,
    origin_mode: bool = false,
    autowrap: bool = true,
    insert_mode: bool = false,
    newline_mode: bool = false,
    saved_cx: u16 = 0,
    saved_cy: u16 = 0,
    saved_fg: Color = .default,
    saved_bg: Color = .default,
    saved_attrs: Attrs = .{},
    saved_origin: bool = false,
    alt_saved_cx: u16 = 0,
    alt_saved_cy: u16 = 0,
    last_char: u21 = 0,
    title_buf: [256]u8 = undefined,
    title_len: usize = 0,
    responses: std.ArrayList(u8) = .empty,
    cursor_style: u8 = 0,
    app_cursor: bool = false,
    bracketed_paste: bool = false,
    focus_events: bool = false,
    mouse_mode: u16 = 0,
    mouse_sgr: bool = false,

    pub fn init(gpa: std.mem.Allocator, cols: u16, rows: u16) !Screen {
        const cells = try gpa.alloc(Cell, @as(usize, cols) * rows);
        @memset(cells, .{});
        return .{
            .gpa = gpa,
            .cols = cols,
            .rows = rows,
            .cells = cells,
            .scroll_bottom = rows -| 1,
        };
    }

    pub fn deinit(self: *Screen) void {
        self.gpa.free(self.cells);
        if (self.backup.len != 0) self.gpa.free(self.backup);
        self.responses.deinit(self.gpa);
    }

    pub fn resize(self: *Screen, cols: u16, rows: u16) !void {
        if (cols == self.cols and rows == self.rows) return;

        const new_cells = try resizeBuf(self.gpa, self.cells, self.cols, self.rows, cols, rows);
        errdefer self.gpa.free(new_cells);

        var new_backup: []Cell = &.{};
        if (self.backup.len != 0) {
            new_backup = try resizeBuf(self.gpa, self.backup, self.cols, self.rows, cols, rows);
            errdefer self.gpa.free(new_backup);
        }

        self.gpa.free(self.cells);
        if (self.backup.len != 0) self.gpa.free(self.backup);

        self.cells = new_cells;
        self.backup = new_backup;
        self.cols = cols;
        self.rows = rows;
        self.scroll_top = 0;
        self.scroll_bottom = rows -| 1;
        self.cx = @min(self.cx, cols -| 1);
        self.cy = @min(self.cy, rows -| 1);
        self.alt_saved_cx = @min(self.alt_saved_cx, cols -| 1);
        self.alt_saved_cy = @min(self.alt_saved_cy, rows -| 1);
    }

    pub fn feed(self: *Screen, bytes: []const u8) void {
        for (bytes) |b| self.parser.byte(self, b);
    }

    fn rowAt(self: *Screen, y: u16) []Cell {
        return self.cells[@as(usize, y) * self.cols ..][0..self.cols];
    }

    fn at(self: *Screen, x: u16, y: u16) *Cell {
        return &self.cells[@as(usize, y) * self.cols + x];
    }

    /// Blank cell used by erase operations. Terminals with background-color
    /// erase (BCE) fill erased cells with the current SGR background color.
    fn blank(self: *const Screen) Cell {
        return .{ .bg = self.bg };
    }

    fn clearCell(self: *Screen, x: u16, y: u16) void {
        if (x >= self.cols or y >= self.rows) return;
        const c = self.at(x, y);
        const b = self.blank();
        if (c.width == 0) {
            if (x > 0) self.at(x - 1, y).* = b;
        } else if (c.width == 2) {
            if (x + 1 < self.cols) self.at(x + 1, y).* = b;
        }
        c.* = b;
    }

    fn clearRange(self: *Screen, y: u16, start: u16, end: u16) void {
        if (y >= self.rows) return;
        const x = @min(start, self.cols);
        const stop = @min(end, self.cols);
        if (x >= stop) return;
        const row = self.rowAt(y);
        const b = self.blank();
        // Wide-pair boundary fixups (same neighbours clearCell would clear):
        // a continuation at `x` clears its base at x-1; a wide base at
        // stop-1 clears its continuation at stop.
        if (row[x].width == 0 and x > 0) row[x - 1] = b;
        if (row[stop - 1].width == 2 and stop < self.cols) row[stop] = b;
        @memset(row[x..stop], b);
    }

    fn put(self: *Screen, ch: u21) void {
        if (self.cols == 0 or self.rows == 0) return;

        var w = charWidth(ch);
        if (w == 0) {
            self.appendCombining(ch);
            return;
        }
        if (w == 2 and self.cols < 2) w = 1;

        if (!self.autowrap and self.cx >= self.cols) {
            self.cx = self.cols - 1;
        }
        if (self.cx + @as(u16, w) > self.cols) {
            self.cx = 0;
            self.lineFeed();
        }

        const x = self.cx;
        const y = self.cy;
        const c = self.at(x, y);
        if (c.width == 1 and w == 1) {
            // Common overwrite: no neighbour fixups needed and comb_len==0
            // means the comb array is not read (stale marks beyond the
            // length are ignored by every consumer).
            c.ch = ch;
            c.fg = self.fg;
            c.bg = self.bg;
            c.attrs = self.attrs;
            c.width = 1;
            c.comb_len = 0;
        } else {
            self.clearCell(x, y);
            if (w == 2) self.clearCell(x + 1, y);
            c.* = .{
                .ch = ch,
                .fg = self.fg,
                .bg = self.bg,
                .attrs = self.attrs,
                .width = w,
            };
            if (w == 2) {
                self.at(x + 1, y).* = .{
                    .ch = ' ',
                    .fg = self.fg,
                    .bg = self.bg,
                    .attrs = self.attrs,
                    .width = 0,
                };
            }
        }
        self.cx += @intCast(w);
        self.last_char = ch;
    }

    fn appendCombining(self: *Screen, ch: u21) void {
        if (self.cols == 0 or self.rows == 0) return;
        var x: u16 = if (self.cx > 0) self.cx - 1 else 0;
        var c = self.at(x, self.cy);
        if (c.width == 0 and x > 0) {
            x -= 1;
            c = self.at(x, self.cy);
        }
        if (c.width == 0) return;
        if (c.comb_len < c.comb.len) {
            c.comb[c.comb_len] = ch;
            c.comb_len += 1;
        }
    }

    fn lineFeed(self: *Screen) void {
        if (self.rows == 0) return;
        if (self.newline_mode) self.cx = 0;
        if (self.cy == self.scroll_bottom) {
            self.scrollRegionUp(1);
        } else if (self.cy + 1 < self.rows) {
            self.cy += 1;
        } else {
            self.scrollRegionUp(1);
            self.cy = self.scroll_bottom;
        }
    }

    fn reverseIndex(self: *Screen) void {
        if (self.rows == 0) return;
        if (self.cy == self.scroll_top) {
            self.scrollRegionDown(1);
        } else if (self.cy > 0) {
            self.cy -= 1;
        }
    }

    fn tabForward(self: *Screen, n: u16) void {
        if (self.cols == 0) return;
        var i: u16 = 0;
        while (i < n) : (i += 1) {
            const next = (@as(u32, self.cx) / 8 + 1) * 8;
            self.cx = @intCast(@min(next, @as(u32, self.cols - 1)));
        }
    }

    fn tabBackward(self: *Screen, n: u16) void {
        if (self.cols == 0) return;
        var i: u16 = 0;
        while (i < n) : (i += 1) {
            const rem = self.cx % 8;
            const back = if (rem == 0) @as(u16, 8) else rem;
            self.cx -|= back;
        }
    }

    fn scrollRegionUp(self: *Screen, n: u16) void {
        if (self.rows == 0 or self.cols == 0) return;
        const top = @as(usize, @min(self.scroll_top, self.rows - 1));
        const bottom = @as(usize, @min(self.scroll_bottom, self.rows - 1));
        if (top > bottom) return;
        const count = @as(usize, @min(n, @as(u16, @intCast(bottom - top + 1))));
        if (count == 0) return;
        const cols = @as(usize, self.cols);
        // One flat move for the whole region instead of copy-per-row-per-line.
        @memmove(self.cells[top * cols .. (bottom - count + 1) * cols], self.cells[(top + count) * cols .. (bottom + 1) * cols]);
        @memset(self.cells[(bottom - count + 1) * cols .. (bottom + 1) * cols], self.blank());
    }

    fn scrollRegionDown(self: *Screen, n: u16) void {
        if (self.rows == 0 or self.cols == 0) return;
        const top = @as(usize, @min(self.scroll_top, self.rows - 1));
        const bottom = @as(usize, @min(self.scroll_bottom, self.rows - 1));
        if (top > bottom) return;
        const count = @as(usize, @min(n, @as(u16, @intCast(bottom - top + 1))));
        if (count == 0) return;
        const cols = @as(usize, self.cols);
        @memmove(self.cells[(top + count) * cols .. (bottom + 1) * cols], self.cells[top * cols .. (bottom - count + 1) * cols]);
        @memset(self.cells[top * cols .. (top + count) * cols], self.blank());
    }

    fn eraseDisplay(self: *Screen, mode: u16) void {
        if (self.rows == 0 or self.cols == 0) return;
        switch (mode) {
            0 => {
                self.clearRange(self.cy, self.cx, self.cols);
                var y = self.cy + 1;
                while (y < self.rows) : (y += 1) self.clearRange(y, 0, self.cols);
            },
            1 => {
                var y: u16 = 0;
                while (y < self.cy) : (y += 1) self.clearRange(y, 0, self.cols);
                self.clearRange(self.cy, 0, self.cx +| 1);
            },
            2, 3 => @memset(self.cells, self.blank()),
            else => {},
        }
    }

    fn eraseLine(self: *Screen, mode: u16) void {
        if (self.rows == 0 or self.cols == 0) return;
        switch (mode) {
            0 => self.clearRange(self.cy, self.cx, self.cols),
            1 => self.clearRange(self.cy, 0, self.cx +| 1),
            2 => self.clearRange(self.cy, 0, self.cols),
            else => {},
        }
    }

    fn insertChars(self: *Screen, count: u16) void {
        if (self.cols == 0 or self.rows == 0) return;
        const n = @min(count, self.cols - self.cx);
        if (n == 0) return;
        const row = self.rowAt(self.cy);
        @memmove(row[@as(usize, self.cx) + n ..], row[@as(usize, self.cx) .. self.cols - n]);
        self.clearRange(self.cy, self.cx, self.cx + n);
    }

    fn deleteChars(self: *Screen, count: u16) void {
        if (self.cols == 0 or self.rows == 0) return;
        const n = @min(count, self.cols - self.cx);
        if (n == 0) return;
        const row = self.rowAt(self.cy);
        @memmove(row[@as(usize, self.cx) .. self.cols - n], row[@as(usize, self.cx) + n ..]);
        self.clearRange(self.cy, self.cols - n, self.cols);
    }

    fn eraseChars(self: *Screen, count: u16) void {
        if (self.cols == 0 or self.rows == 0) return;
        const end = @min(self.cx +| count, self.cols);
        self.clearRange(self.cy, self.cx, end);
    }

    fn insertLines(self: *Screen, count: u16) void {
        if (self.rows == 0 or self.cols == 0) return;
        if (self.cy < self.scroll_top or self.cy > self.scroll_bottom) return;
        const n = @min(count, self.scroll_bottom - self.cy + 1);
        if (n == 0) return;
        const cols = @as(usize, self.cols);
        const cy = @as(usize, self.cy);
        const bottom = @as(usize, self.scroll_bottom);
        const nn = @as(usize, n);
        @memmove(self.cells[(cy + nn) * cols .. (bottom + 1) * cols], self.cells[cy * cols .. (bottom - nn + 1) * cols]);
        @memset(self.cells[cy * cols .. (cy + nn) * cols], self.blank());
    }

    fn deleteLines(self: *Screen, count: u16) void {
        if (self.rows == 0 or self.cols == 0) return;
        if (self.cy < self.scroll_top or self.cy > self.scroll_bottom) return;
        const n = @min(count, self.scroll_bottom - self.cy + 1);
        if (n == 0) return;
        const cols = @as(usize, self.cols);
        const cy = @as(usize, self.cy);
        const bottom = @as(usize, self.scroll_bottom);
        const nn = @as(usize, n);
        @memmove(self.cells[cy * cols .. (bottom - nn + 1) * cols], self.cells[(cy + nn) * cols .. (bottom + 1) * cols]);
        @memset(self.cells[(bottom - nn + 1) * cols .. (bottom + 1) * cols], self.blank());
    }

    fn cup(self: *Screen, row: u16, col: u16) void {
        if (self.rows == 0 or self.cols == 0) return;
        const r: u16 = if (row == 0) 1 else row;
        const c: u16 = if (col == 0) 1 else col;
        if (self.origin_mode) {
            const top = @min(self.scroll_top, self.rows - 1);
            const bottom = @min(self.scroll_bottom, self.rows - 1);
            const target = @as(u32, top) + r - 1;
            self.cy = @intCast(@min(target, bottom));
        } else {
            self.cy = @min(r - 1, self.rows - 1);
        }
        self.cx = @min(c - 1, self.cols - 1);
    }

    fn saveCursor(self: *Screen) void {
        self.saved_cx = self.cx;
        self.saved_cy = self.cy;
        self.saved_fg = self.fg;
        self.saved_bg = self.bg;
        self.saved_attrs = self.attrs;
        self.saved_origin = self.origin_mode;
    }

    fn restoreCursor(self: *Screen) void {
        self.cx = @min(self.saved_cx, self.cols -| 1);
        self.cy = @min(self.saved_cy, self.rows -| 1);
        self.fg = self.saved_fg;
        self.bg = self.saved_bg;
        self.attrs = self.saved_attrs;
        self.origin_mode = self.saved_origin;
    }

    fn resetSgr(self: *Screen) void {
        self.fg = .default;
        self.bg = .default;
        self.attrs = .{};
    }

    fn softReset(self: *Screen) void {
        self.resetSgr();
        self.scroll_top = 0;
        self.scroll_bottom = self.rows -| 1;
        self.origin_mode = false;
        self.autowrap = true;
        self.insert_mode = false;
        self.newline_mode = false;
        self.cursor_visible = true;
        self.app_cursor = false;
        self.cx = 0;
        self.cy = 0;
    }

    fn resetAll(self: *Screen) void {
        if (self.rows != 0 and self.cols != 0) {
            var y: u16 = 0;
            while (y < self.rows) : (y += 1) @memset(self.rowAt(y), .{});
        }
        self.softReset();
        self.using_alt = false;
        self.title_len = 0;
        self.last_char = 0;
        self.mouse_mode = 0;
        self.mouse_sgr = false;
        self.bracketed_paste = false;
        self.focus_events = false;
        self.cursor_style = 0;
    }

    fn decaln(self: *Screen) void {
        if (self.rows == 0 or self.cols == 0) return;
        var y: u16 = 0;
        while (y < self.rows) : (y += 1) {
            var x: u16 = 0;
            while (x < self.cols) : (x += 1) {
                self.at(x, y).* = .{ .ch = 'E' };
            }
        }
        self.cx = 0;
        self.cy = 0;
    }

    fn enterAlt(self: *Screen) void {
        if (self.using_alt) return;
        if (self.backup.len != self.cells.len) {
            if (self.backup.len != 0) self.gpa.free(self.backup);
            self.backup = self.gpa.alloc(Cell, self.cells.len) catch {
                self.backup = &.{};
                return;
            };
        }
        @memset(self.backup, .{});
        const tmp = self.cells;
        self.cells = self.backup;
        self.backup = tmp;
        self.using_alt = true;
        self.alt_saved_cx = self.cx;
        self.alt_saved_cy = self.cy;
        self.cx = 0;
        self.cy = 0;
        self.scroll_top = 0;
        self.scroll_bottom = self.rows -| 1;
    }

    fn exitAlt(self: *Screen) void {
        if (!self.using_alt) return;
        const tmp = self.cells;
        self.cells = self.backup;
        self.backup = tmp;
        self.using_alt = false;
        // Backup buffer is memset by enterAlt before reuse; no clear needed here.
        self.cx = @min(self.alt_saved_cx, self.cols -| 1);
        self.cy = @min(self.alt_saved_cy, self.rows -| 1);
        self.scroll_top = 0;
        self.scroll_bottom = self.rows -| 1;
    }

    fn setTitle(self: *Screen, title: []const u8) void {
        const n = @min(title.len, self.title_buf.len);
        @memcpy(self.title_buf[0..n], title[0..n]);
        self.title_len = n;
    }

    fn respond(self: *Screen, bytes: []const u8) void {
        if (self.responses.items.len + bytes.len > 4096) return;
        self.responses.appendSlice(self.gpa, bytes) catch {};
    }
};

fn resizeBuf(
    gpa: std.mem.Allocator,
    old: []Cell,
    old_cols: u16,
    old_rows: u16,
    cols: u16,
    rows: u16,
) ![]Cell {
    const cells = try gpa.alloc(Cell, @as(usize, cols) * rows);
    @memset(cells, .{});
    const copy_cols = @min(cols, old_cols);
    const copy_rows = @min(rows, old_rows);
    var y: u16 = 0;
    while (y < copy_rows) : (y += 1) {
        @memcpy(
            cells[@as(usize, y) * cols ..][0..copy_cols],
            old[@as(usize, y) * old_cols ..][0..copy_cols],
        );
        // Never leave half of a wide character at the new right edge.
        if (copy_cols > 0) {
            const last = &cells[@as(usize, y) * cols + copy_cols - 1];
            if (last.width == 2) last.* = .{};
            const first = &cells[@as(usize, y) * cols];
            if (first.width == 0) first.* = .{};
        }
    }
    return cells;
}

const Parser = struct {
    state: enum { ground, esc, esc_inter, csi, osc, osc_esc, string, string_esc } = .ground,
    params: [32]u16 = @splat(0),
    nparams: u8 = 0,
    collecting: bool = false,
    prefix: u8 = 0,
    inter: u8 = 0,
    esc_inter_byte: u8 = 0,
    utf8_value: u21 = 0,
    utf8_min: u21 = 0,
    utf8_need: u2 = 0,
    osc_buf: [1024]u8 = undefined,
    osc_len: usize = 0,

    fn resetCsi(self: *Parser) void {
        self.nparams = 0;
        self.collecting = false;
        self.prefix = 0;
        self.inter = 0;
        // params slots are zeroed by pushParam before use; readers are nparams-guarded.
    }

    fn pushParam(self: *Parser) void {
        if (self.nparams < self.params.len) {
            self.params[self.nparams] = 0;
            self.nparams += 1;
        }
    }

    fn utf8Byte(self: *Parser, scr: *Screen, b: u8) void {
        if (self.utf8_need != 0) {
            if ((b & 0xc0) == 0x80) {
                self.utf8_value = (self.utf8_value << 6) | (b & 0x3f);
                self.utf8_need -= 1;
                if (self.utf8_need == 0) {
                    const cp = self.utf8_value;
                    if (cp >= self.utf8_min and cp <= 0x10ffff and
                        !(cp >= 0xd800 and cp <= 0xdfff))
                    {
                        scr.put(cp);
                    } else {
                        scr.put(0xfffd);
                    }
                }
                return;
            }
            scr.put(0xfffd);
            self.utf8_need = 0;
            self.utf8_value = 0;
        }

        if (b < 0x80) {
            scr.put(b);
        } else if (b >= 0xc2 and b <= 0xdf) {
            self.utf8_value = b & 0x1f;
            self.utf8_min = 0x80;
            self.utf8_need = 1;
        } else if (b >= 0xe0 and b <= 0xef) {
            self.utf8_value = b & 0x0f;
            self.utf8_min = 0x800;
            self.utf8_need = 2;
        } else if (b >= 0xf0 and b <= 0xf4) {
            self.utf8_value = b & 0x07;
            self.utf8_min = 0x10000;
            self.utf8_need = 3;
        } else {
            scr.put(0xfffd);
        }
    }

    fn byte(self: *Parser, scr: *Screen, b: u8) void {
        switch (self.state) {
            .ground => switch (b) {
                0x1b => self.state = .esc,
                '\r' => scr.cx = 0,
                '\n', 0x0b, 0x0c => scr.lineFeed(),
                0x08 => if (scr.cx > 0) {
                    scr.cx -= 1;
                },
                '\t' => scr.tabForward(1),
                0x07 => {},
                else => if (b >= 0x20 and b != 0x7f) self.utf8Byte(scr, b),
            },
            .esc => switch (b) {
                '[' => {
                    self.resetCsi();
                    self.state = .csi;
                },
                ']' => {
                    self.osc_len = 0;
                    self.state = .osc;
                },
                'P', '_', '^', 'X' => self.state = .string,
                '(', ')', '*', '+', '#', '%', ' ' => {
                    self.esc_inter_byte = b;
                    self.state = .esc_inter;
                },
                '7' => {
                    scr.saveCursor();
                    self.state = .ground;
                },
                '8' => {
                    scr.restoreCursor();
                    self.state = .ground;
                },
                'D' => {
                    scr.lineFeed();
                    self.state = .ground;
                },
                'E' => {
                    scr.cx = 0;
                    scr.lineFeed();
                    self.state = .ground;
                },
                'M' => {
                    scr.reverseIndex();
                    self.state = .ground;
                },
                'c' => {
                    scr.resetAll();
                    self.state = .ground;
                },
                '=', '>' => self.state = .ground,
                else => self.state = .ground,
            },
            .esc_inter => {
                if (self.esc_inter_byte == '#' and b == '8') scr.decaln();
                self.state = .ground;
            },
            .csi => {
                if (b >= '0' and b <= '9') {
                    if (!self.collecting) {
                        self.pushParam();
                        self.collecting = true;
                    }
                    if (self.nparams > 0) {
                        const i = self.nparams - 1;
                        self.params[i] = self.params[i] *| 10 +| (b - '0');
                    }
                } else if (b == ';' or b == ':') {
                    if (!self.collecting) self.pushParam();
                    self.collecting = false;
                } else if (b == '?' or b == '>' or b == '<' or b == '=') {
                    self.prefix = b;
                } else if (b >= 0x20 and b <= 0x2f) {
                    self.inter = b;
                } else if (b >= 0x40 and b <= 0x7e) {
                    self.execCsi(scr, b);
                    self.state = .ground;
                } else {
                    self.state = .ground;
                }
            },
            .osc => switch (b) {
                0x07 => {
                    self.finishOsc(scr);
                    self.state = .ground;
                },
                0x1b => self.state = .osc_esc,
                else => if (self.osc_len < self.osc_buf.len) {
                    self.osc_buf[self.osc_len] = b;
                    self.osc_len += 1;
                },
            },
            .osc_esc => {
                if (b == '\\') self.finishOsc(scr);
                self.osc_len = 0;
                self.state = .ground;
            },
            .string => if (b == 0x1b) {
                self.state = .string_esc;
            },
            .string_esc => {
                self.state = if (b == '\\') .ground else .string;
            },
        }
    }

    fn finishOsc(self: *Parser, scr: *Screen) void {
        const s = self.osc_buf[0..self.osc_len];
        if (s.len >= 2 and (s[0] == '0' or s[0] == '2') and s[1] == ';') {
            scr.setTitle(s[2..]);
        }
        self.osc_len = 0;
    }

    fn param(self: *Parser, i: usize, default: u16) u16 {
        if (i >= self.nparams) return default;
        const v = self.params[i];
        return if (v == 0) default else v;
    }

    fn rawParam(self: *Parser, i: usize, default: u16) u16 {
        if (i >= self.nparams) return default;
        return self.params[i];
    }

    fn execCsi(self: *Parser, scr: *Screen, final: u8) void {
        if (self.prefix == '?') {
            self.privateMode(scr, final);
            return;
        }
        if (self.prefix == '>') {
            if (final == 'c') scr.respond("\x1b[>0;10;0c");
            return;
        }
        if (self.prefix == '<' or self.prefix == '=') return;

        if (self.inter == ' ' and final == 'q') {
            scr.cursor_style = @intCast(@min(self.rawParam(0, 0), 6));
            return;
        }
        if (self.inter == '!' and final == 'p') {
            scr.softReset();
            return;
        }

        switch (final) {
            'A' => scr.cy -|= self.param(0, 1),
            'B' => scr.cy = @min(scr.cy +| self.param(0, 1), scr.rows -| 1),
            'C' => scr.cx = @min(scr.cx +| self.param(0, 1), scr.cols -| 1),
            'D' => scr.cx -|= self.param(0, 1),
            'E' => {
                scr.cy = @min(scr.cy +| self.param(0, 1), scr.rows -| 1);
                scr.cx = 0;
            },
            'F' => {
                scr.cy -|= self.param(0, 1);
                scr.cx = 0;
            },
            'G', '`' => scr.cx = @min(self.param(0, 1) -| 1, scr.cols -| 1),
            'd' => scr.cy = @min(self.param(0, 1) -| 1, scr.rows -| 1),
            'H', 'f' => scr.cup(self.param(0, 1), self.param(1, 1)),
            'I' => scr.tabForward(self.param(0, 1)),
            'J' => scr.eraseDisplay(self.rawParam(0, 0)),
            'K' => scr.eraseLine(self.rawParam(0, 0)),
            'L' => scr.insertLines(self.param(0, 1)),
            'M' => scr.deleteLines(self.param(0, 1)),
            'P' => scr.deleteChars(self.param(0, 1)),
            'S' => scr.scrollRegionUp(self.param(0, 1)),
            'T' => scr.scrollRegionDown(self.param(0, 1)),
            'X' => scr.eraseChars(self.param(0, 1)),
            'Z' => scr.tabBackward(self.param(0, 1)),
            '@' => scr.insertChars(self.param(0, 1)),
            'a' => scr.cx = @min(scr.cx +| self.param(0, 1), scr.cols -| 1),
            'b' => {
                const n = self.param(0, 1);
                if (scr.last_char != 0) {
                    var i: u16 = 0;
                    while (i < n) : (i += 1) scr.put(scr.last_char);
                }
            },
            'c' => scr.respond("\x1b[?1;2c"),
            'e' => scr.cy = @min(scr.cy +| self.param(0, 1), scr.rows -| 1),
            'h' => self.setMode(scr, true),
            'l' => self.setMode(scr, false),
            'm' => self.sgr(scr),
            'n' => {
                switch (self.rawParam(0, 0)) {
                    5 => scr.respond("\x1b[0n"),
                    6 => {
                        var buf: [64]u8 = undefined;
                        const s = std.fmt.bufPrint(
                            &buf,
                            "\x1b[{d};{d}R",
                            .{ scr.cy + 1, scr.cx + 1 },
                        ) catch return;
                        scr.respond(s);
                    },
                    else => {},
                }
            },
            'r' => {
                if (scr.rows == 0) return;
                const top = @min(self.param(0, 1), scr.rows);
                const bottom = @min(self.param(1, scr.rows), scr.rows);
                if (top < bottom) {
                    scr.scroll_top = top - 1;
                    scr.scroll_bottom = bottom - 1;
                    scr.cx = 0;
                    scr.cy = if (scr.origin_mode) scr.scroll_top else 0;
                }
            },
            's' => scr.saveCursor(),
            'u' => scr.restoreCursor(),
            else => {},
        }
    }

    fn privateMode(self: *Parser, scr: *Screen, final: u8) void {
        if (final != 'h' and final != 'l') return;
        const enable = final == 'h';
        var i: usize = 0;
        while (i < self.nparams) : (i += 1) {
            switch (self.params[i]) {
                1 => scr.app_cursor = enable,
                6 => scr.origin_mode = enable,
                7 => scr.autowrap = enable,
                12 => {},
                25 => scr.cursor_visible = enable,
                47, 1047, 1049 => {
                    if (enable) scr.enterAlt() else scr.exitAlt();
                },
                1048 => {
                    if (enable) scr.saveCursor() else scr.restoreCursor();
                },
                1000, 1002, 1003 => {
                    scr.mouse_mode = if (enable) self.params[i] else 0;
                },
                1004 => scr.focus_events = enable,
                1006 => scr.mouse_sgr = enable,
                2004 => scr.bracketed_paste = enable,
                2026 => {},
                else => {},
            }
        }
    }

    fn setMode(self: *Parser, scr: *Screen, enable: bool) void {
        var i: usize = 0;
        while (i < self.nparams) : (i += 1) {
            switch (self.params[i]) {
                4 => scr.insert_mode = enable,
                20 => scr.newline_mode = enable,
                else => {},
            }
        }
    }

    fn extendedColor(self: *Parser, scr: *Screen, start: usize, is_fg: bool) usize {
        if (start + 1 >= self.nparams) return start;
        const mode = self.params[start + 1];
        if (mode == 5) {
            if (start + 2 < self.nparams) {
                const idx: u8 = @intCast(@min(self.params[start + 2], 255));
                if (is_fg) scr.fg = .{ .index = idx } else scr.bg = .{ .index = idx };
                return start + 2;
            }
            return start + 1;
        } else if (mode == 2) {
            if (start + 4 < self.nparams) {
                const r: u8 = @intCast(@min(self.params[start + 2], 255));
                const g: u8 = @intCast(@min(self.params[start + 3], 255));
                const b: u8 = @intCast(@min(self.params[start + 4], 255));
                if (is_fg) {
                    scr.fg = .{ .rgb = .{ .r = r, .g = g, .b = b } };
                } else {
                    scr.bg = .{ .rgb = .{ .r = r, .g = g, .b = b } };
                }
                return start + 4;
            }
            return start + 1;
        }
        return start + 1;
    }

    fn skipExtended(self: *Parser, start: usize) usize {
        if (start + 1 >= self.nparams) return start;
        const mode = self.params[start + 1];
        if (mode == 5) return @min(start + 2, self.nparams - 1);
        if (mode == 2) return @min(start + 4, self.nparams - 1);
        return start + 1;
    }

    fn sgr(self: *Parser, scr: *Screen) void {
        if (self.nparams == 0) {
            scr.resetSgr();
            return;
        }
        var i: usize = 0;
        while (i < self.nparams) : (i += 1) {
            const p = self.params[i];
            switch (p) {
                0 => scr.resetSgr(),
                1 => scr.attrs.bold = true,
                2 => scr.attrs.dim = true,
                3 => scr.attrs.italic = true,
                4, 21 => scr.attrs.underline = true,
                5, 6 => scr.attrs.blink = true,
                7 => scr.attrs.reverse = true,
                8 => scr.attrs.hidden = true,
                9 => scr.attrs.strike = true,
                22 => {
                    scr.attrs.bold = false;
                    scr.attrs.dim = false;
                },
                23 => scr.attrs.italic = false,
                24 => scr.attrs.underline = false,
                25 => scr.attrs.blink = false,
                27 => scr.attrs.reverse = false,
                28 => scr.attrs.hidden = false,
                29 => scr.attrs.strike = false,
                30...37 => scr.fg = .{ .index = @intCast(p - 30) },
                38 => i = self.extendedColor(scr, i, true),
                39 => scr.fg = .default,
                40...47 => scr.bg = .{ .index = @intCast(p - 40) },
                48 => i = self.extendedColor(scr, i, false),
                49 => scr.bg = .default,
                58, 59 => i = self.skipExtended(i),
                90...97 => scr.fg = .{ .index = @intCast(p - 90 + 8) },
                100...107 => scr.bg = .{ .index = @intCast(p - 100 + 8) },
                else => {},
            }
        }
    }
};
