import Foundation

/// Gebäudeweite Anlagen-Einstellungen (Wärmepumpe, Klima, Abgleich).
/// Wird in der App als building.json gespeichert; fehlende Schlüssel fallen
/// auf die Vorgaben zurück (gleiche Robustheit wie HeatingParameters).
public struct BuildingSettings: Codable, Hashable, Sendable {
    /// Personen im Haushalt für den Warmwasser-Zuschlag der WP-Auslegung.
    public var dhwPersons: Int
    /// EVU-Sperrzeit in h/Tag (typisch 2; 0 = keine Sperrzeit).
    public var blockingHours: Double
    /// Geplante Vorlauftemperatur der HEIZKÖRPER in °C.
    public var flowTemp: Double
    /// Geplante Rücklauftemperatur der Heizkörper in °C.
    public var returnTemp: Double
    /// Vorlauftemperatur der FUSSBODENHEIZUNG in °C – liegt in derselben
    /// Anlage typisch 10 K unter dem Heizkörperkreis (autarc zeigt z. B.
    /// 50 °C Heizkörper neben 40 °C Fußboden). Deshalb ein eigenes Paar.
    public var underfloorFlowTemp: Double
    /// Rücklauftemperatur der Fußbodenheizung in °C.
    public var underfloorReturnTemp: Double
    /// Auslegungs-Spreizung für den hydraulischen Abgleich in K.
    public var spreadK: Double
    /// Gleichzeitigkeitsfaktor der Klima-Innengeräte (Multisplit, 0–1).
    public var simultaneity: Double
    /// Zentrale Bauteilwerte des Gebäudes. Einmal gesetzt statt in jedem Raum
    /// einzeln – im Feldtest war das Nachtragen je Raum die lästigste Stelle.
    public var components: BuildingComponents
    /// Gewähltes Thermostatventil (ValveModel.id) für den hydraulischen
    /// Abgleich. Ein Betrieb verbaut im selben Objekt praktisch immer dasselbe
    /// Fabrikat, deshalb gebäudeweit statt je Heizkörper. Leer = generische
    /// Stufen wie bisher.
    public var valveModelID: String?
    /// Eingaben für das VdZ-Formular „Bestätigung des Hydraulischen
    /// Abgleichs (Einzelmaßnahmen BEG)". Das sind Vor-Ort-Feststellungen,
    /// die keine Software errechnen kann – sie müssen aber ins Formular.
    public var vdz: VdZInputs
    /// Eingaben für die überschlägige Pumpenauslegung.
    public var pump: PumpSizingInput
    /// Gas-Alternative: Warmwasser über Speicher (true) oder im
    /// Durchlaufprinzip als Kombitherme (false). Bestimmt, ob die Heizlast
    /// oder die Zapf-Spitzenleistung die Gerätegröße diktiert.
    public var gasWithStorage: Bool
    /// Realer Jahres-Brennstoffverbrauch in kWh für die Verbrauchs-
    /// Gegenprobe der Heizlast. nil/0 = keine Angabe, Prüfung aus.
    public var annualConsumptionKWh: Double?

    public init(dhwPersons: Int = 3, blockingHours: Double = 2,
                flowTemp: Double = 55, returnTemp: Double = 45,
                underfloorFlowTemp: Double = 40, underfloorReturnTemp: Double = 33,
                spreadK: Double = 10, simultaneity: Double = 0.8,
                components: BuildingComponents = BuildingComponents(),
                valveModelID: String? = nil,
                vdz: VdZInputs = VdZInputs(),
                pump: PumpSizingInput = PumpSizingInput(),
                gasWithStorage: Bool = true,
                annualConsumptionKWh: Double? = nil) {
        self.dhwPersons = dhwPersons
        self.blockingHours = blockingHours
        self.flowTemp = flowTemp
        self.returnTemp = returnTemp
        self.underfloorFlowTemp = underfloorFlowTemp
        self.underfloorReturnTemp = underfloorReturnTemp
        self.spreadK = spreadK
        self.simultaneity = simultaneity
        self.components = components
        self.valveModelID = valveModelID
        self.vdz = vdz
        self.pump = pump
        self.gasWithStorage = gasWithStorage
        self.annualConsumptionKWh = annualConsumptionKWh
    }

