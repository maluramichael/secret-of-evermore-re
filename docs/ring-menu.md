# Ringmenü

Spezifikation für Schritt S8 von re-evermore (Europa-ROM). Adressen sind SNES-Adressen; `$8Exxxx` ist dieselbe ROM wie `$CExxxx`. WRAM-Adressen ohne Bank liegen in `$7E`.

## Belege und Werkzeuge

Drei Arten von Belegen, überall so benannt:

- **Orakel:** Lauf mit den Eingaben des Slice-Orakels (`oracle`, `close`) und die Prüfpunkte 78 bis 93.
- **gesetzt:** eigene Eingaben, Inventar per WRAM-Poke und teils festgehaltene Roboter (`run2`, `run3`, `run4`). Das zeigt, was der Code mit diesem Inventar tut, ist aber kein Stand, den das Spiel an dieser Stelle selbst erreicht.
- **nur Code:** aus der Disassemblierung gelesen, in keinem Lauf ausgeführt.

"nicht verifiziert, Annahme" heißt: gelesen oder vermutet, nicht gemessen.

| Werkzeug | Zweck |
|---|---|
| `tools/field/ring_probe.py` | die Mesen-Läufe (Eingaben und Pokes stehen darin), über `combat_probe.py` und `soe.mesen.run` |
| `tools/mesen/ring_watch.lua` | Sonden: Fenster, Texte, Rahmen, Sprite-Aufrufe, CGRAM- und VRAM-Warteschlange, Klänge, Einsprünge (`ring.txt`) |
| `tools/mesen/ring_keys.lua` | freie Eingaben ab einem Spielstand |
| `tools/field/ring_tables.py` | alle ROM-Tabellen dieses Dokuments |
| `tools/field/ring_model.py` | Referenzmodell der Ringgeometrie, prüft einen Lauf |
| `tools/field/ring_check.py` | prüft die Palettenregeln an Abzügen |
| `tools/field/ring_windows.py`, `ring_oam.py`, `ring_shots.py`, `ring_xref.py` | Fenstertabelle, OAM-Liste, Bilder und Bögen, Querverweise |

```
$env:MESEN = "<portable Mesen>/Mesen.exe"
uv run python tools/field/ring_probe.py oracle <re-evermore>/.local/oracle
$D = "0000-00FF,0100-01FF,0340-04FF,05A0-063F,06A3-07A2,07A4-085F,0A00-0AFF,0B00-0B9F,0BF0-0CBF,0DD0-0DFF,0F40-0FAF,127A-128F,1430-143F,22D0-2370,3DD0-4020,4E89-5030,6187-6388,AC42-AE61"
uv run python tools/field/ring_model.py "Secret of Evermore (Europe).sfc" assets/dumps/ring/oracle $D
```

Ergebnis der Modellprüfung: 2306 Symbolpositionen und 252 Cursorpositionen gleich, keine Abweichung.

Die Abzüge liegen unter `assets/dumps/ring/`. Die Ordner `run1` und `run5` sind frühere Fassungen von `oracle` und `close`; die Bildnummern in `run1/ring.txt` sind um eins zu hoch.

**Bildnummern** wie in `trace.csv`: Code zwischen dem `endFrame` von Bild F-1 und dem von F gehört zu Bild F. Was ein Durchlauf in Bild F in den OAM-Schatten, die Warteschlangen oder die Fenster schreibt, ist ab Bild F+1 zu sehen (gemessen an Öffnen und Titelfenster).

## Ablauf im Orakellauf

Karte 70, Kampf läuft, Junge bei (496, 256), Kamera (368, 128). Alles Orakel.

| Bild | Ereignis | Prüfpunkt |
|---|---|---|
| 20157 | Y: Anforderung (`$05A9` = 2) | 78 (20155) davor |
| 20158 | Ring öffnet, Klang `$01` | |
| 20203 | Statusring, Eintrag Player Status | 79 |
| 20205 | B: Seite Player Status, ab 20222 schwarz, 20248 voll | 80 (20267) |
| 20269 | Y: zurück aufs Feld, Durchläufe ab 20302 | |
| 20330 | Ring öffnet (`$01`), 20363 rechts, Klang `$03` bei 20374 | 81 (20396) |
| 20398 | B: Weapon Skill, Swords; R bei 20454 (Axes) und 20495 (Spears); Y bei 20536 | 82, 83, 84 |
| 20597 | Ring (`$01`), rechts (`$03` 20641) auf Targeting | 85 (20662) |
| 20664 | B: Zielwahl, Titel "Guardbot" | 86 (20684) |
| 20686 | Y: zurück in den Ring | |
| 20692 | Y: Ring fliegt hinaus (`$02`), Durchläufe ab 20714 | |
| 20726 | Ring, rechts (`$03` 20770) auf Window Edit | 87 (20792) |
| 20794 | B: Window Prefs; Y bei 20854 | 88 (20852) |
| 20915 | Ring, rechts (`$03` 20959) auf Control Prefs | 89 (20981) |
| 20983 | B: Control Prefs; Y bei 21044 | 90 (21042) |
| 21105 | Ring (`$01`), 21138 unten: Waffenring (`$01` 21139) | 91 (21183) |
| 21185 | B auf Bazooka: Munitionsring (Klang `$12`) | 92 (21209) |
| 21211 | Y: zurück in den Waffenring | |
| 21217 | Y: Ring zu (`$02`), `$143C` = 0 bei 21238, Durchläufe ab 21239 | |

Der Statusring hat an dieser Stelle **sechs** Einträge: Player Status, Action, Control Prefs, Window Edit, Targeting, Weapon Skill. "Action" hat keinen Prüfpunkt (re-evermore `docs/slice.md` nennt fünf).

## Auslösen

