app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst" }
import pf.Stderr
import pf.Path
import pf.Env
import Component
import Kit
import Shadcn
import Theme
import Ui
import View
import Readout

Model : { fields : List(Str), strings : Dict(Str, Str), picker : Str, command : Str, page : U64, secret : Str, draft : Str }
Action : [State(Str), Send(Str), Pick(Str), Page(U64), Draft(Str), Secret(Str), SaveSecret, SaveModel]
tr = |m, s| m.strings.get(s) ?? s
at = |m, n| m.fields.get(n) ?? ""
button = |s, primary, cmd| Shadcn.button({ label: s, primary, on_press: Send(cmd) })
choices = |key| match key {
    "provider" => [("openai","OpenAI"),("mistral","Mistral"),("grok","Grok"),("elevenlabs","ElevenLabs"),("gradium","Gradium"),("assemblyai","AssemblyAI")]
    "language" => [("system","Langue du système"),("fr","Français"),("en","English"),("es","Español"),("de","Deutsch"),("pt","Português"),("zh-Hans","简体中文"),("hi","हिन्दी"),("ar","العربية")]
    "speech" => [("auto","Détection automatique"),("fr","Français"),("en","English"),("es","Español"),("de","Deutsch"),("pt","Português"),("zh","简体中文"),("hi","हिन्दी"),("ar","العربية")]
    "zoom" => [("1","× 1"),("1.5","× 1.5"),("2","× 2"),("2.5","× 2.5"),("3","× 3"),("3.5","× 3.5"),("4","× 4")]
    "audio" | "images" => {
        options = [("day","Garder 24 heures"),("threeDays","Garder 3 jours"),("week","Garder 7 jours"),("month","Garder 30 jours"),("always","Toujours garder")]
        if key == "audio" [("none","Supprimer après la transcription")].concat(options) else options
    }
    _ => []
}
copy = |s,size,color| Shadcn.typography({text:s,size,color})
aligned = |s,size,color,center| {
    text = copy(s,size,color)
    Component.column(0,[Component.flex(1,Kit.space),Component.fixed(size*1.45,if center Component.center(Ui.measure(s,size)+2,text) else text),Component.flex(1,Kit.space)])
}
shell = |edge,fill,radius,padding,child| Component.surface({color:edge,radius,padding:1},Component.surface({color:fill,radius:radius-1,padding},child))
cap = |s,msg| Shadcn.keycap({label:s,state:Command,on_press:msg})
setting = |m,label,control| Component.row(12,[Component.flex(1,aligned(tr(m,label),14,0x292926ff,Bool.False)),Component.fixed(254,control)])
pref = |m,label,index,key| {
    options = choices(key)
    current = at(m,index)
    display = |id,name| if key == "speech" and id != "auto" id else tr(m,name)
    matches = |id,name| current == display(id,name) or (key == "zoom" and current == tr(m,name).concat(".0"))
    selected = options.find_first(|pair| { (id,name) = pair
        matches(id,name) })
    title = match selected { Ok((_,name)) => tr(m,name)
        Err(_) => current }
    toggle = Pick(if m.picker == key "" else key)
    trigger = Component.menu_anchor(Component.clickable(shell(0xc9c8c0ff,0xfffffdff,7,7,Component.row(4,[
        Component.flex(1,aligned(title,13,0x262623ff,Bool.False)),Component.fixed(16,aligned("⌄",14,0x575751ff,Bool.True))])),toggle))
    items = options.map(|pair| {
        (id,name) = pair
        chosen = matches(id,name)
        cell = Component.surface({color:if chosen 0xffe6daff else 0xfffffdff,radius:5,padding:6},Component.row(4,[
            Component.fixed(16,aligned(if chosen "✓" else "",13,0xb33912ff,Bool.True)),Component.flex(1,aligned(tr(m,name),13,0x292926ff,Bool.False))]))
        Component.fixed(32,Component.keyed(Component.clickable(cell,Send("select ".concat(key).concat(" ").concat(id))),id))
    })
    menu = shell(0xbcbab1ff,0xfffffdff,9,4,Component.column(0,items))
    setting(m,label,if m.picker == key Component.popup(trigger,menu,254,10+32*items.len().to_f32(),toggle) else trigger)
}
group = |title,rows| {
    tracks = [Component.fixed(24,copy(title,17,0x222220ff))]
    rule = Component.surface({color:0xddddd6ff,radius:0,padding:0},Kit.space)
    fields = rows.fold(tracks,|acc,row| acc.append(Component.fixed(1,rule)).append(Component.fixed(38,row)))
    Component.fixed(30+24+rows.len().to_f32()*49,shell(0xd2d1c9ff,0xfafaf7ff,12,12,Component.column(5,fields)))
}
view : Model -> Component(Action)
view = |m| {
    body = if at(m, 0) == "confirm" {
        Component.surface({ color: Theme.background, radius: 0, padding: 22 }, Component.vertical({ gap: 14, children: [
            Kit.heading(tr(m, "Enregistrer une spécification vidéo ?")),
        ].concat(Ui.lines(tr(m, "Bulles enregistre l’écran sous le pointeur et le micro. Pendant la capture, cliquez sur Stylo pour dessiner. Double-cliquez et maintenez le second clic pour sélectionner un composant. Relâchez pour capturer."), 550, 14).map(Shadcn.label)).append(
            Shadcn.button_group([button(tr(m, "Annuler"), Bool.False, "cancel"), button(tr(m, "Enregistrer"), Bool.True, "start")])
        )
        }))
    } else if at(m, 0) == "settings" {
        names = ["Transcription","Autorisations","Raccourcis","Capture"]
        strip = Component.row(4,[0.U64,3,1,2].map(|i| Component.flex(1,Component.keyed(Shadcn.keycap({label:tr(m,names.get(i) ?? ""),state:Selection(i == m.page),on_press:Page(i)}),i.to_str()))))
        tabs = { ..strip,node:View.radio_group(strip.node) }
        groups = if m.page == 1 {
            rows = [("Accessibilité",13.U64,"accessibility"),("Enregistrement de l'écran",14,"screen"),("Microphone",15,"mic")].map(|p| {
                (label,index,cmd) = p
                setting(m,label,cap(at(m,index),Send(cmd)))
            })
            [group(tr(m,"Autorisations macOS"),rows),Component.fixed(34,Component.row(0,[Component.flex(1,Kit.space),Component.fixed(180,cap(tr(m,"Relancer Bulles"),Send("relaunch")))]))]
        } else if m.page == 2 {
            var $rows = []
            var $j = 0.U64
            for key in ["record","annotate","panel","paste","purgeMedia"] {
                $rows = $rows.append(setting(m,at(m,16+$j*2),Component.row(6,[
                    Component.flex(1,cap(at(m,17+$j*2),Send("shortcut ".concat(key)))),
                    Component.fixed(98,cap(tr(m,"Par défaut"),Send("reset ".concat(key))))])))
                $j = $j+1
            }
            [group(tr(m,"Raccourcis"),$rows)]
        } else if m.page == 3 [
            group(tr(m,"Capture"),[pref(m,"Zoom de la capture",5,"zoom"),Component.row(8,[Component.flex(1,aligned(tr(m,"Avec ⌘V, coller les images juste après le texte"),13,0x292926ff,Bool.False)),Component.fixed(40,Shadcn.switch_control({label:"",checked:at(m,8) == "●",on_toggle:Send("paste-images")}))])]),
            group(tr(m,"Conservation des médias"),[pref(m,"Audio des enregistrements",6,"audio"),pref(m,"Captures d’écran",7,"images")]),
        ] else {
            editor = |label,field,action| Component.row(8,[Component.fixed(94,aligned(tr(m,label),14,0x292926ff,Bool.False)),Component.flex(1,field),Component.fixed(108,cap(tr(m,"Enregistrer"),action))])
            [group(tr(m,"Service de transcription"),[
                pref(m,"Fournisseur",1,"provider"),
                editor("Modèle",Shadcn.input({value:m.draft,placeholder:at(m,2),on_change:|v| Draft(v)}),SaveModel),
                editor("Clé API",Shadcn.password_input({value:m.secret,placeholder:tr(m,"Clé API"),on_change:|v| Secret(v)}),SaveSecret)]),
             group(tr(m,"Langues"),[pref(m,"Langue parlée",3,"speech"),pref(m,"Langue de l’interface",4,"language")])]
        }
        Component.surface({color:0xf4f4efff,radius:0,padding:22},Component.column(12,
            [Component.fixed(40,aligned(tr(m,"Réglages de Bulles"),27,0x191918ff,Bool.False)),Component.fixed(44,tabs)].concat(groups).append(Component.fixed(36,Kit.caption(at(m,11))))))
    } else {
        running = at(m, 1) == "recording"
        expanded = at(m, 7) == "on"
        lit = at(m,5) == "on"
        details = Shadcn.keycap({label:tr(m,"Détails"),state:Selection(expanded),on_press:Send("expand")})
        pen = Shadcn.keycap({label:tr(m,if at(m,6) == "on" "Stylo" else "Annoter"),state:Selection(lit),on_press:Send("pen")})
        stop = cap(tr(m,"Arrêter"),Send("stop"))
        hide = cap(tr(m,"Masquer"),Send("hide"))
        sessions = cap(tr(m,"Sessions"),Send("sessions"))
        controls = if running Component.row(6,[
            Component.fixed(108,details),Component.flex(1,pen),
            Component.fixed(82,stop),Component.fixed(74,hide),
        ]) else {
            actions = if at(m,1) == "done" [details,sessions,hide] else [details,hide]
            Component.row(6,actions.map(|action| Component.flex(1,action)))
        }
        levels = at(m, 8).split_on(",").map(|v| {
            height = F32.max(2, F32.min(15, F32.from_str(v) ?? 2))
            Component.flex(1, Component.column(0, [
                Component.fixed((16-height)/2, Kit.space),
                Component.fixed(height, Component.surface({ color: Theme.brand, radius: 2, padding: 0 }, Kit.space)),
            ]))
        })
        header = Component.row(8, [Component.fixed(if at(m,2).to_utf8().len() > 5 96 else 72, Readout.timer(at(m, 2))),
            Component.flex(1, aligned(tr(m,at(m,3)),13,0x272724ff,Bool.False)), Component.fixed(68, Component.row(2, levels))])
        speech = Ui.lines(at(m, 4), 385, 14)
        count = if expanded 4 else 2
        visible = speech.drop_first(speech.len().minus_saturated(count)).map(|s| Component.fixed(19,copy(s,14,0x222220ff)))
        more = if expanded m.fields.drop_first(9).map(|s| Component.fixed(32,copy(s,12,0x55554fff))) else []
        line = Component.surface({color:0xcecec8ff,radius:0,padding:0},Kit.space)
        body_view = shell(0xc3c3bb6a,0xf6f6f2ee,16,9,Component.column(4,
            [Component.fixed(24,header),Component.fixed(38,Component.toolbar(controls)),Component.fixed(1,line)].concat(visible).concat(more)))
        Component.listen(body_view,"escape",|_| if expanded Send("expand") else Send(""))

    }
    Component.listen(if at(m,0) == "confirm" Component.themed(body) else body, "state", |s| State(s))
}
main! = |args| {
    exe = Env.exe_path!() ?? Path.utf8("")
    table = Path.read_utf8!((exe.parent() ?? exe).join("Interface.tsv")) ?? ""
    rows = table.split_on("\n")
    lang = Env.var_str!("ROC_INTERFACE_LANGUAGE") ?? "fr"
    col = (rows.get(0) ?? "").split_on("\t").find_first_index(|v| v == lang) ?? 0
    var $strings = Dict.empty()
    for row in rows {
        cells = row.split_on("\t")
        if cells.len() == 8 { $strings = $strings.insert(cells.get(0) ?? "", cells.get(col) ?? "") }
    }
    initial : Model
    initial = { fields: [], strings: $strings, picker: "", page: 0, secret: "", draft: "", command: "" }
    Component.run_with!(initial, view, |m, action| match action {
        State(s) => { ..m, fields: s.split_on("\t") }
        Pick(key) => { ..m, picker: key }
        Page(n) => { ..m, page: n, picker: "", secret: "" }
        Secret(s) => { ..m, secret: s }
        SaveSecret => if m.secret.trim() == "" m else { ..m, command: "key ".concat(m.secret.trim()), secret: "" }
        Draft(s) => { ..m, draft: s }
        Send(s) => { ..m, command: s, picker: "", secret: if s.starts_with("select provider ") "" else m.secret, draft: if s.starts_with("select provider ") "" else m.draft }
        SaveModel => { ..m, command: "model ".concat(m.draft), draft: "" }
    }, args.contains("--inspect"), |m| {
        if m.command != "" { Stderr.line!("action:".concat(m.command)) ?? {} }
        { ..m, command: "" }
    })
}
