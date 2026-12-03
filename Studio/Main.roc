app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst" }
import pf.Env
import pf.Path
import pf.Cmd
import pf.OsStr
import Shadcn
import Component
import Kit
import Theme
import Ui
import View

Session : { folder : Str, title : Str, order : U64, video : Bool }
Action : [Dismiss, Home, Library, ShowEdit, Moment(U64), More, Sync, Refresh, Select(U64), Scroll(F32), Height(F32), Section(Bool), Edit(Str), Save, Record, Settings, Reveal, Play, CopyText, CopyImages, Trash, CancelTrash, ConfirmTrash]
MomentData : { speech : Str, file : Str, time : Str }
Model : { home : Bool, resources : Str, editing : Bool, more : Bool, moment : U64, moments : List(MomentData), confirming : Bool, strings : Dict(Str, Str), rtl : Bool, root : Str, sessions : List(Session), offset : F32, height : F32, captures : Bool, selected : U64, document : Str, saved : Str, notice : Str, request : [Idle, Load, Check, Read, Write, Launch, Preferences, Folder, Movie, Copy(Str)] }

tr = |m, key| m.strings.get(key) ?? key

update : Model, Action -> Model
update = |m, action| match action {

    Dismiss => { ..m, more: Bool.False, confirming: Bool.False }
    Home => { ..m, home: Bool.True }
    Library => { ..m, home: Bool.False }
    ShowEdit => { ..m, editing: Bool.True, more: Bool.False }
    More => { ..m, more: !m.more, confirming: Bool.False }
    Moment(i) => { ..m, moment: i }
	Sync => { ..m, request: Check }
	Refresh => if (m.document == m.saved) { ..m, request: Load } else { ..m, notice: tr(m, "Enregistrez les modifications avant d’actualiser.") }
	Select(n) => if (m.document == m.saved) { ..m, selected: n, home: Bool.False, confirming: Bool.False, request: Read } else { ..m, notice: tr(m, "Enregistrez les modifications avant de changer de session.") }
    Scroll(offset) => { ..m, offset }
    Height(height) => { ..m, height }
    Section(captures) => { ..m, captures }

	Edit(value) => { ..m, document: value }
	Save => { ..m, request: Write }
	Record => { ..m, request: Launch }
	Settings => { ..m, request: Preferences }
	Reveal => { ..m, request: Folder, more: Bool.False }
	Play => { ..m, request: Movie }
    CopyText => { ..m, request: Copy("text") }
    CopyImages => { ..m, request: Copy("images"), more: Bool.False }
    Trash => { ..m, confirming: Bool.True }
    CancelTrash => { ..m, more: Bool.False, confirming: Bool.False }
    ConfirmTrash => { ..m, request: Copy("trash"), more: Bool.False, confirming: Bool.False }
}

parse = |raw| {
    var $list = []
    var $current = { speech: "", file: "", time: "" }
    for line in raw.split_on("\n") {
        if line.starts_with("## ") {
            if $current.speech != "" or $current.file != "" { $list = $list.append($current) }
            parts = line.split_on("(")
            time = if parts.len() > 1 (parts.last() ?? "").drop_suffix(")") else ""
            $current = { speech: "", file: "", time }
        } else if line.starts_with("![") {
            ref = (line.split_on("](").last() ?? "").drop_suffix(")").drop_prefix("<").drop_suffix(">")
            name = (ref.split_on("/").last() ?? "").drop_suffix(".png")
            digits = name.to_utf8()
            if !digits.is_empty() and digits.all(|c| c >= 48 and c <= 57) {
                $current = { ..$current, file: name.concat(".png") }
            }
        } else if line != "" and !line.starts_with("# Annotations vocales — ") and !line.starts_with("- ") and !line.starts_with("[Lire la vidéo]") and !line.starts_with("> ") {
            $current = { ..$current, speech: if $current.speech == "" line else $current.speech.concat(" ").concat(line) }
        }
    }
    if $current.speech != "" or $current.file != "" { $list = $list.append($current) }
    $list
}

