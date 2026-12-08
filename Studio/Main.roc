app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst" }
import pf.Stderr
import pf.Env
import pf.Path
import pf.Cmd
import pf.OsStr
import Shadcn
import Tokens
import Component
import Kit
import Theme
import Ui
import View
import Readout
import I18n

Session : { folder : Str, title : Str, order : U64, video : Bool, markers : List(Str) }
Action : [RecordingState(Str), Language(Str), Dismiss, Cue(U64), SpeechScroll(U64), Moment(U64), More, Sync(Str), Select(U64), Scroll(F32), Height(F32), Width(F32), VideoAction(Str), Record, Settings, CleanHistory, Reveal, CopySession, Trash, CancelTrash, ConfirmTrash]
MomentData : { speech : Str, file : Str, time : Str, id : Str, ms : Str }
Model : { recording : Str, table : Str, resources : Str, more : Bool, moment : U64, moments : List(MomentData), confirming : Bool, strings : Dict(Str, Str), rtl : Bool, root : Str, sessions : List(Session), offset : F32, height : F32, width : F32, speech_offset : U64, revision : U64, video_command : Str, selected : U64, notice : Str, request : [Idle, Load, Check, Added(List(Str)), Read, Launch, Clean, Preferences, Folder, Copy(Str)] }

tr = |m, key| m.strings.get(key) ?? key

update : Model, Action -> Model
update = |m, action| match action {

    RecordingState(value) => { ..m, recording: value }
    Language(code) => { ..m, strings:I18n.strings(m.table,code),rtl:code == "ar",notice:"" }
    Dismiss => { ..m, more: Bool.False, confirming: Bool.False }
    More => { ..m, more: !m.more, confirming: Bool.False }
    Cue(i) => if i < m.moments.len() and i != m.moment { ..m, moment:i,speech_offset:0 } else m
    SpeechScroll(offset) => { ..m, speech_offset:offset }
    Moment(i) => { ..m, moment:i,speech_offset:0,revision:m.revision+1,video_command:"seek" }
	Sync(names) => { ..m, request: if names.is_empty() Check else Added(names.split_on(",")) }
	Select(n) => { ..m, selected: n, confirming: Bool.False, request: Read }
    Scroll(offset) => { ..m, offset }
    Width(width) => { ..m,width }
    Height(height) => { ..m, height }
    VideoAction(cmd) => { ..m, revision:m.revision+1,video_command:cmd }

	Record => { ..m, request: Launch }
	CleanHistory => { ..m, request: Clean }
	Settings => { ..m, request: Preferences }
	Reveal => { ..m, request: Folder, more: Bool.False }
    CopySession => { ..m, request: Copy("session"), more: Bool.False }
    Trash => { ..m, confirming: Bool.True }
    CancelTrash => { ..m, more: Bool.False, confirming: Bool.False }
    ConfirmTrash => { ..m, request: Copy("trash"), more: Bool.False, confirming: Bool.False }
}

