import Component
import Kit

## Five-column digits and a narrow colon on a continuous seven-row dot grid.
Readout := [].{
	glyph = |c| match c {
		48 => ["01110", "10001", "10011", "10101", "11001", "10001", "01110"]
		49 => ["00100", "01100", "00100", "00100", "00100", "00100", "01110"]
		50 => ["01110", "10001", "00001", "00010", "00100", "01000", "11111"]
		51 => ["11110", "00001", "00001", "01110", "00001", "00001", "11110"]
		52 => ["00010", "00110", "01010", "10010", "11111", "00010", "00010"]
		53 => ["11111", "10000", "10000", "11110", "00001", "00001", "11110"]
		54 => ["00110", "01000", "10000", "11110", "10001", "10001", "01110"]
		55 => ["11111", "00001", "00010", "00100", "01000", "01000", "01000"]
		56 => ["01110", "10001", "10001", "01110", "10001", "10001", "01110"]
		57 => ["01110", "10001", "10001", "01111", "00001", "00010", "11100"]
		58 => ["0", "0", "1", "0", "1", "0", "0"]
		_ => ["00000", "00000", "00000", "11111", "00000", "00000", "00000"]
	}
	clock = |value| display(value, 3, 1)
	timer = |value| display(value, 1.8, 0.65)
	display = |value, dot, gap| {
		glyphs = value.to_utf8().map(glyph)
		rows = [0.U64, 1, 2, 3, 4, 5, 6].map(
			|y| {
				bits = Str.join_with(glyphs.map(|g| g.get(y) ?? ""), "0")
				dots = bits.to_utf8().map(|bit| Component.fixed(dot, Component.surface({ color: if (bit == 49) 0xfffdf4ff else 0x363533ff, radius: dot / 2, padding: 0 }, Kit.space)))
				Component.fixed(dot, Component.row(gap, dots))
			},
		)
		width = Str.join_with(glyphs.map(|g| g.first() ?? ""), "0").to_utf8().len().to_f32() * (dot + gap) - gap
		grid = Component.center(width, Component.column(0, [Component.flex(1, Kit.space), Component.fixed(7 * dot + 6 * gap, Component.column(gap, rows)), Component.flex(1, Kit.space)]))
		Component.surface({ color: 0xcccac4ff, radius: 10, padding: 1 }, Component.surface({ color: 0x191918ff, radius: 9, padding: 3 }, grid))
	}
}