display_date = |title| {
    parts = title.split_on("_")
    clock = (parts.get(1) ?? "").split_on("-")
    if clock.len() < 2 { return title }
    (parts.get(0) ?? "").concat("   ·   ").concat(clock.get(0) ?? "").concat(":").concat(clock.get(1) ?? "").concat(if clock.len() > 2 ":".concat(clock.get(2) ?? "") else "")
}
load_doc! = |m| match m.sessions.get(m.selected) {
	Ok(session) => {
		folder = Path.utf8(session.folder)
		content = Path.read_utf8!(folder.join("spec.md")) ?? (Path.read_utf8!(folder.join("session.md")) ?? "")
		{ ..m, document: content, saved: content, editing: Bool.False, more: Bool.False, moment: 0, moments: parse(content), captures: Bool.False }
	}
	Err(_) => { ..m, document: "", saved: "", moments: [], moment: 0 }
}

perform! = |model| {
	m = { ..model, request: Idle }
	match model.request {
		Idle => m
		Read => load_doc!({ ..m, notice: "" })
		Load | Check => {
			files = Path.list!(Path.utf8(m.root)) ?? []
			var $sessions = []
			for entry in files {
				title = (entry.filename() ?? entry).to_str() ?? ""
				folder = Path.utf8(m.root).join(title)
				if Path.is_file!(folder.join("session.md")) ?? Bool.False {
					digits = title.to_utf8().keep_if(|c| c >= 48 and c <= 57)
					stamp = U64.from_str(Str.from_utf8(digits) ?? "") ?? 0
					order = if (digits.len() == 14) stamp * 1000 else stamp
					video = Path.is_file!(folder.join("ecran.mov")) ?? Bool.False
					$sessions = $sessions.append({ folder: folder.to_str() ?? "", title, order, video })
				}
			}
			sorted = $sessions.sort_with(|a, b| if (a.order > b.order) Before else if (a.order < b.order) After else Same)
			if model.request == Check {
				if sorted == m.sessions { return m }
				if m.document != m.saved { return { ..m, notice: tr(m, "Nouvelle session disponible. Enregistrez vos modifications, puis actualisez.") } }
			}
			selected = match m.sessions.get(m.selected) {
                Ok(previous) => sorted.find_first_index(|entry| entry.folder == previous.folder) ?? 0
                Err(_) => 0
            }
            first = (m.offset / 34).floor_to_u64_try() ?? 0
            offset = if m.offset <= 0 0 else match m.sessions.get(first) {
                Ok(anchor) => (sorted.find_first_index(|entry| entry.folder == anchor.folder) ?? first).to_f32()*34 + m.offset-first.to_f32()*34
                Err(_) => m.offset
            }
            next = { ..m,sessions:sorted,selected,offset,confirming:Bool.False,notice:"" }
            if model.request == Check and m.sessions.get(m.selected).is_ok() and sorted.get(selected).map_ok(|entry| entry.folder) == m.sessions.get(m.selected).map_ok(|entry| entry.folder) { next } else { load_doc!(next) }
		}
		Write => match m.sessions.get(m.selected) {
			Ok(s) => {
				result = Path.write_utf8!(Path.utf8(s.folder).join("spec.md"), m.document)
				if (result.is_ok()) { ..m, saved: m.document, moments: parse(m.document), editing: Bool.False, notice: tr(m, "Spécification enregistrée.") } else { ..m, notice: tr(m, "Écriture impossible.") }
			}
			Err(_) => m
		}
		Launch | Preferences => {
			exe = Env.exe_path!() ?? Path.utf8("")
			recorder = (exe.parent() ?? exe).join("Bulles.app").to_str() ?? ""
			route = if (model.request == Preferences) "bulles://settings" else "bulles://video-spec"
			result = Cmd.new("/usr/bin/open").args(["-a", OsStr.utf8(recorder), OsStr.utf8(route)]).run!()
			ok = match result { Ok(output) => output.require_success().is_ok(), Err(_) => Bool.False }
			{ ..m, notice: if (ok and model.request == Preferences) "" else if (ok) tr(m, "Confirmez la capture dans Bulles, puis cliquez sur Stylo dans le panneau flottant.") else tr(m, "Impossible d’ouvrir l’enregistreur.") }
		}
        Copy(kind) => match m.sessions.get(m.selected) {
            Ok(s) => {
                exe = Env.exe_path!() ?? Path.utf8("")
                helper = (exe.parent() ?? exe).join("Bulles.app/Contents/MacOS/Bulles").to_str() ?? ""
                result = Cmd.new(OsStr.utf8(helper)).args(["--session-action", OsStr.utf8(kind), OsStr.utf8(s.folder)]).run!()
                ok = match result { Ok(output) => output.require_success().is_ok(), Err(_) => Bool.False }
                if ok and kind == "trash" {
                    remaining = m.sessions.keep_if(|entry| entry.folder != s.folder)
                    index = U64.min(m.selected, remaining.len().minus_saturated(1))
                    load_doc!({ ..m, selected: index, sessions: remaining, notice: "" })
                } else { ..m, notice: if ok tr(m, if kind == "text" "Texte copié" else "Captures copiées") else tr(m, "Fichier indisponible pour cette session.") }
            }
            Err(_) => m
        }
        Folder | Movie => match m.sessions.get(m.selected) {
			Ok(s) => {
				path = if (model.request == Movie) Path.utf8(s.folder).join("ecran.mov").to_str() ?? "" else s.folder
				result = Cmd.new("/usr/bin/open").arg(OsStr.utf8(path)).run!()
				ok = match result { Ok(output) => output.require_success().is_ok(), Err(_) => Bool.False }
				{ ..m, notice: if (ok) "" else tr(m, "Fichier indisponible pour cette session.") }
			}
			Err(_) => m
		}
	}
}

