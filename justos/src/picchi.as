# picchi.as — i momenti in cui la chat esplode, come src/lib/peaks.ts
# dell'app web: ogni messaggio ha un peso (parole da hype, emoji, maiuscole,
# "!!", "??"), i messaggi si contano al secondo e si smussano, e un momento
# è un massimo locale che si stacca dalla sua linea di base (z-score robusto
# con mediana e MAD, così una chat affollata non segna tutto e una tranquilla
# funziona lo stesso).

import math

let HYPE = ["lul", "lol", "lmao", "lmfao", "kekw", "kek", "omegalul", "icant", "xd", "xdd", "haha", "hahaha", "ahah", "ahahah", "jaja", "jajaja", "pog", "pogchamp", "poggers", "pogu", "poggies", "pogger", "w", "ww", "www", "holy", "wtf", "omg", "clip", "clipit", "clipped", "insane", "gg", "ez", "rip", "wow", "letsgo", "lets", "goat", "aura", "monkas", "pepega", "sadge", "omegakek", "ratio", "nooo", "noooo", "what", "bruh", "madonna", "dio", "assurdo", "pazzesco", "raga", "clippa", "grande", "oddio"]
let EMOJI = ["😂", "🤣", "💀", "🔥", "😱", "😭", "🤯", "👀", "🫡", "💯", "🥶", "😳"]
let SOGLIA = {"bassa": 3.2, "media": 2.4, "alta": 1.8}

let parole_hype = {}
for p in HYPE
    parole_hype[p] = true

fn alfanumerico(c)
    let n = ord(c)
    if (n >= 48 and n <= 57) or (n >= 97 and n <= 122) or (n >= 65 and n <= 90)
        return true
    # Le lettere accentate e degli altri alfabeti; non le emoji.
    return n >= 192 and n < 8192

fn lettera(c)
    let n = ord(c)
    return (n >= 97 and n <= 122) or (n >= 65 and n <= 90) or (n >= 192 and n < 8192)

fn parole(testo)
    let fuori = []
    let p = ""
    for c in chars(lower(testo))
        if alfanumerico(c)
            p += c
        elif p != ""
            fuori.push(p)
            p = ""
    if p != ""
        fuori.push(p)
    return fuori

# Solo i caratteri di `ammessi`.
fn fatta_di(p, ammessi)
    for c in chars(p)
        if not contains(ammessi, c)
            return false
    return true

# Le lettere di una parola senza ripetizioni consecutive: "luuul" -> "lul".
fn corse(p)
    let fuori = ""
    let prima = ""
    for c in chars(p)
        if c != prima
            fuori += c
            prima = c
    return fuori

# Le risate e le acclamazioni scritte a modo proprio, come le regex
# dell'app web: ahahah, jajaja, xddd, luuul, wwww, noooo.
fn hype_libera(p)
    let r = corse(p)
    if len(p) >= 4 and fatta_di(p, "ha") and (contains(p, "haha") or contains(p, "ahah"))
        return true
    if len(p) >= 4 and fatta_di(p, "ja") and starts_with(p, "jaja")
        return true
    if r == "xd" or r == "lul" or (r == "w" and len(p) >= 2)
        return true
    return r == "no" and len(p) >= 4

fn peso(testo)
    let m = trim(testo)
    if m == ""
        return 0.0
    let w = 1.0
    for p in parole(m)
        if contains(parole_hype, p) or hype_libera(p)
            w += 1.0
            break
    for e in EMOJI
        if contains(m, e)
            w += 0.5
            break
    if contains(m, "!!") or contains(m, "??") or contains(m, "!?") or contains(m, "?!")
        w += 0.5
    let lettere = ""
    for c in chars(m)
        if lettera(c)
            lettere += c
    if len(lettere) >= 4 and upper(lettere) == lettere and lower(lettere) != lettere
        w += 0.5
    return min(w, 3.0)

fn hype(testo)
    return peso(testo) > 1.0