    private enum CodingKeys: String, CodingKey {
        case dhwPersons, blockingHours, flowTemp, returnTemp
        case underfloorFlowTemp, underfloorReturnTemp
        case spreadK, simultaneity, components, valveModelID, vdz, pump
        case gasWithStorage, annualConsumptionKWh
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.dhwPersons    = (try? c.decode(Int.self, forKey: .dhwPersons)) ?? 3
        self.blockingHours = (try? c.decode(Double.self, forKey: .blockingHours)) ?? 2
        self.flowTemp      = (try? c.decode(Double.self, forKey: .flowTemp)) ?? 55
        self.returnTemp    = (try? c.decode(Double.self, forKey: .returnTemp)) ?? 45
        self.underfloorFlowTemp   = (try? c.decode(Double.self, forKey: .underfloorFlowTemp)) ?? 40
        self.underfloorReturnTemp = (try? c.decode(Double.self, forKey: .underfloorReturnTemp)) ?? 33
        self.spreadK       = (try? c.decode(Double.self, forKey: .spreadK)) ?? 10
        self.simultaneity  = (try? c.decode(Double.self, forKey: .simultaneity)) ?? 0.8
        self.components    = (try? c.decode(BuildingComponents.self, forKey: .components)) ?? BuildingComponents()
        self.valveModelID  = try? c.decode(String.self, forKey: .valveModelID)
        self.gasWithStorage = (try? c.decode(Bool.self, forKey: .gasWithStorage)) ?? true
        self.annualConsumptionKWh = try? c.decode(Double.self, forKey: .annualConsumptionKWh)
        self.vdz           = (try? c.decode(VdZInputs.self, forKey: .vdz)) ?? VdZInputs()
        self.pump          = (try? c.decode(PumpSizingInput.self, forKey: .pump)) ?? PumpSizingInput()
    }
}

/// Zentrale U-/g-Werte des Gebäudes („Bauteilbibliothek"): einmal fürs
/// ganze Objekt festlegen und per Knopfdruck auf alle Räume übertragen.
/// Die Baujahr-Klasse (`BuildingEra`) füllt sie vor; einzelne Räume dürfen
/// danach weiterhin abweichen (Anbau, neue Fenster in einem Zimmer).
public struct BuildingComponents: Codable, Hashable, Sendable {
    public var wallU: Double
    public var windowU: Double
    public var windowG: Double
    public var doorU: Double
    public var roofU: Double
    public var floorU: Double
    /// Baujahr-Klasse, aus der die Werte stammen (nur Dokumentation).
    public var era: String?

    public init(wallU: Double = 0.28, windowU: Double = 1.1, windowG: Double = 0.6,
                doorU: Double = 1.8, roofU: Double = 0.2, floorU: Double = 0.3,
                era: String? = nil) {
        self.wallU = wallU
        self.windowU = windowU
        self.windowG = windowG
        self.doorU = doorU
        self.roofU = roofU
        self.floorU = floorU
        self.era = era
    }

    private enum CodingKeys: String, CodingKey {
        case wallU, windowU, windowG, doorU, roofU, floorU, era
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.wallU   = (try? c.decode(Double.self, forKey: .wallU)) ?? 0.28
        self.windowU = (try? c.decode(Double.self, forKey: .windowU)) ?? 1.1
        self.windowG = (try? c.decode(Double.self, forKey: .windowG)) ?? 0.6
        self.doorU   = (try? c.decode(Double.self, forKey: .doorU)) ?? 1.8
        self.roofU   = (try? c.decode(Double.self, forKey: .roofU)) ?? 0.2
        self.floorU  = (try? c.decode(Double.self, forKey: .floorU)) ?? 0.3
        self.era     = try? c.decode(String.self, forKey: .era)
    }