parse = |raw| {
    var $list = []
    var $current = { speech: "", file: "", time: "", id:"rest",ms:"" }
    for line in raw.split_on("\n") {
        if line.starts_with("## ") {
            if $current.speech != "" or $current.file != "" { $list = $list.append($current) }
            parts = line.split_on("(")
            time = if parts.len() > 1 (parts.last() ?? "").drop_suffix(")") else ""
            $current = { speech: "", file: "", time, id:if time == "" "rest" else ((line.drop_prefix("## ").split_on(" · ").first()) ?? ""),ms:"" }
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
		edited = Path.read_utf8!(folder.join("spec.md")) ?? ""
		content = if edited.trim().is_empty() (Path.read_utf8!(folder.join("session.md")) ?? "") else edited
		var $notes = []
        helper = Path.utf8(m.resources).join("../Helpers/SessionIndex").to_str() ?? ""
        result = Cmd.new(OsStr.utf8(helper)).args(["--speech-cues",session.folder].map(OsStr.utf8)).run!()
        var $cues = Dict.empty()
        lines = match result { Ok(out) => out.stdout_utf8_lossy().split_on("\n"), Err(_) => [] }
        for line in lines {
            fields = line.split_on("\t")
            if fields.len() == 2 { $cues = $cues.insert(fields.first() ?? "",fields.last() ?? "") }
        }
        for note in parse(content) {
            exists = if note.file == "" Bool.False else (Path.is_file!(folder.join(note.file)) ?? Bool.False)
            start = $cues.get(note.id) ?? (if note.time == "" "" else (elapsed(note.time)*1000).to_str())
            $notes = $notes.append({ ..note, ms:start,file:if exists note.file else "" })
        }
        { ..m, more: Bool.False, moment: 0, moments: $notes, speech_offset:0,video_command:"" }
	}
	Err(_) => { ..m, moments: [], moment: 0 }
}

perform! = |model| {
	m = { ..model, request: Idle }
	match model.request {
		Idle => m
		Read => load_doc!({ ..m, notice: "" })
		Load | Check | Added(_) => {
            incremental = match model.request { Added(_) => Bool.True, _ => Bool.False }
            names = match model.request {
                Added(ids) => ids.keep_if(|id| id.to_utf8().len() <= 32 and !id.is_empty() and id.to_utf8().all(|c| (c >= 48 and c <= 57) or c == 45 or c == 95))
                _ => (Path.list!(Path.utf8(m.root)) ?? []).map(|entry| (entry.filename() ?? entry).to_str() ?? "")
            }
            var $sessions = if incremental m.sessions.keep_if(|s| !names.contains(s.title)) else []
            helper = Path.utf8(m.resources).join("../Helpers/SessionIndex").to_str() ?? ""
            args = ["--annotation-index",m.root].concat(if incremental names else [])
            index_result = Cmd.new(OsStr.utf8(helper)).args(args.map(OsStr.utf8)).run!()
            index_lines = match index_result { Ok(out) => out.stdout_utf8_lossy().split_on("\n"), Err(_) => [] }
            var $index = Dict.empty()
            for line in index_lines {
                pair = line.split_on("\t")
                if pair.len() == 2 { $index = $index.insert(pair.first() ?? "",pair.last() ?? "") }
            }
            for title in names {
				folder = Path.utf8(m.root).join(title)
				video = Path.is_file!(folder.join("ecran.mov")) ?? Bool.False
				if video or (Path.is_file!(folder.join("session.md")) ?? Bool.False) {
					digits = title.to_utf8().keep_if(|c| c >= 48 and c <= 57)
					stamp = U64.from_str(Str.from_utf8(digits) ?? "") ?? 0
					order = if (digits.len() == 14) stamp * 1000 else stamp
					markers = match $index.get(title) {
                        Ok(csv) => csv.split_on(",").keep_if(|v| !v.is_empty())
                        Err(_) => (Path.read_utf8!(folder.join("session.md")) ?? "").split_on("\n").keep_if(|v| v.starts_with("## ") and v.ends_with(")") and v.contains(" · ")).map(|v| (elapsed((v.split_on("(").last() ?? "").drop_suffix(")"))*1000).to_str())
                    }
                    $sessions = $sessions.append({ folder: folder.to_str() ?? "", title, order, video, markers })
				}
			}
			sorted = $sessions.sort_with(|a, b| if (a.order > b.order) Before else if (a.order < b.order) After else Same)
			selected_updated = incremental and names.contains((m.sessions.get(m.selected).map_ok(|s| s.title)) ?? "")
			if model.request != Load and !selected_updated {
				if sorted == m.sessions { return m }
			}
			selected = match m.sessions.get(m.selected) {
                Ok(previous) => sorted.find_first_index(|entry| entry.folder == previous.folder) ?? 0
                Err(_) => 0
            }
            first = (m.offset / Tokens.activity.row_height).floor_to_u64_try() ?? 0
            offset = if m.offset <= 0 0 else match m.sessions.get(first) {
                Ok(anchor) => (sorted.find_first_index(|entry| entry.folder == anchor.folder) ?? U64.min(first,sorted.len().minus_saturated(1))).to_f32()*Tokens.activity.row_height + m.offset-first.to_f32()*Tokens.activity.row_height
                Err(_) => m.offset
            }
            next = { ..m,sessions:sorted,selected,offset,confirming:Bool.False,notice:"" }
            if model.request != Load and !selected_updated and m.sessions.get(m.selected).is_ok() and sorted.get(selected).map_ok(|entry| entry.folder) == m.sessions.get(m.selected).map_ok(|entry| entry.folder) { next } else { load_doc!(next) }
		}
		Launch => {
            Stderr.line!(if m.recording == "idle" "action:record" else "action:stop") ?? {}
            { ..m, notice:"" }
        }
        Clean => {
            Stderr.line!("action:clean-history") ?? {}
            m
        }
        Preferences => {
			exe = Env.exe_path!() ?? Path.utf8("")
			recorder = (exe.parent() ?? exe).join("../..").to_str() ?? ""
			route = "bulles://settings"
			result = Cmd.new("/usr/bin/open").args(["-a", OsStr.utf8(recorder), OsStr.utf8(route)]).run!()
			ok = match result { Ok(output) => output.require_success().is_ok(), Err(_) => Bool.False }
			{ ..m, notice: if ok "" else tr(m, "Impossible d’ouvrir l’enregistreur.") }
		}
        Copy(kind) => match m.sessions.get(m.selected) {
            Ok(s) => {
                if kind == "session" {
                    sent = Stderr.line!("action:copy-session ".concat(s.title))
                    return { ..m, notice:match sent { Ok(_) => "", Err(_) => tr(m,"Fichier indisponible pour cette session.") } }
                }
                exe = Env.exe_path!() ?? Path.utf8("")
                helper = (exe.parent() ?? exe).join("../MacOS/Window").to_str() ?? ""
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
        Folder => match m.sessions.get(m.selected) {
			Ok(s) => {
				path = s.folder
				result = Cmd.new("/usr/bin/open").arg(OsStr.utf8(path)).run!()
				ok = match result { Ok(output) => output.require_success().is_ok(), Err(_) => Bool.False }
				{ ..m, notice: if (ok) "" else tr(m, "Fichier indisponible pour cette session.") }
			}
			Err(_) => m
		}
	}
}

text = |s, size, color| Shadcn.typography({ text: s, size, color })
page_title = |s| Shadcn.weighted_text({ value: s, size: Tokens.font.heading, color: Theme.text, weight: 500, tracking: -0.022 })
space = |h| Component.fixed(h, Kit.space)
ink : U32
ink = Theme.text
muted : U32
muted = Theme.muted
paper : U32
paper = Theme.background
accent : U32
accent = Theme.brand
aligned = |label, size, color, centered| {
    line = text(label,size,color)
    body = if centered Component.center(Ui.measure(label,size)+2,line) else line
    Component.column(Tokens.space.none,[Component.flex(1,Kit.space),Component.fixed(size*1.45,body),Component.flex(1,Kit.space)])
}
session_clock = |title| {
    parts = (title.split_on("_").get(1) ?? "").split_on("-")
    if parts.len() >= 3 Str.join_with(parts.take_first(3),":") else "--:--:--"
}
plate = |child| {
    face = { ..child, node: View.gradient_surface(Theme.surface,Theme.side,Tokens.radius.xl-Tokens.space.hairline,Tokens.space.four,child.node) }
    Component.surface({color:Theme.edge,radius:Tokens.radius.xl,padding:Tokens.space.hairline},face)
}
chip = |s,msg| Shadcn.keycap({label:s,state:Command,on_press:msg})
record_button = |m| Shadcn.keycap({label: if m.recording == "idle" tr(m,"Nouvelle capture") else tr(m,"Arrêter").concat("   ·   ").concat(m.recording),state:Accent,on_press:Record})
# Annotation timestamps are relative to the original recording.
elapsed = |time| time.split_on(":").take_first(3).fold(0.U64,|total,part| total*60+U64.min(9999,U64.from_str(part) ?? 0))
settings_button = |m| Shadcn.icon_button({ path:m.resources.concat("/SettingsGear.png"), size:32, icon_size:16, on_press:Settings })
side_link = |s,bg,fg,msg| Component.clickable(Component.surface({ color: bg, radius: Tokens.radius.md, padding: Tokens.space.none },Component.row(Tokens.space.none,[Component.fixed(8,Kit.space),Component.flex(1,aligned(s,14,fg,Bool.False))])),msg)
view : Model -> Component(Action)
view = |m| Component.listen(Component.listen(Component.listen(Component.listen(Component.listen(Component.themed(session_view(m)),"state",|s| RecordingState(s)),"width",|s| Width(F32.from_str(s) ?? m.width)),"height",|s| Height(F32.from_str(s) ?? m.height)),"settings",|_| Settings),"language",|code| Language(code))
session_view = |m| {
    rail_gap = Tokens.layout.toolbar_gap
    title_clearance = Tokens.space.four
    brand_height = Tokens.space.eight
    rail_chrome = title_clearance + brand_height + Tokens.control.height + Tokens.space.two + 20 + 1 + 32 + 7 * rail_gap + 2 * Tokens.layout.sidebar
    history = Shadcn.virtual_list({ count: m.sessions.len(), height: F32.max(0,m.height-rail_chrome), row_height: Tokens.activity.row_height, offset: m.offset, on_scroll: |v| Scroll(v),
        row_at: |index,height| {
            session = m.sessions.get(index) ?? { title: "", folder: "", video: Bool.False, order: 0,markers:[] }
            fill = if index == m.selected Theme.sunk else 0x00000000
            row = if height >= 19 Shadcn.activity_row({time:session_clock(session.title),title:session.title.split_on("_").first() ?? session.title,detail:session.markers.len().to_str(),selected:index == m.selected,on_press:Select(index)}) else Component.clickable(Component.surface({color:fill,radius:Tokens.radius.xs,padding:Tokens.space.none},Kit.space),Select(index))
            Component.keyed(row,session.title)
        },
    })
    rail = Component.surface({ color: Theme.side, radius: Tokens.radius.none, padding: Tokens.layout.sidebar }, Component.column(rail_gap, [
        space(title_clearance),
        Component.fixed(brand_height,Component.row(Tokens.space.one,[
            Component.fixed(Tokens.space.one,Kit.space),Component.fixed(brand_height,Component.plain(View.picture(m.resources.concat("/AppIcon.icns")))),
            Component.flex(1,Shadcn.sidebar_wordmark({path:m.resources.concat("/BullesWordmark.png"),width:brand_height*600/178,rtl:m.rtl}))
        ])),
        Component.fixed(Tokens.control.height, Component.row(0,[Component.fixed(Tokens.space.two,Kit.space),Component.flex(1,record_button(m)),Component.fixed(Tokens.space.two,Kit.space)])),
        space(Tokens.space.two), Component.fixed(20, Shadcn.activity_header({title:tr(m,"Sessions"),detail:tr(m,"Annotations")})),
    ].append(Component.flex(1,history)).concat([ Component.fixed(1, Shadcn.separator),
        Component.fixed(32, Component.row(Tokens.space.none, if m.rtl [Component.fixed(32,settings_button(m)),Component.flex(1,chip(tr(m,"Nettoyer…"),CleanHistory))] else [Component.flex(1,chip(tr(m,"Nettoyer…"),CleanHistory)),Component.fixed(32,settings_button(m))]))])))
    content = match m.sessions.get(m.selected) {
        Err(_) => Component.column(Tokens.space.three, [
            Component.fixed(78,plate(Component.row(Tokens.space.three,[Component.fixed(173,Readout.clock("--:--:--")),Component.flex(1,aligned(tr(m,"Sessions"),14,muted,Bool.False))]))),
            space(4), Component.fixed(30, page_title(tr(m, "Votre première spécification"))),
            Component.fixed(44, text(tr(m, "Enregistrez l’écran, expliquez la modification et entourez la zone concernée."), 16, muted)),
            Component.fixed(40, Component.row(Tokens.space.none, [Component.fixed(214, record_button(m)), Component.flex(1, Kit.space)])),
        ])
        Ok(s) => {
            n = m.moments.get(m.moment) ?? { speech: "", file: "", time: "", id:"rest",ms:"" }
            header = Component.row(Tokens.layout.action_gap, [
                Component.flex(1,Component.column(Tokens.space.half,[Component.fixed(17,text(display_date(s.title),Tokens.font.caption,muted)),Component.fixed(32,page_title(tr(m,"Session")))])),
                Component.fixed(42,Component.menu_anchor(chip("…",More)))])
            var $cues = []
            var $index = 0.U64
            for note in m.moments {
                if note.ms != "" { $cues = $cues.append(note.ms.concat(":").concat($index.to_str())) }
                $index = $index + 1
            }
            markers = Str.join_with(s.markers,",").concat("|").concat(Str.join_with($cues,","))
            player = Component.marked_video_editor({
                markers,path:s.folder.concat("/ecran.mov"),revision:m.revision,command:if n.ms == "" and m.video_command == "seek" "" else m.video_command,seconds:(F64.from_str(n.ms) ?? 0)/1000
            })
            nav = if m.moments.len() <= 1 [] else [
                Component.fixed(32,chip("‹",Moment(m.moment.minus_saturated(1)))),
                Component.fixed(50,aligned((m.moment+1).to_str().concat(" / ").concat(m.moments.len().to_str()),13,ink,Bool.True)),
                Component.fixed(32,chip("›",Moment(U64.min(m.moment+1,m.moments.len().minus_saturated(1)))))]
            passage_title = if m.moments.is_empty() tr(m,"Transcription") else if n.id == "rest" tr(m,"Texte libre") else tr(m,"Note de capture").concat(" ").concat(n.id)
            controls = Component.row(Tokens.layout.action_gap,[
                Component.flex(1,aligned(passage_title,16,ink,Bool.False))
            ].concat(if s.video [] else nav).concat(if m.moments.any(|note| note.speech != "" or note.file != "") [Component.fixed(156,chip(tr(m,"Copier la session"),CopySession))] else []))
            page_width = F32.max(100,m.width-230-2*Tokens.layout.page)
            shot_width = F32.min(174,page_width*0.27)
            text_width = F32.max(80,page_width-42-(if n.file == "" 0 else shot_width+Tokens.space.three))
            lines = Ui.lines(n.speech,text_width,16)
            visible = if s.video 3.U64 else U64.max(3,((m.height-235)/23).floor_to_u64_try() ?? 3)
            speech = Shadcn.scroll_area({children:lines.map(|line| text(line,16,ink)),visible,offset:m.speech_offset,on_scroll:|v| SpeechScroll(v)})
            passage = Component.surface({color:Theme.surface,radius:Tokens.radius.md,padding:Tokens.space.three},Component.row(Tokens.space.three,[Component.flex(1,speech)].concat(if n.file == "" [] else [Component.fixed(shot_width,Component.plain(View.picture_top(s.folder.concat("/").concat(n.file))))])))
            edit_bar = Component.surface({color:paper,radius:Tokens.radius.none,padding:Tokens.space.one},Component.row(Tokens.layout.action_gap,nav.concat([Component.flex(1,Kit.space),Component.fixed(166,chip(tr(m,"Découper la vidéo…"),VideoAction("trim"))),Component.fixed(166,chip(tr(m,"Exporter la vidéo…"),VideoAction("export")))])))
            editor = Component.column(Tokens.space.none,[Component.flex(1,player),Component.fixed(44,edit_bar)])
            Component.column(Tokens.layout.field_gap,[Component.fixed(54,header)].concat(if s.video [Component.flex(1,editor)] else []).concat([Component.fixed(36,controls),if s.video Component.fixed(102,passage) else Component.flex(1,passage)]))

        }
    }
    main = Component.surface({ color: paper, radius: Tokens.radius.none, padding: Tokens.layout.page }, Component.column(Tokens.space.two, [Component.flex(1,content)].concat(if m.notice == "" [] else [Component.fixed(20,text(m.notice,13,muted))])))
    base = Component.row(Tokens.space.none, if m.rtl [Component.flex(1,main),Component.fixed(230,rail)] else [Component.fixed(230,rail),Component.flex(1,main)])
    has_images = m.moments.any(|note| note.file != "")
    items = if m.confirming [side_link(tr(m,"Annuler"),paper,ink,CancelTrash),side_link(tr(m,"Mettre à la corbeille"),paper,accent,ConfirmTrash)]
        else [side_link(tr(m, if has_images "Voir les captures" else "Ouvrir le dossier"),paper,ink,Reveal)].append(side_link(tr(m,"Mettre à la corbeille"),paper,accent,Trash))
    menu = Component.surface({ color: Theme.edge,radius: Tokens.radius.md,padding: Tokens.space.hairline },Component.surface({ color: paper,radius: Tokens.radius.md-Tokens.space.hairline,padding: Tokens.space.one }, Component.column(Tokens.space.hairline,items.map(|c| Component.flex(1,c)))))
    screen = if m.more Component.listen(Component.popup(base,menu,218,if items.len() == 2 82 else 118,Dismiss),"escape",|_| Dismiss) else base
    shortcuts = Component.listen(screen,"session-shortcut",|key| match key {
        "previous" => Moment(m.moment.minus_saturated(1))
        "next" => Moment(U64.min(m.moment+1,m.moments.len().minus_saturated(1)))
        "copy" => CopySession
        _ => VideoAction("export")
    })
    Component.listen(Component.listen(shortcuts,"media-cue",|value| Cue(U64.from_str(value) ?? m.moment)), "refresh", |names| Sync(names))
}
main! = |args| {
	home = Env.var_str!("HOME") ?? ""
	root = Env.var_str!("BULLES_SESSIONS") ?? home.concat("/Bulles")
	language = Env.var_str!("ROC_INTERFACE_LANGUAGE") ?? "fr"
	exe = Env.exe_path!() ?? Path.utf8("")
	table = Path.read_utf8!((exe.parent() ?? exe).join("Interface.tsv")) ?? ""
	initial : Model
	initial = { recording:"idle", resources: (exe.parent() ?? exe).to_str() ?? "", more: Bool.False, moment: 0, moments: [], confirming: Bool.False, table, strings: I18n.strings(table,language), rtl: language == "ar", root, sessions: [], offset: 0, height: 660, width:1060, speech_offset:0,revision:0,video_command:"", selected: 0, notice: "", request: Load }
	Component.run_with!(perform!(initial), view, update, args.contains("--inspect"), perform!)
}