1. Die Spielerroutine nimmt die Taste mit `TRB $0104`: Y (`$8FCD72`) setzt `$05A7` = `$4E89` und `$05A9 |= 2`. X (`$8FCD86`) setzt `$05A7` = `$4F37` und `$05A9 |= 4`, aber nur, wenn der Hund (`$4F47` = `+$10`) keines der Bits `$1021` trägt. Ohne Steuerung (zum Beispiel in einer Treffer-Reaktion) läuft die Routine nicht. Der Druck bleibt dann in `$0104`, solange die Taste gehalten wird (`$80847A`), und verfällt erst beim Loslassen (nur Code).
2. Die Hauptschleife prüft am Anfang des nächsten Durchlaufs (`$8EE4D9`): Bit 1 nimmt den Stapel `$8E998C` (Junge), Bit 2 `$8E9998` (Hund) nach DP `$97`, dann `JSL $8EA091`.
3. `$8EA091` öffnet nur, wenn `$0106` (Helligkeit) ohne Bit 7 und mindestens 8 ist und `$05A9` Bit 0 frei ist. Während des Einblendens nach einer Seite ist Y also verloren: die Spielerroutine hat die Taste verbraucht, die Anforderung ist gelöscht (`$8EE4DC`), und `$8EA091` lehnt ab (Orakel: Aufrufe bei 20304, 20571, 20889, 21079 ohne Ring).

`$8EA0B3` richtet ein: `$05A9 |= $8000`, Listen bauen (`$8E99D2`, `$8E9B6F`, `$8E9B3A`, `$8E9A86`), Gegner grau (`$90CCD8`), Karte abdunkeln (`$90D013`), `$143C` = Besitzer, Mitte `$0615` = x, `$0617` = y - 13, gemerkten Ring aus `+$90` der Figur nehmen (leere Ringe überspringen), Symbole laden (`$8EAEBC`), Öffnen (`$8EB0CF`).

`$05A9` Bit 15 bleibt nach dem normalen Schließen gesetzt; nur der Weg `$8EAD67` löscht es.

## Pause

Während des Rings läuft die Hauptschleife `$8EE3EF` nicht. Die Ringschleife wartet je Videobild (`$80858C`).

Gemessen (Orakel, `frames.bin`, `rng.txt`): `$0B19` steht, Figuren behalten Lage und Animationszähler, keine Zufallszüge (`$80859B`), keine Farbzyklen, keine HUD- und Kachelanimations-Uploads. Es laufen: Kamera und Streaming (`$90987B`), Zeichnen der Figuren (`$8FC5B3`), OAM-Aufbau (`$8096BA`, `$808FED`). Die Musik läuft weiter (Tontreiber auf der APU).

`$143C` ungleich 0 und stehender `$0B19`:

| `$0B19` steht in den Bildern | Anzahl | Anlass |
|---|---|---|
| 20158 bis 20301 | 144 | Ring und Seite Player Status |
| 20330 bis 20568 | 239 | Ring und Weapon Skill |
| 20597 bis 20713 | 117 | Ring und Zielwahl |
| 20726 bis 20886 | 161 | Ring und Window Edit |
| 20915 bis 21076 | 162 | Ring und Control Prefs |
| 21105 bis 21238 | 134 | Ringe Status, Waffe, Munition |

Das sind die Lücken aus re-evermore `docs/slice.md`; sie umfassen den ganzen Ring, nicht nur die Seiten. Für die Engine heißt das: Ring und Seiten zählen Videobilder, keine Durchläufe.

Ausnahme: Die Zielwahl ruft je Bild `$8EE48C`, darin die Leerlaufschleife `$8F97C8`. Sie zieht Zufall (`$8FA4CF`, 20664 bis 20685), den die Engine nach Entscheidung nicht nachbaut.

Die Kamera folgt zusätzlich zum gesteuerten Jungen auch `$143C` (`$909EC3`). Beim Ring des Hundes scrollt sie deshalb zum Hund (gesetzt, `run3` Bild 21710).

DP `$09`, an dem das Orakel den Ring erkennt, ist kein Ringzustand, sondern ein Zwischenwert der Figurenzeichnung (`$8FC7AE`/`$8FC7B5`). Die Engine bildet ihn nicht nach.

## Ringe und Einträge

### Aufbau

Eine **Ringliste** liegt im WRAM: `+0` Anzahl, `+2` gewählter Index, ab `+4` Eintrags-IDs (je ein Wort). Ein **Stapel** ist eine ROM-Liste von Ringarten (Anzahl, IDs); oben und unten wechseln darin. DP `$97` zeigt auf den Stapel, DP `$95` auf die Liste.

| Art | Liste | Titelroutine | Flags (`$05AB`) | Inhalt |
|---|---|---|---|---|
| `$00` | `$0810` | `$A3EB` | 0 | Statusring Junge |
| `$02` | `$07EC` | `$A6CC` | 0 | Alchemie |
| `$04` | `$07A4` | `$A456` | `$42` | Waffen |
| `$06` | `$0F5C` | `$A3EA` (RTS) | 0 | wird hier nie gefüllt, Zweck offen |
| `$08` | `$07C8` | `$A7BF` | 0 | Gegenstände |
| `$0A` | `$0834` | `$A3EB` | 0 | Statusring Hund |
| `$0C` bis `$16`, `$20` | `$0BA3`, `$0CB7`, `$0CDB` | | | nicht untersucht (nur Code) |
| `$18` bis `$1E` | `$0C01`, `$0C25`, `$0C49`, `$0C6D` | `$A606` | `$0A` | Rüstung, Helme, Handschuhe, Halsbänder |
| `$22` | `$0C91` | `$A51D` | 2 | Munition |

Tabellen: Listen `$8E9920`, Titelroutinen `$8E9944`, Flags `$8E9968`, jeweils Index Art / 2. Flags: Bit 0 Zusatzanzeige (nur Ringe `$0C` ff.), Bit 1 Bestätigen mit zwei B, Bit 3 Markierung der angelegten Ausrüstung, Bit 6 Markierung der angelegten Waffe.

| Stapel | Adresse | Ringarten |
|---|---|---|
| Junge | `$8E998C` | `00 02 04 06 08` |
| Hund | `$8E9998` | `0A` |
| Ausrüstung | `$8E99B4` | `18 1A 1C 1E` |
| Munition | `$8E99C6` | `22` |

Unten (nächste Art) und oben (vorige) laufen im Kreis und überspringen leere Listen (`$8EA21A`, `$8EA25E`). Ein Stapel mit einer Art ignoriert beides (`$8EADE5`). Für den Jungen am Orakelstand: unten führt vom Status- in den Waffenring (Alchemie leer).

### Listenaufbau

