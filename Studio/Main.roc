app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst" }
import pf.Env
import pf.Path
import pf.Cmd
import pf.OsStr
import Shadcn
import Component
import Kit
import Theme

Session : { folder : Str, title : Str, order : U64, video : Bool }
Action : [Sync, Refresh, Select(U64), Page(U64), Edit(Str), Save, Record, Settings, Reveal, Play]
Model : { root : Str, sessions : List(Session), page : U64, selected : U64, document : Str, saved : Str, notice : Str, request : [Idle, Load, Check, Read, Write, Launch, Preferences, Folder, Movie] }

update : Model, Action -> Model
update = |m, action| match action {
	Sync => { ..m, request: Check }
	Refresh => if (m.document == m.saved) { ..m, request: Load } else { ..m, notice: "Enregistrez les modifications avant d’actualiser." }
	Select(n) => if (m.document == m.saved) { ..m, selected: n, request: Read } else { ..m, notice: "Enregistrez les modifications avant de changer de session." }
	Page(n) => { ..m, page: n }
	Edit(value) => { ..m, document: value }
	Save => { ..m, request: Write }
	Record => { ..m, request: Launch }
	Settings => { ..m, request: Preferences }
	Reveal => { ..m, request: Folder }
	Play => { ..m, request: Movie }
}

load_doc! = |m| match m.sessions.get(m.selected) {
	Ok(session) => {
		folder = Path.utf8(session.folder)
		content = Path.read_utf8!(folder.join("spec.md")) ?? (Path.read_utf8!(folder.join("session.md")) ?? "")
		{ ..m, document: content, saved: content }
	}
	Err(_) => { ..m, document: "", saved: "" }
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
				if m.document != m.saved { return { ..m, notice: "Nouvelle session disponible. Enregistrez vos modifications, puis actualisez." } }
			}
			load_doc!({ ..m, sessions: sorted, selected: 0, page: 0, notice: "" })
		}
		Write => match m.sessions.get(m.selected) {
			Ok(s) => {
				result = Path.write_utf8!(Path.utf8(s.folder).join("spec.md"), m.document)
				if (result.is_ok()) { ..m, saved: m.document, notice: "Spécification enregistrée." } else { ..m, notice: "Écriture impossible." }
			}
			Err(_) => m
		}
		Launch | Preferences => {
			exe = Env.exe_path!() ?? Path.utf8("")
			recorder = (exe.parent() ?? exe).join("Bulles.app").to_str() ?? ""
			route = if (model.request == Preferences) "bulles://settings" else "bulles://video-spec"
			result = Cmd.new("/usr/bin/open").args(["-a", OsStr.utf8(recorder), OsStr.utf8(route)]).run!()
			ok = match result { Ok(output) => output.require_success().is_ok(), Err(_) => Bool.False }
			{ ..m, notice: if (ok and model.request == Preferences) "" else if (ok) "Confirmez la capture dans Bulles, puis cliquez sur Sélectionner dans le panneau flottant." else "Impossible d’ouvrir l’enregistreur." }
		}
		Folder | Movie => match m.sessions.get(m.selected) {
			Ok(s) => {
				path = if (model.request == Movie) Path.utf8(s.folder).join("ecran.mov").to_str() ?? "" else s.folder
				result = Cmd.new("/usr/bin/open").arg(OsStr.utf8(path)).run!()
				ok = match result { Ok(output) => output.require_success().is_ok(), Err(_) => Bool.False }
				{ ..m, notice: if (ok) "" else "Fichier indisponible pour cette session." }
			}
			Err(_) => m
		}
	}
}

view : Model -> Component(Action)
view = |m| {
	var $index = m.page * 6
	var $links = []
	for session in m.sessions.drop_first($index).take_first(6) {
		$links = $links.append(Shadcn.toggle({ label: session.title, pressed: $index == m.selected, on_press: Select($index) }))
		$index = $index + 1
	}
	pages = (m.sessions.len() + 5) // 6
	pager = if (pages > 1) [Shadcn.pagination({ page: m.page, pages, on_page: |n| Page(n) })] else []
	rail = Shadcn.sidebar(Component.vertical({ gap: 12, children: [
		Kit.heading("Bulles"), Kit.button({ label: "Nouvelle capture", primary: Bool.True, on_press: Record }),
		Kit.button({ label: "Réglages de transcription", primary: Bool.False, on_press: Settings }),
		Shadcn.separator, Kit.caption("Sessions"),
	].concat($links).concat(pager).append(Kit.button({ label: "Actualiser", primary: Bool.False, on_press: Refresh })) }))
	content = match m.sessions.get(m.selected) {
		Ok(s) => Component.column(14, [
			Component.content(Kit.heading("Spécification")), Component.content(Kit.caption(s.title)),
			Component.flex(1, Shadcn.textarea({ value: m.document, on_change: |v| Edit(v) })),
			Component.fixed(36, Shadcn.button_group([
				Kit.button({ label: "Voir les captures", primary: Bool.False, on_press: Reveal }),
				if (s.video) Kit.button({ label: "Lire la vidéo", primary: Bool.False, on_press: Play }) else Kit.caption("Session sans vidéo"),
				Kit.button({ label: "Enregistrer", primary: Bool.True, on_press: Save }),
			])),
			Component.content(Kit.caption(m.notice)),
		])
		Err(_) => Component.vertical({ gap: 14, children: [Kit.heading("Spécifications"), Shadcn.empty({
			title: "Votre première spécification", description: "Enregistrez l’écran, expliquez la modification et entourez la zone concernée.",
			action: Kit.button({ label: "Enregistrer une spécification", primary: Bool.True, on_press: Record }),
		}), Kit.caption(m.notice)] })
	}
	Component.listen(Component.themed(Component.row(0, [Component.fixed(242, rail), Component.flex(1, Component.surface({ color: Theme.background, radius: 0, padding: 34 }, content))])), "refresh", |_| Sync)
}
main! = |args| {
	home = Env.var_str!("HOME") ?? ""
	root = Env.var_str!("BULLES_SESSIONS") ?? home.concat("/Bulles")
	initial : Model
	initial = { root, sessions: [], page: 0, selected: 0, document: "", saved: "", notice: "", request: Load }
	Component.run_with!(perform!(initial), view, update, args.contains("--inspect"), perform!)
}
