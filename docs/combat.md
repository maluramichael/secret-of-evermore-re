# Kampf: der erste Kampf gegen die beiden Guardbots

Spezifikation für Schritt S7 von re-evermore (Europa-ROM). Adressen sind SNES-Adressen; `$8Fxxxx` ist dieselbe ROM wie `$CFxxxx`. Bildnummern sind die Frames des Slice-Orakels (`tools/mesen/slice_oracle.lua`, PAL).

Belege sind entweder eine Disassembly-Adresse oder eine Mesen-Messung. "nicht verifiziert, Annahme" heißt: aus dem Code oder dem Bild gelesen, aber nicht gemessen. Was nur disassembliert ist und im ersten Kampf nie läuft, ist als "nur Code" markiert.

## Belege und Werkzeuge

| Werkzeug | Zweck |
|---|---|
| `tools/mesen/combat_watch.lua` | Orakel plus Sonden: Schreibzugriffe, Zufallszüge, Tonbefehle, WRAM je Bild, Ereignisse an Programmadressen, Animations-Opcodes, Befehlsspur, Bilder, Zustände, Werte setzen |
| `tools/field/combat_probe.py` | startet das Skript über `soe.mesen.run` (liest den Orakel-Ordner nur) |
| `tools/field/combat_frames.py` | liest `frames.bin` |
| `tools/field/combat_model.py` | Referenzmodell für Trefferwurf und Schaden, prüft einen Lauf |
| `tools/range_disasm.py`, `tools/fn_disasm.py` | Listings |

Der Hauptlauf (in den Tabellen "Lauf 2"):

```
$env:MESEN = "<portable Mesen>/Mesen.exe"
$D = "0000-01FF,0A00-0BFF,0E00-0FFF,2200-29FF,3364-3DE4,3DE5-4E88,4E89-50A6,6387-66FF"
uv run python tools/field/combat_probe.py assets/dumps/combat/run2 <re-evermore>/.local/oracle 73-erste-spielbare-karte-ruhe kampf-sieg `
  CMB_FROM=19233 CMB_TO=22400 CMB_DUMP=$D CMB_ANIM=1 `
  CMB_EXEC=8FB99B,8FBA2C,8FBA37,8FBA39,8FC021,8FC02E,8FC068,8FB597,9082D8,8FC185,8FC150,90D87B,908340,90856C,8F827A,8CD232
uv run python tools/field/combat_model.py "Secret of Evermore (Europe).sfc" assets/dumps/combat/run2
```

Der Lauf erreicht dieselben Treffer in denselben Bildern wie `hits.csv` des Orakels (21421 bis 22228) und Prüfpunkt 95 bei Bild 22390.

Modellprüfung: 35 Trefferwürfe und 21 Schadenswürfe in drei Läufen, keine Abweichung. Zwei der Läufe setzen Werte von außen (`CMB_POKE`: Angriff 500 und 5000, Verteidigung 0, Trefferwert 0, Ausweichen 100, viel Gegner-HP). Diese beiden enden mit `status=timeout`, weil die Eingaben des Orakels auf den Tod eines Roboters warten, der durch die gesetzten Werte nicht stirbt. Das ist gewollt.

## Ablauf ab der ersten Karte

Karte 70. Bilder aus `trace.csv` (Spalten `song`, `script`) und Lauf 2.

| Bild | Ereignis |
|---|---|
| 19233 | Prüfpunkt 73, der Spieler läuft zum Behälter (Junge steht bei 518, 217) |
| 19275 | B am Behälter: B-Auslöser der Karte (Skript-ID 2724, `$9CC913`), ruft `$9CC95E` |
| 19291 | Lied 61. Das Skript setzt die Munition (`$2345` = 100) |
| 19382 | Waffe angelegt: `$0ABA` = `$1A`, Werte neu gerechnet (siehe Bazooka) |
| 19512 | Probeschuss durch das Skript (`SET_SPRITE`), Klang `$30`, kein Munitionsverbrauch |
| 19739 | Lied 45, Bodenklappen (`SET_OBJ_STATE`), Klang `$37` bei 19833 und 19986 |
| 19895 | zwei Guardbots (`LOAD_NPC_B`), sie steigen aus den Klappen |
| 20155 | Skript zu Ende (DP `$82` = `$1E`), Kampf läuft (Prüfpunkt 78) |
| 20157 bis 21218 | Rundgang durch das Ringmenü (Schritt S8) |
| 21421 | Junge getroffen, 30 auf 29 |
| 21581 | Bot 2 (Slot 2) mit einem Schuss besiegt: 195 Schaden |
| 21948 bis 22228 | Bot 3 (Slot 3) mit sieben Schlägen besiegt |
| 22290 | Lied 26, Siegesszene (Prüfpunkt 95), danach zweite Welle (nicht Teil dieser Spezifikation) |

Ohne Ringmenü kann die Engine den Kampf erst ab Bild 21219 gegen das Orakel prüfen. Dafür gibt es einen Einstiegszustand (siehe Prüfnähte).

## Beteiligte Figuren

Figurenblöcke wie in [movement.md](movement.md). Die Kette `$3DDF` (Verweis `+$5E`) läuft im Kampf in der Reihenfolge Slot 3 (`$3F8F`), Slot 2 (`$3F01`), Slot 1, Slot 0, Hund (`$4F37`), Junge (`$4E89`). Diese Reihenfolge bestimmt auch die Reihenfolge der Zufallszüge.

| Figur | Block | Werteblock (`+$60`, Bank `$8E`) | Steuertyp (Satz `+$03`) |
|---|---|---|---|
| Junge | `$7E4E89` | `$0A26` (WRAM) | 4 (`$8FCFF3`) |
| Guardbot "Bot 2" | `$7E3F01` (Slot 2) | `$CA20` (ROM `$8ECA20`) | 0 (`$8FD2F5`) |
| Guardbot "Bot 3" | `$7E3F8F` (Slot 3) | `$CA20` | 0 |