- **Status Junge** (`$8E9A86`): `$16` Player Status, `$1A` Action, `$1C` Control Prefs, `$1E` Window Edit, `$22` Targeting, `$24` Alchemy nur wenn `$2258`, `$225A` oder `$225C` ungleich 0, `$20` Equipment nur wenn ein Byte in `$231D-$2340` ungleich 0 (die Schleife liest Wörter ab `$231D` bis `$233F`), `$26` Weapon Skill.
- **Status Hund** (`$8E9AEF`): `$18`, `$1A`, `$1C`, `$1E`, `$22`, `$20` nur wenn ein Byte in `$2341-$2344` ungleich 0 (Wörter bis `$2343`).
- **Waffen** (`$8E99D2`): X von `$1A` bis 2, wenn besessen (Byte `$C5000A,X`, Maske `$C50026,X`, also `$22DA/$22DB`). ID `$40` für die Bazooka, sonst `$C4001E[$C43EB4[X]]`. Bei jedem Öffnen ist die angelegte Waffe (`$0ABA`) gewählt.
- **Alchemie** (`$8E9B3A`): die neun Plätze `$0ADA` bis `$0AD2` in dieser Reihenfolge; Bit 7 = leer, sonst ID `$C50215[Wert]` (Wert als Byteversatz).
- **Gegenstände** (`$8E9B6F`): zuerst `$9E` Pouch, wenn `$8CC7BB` oder `$8CC7DE` ungleich 0 liefern (Bedeutung offen), dann je vorhandenem Verbrauchsgut `$2315 + n` (n = 0 bis 7) die ID `$C50114[n]`.
- **Munition** (`$8E9A2F`): `$42`, `$44`, `$46`, wenn `$2345`, `$2346`, `$2347` ungleich 0; gewählt ist `$2349 / 2`.
- **Ausrüstung** (`$8E9DAE`): je Liste absteigend. Junge: Handschuhe `$2335-$2340`, Helme `$2329-$2334`, Rüstung `$231D-$2328`; Hund: Halsbänder `$2341` ff. Gewählt ist das angelegte Stück (`$0AC4`, `$0AC2`, `$0AC0`, `$0ABE`).

Der gewählte Index wird auf 0 gesetzt, wenn er nicht mehr in die Liste passt. Er bleibt über das Schließen hinaus erhalten (er steht in der Liste); die Ringart merkt sich `+$90` der Figur.

### Eintragssätze

`Wort[$8E8000 + ID]` zeigt in Bank `$8E` auf einen Satz: `+0` Name (Bank `$C5`), `+2` Animation des Symbols, `+4` Palette (Bank `$90`), `+6` Parameter. Alle Sätze: `ring_tables.py`.

| ID | Name | Animation | Parameter |
|---|---|---|---|
| `$16` / `$18` | Player Status (Junge / Hund) | `$5BE6` | 0 / 2 |
| `$1A` | Action | `$5BCE` | 6 |
| `$1C` | Control Prefs | `$5BDA` | 8 |
| `$1E` | Window Edit | `$5BDE` | `$A` |
| `$20` | Equipment | `$5BD6` | `$C` |
| `$22` | Targeting | `$5BEA` | `$E` |
| `$24` | Alchemy | `$5BD2` | `$10` |
| `$26` | Weapon Skill | `$5BE2` | 4 |
| `$28` bis `$40` | Waffen (`$40` Bazooka) | `$5DF6` bis `$5E26` | 2 bis `$1A` |
| `$42/$44/$46` | Thunder Ball, Particle Bomb, Cryo-Blast | `$5E2A/$5E2E/$5E32` | 0, 2, 4 |
| `$48` bis `$8C` | 35 Alchemieformeln | `$5EE2` ff. | |
| `$8E` bis `$9E` | Petals, Nectar, Honey, Dog Biscuit, Wings, Essence, Pixie Dust, Call Bead, Pouch | `$5C3E` ff. | 0 bis 8 |
| `$A0` bis `$EE` | Ausrüstung | `$5C62` ff. | |

Die IDs `$00` bis `$14` sind Debug-Einträge, `$F0` ff. gehören zu nicht untersuchten Ringen.

### Titelzeile

Name aus dem Satz ins Fenster `$034D` bei (4, 2). Rechtsbündig dahinter (`^` ist das Pfeilzeichen, `*` das Malzeichen, Zahlen über `$80B21F`):

| Ring | Zusatz | Beleg |
|---|---|---|
| Status | keiner | Orakel |
| Waffen | außer bei der Bazooka: Angriff der angelegten Waffe `^` Angriff der gewählten (`$C40000[$C43EB4[w]]`) | gesetzt: "200^25" |
| Munition | "×100" hinter dem Namen (`$2345 + i`), rechts alt `^` neu (`$C43ECE`: 200, 350, 800) | Orakel: "Thunder Ball ×100 200^200" |
| Alchemie | "× n", n aus `$91CD0B` (mögliche Anwendungen) | gesetzt: "× 0" |
| Gegenstände | "× n" aus `$2315 + n`; Pouch ohne Zahl | gesetzt: "Petals × 2" |
| Ausrüstung | Verteidigung alt `^` neu (`$C40002`) | gesetzt: "0^4" |

### Bestätigen (B)

| Eintrag | Wirkung | Beleg |
|---|---|---|
| Status, Parameter p | Sprung `$8EA444[p / 2]`: 0 `$92AE` Seite Junge, 2 `$9325` Seite Hund, 4 `$939C` Weapon Skill, 6 `$9450` Action, 8 `$94C2` Control Prefs, `$A` `$9534` Window Prefs, `$C` `$9297` Ausrüstungsringe, `$E` `$917A` Zielwahl, `$10` `$95A6` Alchemie-Seite | Orakel (0, 4, 8, `$A`, `$E`), gesetzt (6, `$C`) |
| Waffe (`$91AC`) | Klang `$12`. Bazooka: Munitionsring als Unterring. Sonst `$2441` = Parameter, Ring sofort zu | Orakel (Bazooka), gesetzt (Bronze Axe) |
| Munition (`$91EF`) | Klang `$12`, `$2349` = Parameter, `$1436` = `$FFFF`, `$2441` = `$1A`, Ring sofort zu | nur Code |
| Ausrüstung (`$922B`) | Klang `$12`, Stück an- oder ablegen (`$0ABE-$0AC4`), Werte neu (`$8F8388`, `$8F855D`), Ring bleibt | nur Code |
| Alchemie, Gegenstände | Sprungtabellen `$8EA777`, `$8EA873` (Anwenden mit Zielwahl) | nicht untersucht |

