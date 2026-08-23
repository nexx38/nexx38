import Foundation

/// Heizkörper-Bauart mit typischer Norm-Leistung (75/65/20 °C) je m² Frontfläche.
/// Anhaltswerte aus den gängigen Herstellertabellen – für den Heizkörper-Check
/// und den vereinfachten hydraulischen Abgleich ausreichend, die
/// herstellerspezifische Tabelle bleibt maßgebend.
public enum RadiatorType: String, Codable, CaseIterable, Sendable {
    case typ10, typ11, typ21, typ22, typ33, glieder

    public var label: String {
        switch self {
        case .typ10:   return "Typ 10 (glatt)"
        case .typ11:   return "Typ 11"
        case .typ21:   return "Typ 21"
        case .typ22:   return "Typ 22"
        case .typ33:   return "Typ 33"
        case .glieder: return "Gliederheizkörper"
        }
    }

    /// Norm-Wärmeleistung bei 75/65/20 in W je m² Frontfläche (Breite × Höhe).
    public var normWattPerSqm: Double {
        switch self {
        case .typ10:   return 750
        case .typ11:   return 1050
        case .typ21:   return 1350
        case .typ22:   return 1700
        case .typ33:   return 2350
        case .glieder: return 900
        }
    }
}

/// Ein vorhandener Heizkörper im Raum (Bestandsaufnahme für WP-Tauglichkeit
/// und hydraulischen Abgleich).
public struct Radiator: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var type: RadiatorType
    /// Baubreite in m.
    public var widthM: Double
    /// Bauhöhe in m.
    public var heightM: Double

    public init(id: UUID = UUID(), type: RadiatorType = .typ22,
                widthM: Double, heightM: Double) {
        self.id = id
        self.type = type
        self.widthM = widthM
        self.heightM = heightM
    }

    private enum CodingKeys: String, CodingKey { case id, type, widthM, heightM }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.type = (try? c.decode(RadiatorType.self, forKey: .type)) ?? .typ22
        self.widthM = try c.decode(Double.self, forKey: .widthM)
        self.heightM = try c.decode(Double.self, forKey: .heightM)
    }

    /// Norm-Wärmeleistung bei 75/65/20 in W.
    public var normPower: Double { type.normWattPerSqm * widthM * heightM }

    /// Wärmeleistung bei anderer Vor-/Rücklauftemperatur (Heizkörperexponent
    /// n = 1,3; arithmetische Übertemperatur – für den Praxis-Check genau genug).
    /// Beispiel: 55/45 bei 20 °C Raum = Faktor (30/50)^1,3 ≈ 0,51.
    public func power(flow: Double, ret: Double, roomTemp: Double) -> Double {
        let overTemp = (flow + ret) / 2 - roomTemp
        guard overTemp > 0 else { return 0 }
        return normPower * pow(overTemp / 50.0, 1.3)
    }
}

/// Ergebnis des Heizkörper-Checks eines Raums: reicht der Bestand bei
/// WP-Vorlauftemperatur?
public enum RadiatorVerdict: String, Sendable {
    case ausreichend   // Deckung >= 100 %
    case knapp         // Deckung >= 85 %
    case zuKlein       // Deckung < 85 %

    public var label: String {
        switch self {
        case .ausreichend: return "ausreichend"
        case .knapp:       return "knapp"
        case .zuKlein:     return "zu klein"
        }
    }
}

// MARK: - Heizkörper-Vorschlag

/// Vorschlag für NEUE Heizkörper – das Gegenstück zum Bestands-Check:
/// welcher Typ und welche Baugröße decken die Raumheizlast bei den
/// geplanten Vor-/Rücklauftemperaturen?
public struct RadiatorSuggestion: Sendable {
    public var type: RadiatorType
    /// Baulänge in m (auf 100-mm-Marktraster aufgerundet).
    public var widthM: Double
    public var heightM: Double
    /// Anzahl gleicher Heizkörper – ein großer Raum braucht mehrere,
    /// auch damit die Wärme nicht aus einer einzigen Ecke kommt.
    public var count: Int
    /// Leistung EINES Heizkörpers bei den Auslegungstemperaturen in W.
    public var powerPerRadiatorW: Double
    public var totalPowerW: Double { powerPerRadiatorW * Double(count) }
}