Spawn (`$9CC95E` ff.): `BA 80 34 26` und `BA 80 48 26` (Typ `$80`, Lage 416,304 und 576,304), danach `$3F`: `+$66` = `$1B6F` (Todesskript), `+$68` = `$0200`. Startwerte: HP 30, Ladung `+$2E` = `$0400`, Heimat `+$26/+$28` = Spawnlage, Leine `+$40` = 150, `+$10` = `$0120` (vom Skript gehalten), bis das Skript sie mit `$2B` freigibt.

### Werteblock (74 Byte)

| Versatz | Bedeutung | Guardbot | Junge (nach Bazooka) | Beleg |
|---|---|---|---|---|
| `+$00` | Zeiger auf den Namen | `$C516E6` | `$7E2210` | Dump |
| `+$03` | Steuertyp | 0 | 4 | `$8FCCAC` |
| `+$07` | Bits: `$0002` Trefferabzug als Partner, `$0010` immun gegen Geschosse | 0 | 0 | `$8FB9DB`, `$8FB990` |
| `+$0D` | Radius | 10 | 8 | `$8FB423`, `$8FB602` |
| `+$0F` | maximale HP | 30 | 30 | `$8F91B6` |
| `+$13` | Schussweite der KI | 120 | | `$8FD9CF` |
| `+$17` | Leine (kommt nach `+$40`) | 150 | | Dump, `$8FDA51` |
| `+$19` | Angriff | 2 | 200 (`$0A3F`) | `$8FBFD7` |
| `+$1B` | Verteidigung | 0 | 5 (`$0A41`) | `$8FC007` |
| `+$1F` | Ausweichen | 0 | 34 (`$0A45`) | `$8FB9BC` |
| `+$21` | Treffsicherheit | 20 | 30 (`$0A47`) | `$8FB9EE` |
| `+$23` | Erfahrung, 32 Bit | 0 | (Erfahrung des Jungen `$0A49`) | `$8F8292` |
| `+$27` | Geld | 0 | | `$8F866E` |
| `+$29` | Beutechance in 128steln | 8 | | `$90856C` |
| `+$2A` | | 1 | Stufe 1 (`$0A50`) | `$8F828A` |
| `+$2E` | Ladung je Bild | 8 | 10 (`$0A54`) | `$8FCBF2` |
| `+$30` | Angriffsart für Hiebe (Index in `$8FB65F`) | 0 | 8 | `$8FB526`, `$8FB59C` |
| `+$32/+$34/+$36` | Stehen, Gehen, Rennen (Aktionstabelle in Bank `$C4`) | `$577A/$575A/$575A` | `$486A/$485A/$484A` | `$908293` |
| `+$38` bis `+$3E` | Angriff je Ladestufe | `$579A` viermal | `$452E` (Hieb), dreimal `$480A` (Schuss) | `$9082D8` |
| `+$40` | Treffer-Reaktion | `$44AA` | `$456E` | `$8FC259` |
| `+$42/+$44` | Tod, Tod mit Beute | `$4486/$44A2` | 0 | `$90858C` |
| `+$48` | Ausweich-Animation bei Fehlschlag | 0 | `$483A` | `$8FC16B` |

Die Werte des Jungen setzt `$8F8388` aus Stufentabellen in Bank `$8C` (maximale HP `$8C9532`, Angriff `$8C96EE`, Verteidigung `$8C9610`, Treffsicherheit `$8C9298`, Ausweichen `$8C91BA`, jeweils Index Stufe * 2, andere Tabellen mit Anhängern in `$2261-$2263`, dazu Zuschläge `$4F29` ff.).

## Zufall

`$80859B` dreht die vier Wörter `$0133/$0135/$0137/$0139` (Rotieren und Addieren, der Übertrag des Aufrufers geht ein) und liefert in A das neue `$0133`. Nachbau: `rng_step` in `tools/field/combat_model.py`. `$80AD61` liefert eine Zahl in `0..n-1` (n in DP `$02`): obere 16 Bit von `n * Zufallswort`.

| Zug | Aufrufer | Übertrag | Wirkung |
|---|---|---|---|
| Trefferwurf | `$8FBA2C` | 0 | `Wert & $7FFF < Schwelle` |
| Schadenswurf | `$80AD67` (aus `$8FC021`) | 1 | `rnd(Basis + 1)` |
| Benommenheit | Animations-Opcode `$1F` (`$908389`) | 0 | Wartezeit |
| Beute | `$908575` | 0 | `Wert & $7F < Satz +$29` |
| KI | `$8FDBAB`, `$8FD8FB`, `$8FD915` | je nach Weg (Lauf 2: bei `$8FDBAB` 0 und 1) | Richtung, Zeiten |
| je Durchlauf | `$8FDCCF` (vor der Figurenschleife) | meist 1 | im Kampf ohne Wirkung auf die Kämpfer |
| Zeitgeber `$0E9A` | `$8FDBE3`, `$8FDBF0` | meist 0 | verschiebt die Folge |
| Spieler | `$8FB23E` | 1 | Leerlaufzeit |
| Leerlaufschleife | `$8FA4CF` | 1 | Wegsuche, hängt von der Rechenzeit ab |

Die Leerlaufschleife (`$8F97C8`) baut die Engine nach Entscheidung nicht nach. Deshalb gibt es "gleiche Treffer bei gleichen Eingaben" nur mit einer Prüfnaht (unten). Beleg und Messung: [rng.md](rng.md).

## Treffer

### Ablauf eines Treffers

