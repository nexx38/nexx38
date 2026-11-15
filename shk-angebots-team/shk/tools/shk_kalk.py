#!/usr/bin/env python3
"""Deterministische Rechen- und Pruefhilfe fuer das SHK-Angebots-Team.

Sprachmodelle rechnen nicht verlaesslich. Alle Summen, MwSt, Margen, Foerderquoten
und Pruefregeln laufen deshalb hier durch.

  shk_kalk.py kalk    <positionen.json>                 -> kalkulierte Positionen + Summen
  shk_kalk.py foerder <kalkulation.json> <profil.json>  -> Foerderung + Wirtschaftlichkeit
  shk_kalk.py check   <angebot.json>                    -> Ampel-Liste (liest nur, schreibt nichts)

Config: $SHK_HOME (Default ~/.claude/shk) / shk-config.json und foerderung.json
Ausgabe: JSON auf stdout. Mit --md zusaetzlich bzw. stattdessen Markdown.
"""
import json, os, re, sys
from datetime import date, datetime

SHK_HOME = os.environ.get("SHK_HOME", os.path.expanduser("~/.claude/shk"))


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def cfg():
    return load(os.path.join(SHK_HOME, "shk-config.json"))


def fcfg():
    return load(os.path.join(SHK_HOME, "foerderung.json"))


def r2(x):
    # kaufmaennisch runden (nicht Banker's rounding)
    from decimal import Decimal, ROUND_HALF_UP
    return float(Decimal(str(x)).quantize(Decimal("0.01"), rounding=ROUND_HALF_UP))


def parse_date(s):
    if not s:
        return None
    return datetime.strptime(str(s)[:10], "%Y-%m-%d").date()


def today():
    env = os.environ.get("SHK_HEUTE")  # fuer reproduzierbare Tests
    return parse_date(env) if env else date.today()


def months_between(d1, d2):
    return (d2.year - d1.year) * 12 + (d2.month - d1.month) - (1 if d2.day < d1.day else 0)


# --------------------------------------------------------------------------- kalk
def kalk(doc, c=None):
    c = c or cfg()
    sats = c["stundensaetze_netto"]
    intern = c["interne_lohnkosten_stunde"]
    auf_mat = c["materialaufschlag_prozent"] / 100
    auf_fremd = c.get("fremdleistung_aufschlag_prozent", c["materialaufschlag_prozent"]) / 100
    fehler = []
    out = []
    for p in doc["positionen"]:
        p = dict(p)
        typ = p.get("typ")
        menge = float(p.get("menge", 0))
        if typ == "material":
            ek = p.get("ek_netto")
            if ek is None:
                fehler.append(f"{p['id']}: material ohne ek_netto")
                ek = 0
            auf = p.get("aufschlag_prozent", auf_mat * 100) / 100
            p["ep_netto"] = r2(float(ek) * (1 + auf))
            p["kosten_ep"] = float(ek)
        elif typ == "lohn":
            q = p.get("qualifikation", "geselle")
            if q not in sats:
                fehler.append(f"{p['id']}: unbekannte qualifikation '{q}'")
                q = "geselle"
            p["ep_netto"] = r2(sats[q])
            p["kosten_ep"] = float(intern.get(q, 0))
        elif typ == "fremdleistung":
            ek = float(p.get("ek_netto", 0))
            auf = p.get("aufschlag_prozent", auf_fremd * 100) / 100
            p["ep_netto"] = r2(ek * (1 + auf))
            p["kosten_ep"] = ek
        elif typ == "pauschale":
            p["ep_netto"] = r2(float(p.get("vk_netto", 0)))
            p["kosten_ep"] = float(p.get("kosten_netto", 0))
        else:
            fehler.append(f"{p.get('id')}: unbekannter typ '{typ}'")
            p["ep_netto"] = 0.0
            p["kosten_ep"] = 0.0
        p["gp_netto"] = r2(menge * p["ep_netto"])
        p["kosten_gp"] = r2(menge * p["kosten_ep"])
        out.append(p)

    gewerke = {}
    for p in out:
        g = gewerke.setdefault(p.get("gewerk", "Sonstiges"), {"vk_netto": 0.0, "kosten": 0.0})
        g["vk_netto"] += p["gp_netto"]
        g["kosten"] += p["kosten_gp"]
    for name, g in gewerke.items():
        g["vk_netto"] = r2(g["vk_netto"])
        g["kosten"] = r2(g["kosten"])
        g["marge_eur"] = r2(g["vk_netto"] - g["kosten"])
        g["marge_prozent"] = round(100 * g["marge_eur"] / g["vk_netto"], 1) if g["vk_netto"] else 0.0

    netto = r2(sum(p["gp_netto"] for p in out))
    mwst_satz = c["mwst_prozent"]
    mwst = r2(netto * mwst_satz / 100)
    res = dict(doc)
    res["positionen"] = out
    res["summen"] = {
        "netto": netto,
        "mwst_prozent": mwst_satz,
        "mwst": mwst,
        "brutto": r2(netto + mwst),
        "kosten_gesamt": r2(sum(p["kosten_gp"] for p in out)),
        "gewerke": gewerke,
    }
    res["summen"]["marge_gesamt_prozent"] = (
        round(100 * (netto - res["summen"]["kosten_gesamt"]) / netto, 1) if netto else 0.0)
    res["kalk_fehler"] = fehler
    res["kalk_config_unverifiziert"] = [k for k in ("stundensaetze_netto", "interne_lohnkosten_stunde")
                                        if not c[k].get("_verifiziert", False)]
    return res


