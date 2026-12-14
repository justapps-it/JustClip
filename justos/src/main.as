# JustClip per justOS, in justScript.
#
# Incolla il link di un video (VOD) di Twitch: JustClip legge la chat con
# l'API di clip.justapps.it, la stessa dell'app web, trova i momenti in cui
# esplode e ne fa clip, orizzontali (16:9) o verticali (9:16), con FFmpeg.
# La chat si analizza a blocchi di 20 minuti, così la finestra resta viva
# anche con le live di molte ore.

import http
import json
import fs
import os
import math
import picchi

let API = "https://clip.justapps.it/api/twitch"
let BLOCCO = 1200
let ROSA = "#FF4081"

let link = ""
let errore = ""
let avviso = ""

# Il video aperto: id, title, duration, channel, login, thumbnail.
let video = nil
let messaggi = []
let analizzato = 0
let momenti = []
let scelto = nil

let sensibilita = "media"
let durata = 30
let verticale = false
let cartella = ""
let ffmpeg = false

# «Tutta la chat»: un blocco alla volta, a ogni tic della finestra, così
# la barra avanza e si può fermare.
let tutto = false
# I momenti in ordine di tempo o dal più forte.
let per_forza = false
# Le clip già fatte, nella cartella.
let fatte = []

# ------------------------------------------------------------ rete

fn chiedi(percorso)
    match http.get(API + percorso, {"Accept": "application/json"})
        Ok(r) =>
            match json.parse(r["body"])
                Ok(v) =>
                    if type_of(v) == "map" and contains(v, "error")
                        return Err(spiega(v["error"]))
                    if r["status"] != 200
                        return Err("il server ha risposto {r["status"]}")
                    return Ok(v)
                Err(e) => return Err("il server ha risposto {r["status"]}")
        Err(e) =>
            if contains(e, "not allowed")
                return Err("l'app non ha il permesso di usare la rete")
            return Err("clip.justapps.it non risponde, controlla la connessione")

fn spiega(codice)
    if codice == "not_found" or codice == "video_not_found"
        return "il video non esiste o è stato tolto"
    if codice == "subscriber_only" or codice == "sub_only"
        return "il video è solo per gli abbonati del canale"
    return codice

# L'id di un link come twitch.tv/videos/123456789 (o il numero da solo).
fn id_video(testo)
    let t = trim(testo)
    for prefisso in ["https://", "http://", "www.", "m.", "go."]
        if starts_with(t, prefisso)
            t = slice(t, len(prefisso))
    let parti = split(t, "/")
    let cifre = ""
    if len(parti) == 1
        cifre = parti[0]
    elif len(parti) >= 3 and parti[0] == "twitch.tv" and parti[1] == "videos"
        cifre = parti[2]
    elif len(parti) >= 4 and parti[0] == "twitch.tv" and parti[2] == "video"
        cifre = parti[3]
    let q = index_of(cifre, "?")
    if is_some(q)
        cifre = slice(cifre, 0, unwrap(q))
    if cifre == "" or not all(chars(cifre), |c| ord(c) >= 48 and ord(c) <= 57)
        return nil
    return cifre

fn apri()
    errore = ""
    avviso = ""
    let id = id_video(link)
    if id == nil
        errore = "Incolla il link di un video di Twitch, come twitch.tv/videos/123456789."
        return
    match chiedi("/video/" + id)
        Ok(v) =>
            video = v
            messaggi = []
            analizzato = 0
            momenti = []
            scelto = nil
            analizza()
        Err(e) => errore = "Non riesco ad aprire il video: {e}"

# ------------------------------------------------------------ chat

# I messaggi del prossimo blocco della chat, poi i momenti di nuovo.
fn analizza()
    if video == nil or analizzato >= video["duration"]
        return
    let da = analizzato
    let a = min(da + BLOCCO, video["duration"] + 1)
    let pagina = chiedi("/comments/{video["id"]}?offset={da}")
    let pagine = 0
    while true
        match pagina
            Ok(p) =>
                let fatto = false
                for m in p["messages"]
                    if m["t"] < da
                        continue
                    if m["t"] >= a
                        fatto = true
                        break
                    messaggi.push(m)
                let prossima = unwrap_or(get(p, "next"), nil)
                pagine += 1
                if fatto or prossima == nil or len(p["messages"]) == 0
                    break
                pagina = chiedi("/comments/{video["id"]}?cursor={codifica(prossima)}")
            Err(e) =>
                errore = "La chat si è fermata a {orario(da)}: {e}"
                return
    analizzato = a
    ricalcola()

fn analizza_tutto()
    tutto = not tutto

