app [main!] { pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst" }
import pf.Stderr
import pf.Path
import pf.Env
import Tokens
import Component
import Kit
import Shadcn
import Theme
import Ui
import View
import Readout
import I18n

Model : { mask_path : Str, last_height : F32, fields : List(Str), strings : Dict(Str, Str), picker : Str, command : Str, page : U64, editing_key : Bool, secret : Str, draft : Str }
Action : [Language(Str), EditKey, State(Str), Send(Str), Pick(Str), Page(U64), Draft(Str), Secret(Str), SaveSecret, SaveModel]
tr = |m, s| m.strings.get(s) ?? s
at = |m, n| m.fields.get(n) ?? ""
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
page_title = |s| Shadcn.weighted_text({ value: s, size: Tokens.font.heading, color: Theme.text, weight: 500, tracking: -0.022 })
aligned = |s,size,color,center| {
    text = copy(s,size,color)
    Component.column(Tokens.space.none,[Component.flex(1,Kit.space),Component.fixed(size*1.45,if center Component.center(Ui.measure(s,size)+2,text) else text),Component.flex(1,Kit.space)])
}
shell = |edge,fill,radius,padding,child| Component.surface({color:edge,radius,padding:Tokens.space.hairline},Component.surface({color:fill,radius:radius-1,padding},child))
cap = |s,msg| Shadcn.keycap({label:s,state:Command,on_press:msg})
setting = |m,label,control| Component.row(Tokens.space.three,[Component.fixed(194,aligned(tr(m,label),14,Theme.text,Bool.False)),Component.flex(1,control)])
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
    trigger = Component.menu_anchor(Component.clickable(shell(Theme.edge,Theme.raised,7,7,Component.row(Tokens.space.one,[
        Component.flex(1,aligned(title,13,Theme.text,Bool.False)),Component.fixed(16,aligned("⌄",14,Theme.muted,Bool.True))])),toggle))
    items = options.map(|pair| {
        (id,name) = pair
        chosen = matches(id,name)
        cell = Component.surface({color:if chosen Theme.selection else Theme.raised,radius:Tokens.radius.sm,padding:Tokens.space.one_half},Component.row(Tokens.space.one,[
            Component.fixed(16,aligned(if chosen "✓" else "",13,Theme.brand,Bool.True)),Component.flex(1,aligned(tr(m,name),13,Theme.text,Bool.False))]))
        Component.fixed(32,Component.keyed(Component.clickable(cell,Send("select ".concat(key).concat(" ").concat(id))),id))
    })
    menu = shell(Theme.edge,Theme.raised,9,4,Component.column(Tokens.space.none,items))
    selector = if m.picker == key Component.popup(trigger,menu,254,10+32*items.len().to_f32(),toggle) else trigger
    setting(m,label,Component.row(Tokens.space.one_half,[Component.flex(1,selector),Component.fixed(98,Kit.space)]))
}
group = |title,rows| group_sized(title,rows.map(|row| (Tokens.control.field_height,row)))
group_sized : Str, List((F32,Component(Action))) -> (View.Track,Component(Action))
group_sized = |title,rows| {
    tracks = [Component.fixed(24,copy(title,17,Theme.text))]
    rule = Component.surface({color:Theme.line,radius:Tokens.radius.none,padding:Tokens.space.none},Kit.space)
    fields = rows.fold(tracks,|acc,pair| { (height,row) = pair
        acc.append(Component.fixed(1,rule)).append(Component.fixed(height,row)) })
    Component.fixed(2*Tokens.layout.card+24+rows.fold(0.F32,|h,pair| { (height,_) = pair
        h+height+2*Tokens.space.one+Tokens.space.hairline }),shell(Theme.edge,Theme.surface,Tokens.radius.lg,Tokens.layout.card,Component.column(Tokens.space.one,fields)))
}
hud : Model -> Component(Action)
hud = |m| {
        running = at(m, 1) == "recording"
        expanded = at(m, 7) == "on"
        lit = at(m,5) == "on"
        details = Shadcn.keycap({label:tr(m,"Détails"),state:Selection(expanded),on_press:Send("expand")})
        pen = Shadcn.keycap({label:tr(m,if at(m,6) == "on" "Stylo" else "Annoter"),state:Selection(lit),on_press:Send("pen")})
        stop = cap(tr(m,"Arrêter"),Send("stop"))
        hide = cap(tr(m,"Masquer"),Send("hide"))
        sessions = cap(tr(m,"Sessions"),Send("sessions"))
        controls = if running Component.row(Tokens.space.one_half,[
            Component.fixed(108,details),Component.flex(1,pen),
            Component.fixed(82,stop),Component.fixed(74,hide),
        ]) else {
            actions = if at(m,1) == "permission" [cap(tr(m,"Réglages…"),Send("permission")),sessions,hide] else if at(m,1) == "done" [details,sessions,hide] else [details,hide]
            Component.row(Tokens.space.one_half,actions.map(|action| Component.flex(1,action)))
        }
        levels = at(m, 8).split_on(",").map(|v| {
            height = F32.max(2, F32.min(15, F32.from_str(v) ?? 2))
            Component.flex(1, Component.column(Tokens.space.none, [
                Component.fixed((16-height)/2, Kit.space),
                Component.fixed(height, Component.surface({ color: if running Theme.ring else Theme.muted, radius: 2, padding: Tokens.space.none }, Kit.space)),
            ]))
        })
        header = Component.row(Tokens.space.two, [Component.fixed(if at(m,2).to_utf8().len() > 5 96 else 72, Readout.timer(at(m, 2))),
            Component.flex(1, aligned(tr(m,at(m,3)),13,Theme.text,Bool.False)), Component.fixed(68, Component.row(Tokens.space.half, levels))])
        speech = if at(m,4).trim() == "" [] else Ui.lines(at(m, 4), 385, 14)
        count = if expanded 4 else 2
        visible = speech.drop_first(speech.len().minus_saturated(count)).map(|s| Component.fixed(19,copy(s,14,Theme.text)))
        preview_count = U64.min(3,U64.from_str(at(m,9)) ?? 0)
        photos = m.fields.drop_first(10).take_first(preview_count)
        thumbnails = if photos.is_empty() [] else [Component.fixed(52,Component.row(Tokens.space.one_half,photos.map(|path| Component.fixed(86,Component.plain(View.picture(path)))).append(Component.flex(1,Kit.space))))]
        more = if expanded m.fields.drop_first(10+preview_count).map(|s| Component.fixed(32,copy(s,12,Theme.muted))) else []
        line = Component.surface({color:Theme.line,radius:Tokens.radius.none,padding:Tokens.space.none},Kit.space)
        body_view = shell(Theme.hud_edge,if running Theme.hud_live else Theme.hud_idle,Tokens.radius.xl,Tokens.space.two,Component.column(Tokens.space.one,
            [Component.fixed(24,header),Component.fixed(38,Component.toolbar(controls)),Component.fixed(1,line)].concat(visible).concat(thumbnails).concat(more)))
        body_view
}
view : Model -> Component(Action)
view = |m| {
    body = if at(m, 0) == "confirm" {
        Component.surface({ color: Theme.background, radius: Tokens.radius.none, padding: Tokens.layout.dialog }, Component.vertical({ gap: Tokens.space.four, children: [
            page_title(tr(m, "Enregistrer une spécification vidéo ?")),
        ].concat(Ui.lines(tr(m, "Bulles enregistre l’écran sous le pointeur et le micro. Pendant la capture, cliquez sur Stylo pour dessiner. Double-cliquez et maintenez le second clic pour sélectionner un composant. Relâchez pour capturer."), 550, 14).map(Shadcn.label)).append(
            Shadcn.button_group([cap(tr(m, "Annuler"), Send("cancel")), Shadcn.keycap({label:tr(m, "Démarrer l'enregistrement"),state:Accent,on_press:Send("start")})])
        )
        }))
    } else if at(m, 0) == "settings" {
        names = ["Transcription","Autorisations","Raccourcis","Capture"]
        strip = Component.row(Tokens.space.one,[0.U64,3,1,2].map(|i| Component.flex(1,Component.keyed(Shadcn.keycap({label:tr(m,names.get(i) ?? ""),state:Selection(i == m.page),on_press:Page(i)}),i.to_str()))))
        tabs = { ..strip,node:View.radio_group(strip.node) }
        groups = if m.page == 1 {
            rows = [("Accessibilité",13.U64,"accessibility"),("Enregistrement de l'écran",14,"screen"),("Microphone",15,"mic")].map(|p| {
                (label,index,cmd) = p
                setting(m,label,cap(at(m,index),Send(cmd)))
            })
            [group(tr(m,"Autorisations macOS"),rows),Component.fixed(34,Component.row(Tokens.space.none,[Component.flex(1,Kit.space),Component.fixed(180,cap(tr(m,"Relancer Bulles"),Send("relaunch")))]))]
        } else if m.page == 2 {
            var $rows = []
            var $j = 0.U64
            for key in ["record","annotate","panel","paste","purgeMedia"] {
                $rows = $rows.append(setting(m,at(m,16+$j*2),Component.row(Tokens.space.one_half,[
                    Component.flex(1,cap(at(m,17+$j*2),Send("shortcut ".concat(key)))),
                    Component.fixed(98,cap(tr(m,"Par défaut"),Send("reset ".concat(key))))])))
                $j = $j+1
            }
            [group(tr(m,"Raccourcis"),$rows)]
        } else if m.page == 3 [
            group(tr(m,"Capture"),[pref(m,"Zoom de la capture",5,"zoom"),Component.row(Tokens.space.two,[Component.flex(1,aligned(tr(m,"Avec ⌘V, coller les images juste après le texte"),13,Theme.text,Bool.False)),Component.fixed(40,Shadcn.switch_control({label:"",checked:at(m,8) == "●",on_toggle:Send("paste-images")}))])]),
            group(tr(m,"Conservation des médias"),[pref(m,"Audio des enregistrements",6,"audio"),pref(m,"Captures d’écran",7,"images")]),
        ] else {
            editor = |label,field,action| setting(m,label,Component.row(Tokens.space.one_half,[Component.flex(1,field),Component.fixed(98,if (action == EditKey and at(m,26) == "protected") or (action == SaveModel and m.draft == at(m,2)) or (action == SaveSecret and m.secret.trim() == "") Kit.space else cap(tr(m,if action == EditKey "Modifier" else "Enregistrer"),action))]))
            concealed = at(m,26) == "protected"
            showing_key = !concealed and at(m,27) != "" and !m.editing_key
            length = U64.from_str(at(m,28)) ?? at(m,27).to_utf8().len()
            line_count = U64.max(1,(length+31)//32)
            key_height = if showing_key or concealed F32.max(38,12+16*line_count.to_f32()) else 38
            var $remaining = length
            var $mask_lines = []
            while $remaining > 0 {
                chars = U64.min(32,$remaining)
                width = chars.to_f32()*6.6
                $mask_lines = $mask_lines.append(Component.fixed(16,Component.row(Tokens.space.none,[Component.fixed(width,Component.plain(View.picture(m.mask_path))),Component.flex(1,Kit.space)])))
                $remaining = $remaining-chars
            }
            obscured = Component.column(Tokens.space.none,$mask_lines)
            key_value = Component.surface({color:0x00000000,radius:Tokens.radius.none,padding:Tokens.space.one_half},if concealed obscured else copy(at(m,27),13,Theme.text))
            [group_sized(tr(m,"Service de transcription"),[
                (38,pref(m,"Fournisseur",1,"provider")),
                (38,editor("Modèle",Shadcn.input({value:m.draft,placeholder:at(m,2),on_change:|v| Draft(v)}),SaveModel)),
                (key_height,if concealed or showing_key editor("Clé API",key_value,EditKey)
                else editor("Clé API",Shadcn.password_input({value:m.secret,placeholder:tr(m,"Clé API"),on_change:|v| Secret(v)}),SaveSecret))]),
             group(tr(m,"Langues"),[pref(m,"Langue parlée",3,"speech"),pref(m,"Langue de l’interface",4,"language")])]
        }
        header = Component.row(Tokens.space.none,[Component.fixed(84,Kit.space),Component.flex(1,Component.column(Tokens.space.none,[Component.flex(1,Kit.space),Component.fixed(30,page_title(tr(m,"Réglages de Bulles"))),Component.flex(1,Kit.space)]))])
        content = Component.surface({color:Theme.background,radius:Tokens.radius.none,padding:Tokens.layout.dialog},Component.column(Tokens.space.three,
            [Component.fixed(44,tabs)].concat(groups).append(Component.fixed(36,Kit.caption(at(m,11))))))
        Component.surface({color:Theme.background,radius:Tokens.radius.none,padding:Tokens.space.none},Component.column(Tokens.space.none,[Component.fixed(42,header),Component.flex(1,content)]))
    } else {
        body_view = hud(m)
        expanded = at(m,7) == "on"
        Component.listen(body_view,"escape",|_| if expanded Send("expand") else Send(""))

    }
    Component.listen(Component.listen(if at(m,0) == "hud" body else Component.themed(body), "state", |s| State(s)),"language",|code| Language(code))
}
main! = |args| {
    exe = Env.exe_path!() ?? Path.utf8("")
    table = Path.read_utf8!((exe.parent() ?? exe).join("Interface.tsv")) ?? ""
    lang = Env.var_str!("ROC_INTERFACE_LANGUAGE") ?? "fr"
    initial : Model
    initial = { mask_path: (exe.parent() ?? exe).join("ObscuredValue.png").to_str() ?? "", last_height:0, fields: [], editing_key:Bool.False, strings:I18n.strings(table,lang), picker: "", page: 0, secret: "", draft: "", command: "" }
    Component.run_with!(initial, view, |m, action| match action {
        Language(code) => { ..m, strings:I18n.strings(table,code), picker:"" }
        EditKey => { ..m,editing_key:Bool.True,secret:"" }
        State(s) => {
            fields = s.split_on("\t")
            changed = fields.get(1) != m.fields.get(1)
            reset_key = changed or (fields.get(26) ?? "") == "protected"
            { ..m,fields,secret:if reset_key "" else m.secret,editing_key:if reset_key Bool.False else m.editing_key,
              draft:if changed or fields.get(2) != m.fields.get(2) fields.get(2) ?? "" else m.draft }
        }
        Pick(key) => { ..m, picker: key }
        Page(n) => { ..m, page: n, editing_key:Bool.False, picker: "", secret: "" }
        Secret(s) => { ..m, secret: s }
        SaveSecret => if m.secret.trim() == "" m else { ..m, command: "key ".concat(m.secret.trim()), editing_key:Bool.False,secret: "" }
        Draft(s) => { ..m, draft: s }
        Send(s) => { ..m, command: s, picker: "", secret: if s.starts_with("select provider ") "" else m.secret, draft: if s.starts_with("select provider ") "" else m.draft }
        SaveModel => { ..m, command: if m.draft.trim() == "" "reset-model" else "model ".concat(m.draft.trim()) }
    }, args.contains("--inspect"), |m| {
        if m.command != "" { Stderr.line!("action:".concat(m.command)) ?? {} }
        height = if at(m,0) == "hud" View.preferred_height(hud(m).node) else 0
        if height != m.last_height and height > 0 { Stderr.line!("action:height ".concat(height.to_str())) ?? {} }
        { ..m, command: "", last_height:height }
    })
}