1. Ein Hieb (`$8FB597`, Animations-Opcode `$47`) oder ein Geschoss (`$8FB5A3`) prüft alle Figuren der Kette.
2. Angriffsart aus der Sprungtabelle `$8FB65F` (Index in `$0E9C`).
3. Trefferwurf, dann Schaden, dann Eintrag beim Ziel.
4. Bild N: `+$76 += Schaden`, `+$12 |= $0438`. Bild N+1: `$8FC185` löscht Bit `$0400` und tut sonst nichts. Bild N+2: HP sinken, Zahl und Reaktion starten. Gemessen: 21419/21421, 21579/21581, 21946/21948.

### Wen ein Hieb oder Geschoss trifft (`$8FB5C6`)

Ausgeschlossen sind Figuren mit:

- `(+$10 ^ Seite) & $5006 != 0` (Seite = Bit 2 von `+$10` des Angreifers, umgedreht; greift ein Monster an, zählt zusätzlich Bit `$0020` = vom Skript gehalten),
- `+$2A = 0`, `+$16 & $0020`, `+$14 & $070D`,
- `+$36` = dieser Angreifer. `$8FB99B` setzt `+$36` = Angreifer und `+$38` = 20, die Figurenschleife zählt herunter. Ein Angreifer wirft also höchstens alle 20 Bilder auf dasselbe Ziel, auch nach einem Fehlwurf.

Kasten: Mitte (`$46`, `$48`), Breite `$3E`, Höhe `$40`. Getroffen, wenn `2 * (|x + (+$42) - $46| - Radius) < $3E` und `2 * (|y + 16 + (+$44) - $48| - Radius) < $40` (vorzeichenbehaftete Vergleiche), `(+$1E) + $280 - Höhe des Angriffs < $460` und gleiche Ebene (`+$18` = `$44`, oder Bit 6 auf einer Seite). `|v|` ist wie im Code `v` oder `~(v - 1)`.

Berührungsangriffe (`$8FB4E0`, nur bei `+$16 & $C000`): nur Code, die Guardbots greifen nicht so an.

### Trefferwurf (`$8FB99B`)

```
Zeile  = Wort[$8FBA44 + (((Ausweichen(Ziel) + 1) >> 1) & $FFFE)]
Treffer = Satz(Angreifer) +$21 + 1
          Partner als Ziel (Ziel ^ $01BE = $0F44) und Satz +$07 Bit 1: stattdessen +$21 - 29   (nur Code, $FFE2 mit Übertrag 1)
          Angreifer nicht Junge/Hund und $2262 Bit 5: -10                                      (nur Code)
Treffer = min(100, max(0, Treffer)) & $FFFC
Schwelle = Wort[$8F0000 + Zeile + Treffer / 2]
Schwelle = 0: daneben, ohne Zufallszug
sonst: getroffen, wenn (rng(Übertrag 0) & $7FFF) < Schwelle
```

Im ersten Kampf: Junge gegen Guardbot `$8000` (trifft immer), Guardbot gegen Junge `$2B7F` (etwa 34 %). Fehlschlag setzt `+$12` Bit `$0040` am Ziel; `$8FC150` spielt dann die Animation `+$48` (der Junge weicht aus) oder, ohne sie, die Anzeige "daneben" (`$90D87B` mit `$FFFF`).

### Stärke eines Angriffs (`$8FBFC0`)

`P` = Satz `+$19`. Ausnahme: Junge mit Waffe `$0ABA = $1A` (Bazooka): `P = $146A` (Kolbenschlag: 23 = Angriffswert der Stufe, hier 5, plus 18, gesetzt bei `$8F845C`). Dann nach der Ladung `+$2E` des Angreifers:

| Ladung | Stärke |
|---|---|
| unter `$200` | `P >> 2` |
| unter `$400` | `P >> 1` |
| unter `$800` | `P` |
| unter `$C00` | `P * 2` (nur Code) |
| sonst | `P * 4` (nur Code) |

Das Geschoss der Bazooka überschreibt diese Stärke mit `$0A3F` = 200 (`$90DD7B`), ungeteilt. Geschossen wird nur bei voller Ladung, darunter ist B der Kolbenschlag. Das Geschoss des Guardbots behält `$8FBFC0` (2, Ladung `$400`).

### Schaden (`$8FC002`)

```
Basis  = max(1, Stärke - (Verteidigung(Ziel) >> 2))
r      = rnd(Basis + 1)               ($80AD61, Übertrag 1)
Schaden = (3 * Basis + 2 * r) >> 2    (kann 0 sein: Basis 1, r = 0)
```

Eintrag beim Ziel (`$8FC068`): kein Schaden bei `+$10 & $4000` oder `+$14 & $010D`; bei `+$14 & $0002` nur Flag `+$12 |= $0080` (nur Code); bei `+$12 & $2000` halbiert (nur Code); höchstens 999 (gemessen: 1170 wird als 999 angezeigt); `+$76 += Schaden`; `$0EA2` = Schaden. Danach `$8FC114`: Ziel `+$24` und `+$80` = Angreifer, Monster desselben Typs übernehmen das Ziel.

Zwei verschiedene Zahlen: angezeigt wird `+$76` (beim Todesschuss 195 = `$C3`), in `hits.csv` steht nur die HP-Differenz (30). Die Zahl "156" in re-evermore `docs/slice.md` stammt aus einem anderen Erkundungslauf.

### Würfe aus Lauf 2 (Testvektoren)

Zufallswörter `$0133 $0135 $0137 $0139` vor dem Zug.

Treffer (Übertrag 0):