fn tic()
    if not tutto
        return
    if video == nil or analizzato >= video["duration"] or errore != ""
        tutto = false
        return
    analizza()
    if analizzato >= video["duration"]
        tutto = false

fn ogni()
    if tutto
        return 30
    return 0

fn ordina(f)
    per_forza = f
    ricalcola()

fn elenca_fatte()
    match fs.list(cartella)
        Ok(nomi) => fatte = reversed(filter(nomi, |n| ends_with(n, ".mp4")))
        Err(e) => fatte = []

fn ricalcola()
    if video == nil
        return
    momenti = picchi.trova(messaggi, 0, analizzato, sensibilita, max(durata, 20), 25)
    if per_forza
        sort(momenti, |m| 0.0 - m["z"])
    else
        sort(momenti, |m| m["t"])
    if len(momenti) == 0 and analizzato > 0
        avviso = "Ancora nessun momento: prova una sensibilità più alta o analizza altra chat."
    else
        avviso = ""

fn sensibile(s)
    sensibilita = s
    ricalcola()

fn quota()
    if video == nil or video["duration"] == 0
        return 0.0
    return min(1.0, float(analizzato) / float(video["duration"]))

# ------------------------------------------------------------ clip

fn trova_ffmpeg()
    match os.run("ffmpeg", ["-version"])
        Ok(r) => ffmpeg = r["code"] == 0
        Err(e) => ffmpeg = false

fn cartella_clip()
    let casa = unwrap_or(os.env("HOME"), "sys:/home")
    return casa + "/Video/JustClip"

# I programmi Linux vedono i percorsi senza "sys:".
fn per_linux(p)
    if starts_with(p, "sys:")
        return slice(p, 4)
    return p

fn nome_file(m, forma)
    let base = ""
    for c in chars(video["login"])
        if picchi.alfanumerico(c)
            base += c
    return "{base}-{video["id"]}-{replace(orario(m["t"]), ":", "-")}-{forma}.mp4"

fn esporta(m)
    errore = ""
    avviso = ""
    scelto = m
    trova_ffmpeg()
    if not ffmpeg
        errore = "Per fare le clip serve FFmpeg: installalo dal Negozio (cerca «FFmpeg») e riprova."
        return
    let inizio = max(0, m["t"] - durata * 2 / 3)
    let dir = cartella_clip()
    fs.mkdir(dir)
    let forma = "16x9"
    if verticale
        forma = "9x16"
    let file = dir + "/" + nome_file(m, forma)
    let argomenti = ["-y", "-hide_banner", "-loglevel", "error", "-ss", str(inizio), "-i", "{API}/vod-playlist/{video["id"]}", "-t", str(durata)]
    if verticale
        extend(argomenti, ["-vf", "crop=ih*9/16:ih,scale=1080:1920", "-c:v", "libx264", "-preset", "veryfast", "-crf", "21", "-c:a", "aac", "-b:a", "160k"])
    else
        extend(argomenti, ["-c", "copy", "-bsf:a", "aac_adtstoasc"])
    argomenti.push(per_linux(file))
    match os.run("ffmpeg", argomenti)
        Ok(r) =>
            if r["code"] == 0
                avviso = "Clip salvata in {file}"
                elenca_fatte()
                os.notify("Clip pronta", nome_file(m, forma))
            else
                errore = "FFmpeg non è riuscito a fare la clip: {ultima_riga(r["stdout"] + r["stderr"])}"
        Err(e) => errore = "Non riesco ad avviare FFmpeg: {e}"

fn ultima_riga(testo)
    let righe = filter(lines(testo), |r| trim(r) != "")
    if len(righe) == 0
        return "nessun messaggio"
    return righe[len(righe) - 1]

fn imposta_durata(s)
    durata = s
    ricalcola()

# ------------------------------------------------------------ testo

fn orario(secondi)
    let s = int(secondi)
    let h = s / 3600
    let m = (s % 3600) / 60
    let r = s % 60
    if h > 0
        return "{h}:{pad_start(str(m), 2, "0")}:{pad_start(str(r), 2, "0")}"
    return "{m}:{pad_start(str(r), 2, "0")}"

fn forza(m)
    let z = m["z"]
    if z >= 6.0
        return "esplosivo"
    if z >= 4.0
        return "forte"
    return "buono"

fn descrizione(m)
    let e = picchi.esempi(messaggi, m["t"], 3)
    if len(e) == 0
        return "{math.round(m["attivita"])} messaggi in 10 secondi"
    return join(e, " · ")

fn link_twitch(m)
    let s = int(max(0, m["t"] - 10))
    return "twitch.tv/videos/{video["id"]}?t={s / 3600}h{(s % 3600) / 60}m{s % 60}s"

