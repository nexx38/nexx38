import Foundation

// MARK: - Verteiler-Belegungsplan

/// Eine Zeile des Verteiler-Belegungsplans: ein Abgang am FBH-Verteiler
/// mit Raum, Kreis und den Einstellwerten für die Inbetriebnahme.
///
/// Der Plan ist das Papier, das laminiert in den Verteilerkasten kommt –
/// deshalb stehen hier genau die Zahlen drin, die der Monteur am Verteiler
/// braucht (Topmeter-Einstellwert in l/min, Rohrlänge, Vorlauf), und nichts,
/// was er dort nicht braucht.
public struct ManifoldPlanItem: Sendable, Identifiable {
    /// Fortlaufende Abgangs-Nummer am Verteiler (1, 2, 3, …).
    public var abgang: Int
    public var roomName: String
    /// Bezeichnung des Kreises, z. B. „HK 1“.
    public var loopName: String
    /// Belegte (aktive) Heizfläche in m².
    public var areaSqm: Double
    /// Verlegeabstand als Anzeigetext, z. B. „VA 15 cm“.
    public var spacingLabel: String
    /// Verlegte Rohrlänge inkl. Anbindeleitung in m.
    public var pipeLengthM: Double
    /// Einstellwert für den Durchflussmesser (Topmeter) in l/min.
    public var flowLPerMin: Double
    /// Vorlauftemperatur dieses Kreises in °C (Gebäudewert oder Override).
    public var flowTemp: Double
    /// Klartext-Warnung zur Kreislänge; nil = Kreis in Ordnung.
    public var lengthWarning: String?

    public var id: Int { abgang }

    public init(abgang: Int, roomName: String, loopName: String,
                areaSqm: Double, spacingLabel: String, pipeLengthM: Double,
                flowLPerMin: Double, flowTemp: Double,
                lengthWarning: String? = nil) {
        self.abgang = abgang
        self.roomName = roomName
        self.loopName = loopName
        self.areaSqm = areaSqm
        self.spacingLabel = spacingLabel
        self.pipeLengthM = pipeLengthM
        self.flowLPerMin = flowLPerMin
        self.flowTemp = flowTemp
        self.lengthWarning = lengthWarning
    }
}

/// Baut den Verteiler-Belegungsplan aus den Räumen eines Projekts.
///
/// Die Zahlen je Kreis kommen aus dem VORHANDENEN Rechenweg
/// (`UnderfloorHeating.check` → `UnderfloorLoopResult`), mit exakt denselben
/// Parametern wie in BuildingView/VdZReport: Vorlauf =
/// `settings.underfloorFlowTemp`, Spreizung = `settings.spreadK`,
/// Raumtemperatur = `heating?.indoorTemperature ?? 20`. Hier wird bewusst
/// NICHTS neu gerechnet – sonst zeigt der laminierte Zettel im
/// Verteilerkasten andere Werte als die App.
public enum ManifoldPlanBuilder {

    /// - Parameter rooms: alle Räume des Projekts (Räume ohne Heizkreise
    ///   werden übersprungen).
    /// - Parameter settings: Anlagen-Einstellungen (FBH-Vorlauf, Spreizung).
    /// - Parameter demandPerRoom: Heizlast je Raum in W (Room.id → W) – der
    ///   gleiche Wert, den auch die Deckungsprüfung bekommt. Fehlt ein Raum
    ///   im Wörterbuch, wird mit 0 W geprüft; die Kreiswerte (Durchfluss,
    ///   Rohrlänge) hängen davon nicht ab.
    public static func build(rooms: [Room],
                             settings: BuildingSettings,
                             demandPerRoom: [UUID: Double]) -> [ManifoldPlanItem] {
        // Sortierung wie in der Raumliste: erst Geschoss (Keller vor EG vor
        // OG; ohne Angabe wie EG behandelt), dann Raumname.
        let sorted = rooms.sorted { a, b in
            let sa = a.storey ?? 0
            let sb = b.storey ?? 0
            if sa != sb { return sa < sb }
            return a.name < b.name
        }

        var items: [ManifoldPlanItem] = []
        var abgang = 1

        for room in sorted {
            let loops = room.underfloorLoops ?? []
            guard !loops.isEmpty else { continue }

            let check = UnderfloorHeating.check(
                loops: loops,
                demandW: demandPerRoom[room.id] ?? 0,
                roomTemp: room.heating?.indoorTemperature ?? 20,
                flowTemp: settings.underfloorFlowTemp,
                spreadK: settings.spreadK)

            // check.loops entsteht per map über loops – gleiche Reihenfolge,
            // deshalb darf hier stellengenau gepaart werden.
            for (loop, result) in zip(loops, check.loops) {
                items.append(ManifoldPlanItem(abgang: abgang,
                                              roomName: room.name,
                                              loopName: result.name,
                                              areaSqm: result.areaSqm,
                                              spacingLabel: loop.spacing.label,
                                              pipeLengthM: result.pipeLengthM,
                                              flowLPerMin: result.flowLPerMin,
                                              flowTemp: result.flowTemp,
                                              lengthWarning: result.warning))
                abgang += 1
            }
        }
        return items
    }
}
