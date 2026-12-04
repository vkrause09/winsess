const std = @import("std");

pub const Cell = struct {
    ch: u21 = ' ',
    fg: u8 = 7,
    bg: u8 = 0,
    bold: bool = false,
};

pub const Screen = struct {
    gpa: std.mem.Allocator,
    cols: u16,
    rows: u16,
    cells: []Cell,
    cursor_visible: bool = true,
    cx: u16 = 0,
    cy: u16 = 0,
    fg: u8 = 7,
    bg: u8 = 0,
    bold: bool = false,
    parser: Parser = .{},

    pub fn init(gpa: std.mem.Allocator, cols: u16, rows: u16) !Screen {
        const cells = try gpa.alloc(Cell, @as(usize, cols) * rows);
        @memset(cells, .{});
        return .{ .gpa = gpa, .cols = cols, .rows = rows, .cells = cells };
    }

    pub fn deinit(self: *Screen) void {
        self.gpa.free(self.cells);
    }

    pub fn resize(self: *Screen, cols: u16, rows: u16) !void {
        if (cols == self.cols and rows == self.rows) return;
        const cells = try self.gpa.alloc(Cell, @as(usize, cols) * rows);
        @memset(cells, .{});
        const copy_cols = @min(cols, self.cols);
        const copy_rows = @min(rows, self.rows);
        var y: u16 = 0;
        while (y < copy_rows) : (y += 1) {
            var x: u16 = 0;
            while (x < copy_cols) : (x += 1) {
                cells[@as(usize, y) * cols + x] = self.cells[@as(usize, y) * self.cols + x];
            }
        }
        self.gpa.free(self.cells);
        self.cells = cells;
        self.cols = cols;
        self.rows = rows;
        self.cx = @min(self.cx, cols -| 1);
        self.cy = @min(self.cy, rows -| 1);
    }

    pub fn feed(self: *Screen, bytes: []const u8) void {
        for (bytes) |b| self.parser.byte(self, b);
    }

    fn at(self: *Screen, x: u16, y: u16) *Cell {
        return &self.cells[@as(usize, y) * self.cols + x];
    }

    fn put(self: *Screen, ch: u21) void {
        if (self.cx >= self.cols) {
            self.cx = 0;
            self.cy += 1;
        }
        if (self.cy >= self.rows) self.scrollUp(1);
        if (self.cy >= self.rows) self.cy = self.rows - 1;
        const c = self.at(self.cx, self.cy);
        c.* = .{ .ch = ch, .fg = self.fg, .bg = self.bg, .bold = self.bold };
        self.cx += 1;
    }

    fn scrollUp(self: *Screen, n: u16) void {
        var i: u16 = 0;
        while (i < n) : (i += 1) {
            var y: u16 = 0;
            while (y + 1 < self.rows) : (y += 1) {
                @memcpy(self.cells[@as(usize, y) * self.cols ..][0..self.cols], self.cells[@as(usize, y + 1) * self.cols ..][0..self.cols]);
            }
            @memset(self.cells[@as(usize, self.rows - 1) * self.cols ..][0..self.cols], .{});
            if (self.cy > 0) self.cy -= 1;
        }
    }

    fn eraseDisplay(self: *Screen, mode: u16) void {
        const total = self.cells.len;
        const cur = @as(usize, self.cy) * self.cols + self.cx;
        switch (mode) {
            0 => @memset(self.cells[cur..], .{}), // cursor to end
            1 => @memset(self.cells[0..@min(cur + 1, total)], .{}),
            2, 3 => @memset(self.cells[0..total], .{}),
            else => {},
        }
    }

    fn eraseLine(self: *Screen, mode: u16) void {
        const row = self.cells[@as(usize, self.cy) * self.cols ..][0..self.cols];
        switch (mode) {
            0 => @memset(row[self.cx..], .{}),
            1 => @memset(row[0..@min(@as(usize, self.cx) + 1, row.len)], .{}),
            2 => @memset(row, .{}),
            else => {},
        }
    }

    fn cup(self: *Screen, row: u16, col: u16) void {
        self.cy = if (row == 0) 0 else @min(row - 1, self.rows - 1);
        self.cx = if (col == 0) 0 else @min(col - 1, self.cols - 1);
    }
};

