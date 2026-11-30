# Designentscheidungen

🌐 **Deutsch** · [English](../en/design-decisions.md) · [Français](../fr/design-decisions.md) · [Español](../es/design-decisions.md)

Warum Moneta so gebaut ist. Neue Einträge oben anfügen (Datum, Kontext, Entscheidung, Folgen).
Diese deutsche Fassung ist die Referenz; Übersetzungen bitte mitziehen.

### D-14 · 30.11.2026 – Aktualisieren auf Abruf: Stand anzeigen, Update-Befehle statt Auto-Update
Der Ledger ist je Release fest eingetragen (`LEDGER_VERSION`), die Mac-Skripte folgen `main` und werden von
`install.sh` kopiert. Ein `git pull` allein ändert auf dem Mac nichts, und das Ledger-Update zog die `compose.yaml` der
NAS nicht mit – Rechner und NAS liefen so unbemerkt auf verschiedenen Ständen. Ein automatisches Update (Watchtower,
launchd-Job mit `git pull`) würde Datenbank-Migrationen und Skriptänderungen ungesehen einspielen. Stattdessen merkt
sich jeder Mac den installierten Commit (`status`, App), `moneta-miner.sh update` holt `main` und führt den Installer
ohne Rückfragen aus, und `update-ledger.sh` gleicht die `compose.yaml` mit der Vorlage des Release ab und bietet eine
neue Fassung von sich selbst an. `--check` meldet über den Rückgabewert, ob etwas ansteht (für eine Benachrichtigung
per DSM-Aufgabenplaner). Updates laufen weiter nur, wenn man sie startet; die Anfragen an GitHub haben keinen Bezug
zu Auszahlungen.

### D-13 · 20.11.2026 – Rechner einer Share: Login-Name, sonst Mining-Zeiten
Hinter dem Docker-Port-Proxy sieht P2Pool bei jeder Verbindung nur die Gateway-Adresse; die Client-IP taugt dann
nicht zur Zuordnung. Ein anderes Netzwerk für P2Pool (Host-Netz) oder ein Eingriff in den Docker-Dienst der NAS
wären tiefe Änderungen am Stack. Stattdessen meldet sich XMRig mit dem Gerätenamen an (`-u`); P2Pool schreibt
ihn zu jeder Share ins Log und nutzt ihn sonst nicht. Für ältere Shares mit Login `x` entscheiden die
Mining-Zeiten, die der Ledger ohnehin erfasst: Minte nur ein Rechner, ist die Share „eindeutig“ seine, sonst wird
sie nach Hashrate geteilt („geschätzt“). Das Ergebnis wird je Share gespeichert, weil Minutenwerte nach 30 Tagen
gelöscht werden. Weiterhin reine Anzeige.

### D-12 · 19.11.2026 – Auszahlungen den Rechnern zuordnen: eigenes P2Pool-Log statt externer Dienste
Bei mehreren Rechnern ist offen, welcher eine Auszahlung „verursacht“ hat. Nach PPLNS verteilt sich eine
Auszahlung auf alle eigenen Shares im Fenster; welcher Rechner eine Share gefunden hat, steht nur im Log des eigenen
P2Pool (Client-Adresse, optional Login-Name). Der Ledger bindet das P2Pool-Volume deshalb nur lesend ein und liest
das Log fortlaufend. Öffentliche Dienste wie p2pool.observer scheiden aus: Sie kennen keine Rechner, und jede
Abfrage verknüpfte die Mining-Adresse mit der eigenen IP. Fehlt das Log, wird nach Hash-Anteil geschätzt und das
so gekennzeichnet. Die Zuordnung ist reine Anzeige; Zuflüsse, Kurse und Bericht bleiben unverändert, steuerlich
zählt die ganze Auszahlung.

### D-11 · 14.11.2026 – Thread-Wahl nach Grenznutzen statt Faustregel
Die Faustregel „lüfterlos: Performance-Kerne − 1“ stammt von einem M1 und ignoriert Effizienz-Kerne; beim M4
(4 + 6 Kerne) blieben so sechs Kerne ungeprüft. `einmessen.sh` misst deshalb eine Stufenleiter bis zu allen Kernen
und schlägt die Stufe mit dem höchsten Saldo aus rechnerischem Ertrag und Stromkosten vor. Die Kennzahlen liefert
der Ledger unter `economics` in `GET /api/moneta` aus Daten, die er ohnehin hat (Difficulty vom eigenen Node,
lokaler Kurs, Tarif) – ohne Anfrage ins Internet und ohne Bezug zu einzelnen Auszahlungen. Kurs und Tarif sind im
LAN damit ohne Passwort lesbar; das ist für die Thread-Wahl nötig, weil ein neuer Rechner vor der Kopplung kein
Token hat. Ohne Kennzahlen gilt weiter die beste Hashrate je Watt. Die Rechnung dient nur der Thread-Wahl und wird
nicht gespeichert.

### D-10 · 14.11.2026 – Neue Rechner per Code koppeln, Freigabe im Dashboard
Neue Rechner sollen ohne Handarbeit in der `config.toml` dazukommen. Der Ledger ist dafür die Leitstelle: Er
antwortet ohne Passwort auf `GET /api/moneta` (nur Dienst, Version, Stratum-Adresse), damit Installer und App ihn
im Heimnetz finden; Bonjour/mDNS scheidet aus, weil der Container im Bridge-Netz kein Multicast kann. Gekoppelt
wird mit einem 6-stelligen Code aus dem Dashboard (10 Minuten, einmalig, ungültig nach fünf Fehlversuchen) über
`POST /api/pair`. Weil das kein Browser-Formular ist, ersetzen dort Code, reines JSON und ein Größenlimit die
Same-Origin-Prüfung; `/api/heartbeat` prüft das Geräte-Token. Ein gekoppelter Rechner wird erst nach der Freigabe
mit gemessenem Mehrverbrauch abgefragt – sonst könnte jedes Gerät im LAN Stromkosten in die steuerlich relevanten
Daten schreiben. Watt liegen als Historie mit `valid_from` in der Datenbank und werden nie überschrieben; `[[miner]]`
in der `config.toml` bleibt möglich.

