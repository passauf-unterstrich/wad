# Wad

Diktieren auf dem Mac mit einer einzigen Taste. Rechte Option-Taste halten, sprechen, loslassen: Der Text erscheint dort, wo der Cursor steht, egal in welcher App. Die Spracherkennung läuft vollständig auf deinem Mac, nichts verlässt ihn.

Der Name spielt auf den Film „Der Diktator“ und das Land Wadiya an.

## Was du brauchst

- Einen Mac mit Apple-Chip (M1 oder neuer). Auf Intel-Macs zeigt Wad nur einen Hinweis.
- macOS 14 (Sonoma) oder neuer.
- Etwa 600 MB freien Speicher, das Sprachmodell steckt in der App.

## Installieren

1. Die heruntergeladene Datei `Wad-<Version>.dmg` öffnen und **Wad** in den Ordner **Programme** ziehen. Startest du Wad versehentlich direkt aus diesem Fenster, bietet es an, sich selbst dorthin zu bewegen. Nach dem ersten Start aus dem Programme-Ordner wirft Wad das Installations-Laufwerk selbst aus.
2. Wad aus dem Ordner Programme starten. In der Menüleiste erscheint ein Mikrofon mit Stern.
3. Wad fragt nach zwei Berechtigungen, beide sind nötig:
   - **Mikrofon**, um dich zu hören, solange du die Taste hältst.
   - **Bedienungshilfen** (in neueren macOS-Versionen „Gerätesteuerung und Datenzugriff“), um die rechte Option-Taste zu erkennen, den Text einzufügen und Fenster zu verschieben. Klicke im Dialog auf *Systemeinstellungen öffnen* und schalte Wad ein. Wad startet sich danach einmal selbst neu.

## Benutzen