    /// Übernimmt die Werte einer Baujahr-Klasse.
    public static func fromEra(_ era: BuildingEra) -> BuildingComponents {
        BuildingComponents(wallU: era.wallU, windowU: era.windowU, windowG: era.windowG,
                           doorU: era.doorU, roofU: era.roofU, floorU: era.floorU,
                           era: era.rawValue)
    }

    /// Schreibt die zentralen Werte in einen Raum. Decke und Boden werden nur
    /// angefasst, wenn sie dort überhaupt angesetzt sind – ob ein Raum eine
    /// Außendecke hat, weiß nur der Nutzer, nicht die Bauteilbibliothek.
    public func applied(to room: Room) -> Room {
        var r = room
        r.walls = r.walls.map { wall in
            var w = wall
            w.uValue = wallU
            return w
        }
        r.windows = r.windows.map { window in
            var w = window
            w.uValue = windowU
            w.gValue = windowG
            return w
        }
        r.doors = r.doors.map { door in
            var d = door
            d.uValue = door.isGlazed ? windowU : doorU
            if door.isGlazed { d.gValue = windowG }
            return d
        }
        if var heating = r.heating {
            if heating.ceilingUValue != nil { heating.ceilingUValue = roofU }
            if heating.floorUValue != nil { heating.floorUValue = floorU }
            r.heating = heating
        }
        if let era { r.constructionEra = era }
        return r
    }
}

// MARK: - Wärmepumpen-Auslegung

/// Ergebnis der überschlägigen WP-Auslegung (angelehnt an VDI 4645:
/// Gebäude-Heizlast + Warmwasser-Zuschlag, hochgerechnet um die EVU-Sperrzeit).
public struct HeatPumpRecommendation: Sendable {
    public var heatingLoadW: Double
    public var dhwW: Double
    public var blockingFactor: Double
    /// Erforderliche Heizleistung in kW (inkl. Zuschläge).
    public var requiredKW: Double
    /// Nächste übliche Gerätegröße in kW.
    public var suggestedKW: Double
}

public enum HeatPumpSizing {

    /// Übliche Nenn-Heizleistungen von Wärmepumpen in kW.
    public static let standardSizesKW: [Double] = [4, 6, 8, 10, 12, 14, 16, 20, 25, 30]

    /// Warmwasser-Zuschlag je Person in W (VDI-4645-Anhaltswert 0,2–0,3 kW).
    public static let dhwWattPerPerson: Double = 250

    public static func recommend(heatingLoadW: Double,
                                 dhwPersons: Int,
                                 blockingHours: Double) -> HeatPumpRecommendation {
        let dhw = Double(max(0, dhwPersons)) * dhwWattPerPerson
        let hours = min(max(blockingHours, 0), 8)
        let factor = 24.0 / (24.0 - hours)
        let requiredKW = (heatingLoadW + dhw) * factor / 1000.0
        let suggested = standardSizesKW.first { $0 >= requiredKW }
            ?? (requiredKW / 5).rounded(.up) * 5
        return HeatPumpRecommendation(heatingLoadW: heatingLoadW, dhwW: dhw,
                                      blockingFactor: factor,
                                      requiredKW: requiredKW, suggestedKW: suggested)
    }
}

// MARK: - Gas-Brennwert-Auslegung

/// Empfehlung für ein Gas-Brennwertgerät als Alternative zur Wärmepumpe.
public struct GasBoilerRecommendation: Sendable {
    /// Gebäudeheizlast [W].
    public var heatingLoadW: Double
    /// Erforderliche Nennleistung [kW] in der gewählten Betriebsart.
    /// ⚠️ Bei Kombithermen ist das die ZAPFLEISTUNG (Warmwasser), bei
    /// Speicherbetrieb die HEIZLEISTUNG – Kombigeräte tragen beide Angaben
    /// getrennt (z. B. „VCW 20/26" = 20 kW Heizen / 26 kW Warmwasser).
    public var requiredKW: Double
    /// Nächste marktübliche Gerätegröße [kW] („ab"-Wert, gleiche Lesart).
    public var suggestedKW: Double
    /// true = die Warmwasser-Zapfleistung bestimmt die Größe, nicht die
    /// Heizlast (der Normalfall bei Kombithermen im Bestand).
    public var dhwGoverns: Bool
    /// Empfohlenes Speichervolumen [l] bei Speicherbetrieb, sonst nil.
    public var storageLiters: Double?