### D-09 · 13.11.2026 – Miner-Start per Menüleisten-App, lokal gebaut statt signiert verteilt
Rechner sollen sich ohne Terminal-Kenntnisse einrichten und per Knopf starten lassen. Ein Installer
(`deploy/mac/install.sh`) richtet XMRig als launchd-Agent ein und baut die Menüleisten-App aus dem Quellcode auf
dem Rechner selbst (`swiftc` aus den Command Line Tools, die Homebrew ohnehin braucht). Lokal gebaute Programme
tragen kein Quarantäne-Attribut; Gatekeeper fragt deshalb nicht nach, und es braucht weder ein kostenpflichtiges
Apple-Entwicklerkonto noch eine Notarisierung. XMRig wird nicht mitgeliefert, sondern über Homebrew installiert
(eigene Updates); die App steuert nur den Agent und liest die lokale XMRig-API. Der `[[miner]]`-Eintrag
in der `config.toml` bleibt bewusst ein manueller Schritt: Die Watt werden je Erfassung festgeschrieben und müssen
vorher gemessen sein. Eine signierte, notarisierte App zum Herunterladen bleibt eine Option für später.

### D-08 · 13.11.2026 – Mehrsprachig und offen für Mitwirkende
Moneta soll über den deutschsprachigen Raum hinaus nutzbar sein und zum Mitmachen einladen. Projektsprache der
Community-Dateien (README, CONTRIBUTING, CHANGELOG, SECURITY, Vorlagen) ist Englisch; README, CONTRIBUTING und
Verhaltenskodex gibt es zusätzlich auf Deutsch, Französisch und Spanisch. Die Doku liegt unter
`docs/<de|en|fr|es>/` mit gleichen Dateinamen; bei Abweichungen gilt die deutsche Fassung – insbesondere für die
steuerliche Methodik, die deutsches Recht beschreibt. Dashboard und Excel-Bericht bleiben vorerst deutsch; ihre
Übersetzung steht oben auf der [Roadmap](../../ROADMAP.md). Verhaltenskodex: Contributor Covenant 3.0.

### D-07 · 13.11.2026 – Veröffentlichung unter EUPL-1.2
Copyleft, das auch den Betrieb als Webdienst erfasst; amtliche Fassungen in allen EU-Sprachen; Haftung und
Rechtswahl nach EU-Recht. Fremdlizenzen in [`THIRD_PARTY.md`](../../THIRD_PARTY.md), Monero-Lizenz im Image.

### D-06 · 13.11.2026 – Image über GitHub Actions, Version auf dem Server bewusst festgelegt
GitHub Actions testet und baut `ghcr.io/nexovaanalytics-oss/xmr-ledger`. Auf dem Server steht die Version fest
in `.env` (`LEDGER_VERSION`), kein Auto-Update. Jeder Excel-Bericht nennt die erzeugende Version.

### D-05 · 13.11.2026 – Kurse lokal aus 5-Minuten-Historie
Abfragen „Kurs um Zeitpunkt X“ würden dem Kursanbieter die Auszahlungszeitpunkte verraten; zusammen mit der
öffentlichen P2Pool-Adresse wäre die IP der Mining-Adresse zuordenbar. Daher werden in festem Abstand (derzeit alle
10 Minuten) die letzten 24 h geladen und lokal gespeichert; die Zuordnung erfolgt lokal (max. 15 Min. Abstand). Tageskurs nur
als Rückfall – übermittelt wird dann nur das Datum.

### D-04 · 11.11.2026 – Stromkosten = gemessener Mehrverbrauch × protokollierte Mining-Zeit
Eine Steckdosenmessung erfasst bei Laptops auch Laden und normale Nutzung. Deshalb wird der Mehrverbrauch
einmalig gemessen (Last − Leerlauf, +10 % Netzteil) und die Laufzeit automatisch über die XMRig-API erfasst.
Watt und Tarif werden je Erfassung festgeschrieben; Konfigurationsänderungen wirken nur für die Zukunft.

### D-03 · 11.11.2026 – Nur-Lesen-Wallet, Abgänge von Hand
Der Spend-Key soll nicht auf den Server. `monero-wallet-rpc` arbeitet mit Adresse + View-Key. Eine solche
Wallet sieht Eingänge, aber keine Ausgänge: Nur Coinbase-Eingänge zählen als Mining-Zufluss, sonstige Eingänge
(z. B. Rückgeld) werden separat gelistet, Abgänge im Dashboard erfasst.

### D-02 · 11.11.2026 – Lose je Auszahlung, FIFO
Jede Auszahlung ist ein Anschaffungsvorgang (AK = Wert beim Zufluss); Verbrauchsfolge FIFO; „steuerfrei ab“ =
Tag nach Ablauf der Jahresfrist (§§ 187 Abs. 1, 188 Abs. 2 BGB). Details: [Steuerliche Methodik](tax-methodology.md).

### D-01 · 11.11.2026 – Eigener Node + P2Pool auf der NAS, Rechner rechnen nur
Node und Pool brauchen Speicher, aber kaum Rechenleistung – die NAS läuft ohnehin. monerod pruned mit
`--sync-pruned-blocks`, P2Pool mini mit `--light-mode`. Die Rechner verbinden sich nur per Stratum; beliebig
viele weitere Rechner können mitminen.