public enum RadiatorSizing {

    /// Kleinste marktübliche Baulänge in m.
    public static let minLengthM: Double = 0.4

    /// Schlankester Typ zuerst: flache Körper tragen weniger auf und sind
    /// günstiger – erst wenn die Baulänge nicht mehr reicht, wird der Typ
    /// tiefer. Typ 10 und Glieder bleiben bewusst draußen (Sonderfälle).
    static let ladder: [RadiatorType] = [.typ11, .typ21, .typ22, .typ33]

    /// Schlägt Typ + Baugröße vor, die `demandW` bei flow/ret/roomTemp
    /// decken. `heightM` = gewünschte Bauhöhe (üblich 0,6 m unterm
    /// Fenster), `maxLengthM` = längster gewünschter Einzelkörper.
    /// nil, wenn keine Last anliegt oder die Temperaturen keinen
    /// Wärmestrom zulassen (Vor-/Rücklauf-Mittel unter Raumtemperatur).
    public static func suggest(demandW: Double,
                               flow: Double, ret: Double, roomTemp: Double,
                               heightM: Double = 0.6,
                               maxLengthM: Double = 2.0) -> RadiatorSuggestion? {
        guard demandW > 0, heightM > 0, maxLengthM >= minLengthM else { return nil }

        // Leistung je Meter Baulänge über den vorhandenen Rechenweg –
        // dieselbe Formel wie der Bestands-Check, damit Vorschlag und
        // Prüfung nie auseinanderlaufen.
        func wattPerMeter(_ type: RadiatorType) -> Double {
            Radiator(type: type, widthM: 1, heightM: heightM)
                .power(flow: flow, ret: ret, roomTemp: roomTemp)
        }
        func gridLength(_ raw: Double) -> Double {
            max(minLengthM, (raw / 0.1).rounded(.up) * 0.1)
        }
        func build(_ type: RadiatorType, length: Double, count: Int) -> RadiatorSuggestion {
            let power = Radiator(type: type, widthM: length, heightM: heightM)
                .power(flow: flow, ret: ret, roomTemp: roomTemp)
            return RadiatorSuggestion(type: type, widthM: length, heightM: heightM,
                                      count: count, powerPerRadiatorW: power)
        }

        guard wattPerMeter(.typ33) > 0 else { return nil }

        for type in ladder {
            let perMeter = wattPerMeter(type)
            guard perMeter > 0 else { continue }
            let length = gridLength(demandW / perMeter)
            if length <= maxLengthM {
                return build(type, length: length, count: 1)
            }
        }

        // Selbst Typ 33 sprengt die Wunschlänge → mehrere gleiche Körper.
        let perMeter = wattPerMeter(.typ33)
        let count = max(2, Int((demandW / (perMeter * maxLengthM)).rounded(.up)))
        let lengthEach = gridLength(demandW / Double(count) / perMeter)
        return build(.typ33, length: lengthEach, count: count)
    }
}

public struct RadiatorCheckResult: Sendable {
    /// Summenleistung aller Heizkörper des Raums bei VL/RL in W.
    public var capacity: Double
    /// Heizlast des Raums in W.
    public var demand: Double
    /// Deckung capacity/demand (1,0 = 100 %).
    public var coverage: Double
    public var verdict: RadiatorVerdict

    public init(capacity: Double, demand: Double) {
        self.capacity = capacity
        self.demand = demand
        self.coverage = demand > 0 ? capacity / demand : 1
        if coverage >= 1.0 { self.verdict = .ausreichend }
        else if coverage >= 0.85 { self.verdict = .knapp }
        else { self.verdict = .zuKlein }
    }
}
