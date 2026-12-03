app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst" }
import pf.Stdin
import pf.Stdout
import Ui
import Theme

point = |word| {
    pair = word.split_on(",")
    { x: F32.from_str(pair.get(0) ?? "") ?? 0, y: F32.from_str(pair.get(1) ?? "") ?? 0 }
}
stroke : Str, F32, U32 -> List(Ui.Item)
stroke = |path, radius, color| {
    points = path.split_on(" ").keep_if(|p| p.contains(",")).map(point)
    var $items = []
    var $prev = points.first() ?? { x: 0.F32, y: 0.F32 }
    for b in points {
        a = $prev
        dx = b.x - a.x
        dy = b.y - a.y
        length = (dx * dx + dy * dy).sqrt()
        if length > 0.01 {
            x = 0 - dy * radius / length
            y = dx * radius / length
            p = { x: a.x + x, y: a.y + y }
            q = { x: a.x - x, y: a.y - y }
            r = { x: b.x + x, y: b.y + y }
            s = { x: b.x - x, y: b.y - y }
            $items = $items.append(Ui.triangle(p,q,r,color)).append(Ui.triangle(r,q,s,color))
        }
        $items = $items.append(Ui.panel(Ui.box(b.x-radius, b.y-radius, 2*radius, 2*radius), radius, color))
        $prev = b
    }
    $items
}
main! = |_args| {
    var $dpi = 1.F32
    var $items = []
    var $cache = Ui.empty_cache
    for! line in Stdin.lines() {
        (_, _, event) = Ui.decode_event(line?)
        $dpi = Ui.backing_scale(event, $dpi)
        if event.starts_with("state ") {
            fields = event.drop_prefix("state ").split_on("\t")
            path = fields.get(1) ?? ""
            drawing = fields.get(0) == Ok("pen")
            var $mesh = []
            for sub in path.split_on("|") {
                if drawing { $mesh = $mesh.concat(stroke(sub, 2.5, Theme.display_lit)) }
                $mesh = $mesh.concat(stroke(sub, if drawing 1.7 else 1.25, Theme.ring))
            }
            label = fields.get(2) ?? ""
            if label != "" {
                anchor = point(fields.get(3) ?? "")
                box = Ui.box(anchor.x, anchor.y, Ui.measure(label, 13) + 12, 22)
                $mesh = $mesh.append(Ui.panel(box, 6, Theme.display)).append(Ui.text(Ui.box(box.x+6,box.y+2,box.w-6,20),13,Theme.display_lit,label))
            }
            $items = $mesh
        }
        (cache, packet) = Ui.frame($items, $dpi, $cache)?
        $cache = cache
        Stdout.write_bytes!(packet)?
    }
    Ok({})
}
