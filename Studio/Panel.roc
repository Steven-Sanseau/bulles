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
pref_label = |s| Shadcn.typography({text:s,size:14,color:0x292927ff})
pref = |m, label, value, key| Component.row(12, [
    Component.flex(1, pref_label(tr(m, label))),
    Component.fixed(230, if choices(key).is_empty() button(at(m,value),Bool.False,key) else Shadcn.dropdown_menu({
        title:at(m,value),open:m.picker == key,on_toggle:Pick(if m.picker == key "" else key),
        options:choices(key).map(|item| { (id,option_label) = item
            {key:id,label:tr(m,option_label),on_press:Send("select ".concat(key).concat(" ").concat(id))}
        })
    })),
])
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
        names = ["Capture et transcription","Autorisations","Raccourcis"]
        tabs = Shadcn.tabs({ value: m.page, on_change: |v| Page(v), options: [0.U64,1,2].map(|i| { key: i.to_str(), value: i, label: tr(m,names.get(i) ?? "") }) })
        rows = if m.page == 1 [
            pref(m, "Accessibilité", 13, "accessibility"), pref(m, "Enregistrement de l'écran", 14, "screen"),
            pref(m, "Microphone", 15, "mic"), button(tr(m, "Relancer Bulles"), Bool.False, "relaunch"),
        ] else if m.page == 2 {
            var $controls = []
            var $j = 0.U64
            for key in ["record", "annotate", "panel", "paste", "purgeMedia"] {
                $controls = $controls.append(Component.row(6, [
                    Component.flex(1, pref_label(at(m, 16 + $j * 2))),
                    Component.fixed(128, button(at(m, 17 + $j * 2), Bool.False, "shortcut ".concat(key))),
                    Component.fixed(100, button(tr(m, "Par défaut"), Bool.False, "reset ".concat(key))),
                ]))
                $j = $j + 1
            }
            $controls
        } else [
            pref(m, "Transcription", 1, "provider"),
            Component.row(8, [Component.fixed(110,pref_label(tr(m,"Modèle"))), Component.flex(1, Shadcn.input({ value: m.draft, placeholder: at(m, 2), on_change: |v| Draft(v) })), Component.fixed(120, Shadcn.button({ label: tr(m, "Enregistrer"), primary: Bool.False, on_press: SaveModel }))]),
            Component.row(8,[Component.fixed(110,pref_label(tr(m,"Clé API"))),Component.flex(1,Shadcn.password_input({value:m.secret,placeholder:tr(m,"Clé API"),on_change:|v| Secret(v)})),Component.fixed(120,Shadcn.button({label:tr(m,"Enregistrer"),primary:Bool.False,on_press:SaveSecret}))]),
            pref(m, "Langue parlée", 3, "speech"), pref(m, "Langue de l’interface", 4, "language"),
            pref(m, "Zoom de la capture", 5, "zoom"), pref(m, "Audio des enregistrements", 6, "audio"),
            pref(m, "Captures d’écran", 7, "images"), pref(m, "Avec ⌘V, coller les images juste après le texte", 8, "paste-images"),
        ]
        Component.surface({ color: 0xf6f6f4ff, radius: 0, padding: 24 }, Component.vertical({ gap: 10, children: [
            Shadcn.typography({text:tr(m,"Réglages de Bulles"),size:27,color:0x181817ff}), tabs, Shadcn.separator,
        ].concat(rows).append(Kit.caption(at(m, 11))) }))
    } else {
        running = at(m, 1) == "recording"
        expanded = at(m, 7) == "on"
        pen = Component.press(View.check("",tr(m, if at(m,6) == "on" "Stylo" else "Annoter un élément"),at(m,5) == "on"),Send("pen"))
        details = Component.press(View.disclosure("",tr(m,"Détails"),expanded),Send("expand"))
        stop = Component.press(View.pill("",tr(m,"Arrêter")),Send("stop"))
        hide = Component.press(View.nav("",tr(m,"Masquer"),Bool.False),Send("hide"))
        controls = Component.row(6,[
            Component.fixed(108,details),
            Component.flex(1,if running pen else Kit.space),
            Component.fixed(82,if running stop else if at(m,1) == "done" button(tr(m,"Sessions"),Bool.False,"sessions") else Kit.space),
            Component.fixed(74,hide),
        ])
        levels = at(m, 8).split_on(",").map(|v| {
            height = F32.max(2, F32.min(15, F32.from_str(v) ?? 2))
            Component.flex(1, Component.column(0, [
                Component.fixed((16-height)/2, Kit.space),
                Component.fixed(height, Component.surface({ color: Theme.brand, radius: 2, padding: 0 }, Kit.space)),
            ]))
        })
        header = Component.row(8, [Component.fixed(if at(m,2).to_utf8().len() > 5 96 else 72, Readout.timer(at(m, 2))),
            Component.flex(1, Shadcn.label(tr(m,at(m, 3)))), Component.fixed(68, Component.row(2, levels))])
        speech = Ui.lines(at(m, 4), 385, 14)
        count = if expanded 4 else 2
        visible = speech.drop_first(speech.len().minus_saturated(count)).map(|s| Component.fixed(20, Shadcn.label(s)))
        more = if expanded m.fields.drop_first(9).map(|s| Component.fixed(32,Kit.caption(s))) else []
        body_view = Component.surface({ color: Theme.side, radius: 16, padding: 10 }, Component.column(4,
            [Component.fixed(22,header),Component.fixed(34,Component.toolbar(controls))].concat(visible).concat(more)))
        Component.listen(body_view,"escape",|_| if expanded Send("expand") else Send(""))

    }
    Component.listen(if at(m,0) == "settings" body else Component.themed(body), "state", |s| State(s))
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
        Page(n) => { ..m, page: n, secret: "" }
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