| Bild | Paar | Wörter | Schwelle | Wert | Ergebnis |
|---|---|---|---|---|---|
| 20588 | Bot 2 gegen Junge | `6BE6 A5F4 409E 7613` | `2B7F` | `69E9` | daneben |
| 21320 | Bot 3 gegen Junge | `4863 EE7D 6C83 DCCB` | `2B7F` | `38DC` | daneben |
| 21419 | Bot 2 gegen Junge | `400C F7B9 C08B 8948` | `2B7F` | `0A65` | Treffer |
| 21532 | Bot 3 gegen Junge | `DCE9 915B 0D8F 5784` | `2B7F` | `7A3A` | daneben |
| 21579 | Junge gegen Bot 2 | `114D 0593 A248 16F4` | `8000` | `5615` | Treffer |
| 21787 | Bot 3 gegen Junge | `8BA5 7D35 8281 2F9A` | `2B7F` | `73B6` | daneben |
| 21946 | Junge gegen Bot 3 | `65F0 74D2 B312 67D5` | `8000` | `105D` | Treffer |
| 21986 | Junge gegen Bot 3 | `18D8 23F4 1D2D 2EB5` | `8000` | `330E` | Treffer |
| 21995 | Bot 3 gegen Junge | `EF91 A8D6 08D8 70DD` | `2B7F` | `69B6` | daneben |
| 22026 | Junge gegen Bot 3 | `CA63 C0D8 E38A 0F98` | `8000` | `74D3` | Treffer |
| 22066 | Junge gegen Bot 3 | `DCDA 570B 0942 BE40` | `8000` | `0D43` | Treffer |
| 22091 | Bot 3 gegen Junge | `7E79 A1B2 7043 4D6C` | `2B7F` | `397E` | daneben |
| 22146 | Junge gegen Bot 3 | `791D C6E3 BB0B 92AC` | `8000` | `5E79` | Treffer |
| 22186 | Junge gegen Bot 3 | `727E 1B34 ACE3 C7BC` | `8000` | `0FAA` | Treffer |
| 22226 | Junge gegen Bot 3 | `6D98 5DA4 F45E 1EF7` | `8000` | `76C3` | Treffer |

Schaden (Übertrag 1):

| Bild | Paar | Wörter | Basis | Schaden |
|---|---|---|---|---|
| 21419 | Bot 2 gegen Junge | `8A65 B09B C126 0A4A` | 1 | 1 |
| 21579 | Junge gegen Bot 2 | `5615 6106 55DE 337B` | 200 | 195 |
| 21946 | Junge gegen Bot 3 | `105D B5BC CC16 447C` | 5 | 4 |
| 21986 | Junge gegen Bot 3 | `B30E 9B1A 5332 815E` | 5 | 3 |
| 22026 | Junge gegen Bot 3 | `74D3 132C 9178 E009` | 5 | 5 |
| 22066 | Junge gegen Bot 3 | `8D43 9D76 EF60 D38D` | 5 | 4 |
| 22146 | Junge gegen Bot 3 | `DE79 7CFF EF36 EC3C` | 11 | 8 |
| 22186 | Junge gegen Bot 3 | `8FAA 02B1 CC47 AAAD` | 5 | 4 |
| 22226 | Junge gegen Bot 3 | `76C3 11A0 5655 9B92` | 5 | 4 |

## Bazooka

### Anlegen

Das Skript setzt `$2345` = 100 (Munition Thunder Ball) und `$2441` = `$1A`. `$8F9288` setzt `$0ABA` = `$1A`, das Besitzbit (`$22DB |= $20`) und ruft `$8F8388`: `$146A` = Angriff + 18, `$0A3F` = Wert der gewählten Munition (`$C43ECE[$2349]`, Thunder Ball 200, passend zur Ringseite "200").

### Ladung

`+$2E` wächst je Bild um Satz `+$2E` (Junge 10) bis `$0400` (`$8FCBE9`), aber nicht, solange `+$16 & $18` (Angriff läuft). Von 0 bis voll 103 Bilder. Der Opcode `$4E` am Ende des Angriffsskripts setzt `+$2E` = 0. Weiteres Aufladen durch Halten (`$8FCD1D`, Deckel `$8FDD5D`) ist bei Waffenstufe 0 ohne Wirkung (nicht verifiziert, Annahme). `+$2E` ist die Ladung, nicht die Richtung (so stand es in [sprites.md](sprites.md)).

### Auslösen (`$9082D8`)

B ohne Gespräch und Knopfauslöser (movement.md, "Control") führt zum Angriff. Ladung unter `$400`: Aktion `+$38`, bis `$800`: `+$3A`, bis `$C00`: `+$3C`, sonst `+$3E`. Liegt die Aktion im Bereich `$480A..$4839` (Schüsse), kostet sie 1 Munition (`$908340`, Byte `$2345 + ($2349 >> 1)`), bei 0 Munition wird stattdessen `$452E` (Kolbenschlag) genommen (nur Code). Die Munition sinkt beim Start des Angriffs, nicht beim Abschuss (21302 auf 99, 21571 auf 98). Kolbenschläge kosten nichts.

Die Zielrichtung ist die Blickrichtung (vier Richtungen, Tabelleneintrag mit Flag `$40`).

| Skript | oben | rechts | unten | links |
|---|---|---|---|---|
| Schuss `$480A` | `$C82E3D` | `$C82E81` | `$C82EC5` | `$C82F0B` |
| Kolbenschlag `$452E` | `$C8318F` | `$C83204` | `$C831B6` | `$C831DD` |
| Hiebkasten `47 dx dy w h` | -3, -11, 18, 18 | 27, 1, 21, 11 | 1, 10, 19, 18 | -27, 1, 21, 11 |
| Abschuss `4C <Satz> dx dy dz` | 10, -26, 13 | 34, 6, 26 | -9, 14, 13 | -49, 6, 26 |

Schuss: `52 4D 10 00`, Klang `2E 50`, 8 Bilder, `4C` (Abschuss), Rückstoß (`C2` mit negativem Operanden), `4E`, `D3`. Gemessen: Start 21571, Geschoss 21579. Kolbenschlag: Hiebkasten 13 Bilder nach dem Start (21933 und 21946).

### Geschosse