# ------------------------------------------------------------------------ foerder
def staffel_wert(staffel, key, val):
    for s in staffel:
        if val <= s[key]:
            return s["wert"]
    return 0


def foerder(kal, profil, f=None, c=None):
    f = f or fcfg()
    c = c or cfg()
    heute = today()
    warn = []
    stand = parse_date(f["stand_datum"])
    alter = months_between(stand, heute)
    if alter >= c.get("foerder_stand_max_alter_monate", 3):
        warn.append(f"WARNUNG: Foerderdaten-Stand {f['stand_datum']} ist {alter} Monate alt "
                    f"(Grenze {c.get('foerder_stand_max_alter_monate', 3)} Monate). Saetze vor Angebotsversand pruefen!")
    if not f.get("offiziell_verifiziert"):
        warn.append("WARNUNG: Foerdersaetze nicht offiziell verifiziert (" + f.get("quelle", "") + ")")

    prog = next(p for p in f["programme"] if p["id"] == profil.get("programm", "KFW_458"))
    s = prog["saetze_prozent"]
    selbst = profil.get("selbstnutzer", False)
    antrag = parse_date(profil.get("antragsdatum")) or heute
    bausteine = []
    bausteine.append(("Grundfoerderung", s["grundfoerderung"]["wert"], True))

    alt = profil.get("altheizung", {})
    kb = s["klimageschwindigkeitsbonus"]
    alter_heizung = (antrag.year - int(alt["inbetriebnahme_jahr"])) if alt.get("inbetriebnahme_jahr") else None
    kb_ok = selbst and alt.get("funktionstuechtig", True) and (
        alt.get("typ") in ("oel", "kohle", "gasetage", "nachtspeicher") or
        (alt.get("typ") == "gas" and alter_heizung is not None and alter_heizung >= 20))
    if alt.get("typ") == "gas" and alter_heizung is None:
        warn.append("Klimageschwindigkeitsbonus: Inbetriebnahmejahr Gaskessel unbekannt -> Rueckfrage")
    if kb_ok:
        bausteine.append(("Klimageschwindigkeitsbonus", staffel_wert(
            [{"bis": parse_date(x["bis"]), "wert": x["wert"]} for x in kb["staffel_nach_antragsdatum"]],
            "bis", antrag), True))

    zve = profil.get("zve")
    if selbst and zve is not None:
        w = staffel_wert(s["einkommensbonus"]["staffel_zve"], "bis_zve", zve)
        if w:
            bausteine.append(("Einkommensbonus", w, True))
    elif selbst:
        warn.append("Einkommensbonus nicht beruecksichtigt: zvE unbekannt (optional beim Kunden erfragen)")

    eb = s.get("effizienzbonus")
    if eb and profil.get("natuerliches_kaeltemittel"):
        bausteine.append(("Effizienzbonus", eb["wert"], not eb.get("unbestaetigt", False)))

    deckel = prog["deckel_prozent"]["niedrigeinkommen" if (zve is not None and zve <= 30000)
                                    else "standard"]
    def quote(nur_bestaetigt):
        return min(deckel, sum(w for _, w, ok in bausteine if ok or not nur_bestaetigt))

    kmax = prog["foerderfaehige_kosten_max"]
    cap = kmax.get("konservativ", kmax["erste_wohneinheit"])
    nicht = [p for p in kal["positionen"] if p.get("foerderfaehig") is False]
    netto_ff = sum(p["gp_netto"] for p in kal["positionen"] if p.get("foerderfaehig") is not False)
    brutto_ff = r2(netto_ff * (1 + kal["summen"]["mwst_prozent"] / 100))
    basis = min(brutto_ff, cap)
    q_sicher = quote(True)
    q_max = quote(False)
    zuschuss = r2(basis * q_sicher / 100)
    zuschuss_max = r2(basis * q_max / 100)

    # Wirtschaftlichkeit
    e = f["energiepreise"]
    if not e.get("_verifiziert"):
        warn.append(f"Energiepreise sind Annahmen (Stand {e['_stand_datum']}) - Kundentarif einsetzen")
    gas = profil.get("gasverbrauch_kwh_a")
    annahmen = []
    if not gas:
        bj = int(profil.get("baujahr", 1990))
        tab = e["spez_endenergie_gas_kwh_m2a_fallback"]
        spez = tab["vor_1979"] if bj < 1979 else tab["1979_1994"] if bj <= 1994 else \
            tab["1995_2001"] if bj <= 2001 else tab["ab_2002"]
        gas = spez * float(profil["wohnflaeche_m2"])
        annahmen.append(f"Gasverbrauch geschaetzt: {spez} kWh/m2a x {profil['wohnflaeche_m2']} m2 = "
                        f"{gas:.0f} kWh/a (Rueckfrage: echte Jahresabrechnung)")
    waerme = gas * e["kesselwirkungsgrad_alt"]
    jaz = float(profil.get("jaz", 3.2))
    if "jaz" not in profil:
        annahmen.append("JAZ 3,2 angenommen (Herstellerrechner/Vorlauftemperatur pruefen)")
    strom = waerme / jaz
    k_alt = gas * e["gas_ct_kwh"] / 100 + e["gas_grundpreis_eur_jahr"] + e["wartung_gas_eur_jahr"] + \
        e["schornsteinfeger_gas_eur_jahr"]
    k_neu = strom * e["strom_wp_tarif_ct_kwh"] / 100 + e["strom_wp_grundpreis_eur_jahr"] + e["wartung_wp_eur_jahr"]
    n = e["betrachtungszeitraum_jahre"]
    ga, sa = e["preissteigerung_gas_prozent_pa"] / 100, e["preissteigerung_strom_prozent_pa"] / 100
    kum, amort_voll, amort_mehr = 0.0, None, None
    invest = kal["summen"]["brutto"] - zuschuss
    vgl = c["vergleich_gasbrennwert_ersatz_brutto"]["wert"]
    mehr = invest - vgl
    jahre = []
    for j in range(1, n + 1):
        alt_j = (gas * e["gas_ct_kwh"] / 100) * (1 + ga) ** (j - 1) + e["gas_grundpreis_eur_jahr"] + \
            e["wartung_gas_eur_jahr"] + e["schornsteinfeger_gas_eur_jahr"]
        neu_j = (strom * e["strom_wp_tarif_ct_kwh"] / 100) * (1 + sa) ** (j - 1) + \
            e["strom_wp_grundpreis_eur_jahr"] + e["wartung_wp_eur_jahr"]
        kum += alt_j - neu_j
        jahre.append({"jahr": j, "ersparnis": r2(alt_j - neu_j), "kumuliert": r2(kum)})
        if amort_voll is None and kum >= invest:
            amort_voll = j
        if amort_mehr is None and kum >= mehr:
            amort_mehr = j
    co2_alt = gas * e["co2_kg_kwh_gas"] / 1000
    co2_neu = strom * e["co2_kg_kwh_strom"] / 1000
    return {
        "programm": prog["name"],
        "stand_datum": f["stand_datum"],
        "warnungen": warn,
        "bausteine": [{"name": n_, "prozent": w, "bestaetigt": ok} for n_, w, ok in bausteine],
        "foerderquote_prozent": q_sicher,
        "foerderquote_max_prozent": q_max,
        "deckel_prozent": deckel,
        "foerderfaehige_kosten_brutto": brutto_ff,
        "nicht_foerderfaehige_positionen": [p["id"] for p in nicht],
        "bemessungsgrundlage": basis,
        "zuschuss": zuschuss,
        "zuschuss_inkl_unbestaetigt": zuschuss_max,
        "voraussetzungen": prog.get("voraussetzung", []),
        "wirtschaftlichkeit": {
            "annahmen": annahmen,
            "gasverbrauch_kwh_a": round(gas),
            "waermebedarf_kwh_a": round(waerme),
            "jaz": jaz,
            "stromverbrauch_wp_kwh_a": round(strom),
            "kosten_alt_jahr1": r2(k_alt),
            "kosten_neu_jahr1": r2(k_neu),
            "ersparnis_jahr1": r2(k_alt - k_neu),
            "invest_brutto_nach_foerderung": r2(invest),
            "vergleich_gasbrennwert_brutto": vgl,
            "mehrkosten_ggue_gas": r2(mehr),
            "amortisation_vollkosten_jahre": amort_voll,
            "amortisation_mehrkosten_jahre": amort_mehr if mehr > 0 else 0,
            "ersparnis_kumuliert": r2(kum),
            "betrachtung_jahre": n,
            "co2_alt_t_a": round(co2_alt, 1),
            "co2_neu_t_a": round(co2_neu, 1),
            "verlauf": [x for x in jahre if x["jahr"] in (1, 5, 10, 15, 20)],
        },
    }