## Steuerung

`$0104` hält neue Tastendrücke (NMI `$80847A`: `gehalten & ~(vorher ^ $0104)`). B, Y und X werden mit `TRB` verbraucht (`$808597`), das Steuerkreuz nicht: Wer links, rechts, oben oder unten hält, wiederholt die Bewegung nach der Animation.

Die Eingabeschleife `$8EADBC` zeichnet erst den Ring (`$8EAE85`), wartet auf das Videobild und liest dann `$0104`, in dieser Reihenfolge:

| Taste | Wirkung |
|---|---|
| links (`$0200`) | gewählt + 1 (`$8EAFF4`) |
| rechts (`$0100`) | gewählt - 1 (`$8EAF1E`) |
| unten (`$0400`) | nächster Ring im Stapel |
| oben (`$0800`) | voriger Ring |
| B (`$8000`) | bestätigen, bei Flag Bit 1 erst markieren |
| Y (`$4000`) | bei Flag Bit 1 mit Markierung nur die Markierung löschen; sonst zurück oder schließen |
| X (`$0040`) | Ring der anderen Figur, wenn Flag Bit 0 frei und deren `+$10 & $1021` = 0 |

Alle anderen Tasten (A, L, R, Start, Select) wirken im Ring nicht.

Rückgabe an den Verteiler (`$8EA211`): 1 nächster Ring, 2 voriger, 4 oder `$80` Ring neu laden, 8 Unterring öffnen (`$034B + 1`, Stapel und Platz auf dem CPU-Stack), `$20` Figur wechseln (nur Code), 0 Unterring verlassen (`$034B` ungleich 0) oder schließen.

**Zwei B** (Waffen, Munition, Ausrüstung): Das erste B merkt den Index in `$0BFB`, das Symbol blinkt. Das zweite B auf demselben Index bestätigt, ein B auf einem anderen verschiebt die Markierung (`$8EAE0B`). Solange die Bazooka gewählt ist, ist Bit 1 abgeschaltet (`$8EA4F9`): ein B genügt.

## Geometrie

Mitte `(cx, cy)` = `($0615, $0617)`, Radius `R` = `$0619`, Winkel `a` = `$061B` (256 = voller Kreis), Zielwinkel `$061D`. Eintrag `i` von `n` (`$8EB33D`):

```
theta = (a - (i * 256) div n) & $FF
s = sinus[theta], c = sinus[(theta + 64) & $FF]        Worttabelle $8088A3, vorzeichenbehaftet, Amplitude $100
dx = (R * ((|s| >> 1) & $FF)) >> 7
dy = (3 * ((R * ((|c| >> 1) & $FF)) >> 8)) >> 1
x = s >= 0 ? cx - dx : cx + dx
y = c >= 0 ? cy - dy : cy + dy
Bildschirm = (x - Kamera x + $0BFD, y - Kamera y + $0BFF)
```

Der gewählte Eintrag steht oben (`theta` = 0). Die Bahn ist eine Ellipse mit senkrechtem Radius 3/4 R. `$0BFD/$0BFF` sind 0 (`$8E9C5B` setzt bei einer nicht untersuchten Liste -5).

Cursor (`$8EB520`): Metasprite `$CD32C9` bei `(cx - Kamera x, cy - ((3 * R) >> 2) - Kamera y)`, Attribut `$3C`. Er wird nur in der Eingabeschleife und beim Drehen gezeichnet, nicht beim Öffnen, Wechseln und Schließen.

## Animation

Ruheradius ist 42 (`$2A`). Jede Zeile "Bild" zeichnet einmal und wartet ein Videobild.

### Öffnen (`$8EB0CF`)

Klang `$01`. Ziel `t` = gewählt * 256 div n.

Der erste Winkel wird nicht maskiert: `$8EB102` speichert `t + $54` als Wort (Orakel 20597: `$061B` = `$0129`), erst die Schleife rechnet `& $FF`. Ebenso unmaskiert speichern `$8EB19B` (`a - 4`) und `$8EB232` (`t - 4`): bei Winkel 0 steht `$FFFC` in `$061B` (Orakel 21185, 21211). Die Positionen sind davon unberührt, ein Vergleich von `$061B` nicht.

| Bild (Orakel) | R | a |
|---|---|---|
| 20158 | 252 | t + 84 |
| 20158 + k (k = 1 bis 21) | 252 - 10 k | t + 84 - 4 k |
| 20180 | 40 | t |
| 20181 | 42 | t, Titelfenster öffnet, erster Durchlauf der Titelroutine mit Cursor |
| 20182 | 42 | t, Name geschrieben, Eingabeschleife |

Abdunkeln und graue Gegner sind ab 20159 zu sehen, Cursor und Fensterrahmen ab 20182, der Name ab 20183.

### Drehen

```
gewählt = (gewählt +- 1) mod n;  t = gewählt * 256 div n
wiederhole:
    zeichne mit a (mit Cursor); warte ein Bild
    neu = (a +- 4) & $FF                          links +, rechts -
    Rest = links: (neu - t) & $FF, rechts: (t - neu) & $FF
    wenn Rest < 4:
        Klang $03
        wenn die Taste noch in $0104 steht: gewählt und t weiterzählen, a = neu, weiter
        sonst a = t; fertig
    a = neu
```

Danach läuft die Titelroutine neu (ein Bild mit dem neuen Winkel, im nächsten der Name). Orakel, 6 Einträge, rechts in Bild 20363: gezeichnet `00 FC F8 F4 F0 EC E8 E4 E0 DC D8`, bei 20374 Klang `$03` und `D5`.

### Ring wechseln, Unterringe

| Vorgang | Bilder (R, a) |
|---|---|
| unten (`$8EB19B`) | 1 Bild (21, a - 4), dann Öffnen wie oben mit der neuen Liste (Klang `$01`) |
| oben (`$8EB1DA`, dann `$8EB232`) | Hinausfliegen (Klang `$02`, 21 Bilder), neue Liste, dann (21, t - 4), (42, t), (44, t) |
| Unterring öffnen, neu laden (nach der Zielwahl) | nur `$8EB232`: (21, t - 4), (42, t), (44, t); kein Klang |
| Unterring verlassen (`$8EA36C`) | 1 Bild `$8EB19B` (21, a - 4) noch mit der Liste des Unterrings, dann `$8EB232` mit der Liste darunter; kein Klang |

