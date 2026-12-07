# Zufall der Leerlaufschleife `$8F97C8` (Europa-ROM)

Frage: Lässt sich die Zahl der Zufallsaufrufe der Leerlaufschleife je Bild aus dem Spielzustand allein berechnen, oder hängt sie an der CPU-Zeit?

**Antwort: Nein, nicht aus dem Spielzustand allein.** Die Schleife arbeitet, bis das nächste NMI sie beendet, und die Wegsuche des Hundes wird dabei praktisch nie fertig. Die Zahl hängt daran, wie viele Takte nach der Arbeit des Durchlaufs übrig sind. Exakt träfe sie nur ein taktgenaues Modell des Originalcodes, also eine Emulation.

Der Generator selbst (`$80859B`) und die Würfe des Kampfs stehen in [combat.md](combat.md), Abschnitt Zufall.

## Ablauf

Aufrufer ist das Ende jedes Hauptdurchlaufs (`$8EE481`), dazu die Zielwahl des Ringmenüs (`$8EE4A8` in `$8EE48C`).

| Adresse | Wirkung |
|---|---|
| `$8F97CE` | Bildzähler `$0100` auf den Stack |
| `$8F97D2` | Schleifenkopf: hat sich `$0100` geändert, Ende (`$8F9812`) |
| `$8F97D9` | nächster der sechs Steuerblöcke (`$3BC3`, Schritt `$59`), nach dem letzten die nächste Phase (`$3BC5`, acht Phasen) |
| `$8F97F7` | Block ohne Halter oder mit Geradeaus-Bit 9: weiter, ohne Zug |
| `$8F980F` | Sprung über die Tabelle `$8F9818`: Phasen 0, 3, 6 suchen (`$8FA47B`), Phasen 1, 2, 4, 5, 7 gehen nach `$8F9A77` (Glätten der Spur) |

Die Suche kehrt ohne Zug zurück, wenn der Block auf dem Ziel steht (`$3C12` Bit 4), wenn die Spur voll ist (16 Punkte) und der Zeiger noch nicht hinter Punkt 9 liegt, oder wenn ein Skriptlauf (`+$6C`) 1000 Versuche erreicht (`$3C16` = `$3E8`, dann Geradeaus). Sonst zieht sie genau einmal (`$8FA4CF`) und verlängert die Spur.

Beendet wird die Schleife allein durch `$0100`. Den Zähler erhöht der NMI-Handler bei `$808462`, nach seinen DMA-Warteschlangen. Eine laufende Suche wird nicht abgebrochen, sie läuft über das NMI hinaus. Dauert ein Durchlauf länger als ein Bild, liest die Schleife den schon erhöhten Zähler und füllt auch das nächste Bild.

## Messung

`tools/mesen/idle_rng_watch.lua` läuft über dem Slice-Orakel ab einem Prüfpunkt und schreibt je Durchlauf Eintritt, Austritt, jeden Zug, jedes NMI, die Arbeit des Durchlaufs und die Steuerblöcke. Start über `tools/field/idle_rng.py` (`soe.mesen.run`, eine Instanz, ohne Ton), Auswertung `tools/field/idle_rng_report.py`.

```sh
uv run python tools/field/idle_rng.py <aus> <orakel> 72-erste-spielbare-karte 78 960
uv run python tools/field/idle_rng_report.py <aus> ...
uv run python tools/field/idle_rng_report.py --model <aus> ...
uv run python tools/field/idle_rng_report.py --sweep <aus-mit-x0-x1-x20>
```

### Gleiche Eingaben

Sechs Läufe (Titel, Villa, Labor, erste spielbare Karte, Kampf, Dschungel), je dreimal ab demselben Spielstand: die drei Protokolle jedes Laufs sind byte-gleich. Das war zu erwarten: derselbe Spielstand, dieselben Eingaben, ein deterministischer Emulator. Es sagt nichts darüber, ob die Zahl aus dem Spielzustand folgt.

### Züge je Durchlauf

"Hungrig": beim Austritt würde mindestens ein Block bei der nächsten Suche wieder ziehen. Dann hat das NMI die Arbeit abgeschnitten und nicht das Ende der Suche.