    /// Bis zu welcher Leistung [kW] das Gerät heruntermodulieren können
    /// sollte, damit es in der Übergangszeit nicht taktet: Faustregel
    /// Mindestleistung ≤ ~30 % der Norm-Heizlast (die meisten Heizstunden
    /// liegen bei 20–50 % Teillast). Aktuelle Geräte mit Modulation 1:8
    /// bis 1:13 schaffen das; ältere 1:4-Baureihen oft nicht.
    public var modulationFloorKW: Double { max(heatingLoadW, 0) * 0.3 / 1000.0 }
}

/// Gas wird ANDERS ausgelegt als eine Wärmepumpe: kein Sperrzeit-Faktor,
/// und bei einer Kombitherme diktiert nicht die Heizlast die Gerätegröße,
/// sondern die Kurzzeitleistung fürs Duschen im Durchlaufprinzip.
/// Brennwertgeräte modulieren weit herunter, deshalb ist die dadurch
/// „zu große" Nennleistung fürs Heizen unkritisch.
public enum GasBoilerSizing {

    /// Marktübliche Nennleistungen wandhängender Brennwertgeräte in kW.
    /// Die kleinen Stufen sind wichtig: reale Reihen beginnen bei 11 kW
    /// (Vitodens 200-W: 11/19/25/32) bzw. 14 kW (Logamax GB182i:
    /// 14/20/24/35) – ein saniertes EFH mit 6–9 kW Heizlast bekommt sonst
    /// pauschal ein unnötig großes Gerät.
    public static let standardSizesKW: [Double] = [11, 14, 20, 25, 30, 35]

    /// Zapf-Spitzenleistung einer Kombitherme in kW: ~24 kW liefern gut
    /// 11 l/min mit 30 K Aufheizung – eine komfortable Dusche, aber nur
    /// EINE Zapfstelle gleichzeitig. Ab zwei Bädern gehört ein Speicher hin.
    public static let dhwCombiKW: Double = 24

    /// Speicher-Anhaltswert je Person in l (EFH-üblich 30–50 l/Person).
    public static let storageLitersPerPerson: Double = 40
    /// Kleinstes sinnvolles indirekt beheiztes Speichervolumen in l.
    public static let minStorageLiters: Double = 120

    public static func recommend(heatingLoadW: Double,
                                 dhwPersons: Int,
                                 withStorage: Bool) -> GasBoilerRecommendation {
        let loadKW = max(heatingLoadW, 0) / 1000.0
        let requiredKW: Double
        let dhwGoverns: Bool
        let storage: Double?
        if withStorage {
            // Speicherladung läuft mit Vorrangschaltung – das Gerät muss nur
            // die Heizlast dauerhaft können, der Speicher puffert die Zapfung.
            requiredKW = loadKW
            dhwGoverns = false
            storage = max(minStorageLiters,
                          Double(max(0, dhwPersons)) * storageLitersPerPerson)
        } else {
            requiredKW = max(loadKW, dhwCombiKW)
            dhwGoverns = dhwCombiKW > loadKW
            storage = nil
        }
        let suggested = standardSizesKW.first { $0 >= requiredKW }
            ?? (requiredKW / 5).rounded(.up) * 5
        return GasBoilerRecommendation(heatingLoadW: heatingLoadW,
                                       requiredKW: requiredKW,
                                       suggestedKW: suggested,
                                       dhwGoverns: dhwGoverns,
                                       storageLiters: storage)
    }
}

// MARK: - Multisplit-Klima-Auslegung