Acht Plätze zu `$2C` Byte ab `$7E6387`, Ringzeiger `$0EC4`. Anlegen `$90DCC7`/`$90DC58`, Takt `$90DE81` (aus `$8FB01A`, also nach der Figurenschleife, im Abschussbild schon mit dem ersten Schritt), Zeichnen `$90DBC1`.

| Versatz | Inhalt |
|---|---|
| `+$00..$0B` | Animationsblock (läuft über `$9080D2` wie eine Figur) |
| `+$0C` | OAM-Attribute |
| `+$10` | Besitzer, 0 = frei |
| `+$14/+$16` | Lage in Pixeln * 16 |
| `+$18` | Höhe des Abschusses * 16 (geht als `$4A` in den Treffertest) |
| `+$1A` | Blickrichtung des Besitzers |
| `+$1E` | Restbilder |
| `+$20/+$22` | Geschwindigkeit in Pixeln * 16 je Bild |
| `+$26` | Taktart (Index in `$90D98A`) |
| `+$28` | Stärke |
| `+$2A` | Angriffsart (Index in `$8FB65F`) |

Der Opcode `4C` nennt einen Satz in Bank `$90`:

| Feld | Thunder Ball `$90DA29` | Guardbot `$90DB91` |
|---|---|---|
| `+$00` Aktionstabelle | `$487E` | `$5DD6` |
| `+$08` Anlegen | 2: `$90DD7B` (Stärke `$0A3F`, gerade in Blickrichtung) | `$18`: `$90DE34` (zielt auf `$0F44`) |
| `+$0C` Takt | `$12`: `$90DEAB` (Ebene `$40`) | `$1A`: `$90DEA3` (Ebene des Besitzers) |
| `+$0E` Tempo | `$80` (8 Pixel je Bild) | `$60` (6 Pixel je Bild) |
| `+$10` Lebensdauer | 40 | 60 |
| `+$14` Angriffsart | 2 | 2 |
| `+$16` Stärke (0 = `$8FBFC0`) | 0, dann von `$90DD7B` ersetzt | 0 |

Takt: Lebensdauer - 1 (unter 0: frei), Animation, Lage + Geschwindigkeit, Treffertest mit Kasten 16 x 16. Angriffsart 2 (`$8FB691`): `$8FB98D` (Ziel mit `+$07 & $10` immer daneben), Trefferwurf, Schaden mit Stärke `+$28`, bei Treffer Geschoss frei. Bei einem Fehlwurf fliegt es weiter.

Die Normierung des Zielvektors (`$80AEAB`, `$80B01C`) ist nicht hergeleitet. Beispiel aus Lauf 2: Tempo `$60`, Geschwindigkeit (-18, -94).

## Gegner-KI (Typ 0, `$8FD2F5`)

Die Routine läuft je Bild aus `$8FCBB3`. X ist das Opcode-Byte am Animationszeiger. Neu entschieden wird (Schritte unten) bei X = `$21` oder `+$78 = 0`. Zustand 8 prüft in jedem Bild Ziel und Schussmöglichkeit (`$8FD308`). Die übrigen Zustände laufen erst weiter (`$8FD932`: Spur folgen, oder nichts tun, solange die Figur nicht nach mindestens 20 Animationstakten angestoßen ist). Vom Skript gehaltene Figuren (`+$10 & $21`) stehen. Zustand in `+$78`:

| Wert | Verhalten | Code |
|---|---|---|
| 0 | neu | |
| 3 | beim Laden um das Ziel ausweichen | `$8FDB76` |
| 4 | stehen bis `+$7A`: `$0B19 + 20 + (rng & $7F)` plus Übertrag des Zugs | `$8FD8F5` |
| 5 | in Zufallsrichtung gehen (`rng & $0C`) bis `+$7A`: `$0B19 + 30 + ($0134 & $3F)` plus Übertrag des Zugs | `$8FD90F` |
| 6 | zurück zur Heimat | `$8FDA51` |
| 7 | Angriff läuft | `$8FDBC7` |
| 8 | auf das Ziel zugehen | `$8FDA17` |

Entscheidung:

1. Leine (`$8FDA51`): ist `|x - Heimat x| + |y - Heimat y| >= +$40` (150; im Zustand 6 die Hälfte), dann Zustand 6 mit Spur zur Heimat.
2. Ziel (`$8FD823`): der gesteuerte Junge, oder der Partner, wenn er lebt und um mehr als 20 näher ist (Summe der Abstände). Gehaltene (`+$10 & $20`) oder `+$14 & $0100` zählen nicht. Ergebnis in `+$24`.
3. Ohne Ziel: Wechsel zwischen 4 und 5.
4. Ladung `+$2E < $400`: Zustand 3. Neue Richtung = Richtung zum Ziel (`$8F9D6E`) + Tabelle `$8FDAF6[rng & $3E]`, dann `^ 8`, `& $0E`; sie bleibt, bis die Figur anstößt (`$0EBA` Bit 0).
5. Ladung voll (`$8FD97B`): `r = Radius(Ziel) / 2 + 5`. Angriff, wenn gleiche Ebene, Höhenabstand unter `$140` und entweder `|dx| < r` und `|dy| < 120`, oder `|dx| < 120` und `|dy| < r` (120 = Satz `+$13`). Sonst Zustand 8. Sonderfall: `$0EBA` Bits 0 und 2 beide gesetzt greift sofort an (nur Code).
6. Angriff: Blickrichtung zum Ziel (`$80AE77`), `+$80` des Ziels, `$9082D8`. Das Skript `$579A` (acht Richtungen, ab `$CA2BDA`) schießt nach wenigen Bildern mit `4C $DB91` und setzt am Ende mit `4E` die Ladung auf 0. Von 0 auf voll 128 Bilder.

Gemessen an Slot 3: 8 (ab 21219), 7 (21314), 3 (21355), 6 (21403), 7 (21521), 3 (21562). Die Roboter schießen also aus einer Linie mit dem Jungen und weichen beim Nachladen aus.