Orakel: unten in Durchlauf 21138, Waffenring öffnet 21139 bis 21161; Unterring in 21185, Name in Durchlauf 21189; verlassen in 21211 (`$8EB19B`, Liste `$0C91`), `$8EB232` 21212 bis 21214 (Liste `$07A4`). Oben ist gesetzt gemessen (`run3` 20200).

### Schließen

Y in der Eingabeschleife in Bild C (Orakel 20692): Klang `$02`, in C bis C+20 je R + 10 und a + 4 (R = 52 bis 252, solange R + 10 < 255). In C+21 (20713): Kartenfarben zurück (`$90D043`), OBJ-Paletten und Gegnerattribute zurück (`$90CC8C`), Titelfenster zu (`$8CB1AC`), `$143C` = 0, Ringart nach `+$90`. Ab C+22 laufen wieder Durchläufe. Im Bild: Farben ab C+22, Fenster weg und neue OAM ab C+23 (Lauf `close`).

**Sofort schließen** (`$8EAD67`, nach Waffe, Munition, Zielwahl): keine Animation, kein Klang, sonst dieselben Schritte.

### Weiteres

- Jedes Symbol wird bei jedem Zeichnen um einen Takt animiert (`$9080D2`, Blöcke `$06A3 + 16 i`), auch das blinkende.
- Blinken: Eintrag `$0BFB` wird nur gezeichnet, solange Bit 3 von `$0100` gesetzt ist; bei gelöschtem Bit fehlt er (`$8EB4D4`, `BEQ` überspringt die Zeichnung; in `run2` und `run3` fehlt er in 55 Durchläufen, alle mit gelöschtem Bit). 8 Bilder an, 8 aus.
- Angelegt-Markierung: Metasprite `$D146E6` an der Symbolposition, Attribut `$3C`, vor dem Symbol (`$8EB476`; weitere Varianten `$C500DB`, Paletten `$8EB506`).

## Grafik

### OAM

Reihenfolge im offenen Ring (Abzüge 20182, 21165):

1. Cursor: vier 8x8, Zeichen `$000`, `$006`, `$00C`, `$003`, Palette 6, Priorität 3
2. je Eintrag in Listenreihenfolge: gegebenenfalls Markierung, dann das 16x16-Symbol, Priorität 3
3. HUD-Kopf
4. Figuren wie auf dem Feld

Bei der Zielwahl steht statt Ring und Cursor nur der Zielpfeil vorn (zwei 8x8, Palette 3).

### Paletten (CGRAM)

| Farben | Inhalt beim Öffnen | Beleg |
|---|---|---|
| `$11-$7F` | Palettenpuffer `$7E61A9` halbiert: `(c >> 1) & $3DEF` (`$90D013`). Farbzyklen fallen dabei auf ihre Grundfarben | `ring_check.py` an 20156/20182 |
| `$81-$8F`, `$91-$9F`, `$A1-$AF` | Symbolpaletten, bis zu drei verschiedene je Ring (`$90CF10`, Plätze `$128A-$128E`; Quelle Bank `$90`, Satz `+4`, ab Byte 2) | Statusring `$90A952` |
| `$C1-$CF` | Grau `$90A8F2`; Monsterblöcke mit `+$10 & $0300` bekommen `+$0C` = 8 (OBJ-Palette 4) | `ring_check.py` |

Die Farben `$00-$10` (Text, Fensterrahmen, HUD) bleiben. Beim Schließen lädt `$90D043` die Kartenfarben neu und `$90CC8C` die OBJ-Paletten `$81` ff. aus `$7E6289`.

### VRAM und Register

- Register ändern sich nicht (Prüfpunkt 79 gleich 78, ohne die Multiplikationsreste in `m7a/m7b`). Kein HDMA.
- BG1 und BG2 (Karte) bleiben unverändert.
- BG3: Titelfenster in Zeilen 1 bis 4 (Tilemap-Wörter `$0821-$089E`), Fensterzeichen `$0C00-$0DBF`.
- OBJ: Zeichen für Cursor und Symbole werden beim Öffnen nach `$6000-$753F` geladen. Der Uploadweg ist nicht disassembliert (er geht nicht über die Warteschlange `$808650`; Teile der Kacheln liegen im WRAM um `$7E6C91-$7E73F0`).

### HUD und Karte

Der HUD-Kasten bleibt stehen und wird nicht aktualisiert (auch die Ladezeile nicht), der Kopf wird je Bild gezeichnet. Von der Karte ändern sich nur die Farben; die Figuren stehen.

## Titelfenster

Fenster `$034D` ([text.md](text.md)), gesetzt in `$8EA15D-$8EA1B0`: Zeile 2, Spalte 2, 28 x 2 Kacheln, 16 Pixel hoch, Zwischenraum 4, Abstand 1, Rand 4, oben 2, Zeilenabstand 0, Hintergrundmuster `$0B15`, Flags `+$2A` = 0 (mit Rahmen, ohne Aufrollen). Name und Zusätze über `$8CA198`; `$05B1` ist der Zeilenpuffer der Textausgabe.

- Rahmenstil `$0B17` (0 bis `$14`, elf Stile, `$8CAFDD`): Zeichen `$C4:Wort[$8CB025 + $0B17]` (160 Byte nach VRAM-Wort `$0B80`, dazu 16 Byte ab `+$60` nach `$1F40`), Farben 4 bis 7 aus `$C4:Wort[$8CB03B + $0B17]`.
- Muster `$0B15`: neun 2bpp-Kacheln zu 16 Byte, `$C4:1F64` bis `$C4:1FE4`. Am Orakelstand `$1FE4` und Stil 0.

## Zielwahl (`$8C8C6A`)

Aufruf mit `$05AD` = `$12`, Ergebnisliste `$0B71` = `$3916`.

- Pfeil: Animation `$5D72` im Block `$087A`, Palette `$90A932` nach `$B1`, Attribut `$36`, bei `(Ziel x - Kamera x + Ziel +$42, Ziel y - Kamera y - 24 + Ziel +$44)` (`$8C8C39`). Der Pfeil wippt durch seine Animation.
- Kandidaten (`$8C89F6`): Figuren der Kette `$3DDF`, im Bild (x - Kamera in -8 bis 263, y - Kamera in -8 bis 247), nach den Bits in `$05AD`, `+$10` und HP gefiltert. Die Bits sind nicht vollständig belegt.
- Start: das letzte Ziel `$05AF`, sonst der erste Kandidat. Rechts und unten: nächster, links und oben: voriger, beide im Kreis (nur Code).
- Titel: Name des Ziels (Werteblock `+0`).
- Y: zurück in den Ring (Neu-laden-Animation). B: `$05AF`, `$1451` (Ziel), `$1453` (Werteblock) setzen, Ring sofort zu (nur Code; die Wirkung von `$1451` ist nicht untersucht).