/// Auslegung einer Multisplit-Anlage: je Raum ein Innengerät (Klasse nach
/// Kühllast), Außengerät über die Summe mit Gleichzeitigkeitsfaktor
/// (nicht alle Räume brauchen gleichzeitig volle Leistung).
public struct MultiSplitPlan: Sendable {
    public struct IndoorUnit: Sendable {
        public var roomName: String
        public var coolingLoadW: Double
        public var unitKW: Double
    }
    public var indoorUnits: [IndoorUnit]
    public var simultaneity: Double
    /// Summe der Innengeräte-Nennleistungen in kW.
    public var indoorTotalKW: Double { indoorUnits.reduce(0) { $0 + $1.unitKW } }
    /// Erforderliche Außengeräteleistung in kW (Summe × Gleichzeitigkeit).
    public var outdoorRequiredKW: Double {
        (indoorTotalKW * simultaneity * 10).rounded() / 10
    }
}

public enum MultiSplitSizing {

    /// Kleinste Innengeräte-Klasse, deren Nennleistung die Kühllast deckt
    /// (gleiche Klassen wie die Einzelgerät-Empfehlung).
    public static func indoorClassKW(forLoadW load: Double) -> Double {
        let loadKW = load / 1000.0
        if let fit = CoolingLoadCalculator.deviceClassesKW.sorted().first(where: { $0 >= loadKW }) {
            return fit
        }
        let largest = CoolingLoadCalculator.deviceClassesKW.max() ?? 7.0
        return (loadKW / largest).rounded(.up) * largest
    }

    public static func plan(rooms: [(name: String, coolingLoadW: Double)],
                            simultaneity: Double) -> MultiSplitPlan {
        let units = rooms.map { room in
            MultiSplitPlan.IndoorUnit(roomName: room.name,
                                      coolingLoadW: room.coolingLoadW,
                                      unitKW: indoorClassKW(forLoadW: room.coolingLoadW))
        }
        let s = min(max(simultaneity, 0.5), 1.0)
        return MultiSplitPlan(indoorUnits: units, simultaneity: s)
    }
}

// MARK: - Hydraulischer Abgleich (Verfahren B, vereinfacht)

/// Voreinstellwert eines Heizkörper-Thermostatventils.
public struct ValvePreset: Sendable {
    /// Auslegungs-Volumenstrom in kg/h.
    public var flowKgPerH: Double
    /// Erforderlicher kv-Wert in m³/h.
    public var kvNeeded: Double
    /// Empfohlene Voreinstellstufe (1–8); nil = über Stufe 8 (Ventil prüfen).
    public var preset: Int?

    public var presetLabel: String {
        preset.map { "Stufe \($0)" } ?? "> Stufe 8"
    }
}

public enum HydraulicBalancing {

    /// Generische kv-Werte der Voreinstellstufen 1–8 (angelehnt an übliche
    /// Thermostatventile). Herstellertabelle bleibt maßgebend – die Stufen
    /// hier sind der Startwert für die Einstellung vor Ort.
    public static let presetKv: [(stage: Int, kv: Double)] = [
        (1, 0.09), (2, 0.16), (3, 0.29), (4, 0.50),
        (5, 0.72), (6, 0.95), (7, 1.15), (8, 1.40)
    ]

    /// Angenommener Differenzdruck am Ventil in mbar (Verfahren B).
    public static let valveDpMbar: Double = 100

    /// Volumenstrom und Voreinstellstufe für einen Heizkörper.
    /// - Parameter loadW: anteilige Heizlast des Heizkörpers in W.
    /// - Parameter spreadK: Auslegungs-Spreizung in K.
    public static func preset(loadW: Double, spreadK: Double) -> ValvePreset {
        let spread = max(spreadK, 3)
        // m = Q · 0,86 / ΔT  [kg/h] – negative Lasten abfangen, damit alle
        // drei Rechenwege (hier, ValveDatabase, PumpSizing) identisch klemmen.
        let flow = max(loadW, 0) * 0.86 / spread
        // kv = V [m³/h] / sqrt(Δp [bar])
        let kv = (flow / 1000.0) / sqrt(valveDpMbar / 1000.0)
        let stage = presetKv.first { $0.kv >= kv }?.stage
        return ValvePreset(flowKgPerH: flow, kvNeeded: kv, preset: stage)
    }
}