| Lauf (ab Prüfpunkt) | Durchläufe | Züge | je Durchlauf | hungrig beim Austritt | satt |
|---|---|---|---|---|---|
| Titel (10) | 502 | 816 | 0 bis 5 | 442 | 60 |
| Villa, Karte 3 (43) | 3227 | 7124 | 0 bis 12 | 2757 | 470 |
| Labor, Karte 70 (52) | 6062 | 19739 | 0 bis 10 | 5459 | 603 |
| Erste spielbare Karte (72) | 789 | 2379 | 1 bis 6 | 789 | 0 |
| Kampf, Karte 70 (92) | 1282 | 3513 | 0 bis 5 | 1282 | 0 |
| Dschungel (106) | 2209 | 15703 | 0 bis 14 | 2138 | 71 |

- 12867 von 14071 Durchläufen enden hungrig. Auf der spielbaren Karte und im Kampf sind es alle.
- Hungrig war in diesen Läufen immer nur der Block des Hundes (Halter `$4F37`). Es ist seine Folgespur (`+$98` zeigt auf Block 0, im WRAM der Prüfpunkte 13, 45, 72, 93 und 121 gelesen). Sie hat keine Versuchsgrenze, der Zähler `$3C16` steht im Kampf über 4000. Den Block gibt es auch im Titel und im Vorspann, wo man den Hund nicht sieht.
- In satten Durchläufen lief die Suche bis zu ihrem Ende, ihre Zugzahl wäre wohl aus dem Zustand berechenbar (nicht geprüft). Sie sind die Ausnahme, und schon ein einziger abgeschnittener Durchlauf verschiebt die Zufallsfolge für alle folgenden.
- Nicht nur der Zufall hängt daran: Länge und Form der Hundespur und die Phase `$3BC5` ändern sich mit der Zahl der Schleifenrunden.

### Zusammenhang mit der Arbeit des Bilds

Korrelation der Züge eines Durchlaufs (1 oder -1 wäre ein linearer Zusammenhang, 0 keiner):

| | Takte vom Eintritt bis NMI | Figuren | Sprites | Skriptbefehle | DMA-Bytes |
|---|---|---|---|---|---|
| alle sechs Läufe | +0,30 | +0,34 | -0,01 | -0,15 | -0,12 |
| Erste spielbare Karte | +0,69 | -0,50 | -0,48 | -0,27 | -0,09 |
| Kampf | +0,66 | -0,36 | -0,37 | -0,07 | -0,02 |

Auf derselben Karte heißt mehr Arbeit (Figuren, Sprites) weniger Züge, und am stärksten zählt die übrige Zeit selbst. Über Szenen hinweg dreht sich das Vorzeichen bei den Figuren, weil die Kosten je Suche vom Gelände abhängen. Keine der Größen bestimmt die Zahl.

### Gleicher Zustand, andere Rechenzeit

Der Beweis ohne Modell: Mesen kann dem Bild zusätzliche Zeilen vor dem NMI geben (`--snes.ppuExtraScanlinesBeforeNmi=n`, geprüft am Abstand der NMIs: 425568 Takte, mit n = 20 sind es 452848). Das Spiel bekommt mehr Zeit, sonst ändert sich nichts. Von jedem Prüfpunkt auf einer Karte aus laufen sechs Bilder mit n = 0, 1 und 20. Verglichen werden nur Durchläufe, bei denen Zufallswörter, Durchlaufzähler, Steuerblöcke und Figurenblöcke am Eintritt der Schleife gleich sind (Hash im Protokoll).

| zusätzliche Zeilen | Prüfpunkte mit vergleichbaren Durchläufen | Durchläufe mit gleichem Zustand | davon andere Zugzahl |
|---|---|---|---|
| 1 (1364 Takte, 0,3 % eines Bilds) | 73 | 370 | 22 (5,9 %) |
| 20 | 40 | 67 | 35 (52 %) |

Mit mehr Zeit waren es nie weniger Züge, immer gleich viele oder ein bis zwei mehr. Schon eine einzige Scanline Abweichung ändert also etwa jeden siebzehnten Durchlauf. In der Zielwahl des Ringmenüs (Prüfpunkt 85, Aufrufer `$8EE4A8`) endet die Schleife ebenfalls hungrig und verhält sich gleich.