- **Rechte Option-Taste halten und sprechen.** Das Symbol wird zum roten Punkt, und macOS zeigt oben rechts das orange Mikrofon. Beim Loslassen verschwinden beide sofort. Solange du die Taste hältst, bleibt der Bildschirm an.
- **Freies Diktieren:** Zweimal kurz die rechte Option-Taste tippen (oder im Menü *Freies Diktieren starten* wählen) und ohne Taste sprechen. Das Vorschau-Fenster zeigt live mit, der fertige Text landet in der Zwischenablage, eingefügt wird nichts, egal was unter *Einfügemodus* eingestellt ist. Beenden mit *Freies Diktieren stoppen* oder einmal kurz der rechten Option-Taste. Als Tipp zählt nur die rechte Option-Taste allein, ohne andere Tasten dazwischen, und entschieden wird beim Loslassen: ⌥⇧-Fenster-Kürzel und Sonderzeichen wie ⌥L fürs @ starten und beenden also nichts, auch nicht mitten im freien Diktat. Es läuft, bis du es beendest. Nach jeder vollen Stunde fragt Wad oben rechts einmal nach (*Wad nimmt seit 1 Stunde auf*, mit *Beenden* und *Weiter*, dazu ein leiser Ton); antwortet niemand, läuft es weiter, und nach jeder weiteren Stunde kommt die Frage neu, nie doppelt. Nach acht Stunden stoppt Wad sicherheitshalber, behält den Text und sagt oben rechts, dass vermutlich etwas schiefgelaufen ist.
- **Meeting mitschreiben** (im Menü): Wad fragt zuerst, wie lange das Meeting ungefähr dauert (voreingestellt 1 Stunde, in halben Stunden, nach oben offen, jedes Mal neu gewählt), und schreibt dann höchstens so lange mit. 10 Minuten vor Schluss und in der letzten Minute kommt ein Ton mit Hinweis, das Vorschau-Fenster zeigt die Zeit und am Ende die Restzeit. Ein Tipp auf die rechte Option-Taste beendet ein Meeting nie, damit man nebenher Notizen tippen kann; beendet wird es im Menü (*Meeting beenden*), im Fenster oder nach der gewählten Dauer. Die Mitschrift beginnt mit einer Kopfzeile (`# Meeting – 1. Dez. 2026, 11:00–11:47 (47 Min.)`), jeder Absatz mit einer Zeitmarke wie `[02:15]`. Für Meetings schneidet Wad längere Stücke an Satz- und Sprecherpausen, hört leise Stimmen empfindlicher, wandelt gründlicher um (Beam Search) und entfernt erfundene Abspann-Sätze und Endlos-Wiederholungen. Absätze sind dabei immer an, *Satzzeichen ansagen* immer aus. Mit *Zu zweit im Raum* hältst du die rechte Option-Taste, solange du sprichst: Dein Text bekommt `User:`, der der anderen Person `Partner:`. Wer Wad während eines Meetings beendet, wird erst gefragt; der Text kommt dann noch in die Zwischenablage. Auch ein langes Meeting hält nur den noch nicht umgewandelten Ton im Arbeitsspeicher.
- **Endet eine Aufnahme ungewollt**, etwa weil der Mac gesperrt wird oder das Mikrofon wegfällt, geht nichts verloren: Wad fügt das Gesagte ein oder legt es, auf dem Sperrbildschirm, unter *Letzte Diktate* ab (ist dort *Mitschreiben* aus, wird es verworfen). Oben im Menü steht der Grund, und ein kurzer Ton weist darauf hin. Bei einem freien Diktat oder Meeting kommt dazu ein Hinweis oben rechts, wie eine Mitteilung von macOS: Er bleibt stehen, bis du ihn anklickst (dann zeigt das Vorschau-Fenster den Text) oder das nächste Diktat beginnt, und das „!“ am Symbol bleibt, bis du das Menü öffnest. Er nimmt der App, in der du schreibst, nicht den Fokus. Bei einem gewollten Ende und bei gehaltenen Diktaten kommt er nie.
- **Wenn nichts ankommt:** Kommt bei drei Aufnahmen hintereinander (je ab 1,5 Sekunden) genau gar kein Ton vom Mikrofon, etwa weil die Eingangslautstärke auf null steht, das falsche Gerät gewählt ist oder ein Recht hängt, sagt Wad das einmal pro Start: Fehlerton, Ausrufezeichen am Symbol und ein kleines Fenster mit *Beheben …*. Mitten in einem freien Diktat oder Meeting kommt kein Fenster, nur Ton und eine Zeile oben im Menü, und zwar schon nach 15 Sekunden Stille. Leises Sprechen oder ein stiller Raum lösen das nie aus, echte Mikrofone rauschen immer ein wenig.
- **Hilfe …** (unten im Menü) öffnet *Wad prüfen*: Mikrofon, Mikrofon-Recht, Bedienungshilfen und Sprachmodell, jeweils mit ✓ oder einem gelben Punkt und genau einem Knopf zum Beheben. *Testen* nimmt fünf Sekunden auf, wie ein Diktat, mit orangem Punkt, und sagt dann *Ton kommt an*, *Sehr leise* oder *Kein Ton*; gespeichert wird nichts. *Anderes Mikrofon …* zeigt alle Eingänge mit Pegel (nur solange die Liste offen ist, höchstens 30 Sekunden) und macht das gewählte zum Standard von macOS. *Lauter stellen* hebt eine Eingangslautstärke von null auf 75 %. *Recht neu einrichten* löscht Wads eigenen Eintrag mit Apples `tccutil`, damit macOS neu fragt. Erkennt Wad, dass die Bedienungshilfen schon einmal an waren und jetzt nicht mehr wirken (macOS vergisst das manchmal nach einem Update), bieten Menü und Startfenster dasselbe als *Bedienungshilfen neu einrichten …* an, nur auf Knopfdruck. *Infos zum Weitergeben kopieren* legt Version, macOS, Mac-Modell, Mikrofon und die vier Ergebnisse in die Zwischenablage, nie Diktate, Vokabeln oder Verläufe. Wad schickt selbst nichts.
- **Einfügemodus** (im Menü): *Während des Diktats* (voreingestellt) fügt Wad schon an jeder Sprechpause das Gesagte ein. *Nach dem Diktat* kommt der ganze Text erst nach dem Loslassen. *Nur in die Zwischenablage* legt den Text dort ab, eingefügt wird nichts. *Zwischenablage mit Vorschau* zeigt dazu ein kleines Fenster, in dem du live mitliest (siehe *Vorschau-Fenster*).
- **Vorschau-Fenster** (bei *Zwischenablage mit Vorschau* und beim freien Diktieren): ein kleiner Notizzettel. Fertiger Text ist schwarz bzw. weiß und lässt sich sofort korrigieren, auch während du weitersprichst; grau ist, was Wad noch nicht sicher erkannt hat. Jedes weitere Diktat kommt auf denselben Zettel: ans Ende, oder an die Stelle, an die du im Fenster den Cursor gesetzt hast. Solange du im Fenster bist, diktierst du immer dort hinein, nie in eine andere App. Nach jedem Diktat liegt der ganze Zettel in der Zwischenablage. *Einfügen* (⌘↩) heißt: fertig. Der Zettel kommt endgültig in die Zwischenablage, das Fenster schließt, und das nächste Diktat beginnt einen neuen Zettel. Einfügen kannst du ihn dann wie gewohnt mit ⌘V. *Kopieren* legt ihn nur in die Zwischenablage, der Zettel bleibt. Links unten zeigt *Diktat beenden*, dass Wad noch zuhört, und beendet die Aufnahme; danach wird daraus *Diktat fortsetzen*, das frei weiterdiktiert, immer ans Ende des Zettels. Hört Wad bei *Kopieren* oder *Einfügen* noch zu, beendet es zuerst die Aufnahme und nimmt das letzte Wort noch mit. ✕ schließt das Fenster und beginnt ebenfalls einen neuen Zettel. Fertige Zettel kommen unter *Letzte Diktate*, und mit ‹ › oben im Fenster blätterst du durch sie zurück und wieder vor (nur, wenn dort *Mitschreiben* an ist).
- Im Menü **Text ▸** liegen drei Schalter, die den Text selbst formen:
  - **Absätze automatisch** (ab Werk an): Hältst du beim Sprechen gut zwei Sekunden inne, macht Wad dort eine Leerzeile, sobald der Absatz davor mindestens zwei Sätze hat. Nach spätestens sechs Sätzen kommt auch ohne Pause ein Absatz. Anrede („Hallo Anna,“) und Gruß („Viele Grüße“, „Gruß Linus“) bekommen in Nachrichten ihre eigene Zeile, der Name steht direkt unter dem Gruß. Zwischen zwei Diktaten setzt Wad nie einen Absatz.
  - **Kleinschreibung**: schreibt jedes Diktat komplett klein, aus „ß“ wird dabei „ss“. Wad merkt sich diesen Schalter auch nach einem Neustart.
  - **Satzzeichen ansagen** (ab Werk aus): Aus „Komma“, „Punkt“, „Fragezeichen“, „Ausrufezeichen“, „Doppelpunkt“, „neue Zeile“ und „(neuer) Absatz“ wird das passende Zeichen, auch auf Englisch („comma“, „period“ …). „Anführungszeichen unten“ (oder „auf“) setzt „, „Anführungszeichen oben“ (oder „zu“) setzt “. Gemeinte Wörter wie „der springende Punkt“ oder „Punkt 12 Uhr“ bleiben stehen. Satzzeichen setzt Wad auch ohne diesen Schalter von selbst.