## Seiten

### Gemeinsamer Ablauf (`$92AE` und folgende)

1. B verlässt den Ring: CPU-Stack auf `$0B1F` zurück, Ringart nach `+$90`. Kein Klang, keine Ringanimation.
2. Ausblenden `$8EE53B`: Helligkeit 14 bis 1, ein Schritt je Bild, dann Zwangsaustastung.
3. Menübild `$8CBB0A`: `$2105` = 4, BG1-Karte Wort 0, BG2-Karte `$0800`, BG1-Zeichen `$2000`, `$212C` = `$13`, `$212D` = 2, `$2130` = 2, `$2131` = `$41`, Scroll 0 bzw. -1. Hintergrund `$C4:25B4` (4096 Byte nach `$2000`), `$C4:3634` (1792 Byte Tilemap), Farben `$C4:35B4` ab `$20`, `$C4:24E4` ab 0, Rahmen `$C4:2534` nach `$1F80` mit Farben `$C4:252C` ab 8 (derselbe Unterbau wie Namenseingabe und Ladebildschirm, [text.md](text.md)).
4. Fenster und Texte aufbauen, `$0106` = 0, `$0B83` = `$800F`: Einblenden ein Schritt je Bild (`$8EE5BD`).
5. Seitenschleife: Sprites zeichnen, `$808FED`, `$8CBA02` (Blende, Warten), Eingaben.
6. Verlassen: Ausblenden, Feldregister (`$8EE08B`), Kartengrafik neu (`$9092CC`, lädt auch die Anordnung `$A7EB9F` nach `$7FC300`, darin Farben und OBJ-Paletten zurück), Fenstersystem neu (`$8CAED7`), `$143C` = 0, HUD neu (`$8F87D4`), Einblenden.

Nach einer Seite ist man auf dem Feld, nicht im Ring. Durchläufe laufen ab dem ersten Einblendbild wieder; im zweiten gibt es einen Aussetzer.

Takte im Orakel (K = Bild der Taste in `trace.csv`, Zahlen sind sichtbare Bilder):

| Übergang | K | Helligkeit 14 | schwarz ab | Helligkeit 1 | Helligkeit 15 |
|---|---|---|---|---|---|
| Player Status auf | 20205 | 20208 | 20222 | 20234 | 20248 |
| Player Status zu | 20269 | 20272 | 20286 | 20303 | 20318 |
| Swords auf | 20398 | 20401 | 20415 | 20419 | 20433 |
| Axes (R) | 20454 | 20457 | 20471 | 20474 | 20488 |
| Spears (R) | 20495 | 20498 | 20512 | 20515 | 20529 |
| Weapon Skill zu | 20536 | 20539 | 20553 | 20570 | 20585 |
| Window Prefs auf | 20794 | 20797 | 20811 | 20819 | 20833 |
| Window Prefs zu | 20854 | 20857 | 20871 | 20888 | 20903 |
| Control Prefs auf | 20983 | 20986 | 21000 | 21009 | 21023 |
| Control Prefs zu | 21044 | 21047 | 21061 | 21078 | 21093 |

Die Dauer des Schwarzbilds ist die Rechenzeit des Aufbaus und je Seite verschieden. Beim Verlassen sind es immer 17 Bilder, mit dem Aussetzer beim zweiten Einblendschritt.

### Fenster und Rahmen

Fenster als `Adresse Zeile/Spalte Breite x Höhe`; Rahmen (`$8CBA0E`) als `Spalte,Zeile Breite x Höhe` in Kacheln. Alle Fenster ohne eigenen Rahmen (`+$2A` = 1), Muster `$1F64` (leer). Rand, Oberkante, Zeilenabstand in der letzten Spalte.

| Seite | Rahmen | Fenster | Rand / oben / Abstand |
|---|---|---|---|
| Player Status | 1,4 30x22 | `$0499` 1/2 20x3; `$034D` 5/2 12x13; `$03A5` 5/18 12x9; `$0409` 18/2 12x7 | `$0499` 0/7/1; `$034D` 0/0/-2; `$03A5` 0/3/4; `$0409` 0/0/-2 |
| Weapon Skill | 1,4 / 1,8 / 1,12 / 1,16 je 20x4; 1,20 30x6; 21,4 10x16 | `$034D` 1/2 14x3; `$0379`, `$03A5`, `$03DD`, `$0409` Zeile 5, 9, 13, 17, Spalte 4, 16x2; `$0435` 21/2 28x4 | Titel 0/7/1; Zeilen 0/2/1; `$0435` 0/0/1 |
| Window Prefs | 1,4 30x13; 1,17 30x9 | `$034D` 1/2 14x3; `$0379` 18/2 28x7; Vorschaufenster bei Zeile 7 (`$8CB3C3` mit 4, 7, 24, 2, Eintrag `$23EF`) | Titel 0/7/1; `$0379` 0/0/1 |
| Control Prefs | 1,4 30x12; 1,16 30x10 | `$034D` 1/2 14x3; `$0409` 17/2 15x2; `$0435` 19/2 28x6 | Titel 0/7/1; `$0409` 0/0/1; `$0435` 0/3/1 |
| Action (gesetzt) | 1,4 26x9; 1,13 26x9; 1,22 30x4; 27,4 4x9; 27,13 4x9 | `$034D` 1/2 14x3; `$0379` 23/2 28x2; `$03A5` 5/28 2x7; `$03DD` 14/28 2x7 | Titel 0/7/1; `$0379` 0/2/1; Spalten 0/0/1 |

### Player Status (`$8D9F56`, Schleife `$8DA50F`)