fn codifica(testo)
    let esadecimale = "0123456789ABCDEF"
    let fuori = ""
    for c in chars(testo)
        let n = ord(c)
        if (n >= 48 and n <= 57) or (n >= 65 and n <= 90) or (n >= 97 and n <= 122) or c == "-" or c == "_" or c == "." or c == "~"
            fuori += c
        else
            fuori += "%" + slice(esadecimale, n / 16, n / 16 + 1) + slice(esadecimale, n % 16, n % 16 + 1)
    return fuori

fn chiudi()
    tutto = false
    video = nil
    messaggi = []
    momenti = []
    scelto = nil
    errore = ""
    avviso = ""

cartella = cartella_clip()
trova_ffmpeg()
elenca_fatte()

view
    window "JustClip" width: 1000, height: 680, accent: "#FF4081", every: ogni() -> tic()
        split
            column width: 260, gap: 10
                row gap: 12
                    image "icon.png" width: 44, height: 44, radius: 11
                    column gap: 0
                        label "JustClip" weight: "bold"
                        label "Le clip migliori di una live" size: 12, color: "muted"
                input link text: "Video di Twitch", placeholder: "twitch.tv/videos/…"
                button "Trova i momenti" icon: "sparkles", style: "primary", stretch: true -> apri()
                section "Sensibilità"
                group direction: "row"
                    button "Bassa" selected: sensibilita == "bassa" -> sensibile("bassa")
                    button "Media" selected: sensibilita == "media" -> sensibile("media")
                    button "Alta" selected: sensibilita == "alta" -> sensibile("alta")
                section "Durata della clip"
                group direction: "row"
                    button "20 s" selected: durata == 20 -> imposta_durata(20)
                    button "30 s" selected: durata == 30 -> imposta_durata(30)
                    button "60 s" selected: durata == 60 -> imposta_durata(60)
                switch verticale text: "Verticale 9:16", description: "Per TikTok, Reels e Shorts"
                spacer
                if ffmpeg
                    pill "FFmpeg pronto" active: true
                else
                    alert "Per salvare le clip serve FFmpeg, dal Negozio." tone: "info"
                label "Le clip vanno in {cartella}" color: "#888888", size: 12
            column gap: 14
                if video == nil
                    header "Trova i momenti" description: "Twitch: i video e le live finite"
                    if errore != ""
                        alert errore tone: "warning"
                    empty "Incolla un link" icon: "clapperboard", description: "JustClip legge la chat del video e trova dove esplode: risate, hype, emoji, maiuscole"
                    if len(fatte) > 0
                        section "Le tue clip" trailing: "{len(fatte)}"
                        scroll height: 200
                            list
                                for f in fatte
                                    item f icon: "film", description: cartella
                    card
                        feature "Dalla chat" icon: "message-circle", description: "Gli stessi calcoli dell'app web: volume dei messaggi e quota di reazioni"
                        feature "Orizzontali o verticali" icon: "smartphone", description: "16:9 com'è il video, o 9:16 tagliato al centro"
                        feature "Sul tuo computer" icon: "hard-drive", description: "FFmpeg scarica solo i secondi della clip"
                else
                    header video["title"] description: "{video["channel"]} · {orario(video["duration"])}" -> chiudi()
                        if analizzato < video["duration"]
                            button "Altri 20 minuti" icon: "plus" -> analizza()
                            if tutto
                                button "Ferma" icon: "pause" -> analizza_tutto()
                            else
                                button "Tutta la chat" icon: "fast-forward" -> analizza_tutto()
                    progress quota() text: "Chat analizzata fino a {orario(analizzato)}"
                    if errore != ""
                        alert errore tone: "warning"
                    if avviso != ""
                        alert avviso tone: "success"
                    if len(momenti) > 1
                        row gap: 10
                            label "{len(momenti)} momenti" color: "muted", size: 13
                            spacer
                            group direction: "row"
                                button "Per tempo" icon: "clock", selected: not per_forza -> ordina(false)
                                button "Più forti" icon: "flame", selected: per_forza -> ordina(true)
                    if len(momenti) == 0
                        empty "Nessun momento" icon: "search", description: "{len(messaggi)} messaggi letti finora"
                    scroll height: 440
                        list
                            for m in momenti
                                accordion "{orario(m["t"])} · {forza(m)}" icon: "flame"
                                    label descrizione(m) color: "#BBBBBB", size: 13
                                    row gap: 8
                                        label link_twitch(m) color: "#888888", size: 12
                                        spacer
                                        if verticale
                                            button "Clip 9:16" icon: "scissors", style: "primary" -> esporta(m)
                                        else
                                            button "Clip 16:9" icon: "scissors", style: "primary" -> esporta(m)