- **Vokabeln**: Ein Wort falsch erkannt? Markieren und **⌃⌥W** drücken (Ctrl+Option+W). Im Fenster die richtige Schreibweise eintragen und wählen, ob Wad sie sich *nur bis zum Neustart* oder *immer* merkt. Das markierte Wort im Text ersetzt Wad dabei gleich mit, nur an dieser einen Stelle. Wad ersetzt das Falsche künftig und gibt dem Modell die richtigen Schreibweisen als Hinweis mit. Alle Vokabeln bearbeitest du im Fenster *Vokabeln → Vokabeln bearbeiten …*: links, was Wad falsch hört, rechts, wie es geschrieben wird (bleibt links leer, soll Wad den Begriff nur kennen). Suchen, ändern, mit + und − hinzufügen und löschen, mit ⌘V eine Liste einfügen, etwa von deiner KI, mit ⌘Z zurücknehmen. Jede Änderung ist sofort gespeichert. Dahinter steht weiter die Textdatei `Vokabeln.txt` (im Fenster *Als Datei im Finder zeigen*), eine Zeile pro Eintrag: `Begriff` oder `Falsch -> Richtig`. Kommentare und alles, was du im Fenster nicht änderst, bleiben darin genau so stehen. *Vorlage für deine KI kopieren* liefert einen Auftrag, mit dem ChatGPT oder Claude dir eine passende Liste erstellt.
- **Eingabesprache** (im Menü): Deutsch, Englisch, Französisch, Spanisch, Japanisch, Finnisch, Chinesisch und Suaheli. Neu installiert folgt sie der Sprache des Mac, sonst Englisch. Wer von einer älteren Version kommt, behält seine Sprache. Mit *Sprachoffen* erkennt Wad die Sprache jedes Diktats selbst.
- **Menüsprache** (im Menü): Wads Oberfläche auf Englisch, Deutsch oder Japanisch, unabhängig von der Sprache von macOS. Wechselt sofort, ohne Neustart. Neu installiert startet Wad auf Englisch, wer von einer älteren Version kommt, behält Deutsch.
- Kurzes Antippen der Taste löst nichts aus.
- **Letzte Diktate** und **Zwischenablage-Verlauf** im Menü zeigen jeweils die letzten 20 Einträge. Ein Klick legt den Text wieder in die Zwischenablage. Oben in jedem der beiden Untermenüs schaltet *Mitschreiben* den Verlauf einzeln ab oder wieder an. Ausschalten leert ihn sofort; ist der Zwischenablage-Verlauf aus, liest Wad die Zwischenablage gar nicht mehr mit.
- **Fenstermanager** (ab Werk an): Mit Tastenkürzeln schiebst du das vordere Fenster an eine feste Stelle.
  - **⌘⇧F** Vollbild, **⌘⇧ + Pfeiltaste** linke, rechte, obere oder untere Hälfte. Drückst du dasselbe Kürzel noch einmal, wechselt die Breite zwischen ½, ⅔ und ⅓.
  - **⌥⇧ + Pfeiltaste** Viertel: ← oben links, ↑ oben rechts, → unten rechts, ↓ unten links.
  - **⌃⌥C** zentriert das Fenster.
  - **Gut zu wissen:** Dieselben Kürzel benutzt macOS normalerweise zum Markieren von Text (⌘⇧ + Pfeil bis zum Zeilen- oder Textende, ⌥⇧ + Pfeil wortweise). Solange der Fenstermanager an ist, bewegen sie stattdessen das Fenster. Wenn du so markierst, belege die Kürzel im Menü unter *Fenstermanager → Kürzel …* um, oder schalte dort *Eingeschaltet* aus.