# -------------------------------------------------------------------------- check
TIPPFEHLER = {
    "inbetriebname": "Inbetriebnahme", "hydraulicher": "hydraulischer", "warmepumpe": "Wärmepumpe",
    "wärmepume": "Wärmepumpe", "demotage": "Demontage", "entsorgug": "Entsorgung",
    "heizkörperr": "Heizkörper", "ausdehungsgefäß": "Ausdehnungsgefäß", "montge": "Montage",
    "pauschl": "pauschal", "lieferrung": "Lieferung", "speichr": "Speicher",
}


def norm(t):
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9äöüß ]", " ", (t or "").lower())).strip()


def check(ang, c=None):
    c = c or cfg()
    heute = today()
    amp = []  # (farbe, bereich, text)

    def add(farbe, bereich, text):
        amp.append({"ampel": farbe, "bereich": bereich, "befund": text})

    # Status
    st = ang.get("status")
    if st != c["angebotsstatus_beim_speichern"]:
        add("rot", "Status", f"Status ist '{st}', erwartet '{c['angebotsstatus_beim_speichern']}'")
    else:
        add("gruen", "Status", "Entwurf, nicht versendet")

    # Summen & MwSt neu rechnen
    re_k = kalk({"positionen": ang["positionen"]}, c)
    s_ang, s_neu = ang.get("summen", {}), re_k["summen"]
    diffs = []
    for p_alt, p_neu in zip(ang["positionen"], re_k["positionen"]):
        if abs(float(p_alt.get("gp_netto", -1)) - p_neu["gp_netto"]) > 0.01:
            diffs.append(f"{p_alt['id']}: GP {p_alt.get('gp_netto')} statt {p_neu['gp_netto']}")
    for k in ("netto", "mwst", "brutto"):
        if abs(float(s_ang.get(k, -1)) - s_neu[k]) > 0.01:
            diffs.append(f"{k}: {s_ang.get(k)} statt {s_neu[k]}")
    if diffs:
        add("rot", "Summen", "; ".join(diffs))
    else:
        add("gruen", "Summen", f"netto {s_neu['netto']:.2f} / brutto {s_neu['brutto']:.2f} nachgerechnet")
    if float(s_ang.get("mwst_prozent", -1)) != c["mwst_prozent"]:
        add("rot", "MwSt", f"MwSt-Satz {s_ang.get('mwst_prozent')} % statt {c['mwst_prozent']} %")
    else:
        add("gruen", "MwSt", f"{c['mwst_prozent']} % = {s_neu['mwst']:.2f} EUR korrekt")
    if re_k["kalk_fehler"]:
        add("rot", "Kalkulation", "; ".join(re_k["kalk_fehler"]))

    # Nullpositionen
    nulls = [p["id"] for p in re_k["positionen"] if p["gp_netto"] <= 0 and not p.get("optional")]
    if nulls:
        add("rot", "Positionen", "Menge/Preis 0: " + ", ".join(nulls))

    # Doppelpositionen
    seen, dup = {}, []
    for p in ang["positionen"]:
        keys = [("text", norm(p.get("kurztext")))]
        if p.get("artikelnummer"):
            keys.append(("art", p["artikelnummer"]))
        for k in keys:
            if k in seen:
                dup.append(f"{seen[k]} = {p['id']} ({p.get('kurztext')})")
            else:
                seen[k] = p["id"]
    add("gelb" if dup else "gruen", "Doppelpositionen", "; ".join(dup) if dup else "keine gefunden")

    # Pflichtposten
    texte = " | ".join(norm(p.get("kurztext", "") + " " + p.get("langtext", "")) for p in ang["positionen"])
    fehlend = []
    for m in ang.get("massnahmen", []):
        for name, kws in c["pflichtposten_je_massnahme"].get(m, {}).items():
            if not any(norm(k) in texte for k in kws):
                fehlend.append(name)
    add("rot" if fehlend else "gruen", "Vergessene Posten",
        "fehlt: " + ", ".join(fehlend) if fehlend else "Pflichtposten vollstaendig")

    # Marge je Gewerk
    for g, v in s_neu["gewerke"].items():
        ziel = c["marge_ziel_prozent"].get(g, c["marge_ziel_prozent"]["default"])
        m = v["marge_prozent"]
        farbe = "rot" if m < c["marge_rot_unter_prozent"] else "gelb" if m < ziel else "gruen"
        add(farbe, f"Marge {g}", f"{m:.1f} % ({v['marge_eur']:.2f} EUR), Ziel {ziel} %")
    if re_k["kalk_config_unverifiziert"]:
        add("gelb", "Stundensaetze", "Stundensaetze/Lohnkosten in shk-config.json noch nicht verifiziert")

    # Preisalter
    maxa = c["preis_max_alter_tage"]
    alt, ohne, schaetz = [], [], []
    for p in ang["positionen"]:
        if p.get("typ") not in ("material", "fremdleistung"):
            continue
        if p.get("preis_quelle") == "schaetzung":
            schaetz.append(p["id"])
        d = parse_date(p.get("preis_stand"))
        if d is None:
            ohne.append(p["id"])
        elif (heute - d).days > maxa:
            alt.append(f"{p['id']} ({(heute - d).days} T)")
    if alt or ohne:
        add("rot", f"Preise > {maxa} Tage", "; ".join(alt + [f"{x} (kein Preisstand)" for x in ohne]))
    else:
        add("gruen", f"Preise > {maxa} Tage", "alle Preise aktuell")
    if schaetz:
        add("gelb", "Schaetzpreise", "nicht aus Preisliste: " + ", ".join(schaetz))

    # Lieferantenprioritaet
    prio = c["lieferanten_prioritaet"]
    abw = [f"{p['id']} ({p.get('lieferant')})" for p in ang["positionen"]
           if p.get("typ") == "material" and p.get("lieferant") and p.get("lieferant") != prio[0]
           and not p.get("lieferant_begruendung")]
    if abw:
        add("gelb", "Lieferant", "nicht Gottschall, ohne Begruendung: " + ", ".join(abw))
    falsch_zugeordnet = [p["id"] for p in ang["positionen"]
                         if p.get("preis_quelle") == "schaetzung" and p.get("lieferant") in prio]
    if falsch_zugeordnet:
        add("gelb", "Lieferant", "Schaetzpreis traegt Lieferantennamen (wirkt wie Listenpreis): "
            + ", ".join(falsch_zugeordnet))

    # Tippfehler
    tf = []
    for p in ang["positionen"] + [{"id": "Titel", "kurztext": ang.get("titel", "")}]:
        for feld in ("kurztext", "langtext"):
            t = p.get(feld) or ""
            if "  " in t:
                tf.append(f"{p['id']}: doppeltes Leerzeichen")
            for w in re.findall(r"\b(\w+) \1\b", t, flags=re.I):
                tf.append(f"{p['id']}: Wort doppelt '{w}'")
            for falsch, richtig in TIPPFEHLER.items():
                if falsch in t.lower():
                    tf.append(f"{p['id']}: '{falsch}' -> '{richtig}'")
            if t.count("(") != t.count(")"):
                tf.append(f"{p['id']}: Klammer nicht geschlossen")
    add("gelb" if tf else "gruen", "Tippfehler (Regelcheck)", "; ".join(tf) if tf else "keine Treffer")

    # Rueckfragen / Foerderung
    rf = ang.get("rueckfragen_offen", [])
    if rf:
        add("gelb", "Rueckfragen", f"{len(rf)} offen")
    for w in ang.get("foerderung", {}).get("warnungen", []):
        add("gelb", "Foerderung", w)

    order = {"rot": 0, "gelb": 1, "gruen": 2}
    amp.sort(key=lambda a: order[a["ampel"]])
    gesamt = amp[0]["ampel"] if amp else "gruen"
    return {"gesamt": gesamt, "ampel": amp, "summen_nachgerechnet": s_neu}


def md_check(res):
    sym = {"rot": "🔴", "gelb": "🟡", "gruen": "🟢"}
    lines = [f"**Gesamt: {sym[res['gesamt']]} {res['gesamt'].upper()}**", "",
             "| | Bereich | Befund |", "|---|---|---|"]
    for a in res["ampel"]:
        lines.append(f"| {sym[a['ampel']]} | {a['bereich']} | {a['befund']} |")
    return "\n".join(lines)


def main(argv):
    if len(argv) < 3:
        sys.exit(__doc__)
    cmd, md = argv[1], "--md" in argv
    args = [a for a in argv[2:] if a != "--md"]
    if cmd == "kalk":
        res = kalk(load(args[0]))
    elif cmd == "foerder":
        res = foerder(load(args[0]), load(args[1]))
    elif cmd == "check":
        res = check(load(args[0]))
        if md:
            print(md_check(res))
            return
    else:
        sys.exit(__doc__)
    print(json.dumps(res, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main(sys.argv)