**Offen:** Zustände 6 und 8 benutzen Spur-Blöcke (`+$6A`, `$8F9828`, `$8F9BD5`/`$8F9BE4`), deren Verfolgung in movement.md nicht hergeleitet ist. Die Spur verfeinert die Leerlaufschleife mit Zufall nach Rechenzeit. Ob eine synchrone Wegsuche auf dem offenen Boden von Karte 70 dieselben Positionen ergibt, ist nicht geprüft.

## Treffer-Reaktion, Tod, Erfahrung

### Reaktion (`$8FC185`, im Durchlauf der getroffenen Figur)

- HP = 0 schon vorher: Flags löschen, `+$76 = 0`.
- Läuft schon eine Reaktion (`+$16 & 1`) und `+$76 = 0`: nichts.
- Sonst `+$2A = max(0, +$2A - +$76)`. Bei `+$12 & $10` (im alten Stand `$0EBA`) die Zahl `$90D87B(+$76, $017F)`. Beim Jungen und Hund: `+$AA` = Schaden, HUD neu (`$8F911A`). `+$76 = 0`.
- Reaktion starten, wenn HP = 0, oder wenn noch keine läuft und `$0EBA & $20`: Blickrichtung = Angreifer `^ 8` (aus `+$36`), `+$10` Bit `$40` (keine Steuerung, `$8FCC6C`), Aktion `+$40`.

Ein zweiter Treffer während der Reaktion zieht HP ab und zeigt die Zahl, startet aber weder Animation noch Klang (gemessen: Klang `$16` bei 21948 und 22028, nicht bei 21988).

Reaktionsskript (Guardbot `$C8002E`, Junge `$C81163` für unten): Klang, `4F`, Rückstoß (`C2 F0`, `F4`, `F8`, `FC` je 8 Bilder), dann `1F 28 08`: Wartezeit `8 + ((40 * (rng & $FF)) >> 8)` (gemessen 38, 8, 24, 33 Bilder), Aufstehen, `4F`, `D3`.

### Tod

Opcode `$4F` (`$9084AC`) bei HP 0:

1. `+$68 & $0200`: Bit löschen, Skript `+$66` starten (`$8CD232`). Bei den Guardbots `$1B6F` (`$9CCA93`): `$2865 += 1`, bei 2 die Siegesszene `$9CCAAA` (Lied 26). Gemessen: `$2865` = 1 bei 21582, 2 bei 22229.
2. Monster (`$90855F`): Erfahrung (`$8F827A`), Geld (`$8F8669`), Beutewurf, dann Todesanimation `+$42` oder `+$44`.
3. Opcode `$53` am Ende (`$9083B1`): `$8FB28F` nimmt die Figur aus der Kette (gemessen: 22228 getroffen, 22258 entfernt).

Beute: `rng & $7F < 8`. Bot 2: Wert 6, also Beute: Skript `$C84FCA`, die Leiche bleibt liegen und ist ansprechbar (`+$68 = $0040`, `+$66 = $172B`). Bot 3: Wert 85, also normaler Tod (`$C84EB9`) und die Figur verschwindet. Was die Beute enthält, ist nicht verifiziert.

### Erfahrung, Geld, Waffenübung

`$8F827A`: wenn `$2261 & 2` nicht gesetzt und Stufe unter 99: Erfahrung `$0A49` (32 Bit) `+= Satz +$23`, Stufenaufstieg `$8F8310` ab der Grenze `+$94` der Figur (nur Code). Der Guardbot gibt **0 Erfahrung und 0 Geld**; `$0A49` bleibt im Lauf 0. Waffenübung (`$8F9714`) ist für die Bazooka ausgenommen.

Tod des Jungen (HP 0): nur Code (`$9084E4` ff.), im ersten Kampf mit Schaden 0 bis 1 praktisch unerreichbar.

## HUD und Anzeigen

BG3-Kasten des Jungen wie bisher (`scene/hud.h`); im Kampf ändern sich:

- **HP-Zeile** (Tilemap-Zeile 25): Ziffern `$2BEC + d`, Schrägstrich `$2BF8`.
- **Ladezeile** (Zeile 26, VRAM-Wort `$0B41 + Spalte`, 8 Wörter, `$8F8ABA`). Beim Laden: `2BE9 2BF6 2BE9 <H> <Z> <E> 2BF7 2BE9` mit Ziffern `$2BEC + d` (führende Stellen bleiben `2BE9`). Prozent = `((Ladung >> 2) * 100) >> 8`. Prüfpunkt 94: `2BE9 2BF6 2BE9 2BE9 2BED 2BF0 2BF7 2BE9` = 14 %, Ladung `$96`.
- **Voll:** erst "100%" für 15 Bilder (Zähler `$0B4D`), dann acht mal `2BFF` (Prüfpunkte 73 bis 93).
- **Blinken beim Laden** (`$8F9534`): solange `0 < $4EB7 < $400`, alle 8 Durchläufe ein Palettenschritt der Figur des Jungen (in den Bildern abwechselnd dunkler). Die Farben sind nicht hergeleitet.
- **Wenig HP** (`$8F8A55`: Junge höchstens 50 und höchstens max/4): Warnklang. Nur Code.

### Schadenszahlen

`$90D87B(A = Wert, X = Art, Y = Ziel)`: vier Plätze zu `$1B` Byte ab `$7E0ECA`, Ringzeiger `$0F36`. Felder: `+$00` Restbilder des Schritts, `+$02` Skriptzeiger (0 = frei), `+$04` Ziel, `+$17` Wert, `+$19` Art (`$017F` Schaden). Läuft für dasselbe Ziel und dieselbe Art schon eine Zahl, wird addiert. Ab 50 und ab 150 werden Maße der Anzeige größer (`$90D945`).