- **Updates**: Nur wenn du es einschaltest, sieht Wad einmal am Tag nach, ob es eine neue Version gibt, und zeigt dann ein kleines Fenster mit *Zum Download* (öffnet https://linushundt.com/wad/download/ im Browser), *Später* und *Diese Version überspringen*. Wad lädt und installiert nie selbst etwas. Was sich geändert hat, steht im Menü unter *Updates → Was ist neu …*.
- **Bei Anmeldung starten** (ab Werk an, sobald Wad im Ordner Programme liegt): Wad startet nach dem Anmelden von selbst. Abschalten im Menü oder unter Systemeinstellungen → Allgemein → Anmeldeobjekte.

Die Zwischenablage nutzt Wad nur für einen Augenblick zum Einfügen und stellt danach wieder her, was vorher drin war, auch Bilder und Dateien.

## Wo liegen die Daten?

**Was ist der Arbeitsspeicher?** Der Mac hat zwei Arten von Speicher. Die *Festplatte* ist das, was du im Finder siehst: Dateien und Ordner, die einen Neustart überstehen. Der *Arbeitsspeicher* ist ein separater, flüchtiger Speicher, den jedes laufende Programm als Notizblock benutzt. Er hat keine Dateien und keine Ordner und taucht deshalb nirgends im Finder auf. Was dort liegt, verschwindet, sobald das Programm beendet wird, und spätestens beim Ausschalten des Mac.

**Wer kann darauf zugreifen?** macOS gibt jedem Programm seinen eigenen, abgeschotteten Bereich im Arbeitsspeicher. Andere Programme können ihn nicht lesen.

**Was Wad wo speichert:**
- **Audio:** nur im Arbeitsspeicher. Es wird nie eine Audiodatei geschrieben, auch keine vorübergehende. Jedes Stück wird direkt nach der Umwandlung mit Nullen überschrieben.
- **Verläufe** (letzte 20 Diktate, letzte 20 kopierte Texte): nur im Arbeitsspeicher. Nach dem Beenden von Wad oder einem Neustart des Mac sind sie leer. Passwörter aus Passwort-Managern landen nie im Verlauf.
- **Auf der Festplatte:** nur Wads Einstellungen in den macOS-Einstellungen (Eingabesprache, Menüsprache, Einfügemodus, Kleinschreibung, Satzzeichen ansagen, Absätze automatisch, ob die beiden Verläufe mitschreiben, Fenstermanager an oder aus, eigene Fenster-Kürzel, Update-Prüfung an oder aus mit Zeitpunkt der letzten Prüfung und angekündigter oder übersprungener Version, und interne Merker: zuletzt gestartete Version, ob der Start bei Anmeldung eingerichtet und ob nach der alten App gesucht wurde) sowie die Vokabeln, die du *immer* merken lässt, in `~/Library/Application Support/Wad/Vokabeln.txt`, daneben einmalig eine Sicherungskopie `Vokabeln-Sicherung.txt` der Liste von vor Version 1.3.3. Es gibt keinen Ort mit Diktaten, Aufnahmen oder Zwischenablage-Inhalten.

**Zwei ehrliche Grenzen:**
- Wird der Arbeitsspeicher knapp, lagert macOS selten genutzte Teile vorübergehend verschlüsselt auf die Festplatte aus. Diese Auslagerung wird beim Neustart verworfen und ist für Programme und den Finder nicht lesbar.
- Text, den Wad in eine andere App einfügt, speichert natürlich diese App.

## Sicherheit

- **Netzwerk nur für Updates, und nur wenn du es willst.** Ist *Updates → Automatisch suchen* an (ab Werk aus, Wad weist beim ersten Start einmal darauf hin), fragt Wad höchstens einmal am Tag bei GitHub nach der neuesten Versionsnummer, ebenso wenn du *Updates → Jetzt suchen …* wählst. Dabei sieht GitHub, wie bei jeder Website, deine IP-Adresse und die Uhrzeit, dazu die Kennung „Wad/<Version>“. Diktate, Vokabeln, Einstellungen oder Daten über dich werden nie gesendet. Sonst gibt es keinen Netzwerkcode: keine Analyse, keine Absturzberichte. Ein- und ausschalten: im Menü der Haken bei *Updates → Automatisch suchen*. Der ganze Netzwerkcode steht in einer Datei, `Wad/UpdateChecker.swift`, und lässt sich dort prüfen.
- **Nur die eine Taste.** Wad beobachtet ausschließlich Sondertasten wie Shift oder Option und wertet nur die rechte Option-Taste aus. Welche Buchstaben du tippst, sieht Wad technisch nie. Für den Doppeltipp fragt Wad beim System nur nach, wie lange der letzte Tastenanschlag her ist, nicht welcher es war.
- **Mikrofon nur, wenn du es willst.** Es läuft, solange du die Taste hältst, beim freien Diktieren, in einem Meeting und wenn du in *Wad prüfen* testest (höchstens 5 Sekunden, die Pegelliste höchstens 30). Fünf Absicherungen verhindern, dass eine Aufnahme ungewollt weiterläuft: Beim Halten fragt Wad fünfmal pro Sekunde nach, ob die Taste wirklich noch gedrückt ist. Nach spätestens 10 Minuten endet jede gehaltene Aufnahme, ein Meeting nach der Dauer, die du für genau dieses Meeting gewählt hast, ein freies Diktat nach einer Nachfrage pro Stunde spätestens nach acht Stunden. Ruhezustand, Bildschirmsperre und Benutzerwechsel beenden sie sofort. Ein einziger Zustandsautomat startet das Mikrofon. Und Wad ist ein einziges Programm ohne Hilfsprozesse. Einzige Ausnahme: *Recht neu einrichten* ruft einmal Apples `tccutil` auf, nur für Wads eigenes Recht.

## Selbst bauen

Voraussetzungen: Xcode und CMake (`brew install cmake`).

```bash
git clone --recurse-submodules https://github.com/passauf-unterstrich/wad.git
cd wad
./Scripts/download-model.sh      # Sprachmodelle laden, Prüfsummen kontrollieren
./Scripts/build-whisper.sh       # whisper.cpp übersetzen
open Wad.xcodeproj
```

Die Spracherkennung stammt von [whisper.cpp](https://github.com/ggml-org/whisper.cpp) (MIT-Lizenz) mit dem Modell Whisper large-v3-turbo und dem Sprachdetektor Silero VAD.

## Lizenz

Wad steht unter der [GPL-3.0](LICENSE). Du darfst Wad benutzen, verändern und weitergeben. Wer Wad weitergibt, auch verändert, muss es ebenfalls offen und unter derselben Lizenz weitergeben.