- Texte: Name (`$7E2210`) und "'s Stats" (`$C52007`) in `$0499`. In `$034D` links "HP: ", "Level:", "Exp:", "Needed:" (y 0, 11, 22, 33), Trennlinien (`$8DA4FF`) bei y 42 und 94, rechtsbündig die Werte und bei y 52, 63, 74, 85 vier Zahlen neben den vier Symbolen (vermutlich die vier Geldsorten, nicht verifiziert, Annahme). `$03A5`: Munition oder Ausrüstung. `$0409`: "Attack:", "Defend:", "Magic Def:", "Evade %:", "Hit %:" (y 0 bis 44) mit Werten.
- Sprites: Balken ab x 120 bei y 141, 152, 163, 174, 185 (Blöcke `$0D65` ff., Animation `$5D1E`, Wert `+$10`, Höchstwert `+$12` = 255, 199, 99, 100, 100; Teile `$CD4C74` und Enden), Waffensymbol bei (132, 48), vier Symbole bei x 22, y 92, 103, 114, 125 (`$CD4CE4` ff.), Taste R "OTHER PLAYER" `$CD410B` bei (160, 14).
- Paletten: `$90AAB2` nach `$D1`, `$90AAD2` nach `$C1`, `$90AA92` nach `$91`, `$90C3B2` nach `$A1`, `$90A992` nach `$B1`.
- Eingaben: R wechselt (mit Aus- und Einblenden) zur anderen Figur, Y oder Start verlässt. Die Seite des Hundes ("The Dog's Stats", "Attack Skill:") ist gesetzt gemessen (`run4` 20690).

### Weapon Skill (`$8D88C6`, Schleifen ab `$8D90F6`)

- Die erste Seite folgt aus der angelegten Waffe (`$C50042[$0ABA]`: Schwerter bei 0 bis 8 und bei der Bazooka, Äxte `$0A-$10`, Speere `$12-$18`).
- Titel "Swords", "Axes", "Spears" (`$C51FD6`, `$C51FDD`, `$C51FE2`). Ohne Waffen der Klasse bleiben die vier Zeilen leer (Orakel).
- Sprites: Taste R mit der nächsten Klasse bei (144, 14) (`$CD4229` Axes, `$CD424D` Spears, `$CD428A` Swords), "EXIT" `$CD40EC` bei (210, 14).
- Eingaben (nur Code): oben/links und unten/rechts bewegen die Auswahl `$0D13` (0 bis 6, ohne Umlauf, Klang `$03`, Wiederholung nach 15, dann alle 5 Bilder, `$808838`). Die gewählte Zeile hat den umgekehrten Rahmen (`$8CBA8C`). R nächste Klasse, Y oder Start verlässt.

### Window Prefs (`$8D9A71`, Schleife `$8D9BBB`)

- Titel "Window Prefs" (`$C51F79`), Erklärung `$C51F86`.
- Sprites: Steuerkreuz mit Beschriftung `$CD3CD8` bei (62, 82) und `$CD3D2E` bei (61, 119), Palette `$90A992` nach `$D1`.
- Eingaben (gesetzt: rechts, unten, links, oben ändern die Vorschau ohne Klang): links/rechts Muster `$0B15` -/+ `$10` im Kreis (16 Byte nach VRAM-Wort `$1F78`), oben/unten Rahmen `$0B17` -/+ 2 im Kreis (`$8CAFDD`), Wiederholung wie oben, Y oder Start verlässt. Die Einstellung gilt sofort für alle Fenster.

### Control Prefs (`$8D9C9E`, Schleife `$8D9E23`)

- Titel "Control Prefs" (`$C52164`), "Configuration 1/2" (`$C52172`, `$C52182`), Erklärung `$C52192`.
- Sprites: Padbild `$CD3619` bei (124, 64), Belegung `$CD34F5` (1) oder `$CD3587` (2) dort, Tonart bei (234, 136) (`$CD42D7` Stereo, `$CD42B8` Mono), "EXIT" bei (194, 14).
- Jede Richtung wechselt `$0B21` (0/2): Angriff `$0B25` = B und Rennen `$0B23` = A, oder umgekehrt (`$8D9EFE`). Kein Klang.
- Select kippt Bit 0 von `$306000` (**SRAM**, betrifft Spielstände) und sendet Befehl `$16` mit `$32` (Mono) bzw. 0 (Stereo), `$8D9E64`.
- Y oder Start verlässt.

### Action (`$8D8274`, Schleife `$8D8584`, gesetzt)

- Titel "Action" (`$C5213A`), "Use control pad to move selection." (`$C52141`), Ziffern 0 bis 3 in den Spalten rechts. Textfarben aus `$C4:2524`.
- Zwei Leisten mit sieben Feldern: Junge "DEFENSIVE" bis "AGGRESSIVE" (`$0B09`, 0 bis 6), Hund "SEARCH" bis "FIGHT" (`$0B0D`). Spalten rechts: `$0B0B` und `$0B0F` (Schritt 2, Höchstwert aus `$0ADE + $0ABA` bzw. `$0B08`).
- B: nächstes der vier Felder (`$0D13`, Klang `$12`). Links/oben kleiner, rechts/unten größer (Klang `$03`). Y oder Start: Klang `$12` und verlassen. Mit dem Ring des Hundes beginnt die Auswahl bei Feld 2.
- Im Bild blinkt die Figur des gewählten Feldes.

## Ton

Klänge über `$8C8662` (Befehl `$04`).

| Klang | Anlass |
|---|---|
| `$01` | Ring öffnet (auch beim Wechsel nach unten) |
| `$02` | Ring fliegt hinaus (Schließen, Wechsel nach oben) |
| `$03` | Drehen angekommen; Auswahl bewegen auf den Seiten Weapon Skill (nur Code) und Action (gesetzt) |
| `$12` | Waffe, Munition, Ausrüstung bestätigt; Action: Feld wechseln und verlassen |

Ohne Klang: B auf einem Statuseintrag, Zielwahl, Markieren, sofort schließen, Seiten verlassen (außer Action), Window Prefs.

Orakel (14 Befehle, Bild und Parameter): 20158 `01`, 20330 `01`, 20374 `03`, 20597 `01`, 20641 `03`, 20692 `02`, 20726 `01`, 20770 `03`, 20915 `01`, 20959 `03`, 21105 `01`, 21139 `01`, 21185 `12`, 21217 `02`. Die Musik wird nicht angefasst.

## WRAM

