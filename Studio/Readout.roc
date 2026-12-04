import Tokens
import Component
import Kit
import Theme
import View

## Five-column digits and a narrow colon on a continuous seven-row dot grid.
Readout := [].{
	glyph = |c| match c {
		48 => ["01110", "10001", "10001", "10001", "10001", "10001", "01110"]
		49 => ["00100", "01100", "00100", "00100", "00100", "00100", "01110"]
		50 => ["01110", "10001", "00001", "00010", "00100", "01000", "11111"]
		51 => ["01110", "10001", "00001", "00110", "00001", "10001", "01110"]
		52 => ["00010", "00110", "01010", "10010", "11111", "00010", "00010"]
		53 => ["11111", "10000", "10000", "11110", "00001", "00001", "11110"]
		54 => ["00110", "01000", "10000", "11110", "10001", "10001", "01110"]
		55 => ["11111", "00001", "00010", "00100", "01000", "01000", "01000"]
		56 => ["01110", "10001", "10001", "01110", "10001", "10001", "01110"]
		57 => ["01110", "10001", "10001", "01111", "00001", "00010", "01100"]
		58 => ["0", "0", "1", "0", "1", "0", "0"]
		_ => ["00000", "00000", "00000", "11111", "00000", "00000", "00000"]
	}
	clock = |value| Component.column(0, [
		Component.flex(1, Kit.space),
		Component.fixed(39, display(value, 3, 1, Bool.True)),
		Component.flex(1, Kit.space),
	])
	timer = |value| display(value, 1.8, 0.65, Bool.False)
	display = |value, dot, gap, clock_face| {
		glyphs = value.to_utf8().map(glyph)
		rows = [0.U64, 1, 2, 3, 4, 5, 6].map(
			|y| {
				bits = Str.join_with(glyphs.map(|g| g.get(y) ?? ""), "0")
				dots = bits.to_utf8().map(|bit| Component.fixed(dot, Component.surface({ color: if (bit == 49) Theme.display_lit else Theme.display_unlit, radius: dot / 2, padding: 0 }, Kit.space)))
				Component.fixed(dot, Component.row(gap, dots))
			},
		)
		width = F32.max(0, Str.join_with(glyphs.map(|g| g.first() ?? ""), "0").to_utf8().len().to_f32() * (dot + gap) - gap)
		grid = Component.center(width, Component.column(0, [Component.flex(1, Kit.space), Component.fixed(7 * dot + 6 * gap, Component.column(gap, rows)), Component.flex(1, Kit.space)]))
		if clock_face { ..grid, node: View.clock_surface(Theme.display, Tokens.radius.md, grid.node) }
		else Component.surface({ color: Theme.display, radius: Tokens.radius.md, padding: Tokens.space.none }, grid)
	}
}