const Parser = struct {
    state: enum { ground, esc, csi } = .ground,
    params: [8]u16 = @splat(0),
    nparams: u8 = 0,
    collecting: bool = false,
    utf8_value: u21 = 0,
    utf8_min: u21 = 0,
    utf8_need: u2 = 0,
    private: bool = false,

    fn utf8Byte(self: *Parser, scr: *Screen, b: u8) void {
        if (self.utf8_need != 0) {
            if ((b & 0xc0) == 0x80) {
                self.utf8_value = (self.utf8_value << 6) | (b & 0x3f);
                self.utf8_need -= 1;

                if (self.utf8_need == 0) {
                    const cp = self.utf8_value;

                    if (cp >= self.utf8_min and
                        cp <= 0x10ffff and
                        !(cp >= 0xd800 and cp <= 0xdfff))
                    {
                        scr.put(cp);
                    } else {
                        scr.put(0xfffd);
                    }
                }
                return;
            }

            // Invalid continuation: replace the incomplete sequence.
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
                '\n' => {
                    scr.cy += 1;
                    if (scr.cy >= scr.rows) scr.scrollUp(1);
                },
                0x08 => { // BS
                    if (scr.cx > 0) scr.cx -= 1;
                },
                '\t' => {
                    const next = @min(((scr.cx / 8) + 1) * 8, scr.cols);
                    while (scr.cx < next) scr.cx += 1;
                },
                else => if (b >= 0x20 and b != 0x7f) self.utf8Byte(scr, b),
            },
            .esc => {
                if (b == '[') {
                    self.state = .csi;
                    self.nparams = 0;
                    self.collecting = false;
                    self.private = false;
                    @memset(&self.params, 0);
                } else self.state = .ground;
            },
            .csi => {
                if (b >= '0' and b <= '9') {
                    if (!self.collecting) {
                        if (self.nparams < self.params.len) self.nparams += 1;
                        self.collecting = true;
                    }
                    if (self.nparams > 0) {
                        const i = self.nparams - 1;
                        self.params[i] = self.params[i] *| 10 +| (b - '0');
                    }
                } else if (b == ';') {
                    // An empty parameter before ';' still counts as a (zero) parameter.
                    if (!self.collecting and self.nparams < self.params.len) self.nparams += 1;
                    self.collecting = false;
                } else if (b >= 0x20 and b <= 0x3f) {
                    if (b == '?') self.private = true;
                } else if (b >= 0x40 and b <= 0x7e) {
                    self.execCsi(scr, b);
                    self.state = .ground;
                } else {
                    self.state = .ground;
                }
            },
        }
    }

    fn param(self: *Parser, i: usize, default: u16) u16 {
        if (i >= self.nparams or self.params[i] == 0) return default;
        return self.params[i];
    }

    fn execCsi(self: *Parser, scr: *Screen, final: u8) void {
        if (self.private) {
            switch (final) {
                'h' => {
                    if (self.param(0, 0) == 25) scr.cursor_visible = true;
                },
                'l' => {
                    if (self.param(0, 0) == 25) scr.cursor_visible = false;
                },
                else => {},
            }
            return;
        }

        switch (final) {
            'A' => scr.cy -|= self.param(0, 1), // CUU
            'B' => scr.cy = @min(scr.cy +| self.param(0, 1), scr.rows -| 1), // CUD
            'C' => scr.cx = @min(scr.cx +| self.param(0, 1), scr.cols -| 1), // CUF
            'D' => scr.cx -|= self.param(0, 1), // CUB
            'H', 'f' => scr.cup(self.param(0, 1), self.param(1, 1)), // CUP
            'J' => scr.eraseDisplay(self.param(0, 0)), // ED
            'K' => scr.eraseLine(self.param(0, 0)), // EL
            'm' => self.sgr(scr), // SGR
            else => {},
        }
    }

    fn sgr(self: *Parser, scr: *Screen) void {
        if (self.nparams == 0) {
            scr.fg = 7;
            scr.bg = 0;
            scr.bold = false;
            return;
        }
        var i: usize = 0;
        while (i < self.nparams) : (i += 1) {
            const p = self.params[i];
            switch (p) {
                0 => {
                    scr.fg = 7;
                    scr.bg = 0;
                    scr.bold = false;
                },
                1 => scr.bold = true,
                22 => scr.bold = false,
                30...37 => scr.fg = @intCast(p - 30),
                39 => scr.fg = 7,
                40...47 => scr.bg = @intCast(p - 40),
                49 => scr.bg = 0,
                90...97 => scr.fg = @intCast(p - 90 + 8),
                100...107 => scr.bg = @intCast(p - 100 + 8),
                else => {},
            }
        }
    }
};