| Adresse | Inhalt |
|---|---|
| DP `$95`, `$97` | Ringliste, Stapel (3 Byte) |
| `$034B` | Tiefe der Unterringe |
| `$05A7` | Besitzer (`$4E89` Junge, `$4F37` Hund) |
| `$05A9` | Anforderung: 2 Junge, 4 Hund, `$8000` Ring lief |
| `$05AB` | Flags des Rings |
| `$05AD`, `$05AF`, `$0B71` | Zielwahl: Flags, letztes Ziel, Liste |
| `$0615`, `$0617` | Mitte |
| `$0619`, `$061B`, `$061D` | Radius, Winkel, Zielwinkel |
| `$06A3 + 16 i` | Animationsblöcke der Symbole |
| `$07A4`, `$07C8`, `$07EC`, `$0810`, `$0834` | Ringlisten |
| `$0B15`, `$0B17` | Fenstermuster, Rahmenstil |
| `$0B1F` | gemerkter CPU-Stack |
| `$0B21`, `$0B23`, `$0B25` | Belegung, Renntaste, Angriffstaste |
| `$0B83` | Blendziel |
| `$0BFB` | markierter Eintrag, `$FFFF` keiner |
| `$0BFD`, `$0BFF` | Versatz der Symbole |
| `$128A-$128E` | belegte Symbolpaletten |
| `$143C` | Figur, deren Ring offen ist (0 = keiner) |
| `$1451`, `$1453` | gewähltes Ziel und sein Werteblock |
| `$2441` | angeforderte Waffe |
| `+$90` (Figur) | gemerkte Ringart (Versatz im Stapel) |

## Was in re-evermore fehlt

- Eine Ringszene und die Seiten (BG-Modus 4 gibt es bisher für Namenseingabe und Ladebildschirm).
- Fenster mit Rahmen und Hintergrundmuster: `engine/text` hat `TextWindow`; eine Suche nach Rahmenkacheln dort und in `engine/scene` ergab nichts (nicht weiter geprüft).
- Prüfnaht für die Zeit: `PassClock` bildet Bilder auf Durchläufe ab. Ring und Seiten brauchen einen Schritt je Videobild (Tabelle unter "Pause"). Die Engine ruckelt nicht; Schwarzbild-Längen und den Aussetzer beim Einblenden muss sie nach der Takttabelle nachstellen, damit die Prüfpunkte und die Eingaben aus `trace.csv` passen.

## Bau-Pakete

P1 vor P2 vor P3 und P4; P5 bis P7 danach unabhängig voneinander.

P2, P4 und P6 vergleichen mit dem Lauf `oracle`. Für die Tests von re-evermore wird er dorthin geschrieben, wo sie lesen (wie `trace-map70`):

```
uv run python tools/field/ring_probe.py oracle <re-evermore>/.local/oracle <re-evermore>/.local/ring/oracle
```

| Paket | Inhalt | Fertig, wenn |
|---|---|---|
| P1 Listen und Einträge | reine Funktionen: Stapel, Ringlisten aus dem Inventar, Eintragssätze aus der ROM, Titelzeile mit Zusatz | WRAM von Prüfpunkt 78 ergibt Status `16 1A 1C 1E 22 26` und Waffen `40`, Alchemie und Gegenstände leer; mit den Pokes aus `run2`/`run3` die Listen und Titel wie in `ring.txt` ("Barrier × 0", "Bronze Axe 200^25", "Petals × 2", "Shell Plate 0^4") |
| P2 Zustandsmaschine und Geometrie | Eingaben, Öffnen, Drehen, Wechseln, Unterringe, Zwei-B, Schließen; Positionen | alle 2306 Symbol- und 252 Cursorpositionen aus dem Lauf `oracle` (Eingabe: Mitte, R, a, n, Kamera) gleich; `$0619`, `$061B`, gewählter Index je Bild gleich `frames.bin` in allen Ringphasen von 20158 bis 21238 |
| P3 Anbindung ans Feld | Y und X, Öffnungsbedingung, Pause, Wiederanlauf, Kamera | `$0B19` steht genau in den sechs Bereichen der Tabelle; Junge und Roboter nach jeder Sitzung wie im Orakel; kein Zufallszug außer in der Zielwahl |
| P4 Ausgabe des Rings | OAM, Symbolanimation, Paletten, Titelfenster mit Rahmen und Muster, OBJ-Zeichen | Prüfpunkte 79, 81, 85, 87, 89, 91, 92 pixelgleich, CGRAM gleich; OAM-Schatten `$7EAC42` je Durchlauf gleich `frames.bin` in 20158 bis 20183, 20363 bis 20376, 20692 bis 20715, 21138 bis 21190 |
| P5 Zielwahl | Kandidaten, Pfeil, Titel, Rückkehr | Prüfpunkt 86 pixelgleich, Rückkehr bei 20686 mit gleicher OAM |
| P6 Seiten | gemeinsamer Ablauf, Player Status, Weapon Skill, Window Prefs, Control Prefs, Rückkehr aufs Feld | Prüfpunkte 80, 82, 83, 84, 88, 90 pixelgleich mit gleichen Registern; Helligkeit je Bild wie in der Takttabelle; Bild 20318 nach der Rückkehr gleich `shot_20318`/`state_20318_*` des Laufs `oracle` (kein Prüfpunkt des Orakels) |
| P7 Ton | Klänge aus Ring und Seiten | die 14 Befehle `$04` mit Bild und Parameter gleich `snd.txt` |
| P8 ohne Orakelstand | Action, Seite des Hundes, Hunde-Ring, Alchemie-, Gegenstands- und Ausrüstungsringe | vorher Entscheidung: neue Prüfpunkte im Slice-Orakel (mindestens "Action", denn es steht im Statusring des Slice) oder Prüfung gegen die gesetzten Läufe |

## Offen

- Uploadweg der OBJ-Zeichen für Cursor und Symbole.
- Anwenden von Alchemie und Gegenständen (`$8EA777`, `$8EA873`), Alchemie-Seite (`$95A6`, `$8DC0BE`).
- Ringarten `$06` und `$0C` bis `$16`, `$20` (vermutlich Händler und Sonderfälle, nicht verifiziert, Annahme).
- Bedingung für den Eintrag Pouch (`$8CC7BB`, `$8CC7DE`).
- Filterbits der Zielwahl, Wirkung von `$1451`.
- Figurenwechsel mit X im offenen Ring (nur Code).
- Eingaben auf Weapon Skill außer R und Y (nur Code).