Ein Beispiel (Prüfpunkt 93, Durchlauf 18617): gleicher Zustand, 206410 Takte bis zum NMI ergeben 2 Züge, 260952 Takte (n = 20) ergeben 3.

### Kostenmodell

Zwei Dinge müsste ein Modell taktgenau liefern.

1. **Wann beginnt die Schleife?** Das ist die Dauer des ganzen Hauptdurchlaufs (49174 bis 368168 Takte). Eine Ausgleichsrechnung über Figuren, Sprites, Skriptbefehle, DMA-Bytes, Zufallsaufrufe und Suchblöcke liegt über 13949 Durchläufe im Median 6206 Takte daneben, bei 95 % bis 25816, höchstens 190836. Durchläufe mit denselben Anzahlen unterscheiden sich im Median um 15296 Takte.
2. **Was kostet eine Suche?** Zwischen zwei Zügen eines Durchlaufs liegen 10510 bis 311756 Takte (Median 51664), je nach Gelände, Spur und den Glättungsphasen dazwischen.

Direkt auf die Zugzahl gerechnet: Die beste Regel über die Anzahlen und die Steuerblöcke (an denselben Daten angepasst und bewertet) trifft nur 59,2 %. Das ruht auf wenigen Fällen: Nur 184 von 14032 Durchläufen teilen sich ihren Schlüssel mit einem anderen. In 75 von 84 solchen Gruppen ist die Zugzahl verschieden.

Nötig wäre eine Genauigkeit von wenigen Takten: Der knappste gemessene Abstand zwischen einem Zug und dem folgenden NMI ist 94 Takte, eine Scanline sind 1364. In diese Zeit gehen die Taktzahl jedes Befehls je nach Speicherbereich, WRAM-Refresh, DMA, HDMA und der NMI-Handler ein.

Das grobe Modell oben beweist nicht, dass kein besseres existiert. Es zeigt die Größenordnung: Ein Modell, das die Zahl exakt trifft, muss die Takte des Originalcodes Befehl für Befehl mitzählen. Die Engine führt diesen Code nicht aus. Damit gilt: ohne Emulation nicht möglich, und eine Emulation zur Laufzeit ist ausgeschlossen.

## Vorschlag für re-evermore

1. **Spiel:** Keine Nachbildung der Aufrufzahl, auch keine Näherung. Eine feste Suchrunde je Durchlauf bleibt. Formeln und Schwellen der Würfe bleiben die des Originals, nur die Zufallsfolge ist eine andere. Dass sich damit auch die Wahrscheinlichkeiten nicht merklich ändern, ist eine Annahme (die Güte des Generators ist nicht geprüft).
2. **Tests, Kampf:** Die vorhandene Naht reicht: vor Durchlauf F die vier Wörter aus `trace.csv` bei Bild F-1 setzen ([combat.md](combat.md), Prüfnaht).
3. **Tests, Hund und Wegsuche:** Eine zweite Naht kann die Zahl der Suchsprünge je Durchlauf aus dem Orakel übernehmen (`$8F980F`, Spalte `dispatches` der X-Zeilen) und dazu `$3BC3/$3BC5` beim Austritt (die letzten zwei Spalten der X-Zeilen), weil Block und Phase auch ohne Sprünge weiterlaufen. Die oben ausgewerteten Läufe haben diese zwei Spalten noch nicht, für die Naht neu aufzeichnen. Damit sollten Spur und Zufall Schritt für Schritt folgen, statt wie jetzt abzuweichen. Nicht in der Engine geprüft, Annahme.
4. **docs/architecture.md:** Den Unterschied benennen: "Das Spiel würfelt anders als das Original, weil dessen Zufall an der freien Rechenzeit hängt. Tests übernehmen den Zufall aus dem Mitschnitt. Beleg: secret-of-evermore-re docs/rng.md."

## Offen

- Gemessen ist nur Mesen 2.1.1. Auf echter Hardware nicht geprüft.
- Läufe mit mehr Gegnern oder Karten hinter dem Dschungel fehlen, das Orakel endet dort.
- Warum die Hundespur nie auf ihr Ziel kommt, ist nicht hergeleitet (Glätten `$8F9A77` nicht verfolgt).