Ein eigener kleiner Skriptläufer `$90D800` (aus der Hauptschleife `$8EE46D`) führt Paare `(Routine, Bilder)` ab Zeiger + 4 aus:

| Skript | Schritte |
|---|---|
| `$90D67A` (Zahl) | `$D6B0` 16, `$D6B2` 1, `$D6F5` 1, `$D70E` 16, `$D706` 1, `$D71C` 60, `$D6E7` 1, `$D71C` 12, Ende `$D755` |
| `$90D69E` (daneben) | `$D6B0` 8, `$D6B2` 1, `$D71C` 40, Ende `$D766` |

**Offen:** Was die Routinen zeichnen (Bahn und Farben der Ziffern), ist nicht hergeleitet. Bilder dazu liefert die Sonde mit `CMB_SHOTS=21600,21630,21965` (Bilder) und `CMB_STATE=` für VRAM, CGRAM und OAM derselben Bilder.

## Ton

Befehl `$04` (Klang) mit Parameter, aus Lauf 2. Animations-Opcode `2E n` (`$908926`) schickt `Wort[$8C8700 + 2n]` (negativ: nichts) über `$8C8662`; stumme Figuren (`+$14` Bit 5) lesen den Operanden nicht.

| Klang | Auslöser | Bilder im Lauf |
|---|---|---|
| `$30` | Schuss der Bazooka (`2E 50`) | 19512, 21302, 21571 |
| `$09` | Junge getroffen (`2E 16`) | 21421 |
| `$16` | Guardbot getroffen (`2E 08`) | 21581, 21948, 22028, 22148, 22228 |
| `$00` | Tod mit Beute (`2E 6C`) | 21581 |
| `$0D` | normaler Tod (`2E 19`) | 22240 |
| `$18` | Ladung voll: `$0B47` = 15 bei `$8FCC00`, bei 0 Klang (`$8F9590`) | 19675, 21534 |
| `$37` | Bodenklappen, Skript-Opcode `$30`, davor Befehl `$30` Parameter 0 | 19833, 19986 |

Klänge `$01`, `$02`, `$03`, `$12` zwischen 20158 und 21217 gehören zum Ringmenü. Lieder (`$0E4D`): 23, 61 (19291), 45 (19739), 26 (22290).

## WRAM

| Adresse | Inhalt |
|---|---|
| `$0133-$013A` | Zufall |
| `$0A26` ff. | Werteblock des Jungen; `$0A35` max. HP, `$0A3F` Angriff, `$0A41` Verteidigung, `$0A45` Ausweichen, `$0A47` Treffsicherheit, `$0A49` Erfahrung, `$0A50` Stufe, `$0A54` Laderate |
| `$0ABA` | Waffe (`$1A` Bazooka) |
| `$0AC6` | Geld (Index `$2348`) |
| `$0B19` | Durchlaufzähler (Zeitbasis der KI) |
| `$0B47`, `$0B4D` | Ladung voll: Klang- und Anzeigezähler |
| `$0E9C`, `$0E9E`, `$0EA0`, `$0EA2` | Angriffsart, Stärke, Geschoss, letzter Schaden |
| `$0EC4` | Ringzeiger der Geschosse |
| `$0ECA-$0F35`, `$0F36` | Schadenszahlen |
| `$146A` | Stärke des Kolbenschlags |
| `$2345-$2347`, `$2349` | Munition je Sorte, gewählte Sorte * 2 |
| `$2865` | besiegte Roboter (Skriptvariable) |
| `$3DDF` | Anfang der Figurenkette |
| `$6387-$64E6` | Geschosse |

Figurenblock (Junge `$4E89`, Monster `$3DE5 + n * $8E`):

| Versatz | Inhalt |
|---|---|
| `+$00/+$02/+$05` | Animationszeiger, Bank, Wartezähler |
| `+$10` | Zustand: `$20` vom Skript gehalten, `$40` Aktion läuft |
| `+$12` | Trefferflags: `$08` Schaden steht an, `$10` Zahl zeigen, `$20` Reaktion, `$40` Fehlschlag, `$80` geblockt, `$0400` ein Bild Verzug |
| `+$16` | Wort aus Opcode `4D`: `$10` Angriff, `$05` Reaktion |
| `+$1A/+$1C`, `+$1E` | Lage, Höhe |
| `+$22` | Blickrichtung |
| `+$24` | Ziel |
| `+$26/+$28`, `+$40` | Heimat, Leine |
| `+$2A` | HP |
| `+$2E` | Ladung |
| `+$36/+$38` | letzter Angreifer und seine 20 Bilder |
| `+$5E`, `+$60` | nächste Figur, Werteblock |
| `+$66/+$68` | Skript und Auslöserflags (`$40` ansprechen, `$0200` bei Tod) |
| `+$6A` | Spur-Block |
| `+$76` | anstehender Schaden |
| `+$78/+$7A` | KI-Zustand, KI-Zeit |
| `+$80` | Partner im Kampf |
| `+$AA` | letzter Schaden (Gruppe) |

## Was in re-evermore fehlt

- **Animations-VM** (`engine/sprite/anim.cpp`): `$38` (Feld an Versatz n löschen), `$47` (Hiebkasten), `$49` (Palette), `$4C` (Geschoss), Todeszweig von `$4F`, `$53` mit `$8CD232`/`$8FB28F`, Klang aus `$2E`, `$54` mit Partner. Das Beuteskript nennt außerdem `$3B`, das im Lauf nie ausgeführt wurde.
- **Figurenschleife** (`engine/scene/player.cpp`): Angriff `$9082D8` ("ohne Nachbau"), `$8FC185`/`$8FC150`, KI Typ 0, Geschossliste.
- **Skript-VM:** im Kampfskript ohne Handler sind `$52` (Text ohne Fenster), `$5A` und `$5B` (Meldungszeit). `$6C` ist registriert, die Spur dahinter nicht nachgebaut.
- **Zufall:** `$8FDCCF` gibt es (`ActorEngine::tick_standing`), die Züge des Zeitgebers `$0E9A` (`$8FDBE3`) fehlen.