# Somma mobile su `w` secondi, centrata.
fn smussa(s, w)
    let n = len(s)
    let fuori = repeat([0.0], n)
    let meta = w / 2
    let acc = 0.0
    for i in 0..(n + meta)
        if i < n
            acc += s[i]
        if i - w >= 0
            acc -= s[i - w]
        let j = i - meta
        if j >= 0 and j < n
            fuori[j] = acc
    return fuori

fn mediana(valori)
    let n = len(valori)
    if n == 0
        return 0.0
    let a = sorted(valori)
    let m = n / 2
    if n % 2 == 1
        return a[m]
    return (a[m - 1] + a[m]) / 2.0

# Lo z-score robusto di s[i] rispetto alla finestra intorno (senza i 15
# secondi vicini).
fn z_in(s, i, finestra, passo, pavimento)
    let meta = finestra / 2
    let campione = []
    let j = max(0, i - meta)
    let fine = min(len(s), i + meta)
    while j < fine
        if abs(j - i) > 15
            campione.push(s[j])
        j += passo
    if len(campione) < 10
        return 0.0
    let base = mediana(campione)
    let mad = mediana(map(campione, |v| abs(v - base))) * 1.4826
    return (s[i] - base) / max(mad, pavimento)

# Due segnali, ciascuno contro la propria base: il volume (quanti messaggi)
# e la quota di reazioni (risate, hype, emoji: funziona anche quando la
# chat è satura).
fn z_unito(volume, quota, i, finestra, passo)
    let zv = z_in(volume, i, finestra, passo, sqrt(max(1.0, volume[i])))
    let zr = z_in(quota, i, finestra, passo, 0.03)
    return max(zv, zr) + 0.35 * max(0.0, min(zv, zr))

# I momenti migliori di una chat: messaggi {t, m}, dal secondo t0 al t1.
fn trova(messaggi, t0, t1, sensibilita, distanza, quanti)
    let n = max(1, math.ceil(t1 - t0) + 1)
    let conta = repeat([0.0], n)
    let reazioni = repeat([0.0], n)
    for m in messaggi
        let i = math.floor(m["t"] - t0)
        if i >= 0 and i < n
            conta[i] += 1.0
            if hype(m["m"])
                reazioni[i] += 1.0
    let volume = smussa(conta, 10)
    let h = smussa(reazioni, 10)
    let quota = repeat([0.0], n)
    for i in 0..n
        quota[i] = h[i] / (volume[i] + 4.0)
    let soglia = SOGLIA[sensibilita]
    let z = repeat([0.0], n)
    for i in 0..n
        if h[i] >= 3.0
            z[i] = z_unito(volume, quota, i, 600, 3)
    let candidati = []
    for i in 1..(n - 1)
        if z[i] >= soglia and z[i] >= z[i - 1] and z[i] >= z[i + 1]
            candidati.push({"t": t0 + i, "z": z[i], "attivita": volume[i], "punti": z[i] * math.log2(2.0 + h[i])})
    return sopprimi(candidati, distanza, quanti)

# Il momento migliore in ogni intorno di `distanza` secondi.
fn sopprimi(picchi, distanza, quanti)
    let fuori = []
    for p in sorted(picchi, |p| -p["punti"])
        if any(fuori, |q| abs(q["t"] - p["t"]) < distanza)
            continue
        fuori.push(p)
        if len(fuori) >= quanti
            break
    return fuori

# Qualche messaggio tipico intorno a un momento, i più pesanti.
fn esempi(messaggi, t, quanti)
    let pesi = {}
    for m in messaggi
        if m["t"] >= t - 6 and m["t"] <= t + 6
            let k = trim(m["m"])
            if k != ""
                pesi[k] = unwrap_or(get(pesi, k), 0.0) + peso(k)
    let ordinati = sorted(items(pesi), |kv| -kv[1])
    let fuori = []
    for kv in ordinati
        if len(fuori) >= quanti
            break
        let k = kv[0]
        if len(k) > 60
            k = slice(k, 0, 57) + "…"
        fuori.push(k)
    return fuori