text = |s, size, color| Shadcn.typography({ text: s, size, color })
space = |h| Component.fixed(h, Kit.space)
action_button = |s, primary, action| Shadcn.button({ label: s, primary, on_press: action })
nav = |s, selected, action| Component.press(View.nav("", s, selected), action)
picture = |path| Component.plain(View.picture(path))
landing = |m| {
    heading = Component.column(0,[Component.fixed(60,text(tr(m, "Montre ce que"), 55, 0xfff3e9ff)), Component.fixed(68,text(tr(m, "tu veux changer."),55,0xfff3e9ff))])
    capture = Component.surface({ color: 0xf4c4bc45, radius: 18, padding: 1 },
        Component.surface({ color: 0x19121cd9, radius: 17, padding: 17 }, Component.row(12, [
            Component.flex(1, Component.column(1, [
                Component.fixed(26, text(tr(m, "Capture commentée"), 19, 0xfff3e9ff)),
                Component.fixed(20, text(tr(m, "Écran, micro et stylo"), 13, 0xd8c5d1ff)),
            ])),
            Component.fixed(138, Component.press(View.pill("",tr(m, "Enregistrer")), Record)),
        ])))
    recent = match m.sessions.first() {
        Ok(session) => Component.row(12, [Component.fixed(180, text(tr(m, "Dernière session"), 13, 0xd1c1caff)), Component.fixed(200, nav(display_date(session.title), Bool.False, Select(0))), Component.flex(1, Kit.space)])
        Err(_) => Kit.space
    }
    hero = Component.column(10, [
        Component.fixed(40, Component.row(8, [
            Component.fixed(37, picture(m.resources.concat("/AppIcon.icns"))), Component.flex(1, text("Bulles", 27, 0xfff3e9ff)),
            Component.fixed(88, nav(tr(m, "Sessions"), Bool.False, Library)), Component.fixed(128, nav(tr(m, "Réglages…"), Bool.False, Settings)),
        ])),
        Component.flex(1, Kit.space),
        Component.fixed(135, heading),
        Component.fixed(85, Component.row(0,[Component.flex(7,capture),Component.flex(3,Kit.space)])),
        Component.flex(1, Kit.space),
        Component.fixed(30, recent),
        Component.fixed(16, text(m.notice, 12, Theme.muted)),
    ])
    Component.backdrop(m.resources.concat("/StudioArtwork.jpg"), Component.surface({ color: 0x110d171c, radius: 0, padding: 48 }, hero))
}
ink : U32
ink = 0x181817ff
muted : U32
muted = 0x676762ff
paper : U32
paper = 0xf6f6f4ff
accent : U32
accent = 0xc44319ff
aligned = |label, size, color, centered| {
    line = text(label,size,color)
    body = if centered Component.center(Ui.measure(label,size)+2,line) else line
    Component.column(0,[Component.flex(1,Kit.space),Component.fixed(size*1.45,body),Component.flex(1,Kit.space)])
}
chip = |s, bg, fg, msg| Component.clickable(Component.surface({ color: bg, radius: 8, padding: 0 }, aligned(s,14,fg,Bool.True)), msg)
side_link = |s,bg,fg,msg| Component.clickable(Component.surface({ color: bg, radius: 8, padding: 0 },Component.row(0,[Component.fixed(8,Kit.space),Component.flex(1,aligned(s,14,fg,Bool.False))])),msg)
view : Model -> Component(Action)
view = |m| Component.listen(session_view(m),"height",|s| Height(F32.from_str(s) ?? m.height))
session_view = |m| {
    if m.home { return Component.listen(Component.themed(landing(m)), "refresh", |_| Sync) }
    # Fixed header, footer, gaps and padding occupy 300 points in the rail.
    history = Shadcn.virtual_list({ count: m.sessions.len(), height: F32.max(0,m.height-300), row_height: 34.F32, offset: m.offset, on_scroll: |v| Scroll(v),
        row_at: |index,height| {
            session = m.sessions.get(index) ?? { title: "", folder: "", video: Bool.False, order: 0 }
            fill = if index == m.selected 0xe1e1dcff else 0x00000000
            row = if height >= 19 side_link(display_date(session.title),fill,ink,Select(index)) else Component.clickable(Component.surface({color:fill,radius:4,padding:0},Kit.space),Select(index))
            Component.keyed(row,session.title)
        },
    })
    rail = Component.surface({ color: 0xf1f1eeff, radius: 0, padding: 20 }, Component.column(6, [
        Component.fixed(34, Component.row(8, [Component.fixed(34, picture(m.resources.concat("/AppIcon.icns"))), Component.flex(1, text("Bulles", 24, ink))])),
        Component.fixed(31, side_link(tr(m,"Studio"),0x00000000,muted,Home)), space(4), Component.fixed(36, chip(tr(m, "Nouvelle capture"),ink,paper,Record)),
        space(20), Component.fixed(20, Component.row(0,[Component.fixed(8,Kit.space),Component.flex(1,text(tr(m,"Sessions"),13,muted))])),
    ].append(Component.flex(1,history)).concat([ Component.fixed(1, Shadcn.separator),
        Component.fixed(30, side_link(tr(m, "Actualiser"),0x00000000,muted,Refresh)), Component.fixed(30, side_link(tr(m, "Réglages de Bulles"),0x00000000,muted,Settings))])))
    content = match m.sessions.get(m.selected) {
        Err(_) => Component.column(12, [
            Component.flex(1, Component.surface({ color: Theme.sunk, radius: 16, padding: 2 }, picture(m.resources.concat("/StudioArtwork.jpg")))),
            space(4), Component.fixed(45, text(tr(m, "Votre première spécification"), 32, ink)),
            Component.fixed(44, text(tr(m, "Enregistrez l’écran, expliquez la modification et entourez la zone concernée."), 16, muted)),
            Component.fixed(40, Component.row(0, [Component.fixed(214, chip(tr(m, "Nouvelle capture"),ink,paper,Record)), Component.flex(1, Kit.space)])),
        ])
        Ok(s) => {
            n = m.moments.get(m.moment) ?? { speech: "", file: "", time: "" }
            header = Component.row(8, [Component.flex(1, aligned(tr(m, "Spécification"),30,ink,Bool.False)),
                Component.fixed(114, chip(tr(m, if m.editing "Enregistrer" else "Modifier"),0xe8e8e4ff,ink,if m.editing Save else ShowEdit)),
                Component.fixed(42, Component.menu_anchor(Component.clickable(Component.surface({ color: 0xe8e8e4ff,radius: 8,padding: 0 },Component.center(18,Component.column(0,[
                    Component.flex(1,Kit.space),
                    Component.fixed(4,Component.horizontal({ gap: 3,children: [0,1,2].map(|_| Component.surface({ color: ink,radius: 2,padding: 0 },Kit.space)) })),
                    Component.flex(1,Kit.space),
                ]))), More)))])
            has_shots = m.moments.any(|note| note.file != "")
            tabs = Shadcn.tabs({ value: m.captures, on_change: |v| Section(v), options: [{key:"speech",label:tr(m,"Transcription"),value:Bool.False}].concat(if has_shots [{key:"shots",label:tr(m,"Captures d’écran"),value:Bool.True}] else []) })
            display = if m.editing [Component.flex(1, Shadcn.textarea({ value: m.document, on_change: |v| Edit(v) }))]
                                else if !m.captures {
                    speech = Str.join_with(m.moments.map(|note| note.speech).keep_if(|line| line != ""),"\n\n")
                    [Component.flex(1, Component.surface({ color: 0xfdfdfbff, radius: 10, padding: 22 },text(speech,17,ink)))]
                } else {
                    var $i = (m.moment // 4) * 4
                    var $tiles = []
                    for moment in m.moments.drop_first($i).take_first(4) {
                        chosen = $i == m.moment
                        tile = Component.surface({ color: if chosen 0xffdfcfff else 0xe8e8e4ff, radius: 8, padding: 10 }, Component.column(3, [
                            Component.fixed(19, text(if moment.time == "" tr(m,"Sans capture") else moment.time, 12, if chosen accent else muted)),
                            Component.fixed(22,text(if moment.file == "" tr(m,"Transcription") else moment.file,15,ink)),
                        ]))
                        $tiles = $tiles.append(Component.flex(1,Component.clickable(tile,Moment($i))))
                        $i = $i + 1
                    }
                    timeline = Component.row(12, $tiles)
                    shot = Component.surface({ color: 0xe7e9e2ff, radius: 12, padding: 12 },Component.column(8,[
                        Component.fixed(22,aligned(n.file,14,muted,Bool.False)),
                        Component.flex(1,Component.plain(View.picture_top(s.folder.concat("/").concat(n.file)))),
                    ]))
                    next = m.moments.get(m.moment+1) ?? { speech: "", file: "", time: "" }
                    continuation = if n.file != "" and next.file == "" and next.time == "" and next.speech != "" [
                        Component.fixed(22,aligned(tr(m,"Sans capture"),14,muted,Bool.False)),
                        Component.flex(1,text(next.speech,17,ink)),
                    ] else []
                    transcript = Component.surface({ color: if m.moments.len() == 1 and n.file == "" paper else 0xfffffcff, radius: 12, padding: if m.moments.len() == 1 and n.file == "" 0 else 12 },Component.column(8,[
                        Component.fixed(22,aligned(tr(m,"Transcription"),14,muted,Bool.False)),
                        Component.flex(2,text(n.speech,17,ink)),
                    ].concat(continuation)))
                    range = if m.moments.len() > 4 Component.row(5, [Component.fixed(32,chip("‹",0xe8e8e4ff,ink,Moment(m.moment.minus_saturated(4)))),Component.fixed(32,chip("›",0xe8e8e4ff,ink,Moment(U64.min(m.moment+4,m.moments.len()-1))))]) else Kit.space
                    (if m.moments.len() <= 1 [] else [
                        Component.fixed(28,Component.row(8,[Component.flex(1,text(tr(m,"Annotations"),15,muted)),Component.fixed(72,range)])),
                        Component.fixed(62,timeline),
                    ]).append(Component.flex(1,if n.file == "" transcript else Component.row(12,[Component.flex(1,shot),Component.flex(1,transcript)])))
                }
            date = Component.row(8,[Component.fixed(4,Component.surface({ color: accent,radius: 2,padding: 0 },Kit.space)),Component.flex(1,aligned(display_date(s.title),13,muted,Bool.False))])
            controls = Component.row(8,[Component.fixed(if has_shots 238 else 132,tabs),Component.flex(1,Kit.space),Component.fixed(138,chip(tr(m,"Copier le texte"),ink,paper,CopyText))].concat(if s.video [Component.fixed(115,chip(tr(m,"Lire la vidéo"),0xe8e8e4ff,ink,Play))] else []))
            Component.column(14,[Component.fixed(18,date), Component.fixed(42,header),Component.fixed(1,Kit.separator)].concat(if m.editing [] else [Component.fixed(36,controls)]).concat(display))
        }
    }
    main = Component.surface({ color: paper, radius: 0, padding: 30 }, Component.column(8, [Component.flex(1,content)].concat(if m.notice == "" [] else [Component.fixed(20,text(m.notice,13,muted))])))
    base = Component.row(0, if m.rtl [Component.flex(1,main),Component.fixed(230,rail)] else [Component.fixed(230,rail),Component.flex(1,main)])
    has_images = m.moments.any(|note| note.file != "")
    items = if m.confirming [side_link(tr(m,"Annuler"),paper,ink,CancelTrash),side_link(tr(m,"Mettre à la corbeille"),paper,accent,ConfirmTrash)]
        else [side_link(tr(m, if has_images "Voir les captures" else "Ouvrir le dossier"),paper,ink,Reveal)].concat(if has_images [side_link(tr(m,"Copier les images"),paper,ink,CopyImages)] else []).append(side_link(tr(m,"Mettre à la corbeille"),paper,accent,Trash))
    menu = Component.surface({ color: 0xc9ccc5ff,radius: 9,padding: 1 },Component.surface({ color: paper,radius: 8,padding: 4 }, Component.column(1,items.map(|c| Component.flex(1,c)))))
    screen = if m.more Component.listen(Component.popup(base,menu,218,if items.len() == 2 82 else 118,Dismiss),"escape",|_| Dismiss) else base
    Component.listen(screen, "refresh", |_| Sync)
}
main! = |args| {
	home = Env.var_str!("HOME") ?? ""
	root = Env.var_str!("BULLES_SESSIONS") ?? home.concat("/Bulles")
	language = Env.var_str!("ROC_INTERFACE_LANGUAGE") ?? "fr"
	exe = Env.exe_path!() ?? Path.utf8("")
	table = Path.read_utf8!((exe.parent() ?? exe).join("Interface.tsv")) ?? ""
	rows = table.split_on("\n")
	header = (rows.get(0) ?? "").split_on("\t")
	column = header.find_first_index(|v| v == language) ?? 1
	var $strings = Dict.empty()
	for row in rows.drop_first(1) {
		cells = row.split_on("\t")
		if cells.len() == 8 {
			$strings = $strings.insert(cells.get(0) ?? "", cells.get(column) ?? "")
		}
	}
	initial : Model
	initial = { home: Bool.True, resources: (exe.parent() ?? exe).to_str() ?? "", editing: Bool.False, more: Bool.False, moment: 0, moments: [], confirming: Bool.False, strings: $strings, rtl: language == "ar", root, sessions: [], offset: 0, height: 660, captures: Bool.False, selected: 0, document: "", saved: "", notice: "", request: Load }
	Component.run_with!(perform!(initial), view, update, args.contains("--inspect"), perform!)
}
