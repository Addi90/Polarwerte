# Polarwerte

Polarwerte liest Messwerte eines Polestar 2 über einen Bluetooth-Low-Energy-OBD2-Adapter. Die App zeigt den Ladezustand (SoC), die Akkugesundheit (SoH), Hochvoltspannung und -strom, die daraus berechnete Akkuleistung, die Kühlmitteltemperatur am Akkueinlass und die Versorgungsspannung am OBD-Port. Die OBD-Port-Spannung wird am Adapter gemessen. Die Werte werden im Vordergrund aktualisiert und bleiben auf dem Gerät.

## Starten

- **Mac ab macOS 14** · Das Mac-Archiv entpacken und `Polarwerte.app` öffnen. Der Build ist lokal signiert und enthält Apple-Silicon- und Intel-Code. Wenn macOS die App beim Öffnen als nicht verifiziert blockiert, kann sie nach Prüfung in **Systemeinstellungen → Datenschutz & Sicherheit** über **Dennoch öffnen** freigegeben werden.
- **iPhone oder iPad ab iOS/iPadOS 17** · `Polarwerte.xcodeproj` in Xcode öffnen, im Target unter **Signing & Capabilities** das eigene Team wählen und die App über **Run** auf einem angeschlossenen Gerät installieren. Bei einem Konflikt eine eigene Bundle-ID eintragen. Im Lieferumfang ist ein Xcode-Projekt.
- **Ohne Fahrzeug** · **Demo ansehen** öffnet das Dashboard mit klar gekennzeichneten simulierten Messwerten.

## Am Fahrzeug

1. Den BLE-OBD2-Adapter einstecken und den Polestar einschalten.
2. In Polarwerte **Adapter verbinden** wählen und den Bluetooth-Zugriff erlauben. Falls für den Adapter eine andere Diagnose-App verbunden ist, dort zuerst die Verbindung trennen.
3. Den Adapter auswählen. **Fahrzeug verbunden** erscheint nach einer verwertbaren Fahrzeugantwort. Leere Felder bleiben als `—` sichtbar. Die Verfügbarkeit hängt von Fahrzeug, Modelljahr, Firmware und Adapter ab.

Der Adapter muss ELM327-kompatible Befehle für 29-Bit-CAN und den passenden BLE-Seriell-Dienst unterstützen. Implementiert sind `FFF0`, `FFE0`, `18F0` und Nordic UART. Für den OBDLink CX ist `FFF0` mit `FFF1` (Benachrichtigungen) und `FFF2` (Schreiben) dokumentiert. Die App führt am Fahrzeug nur Leseanfragen aus.

## Fahrzeugbericht speichern

Unter **Bericht → Bericht erfassen** liest Polarwerte die Fahrzeug- und Adapterwerte sowie die Zellspannungen und Modultemperaturen für eine neue Momentaufnahme. **PDF speichern** öffnet die Dateiauswahl. Nach einem Abbruch lassen sich die bis dahin erfassten Werte als Teilbericht speichern. Im Demomodus sind alle exportierten Seiten als Demodaten gekennzeichnet.

## Technische Quellen

- Hanterill dokumentiert die Diagnose des Polestar 2 über ENET/DoIP. Polarwerte verwendet Bluetooth LE zum Adapter und CAN zum Fahrzeug. [Hanterill-Projekt](https://github.com/NicolasKheirallah/hanterill)
- Das CAN-Profil und die Umrechnung orientieren sich an öffentlich dokumentierten Antworten. Für den BMS-Ladezustand haben `4A89` und `4028` Vorrang vor `4801`. Bei `4028` wertet die App die ersten zwei Datenbytes des Hochvolt-Batteriesteuergeräts aus. [Polestar-2-Livedaten in polestar-diag](https://github.com/martti/polestar-diag/blob/main/crates/cma/src/live.rs) · [Pelican Polestar 2](https://pelican.clutch.engineering/cars/polestar/2/parameters) · [CAN-Beispiel](https://gist.github.com/dbjohnson/df8e8475713e67a5d319a7e115752668)
- Die Zeile **Fahrerdisplay** liest `DA51` oder ersatzweise `DA52` am Kombiinstrument. [Polestar-2-Messdaten in polestar-diag](https://github.com/martti/polestar-diag/blob/3d8bfb049883b8c920c076ea84b0cb97af705ead/crates/cma/src/trip.rs#L251-L282)
- [OBDLink CX BLE-Spezifikation](https://support.obdlink.com/support/solutions/articles/43000746707-obdlink-cx-adapter-notes) · [Apple Core Bluetooth](https://developer.apple.com/documentation/corebluetooth)

## Prüfungen und Build

`Scripts/check-profile.sh` prüft die Auswertung von Beispielantworten, Vorzeichen, Teilantworten, fremden Steuergeräteadressen und fehlenden Daten. `Scripts/build-mac.sh` baut die lokal signierte Mac-App mit den Xcode Command Line Tools.

Der Mac-Build und der Demomodus sind lokal geprüft. iPhone-Build und Messung am Fahrzeug brauchen noch einen Gerätetest.

## Detailseiten in Version 0.2

- **Akku & Laden** zeigt Daten des Hochvoltspeichers, dessen Lade- und Entladegrenzen, die Werte am DC-Ladeanschluss und die vom Fahrzeug gemeldeten 12-V-Batteriewerte. Die DC-Leistung wird aus Spannung und Strom des Ladeanschlusses berechnet.
- **Module lesen** ruft bekannte Zellspannungs- und Temperaturabfragen am Batteriesteuergerät ab. Die Spannungsdifferenz in mV bezieht sich auf die empfangenen Zellgruppen. Nummerierung und fehlende Werte bleiben nachvollziehbar. Die Temperaturpaare sind nach den Diagnosedaten sortiert. Ihre Zuordnung zu den Modulnummern ist noch nicht bestätigt.
- **Antrieb & Fahrt** zeigt verfügbare Motor- und Inverterwerte sowie die Geschwindigkeit und den Kilometerstand. Eine Fahrtmessung berechnet Strecke und Bewegungszeit aus empfangenen Geschwindigkeitswerten. Übertragungsunterbrechungen gehen nicht in die Berechnung ein. Die Sitzung endet beim Trennen der Verbindung.

Die neuen Diagnoseadressen und Skalierungen basieren teilweise auf [OBDb Polestar 2](https://github.com/OBDb/Polestar-2), Daten unter [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). Die Informationen wurden für Polarwerte in einen Swift-Decoder mit Plausibilitätsgrenzen übertragen. Das OBDb-Projekt bittet bei Produktveröffentlichungen um Kontakt. Die Paketformate für Zellgruppen und Temperaturpaare stammen aus öffentlichen [DoIP-Messungen von polestar-diag](https://github.com/martti/polestar-diag/blob/main/crates/cma/src/did.rs). Polarwerte fragt diese Kennungen über CAN ab. Die Erreichbarkeit über BLE-Adapter muss am Fahrzeug bestätigt werden.