## Prüfnähte

**Zufall (nur Tests).** Vor Durchlauf F die vier Wörter auf die Spalte `rng` von `trace.csv` bei Bild F-1 setzen. Geprüft an Lauf 2, Bilder 20156 bis 22299: Mit allen Zügen außer der Leerlaufschleife, in Originalreihenfolge ab `rng(F-1)` nachgespielt, stimmt der Zustand vor jedem Kampfzug: 52 von 52 (15 Treffer, 9 Schaden, 4 Benommenheit, 2 Beute, 22 KI-Richtung `$8FDBAB`). Die KI-Züge der Zustände 4 und 5 kamen im Lauf nicht vor. Abweichungen gibt es nur in 23 Durchläufen beim ersten Zug `$8FDCCF` (13 davon auch `$8FB23E`), keiner davon mit Kampfwurf; vermutlich Durchläufe mit Verzug (nicht verifiziert, Annahme). Voraussetzung: die Engine zieht in derselben Reihenfolge (`$8FDBE3`/`$8FDBF0`, `$8FDCCF`, dann die Figuren der Kette, dann die Geschosse). Die Naht gehört wie `IntroSeam` nur den Tests.

**Einstieg.** Zustand bei Bild 21219 (Ring zu, Kampf läuft), Eingaben aus `trace.csv` Spalte `held` (Zeile F gehört zum Schritt ab Bild F-1):

```
uv run python tools/field/combat_probe.py assets/dumps/combat/s7 <re-evermore>/.local/oracle 92-ring-seite-bazooka-munition kampf-sieg `
  CMB_FROM=21210 CMB_TO=22400 CMB_STATE=21219 CMB_DUMP=$D CMB_EXEC=8FB99B,8FBA2C,8FBA37,8FBA39,8FC021,8FC02E
```

liefert `state_21219_{wram,vram,cgram,oam}.bin` und je Bild `frames.bin`.

**Roboterlage.** Solange KI und Spur fehlen, darf ein Test Lage, Blickrichtung und Animationszeiger der Roboter je Bild aus `frames.bin` setzen.

## Bau-Pakete

Die Reihenfolge 1 vor 2 vor 3 ist nötig, die übrigen sind voneinander unabhängig.

| Paket | Inhalt | Fertig, wenn |
|---|---|---|
| P1 Kampfregeln | reine Funktionen: Trefferschwelle aus der ROM, Trefferwurf, Stärke nach Ladung, Schaden, Beute, Erfahrung und Geld | alle Vektoren der beiden Tabellen oben, dazu Schwelle 0 ohne Zug, Deckel 999, Schaden 0 bei Basis 1; Beutewerte 6 (ja) und 85 (nein) |
| P2 Angriff und Treffer | `$9082D8`, Munition, Ladung, Opcodes `$47`/`$38`/`$49`/`$2E`, Trefferkasten, `+$36/+$38`, `$8FC068`, `$8FC185`, `$8FC150`, Reaktion mit `$1F` | ab Einstieg mit Zufallsnaht und gesetzter Roboterlage: HP, `+$76`, `+$12`, `+$2E`, `$2345` des Jungen und der Roboter in jedem Bild 21219 bis 22228 gleich `frames.bin`; Treffer wie `hits.csv` |
| P3 Geschosse | Liste `$6387`, Opcode `$4C`, Anlegen und Takt beider Sätze, Zeichnen | Plätze `+$10` bis `+$2B` gleich für den Schuss 21579 und die Roboterschüsse; OAM bei 21579/21581 gleich |
| P4 KI | Typ 0, Zielwahl, Leine, Zustände 3 bis 8, Spur `$8F9BD5` (vorher herleiten) | ohne gesetzte Roboterlage: `+$78`, `+$22`, `+$24`, `+$7A`, Lage beider Roboter in jedem Bild gleich; weicht nur die Spur ab, ist das als Entscheidung vorzulegen |
| P5 Skripte und Tod | Bazooka-Skript, Anlegen (`$8F9288`, `$8F8388`), Opcodes `$52`/`$5A`/`$5B`, `$4F`/`$53`, Todesskript, Siegesszene | ab Prüfpunkt 73: Lieder 61/45/26 in den Bildern 19291/19739/22290, Werte `$0ABA`, `$0A3F`, `$146A`, `$2345` wie im Orakel, Roboter bei 19895 mit den Startwerten, `$2865` = 1/2, Slot 3 bei 22258 aus der Kette |
| P6 HUD und Zahlen | HP, Ladezeile, "100%", Blinken, Zahlen und "daneben" (Skriptläufer `$90D800`, Routinen vorher herleiten) | BG3-Zeilen 25 und 26 an Prüfpunkt 93 und 94 byte-gleich; Bild und OAM an den Bildern 21535, 21600, 21965 gleich |
| P7 Ton | Klang aus Animation und Skript, "Ladung voll" | Folge der Befehle `$04`/`$30` mit Bild und Parameter gleich `snd.txt` für 19291 bis 22400 ohne die Ringmenü-Klänge |

## Offen

- Spur-Verfolgung der KI (`$8F9BD5`, `$8F9BE4`) und ihr Verhalten ohne die Leerlaufschleife.
- Zielvektor der Guardbot-Schüsse (`$80AEAB`, `$80B01C`).
- Zeichenroutinen der Schadenszahlen und Farben des Ladeblinkens.
- Inhalt der Beute (`$172B`).
- Nicht im ersten Kampf, nur Code: Blocken, halbierter Schaden, Ladestufen über `$400`, Munition leer, Tod des Jungen, Stufenaufstieg, Berührungsangriff, Warnklang bei wenig HP.
