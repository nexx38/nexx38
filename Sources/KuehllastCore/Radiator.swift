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
    /// Einbauort als Klartext („unter Fenster Süd 4,47 m"), für den
    /// Monteur-Zettel. nil = nicht angegeben.
    public var location: String?

    public init(id: UUID = UUID(), type: RadiatorType = .typ22,
                widthM: Double, heightM: Double, location: String? = nil) {
        self.id = id
        self.type = type
        self.widthM = widthM
        self.heightM = heightM
        self.location = location
    }

    private enum CodingKeys: String, CodingKey { case id, type, widthM, heightM, location }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        self.type = (try? c.decode(RadiatorType.self, forKey: .type)) ?? .typ22
        self.widthM = try c.decode(Double.self, forKey: .widthM)
        self.heightM = try c.decode(Double.self, forKey: .heightM)
        self.location = try? c.decode(String.self, forKey: .location)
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

// MARK: - Heizkörper-Platzierung

/// Ein Platzvorschlag: Heizkörper unter einem bestimmten Fenster – oder an
/// der Außenwand, wenn kein Fenster Platz bietet (bodentiefe Verglasung).
public struct RadiatorPlacement: Sendable, Identifiable {
    public var id: String
    /// Klartext-Ort für Monteur und Bericht, z. B. „unter Fenster Süd 1,50 m".
    public var location: String
    public var type: RadiatorType
    public var widthM: Double
    public var heightM: Double
    /// Leistung dieses Körpers bei den Auslegungstemperaturen in W.
    public var powerW: Double
    /// Anteil der Raumheizlast, den dieser Platz tragen soll, in W.
    public var targetW: Double
    /// Hinweis, z. B. „reicht unter dem Fenster nicht – Rest an Außenwand".
    public var note: String?

    /// Fertiger Heizkörper für die Raumliste.
    public var radiator: Radiator {
        Radiator(type: type, widthM: widthM, heightM: heightM, location: location)
    }
}

public struct RadiatorPlacementPlan: Sendable {
    public var items: [RadiatorPlacement]
    public var demandW: Double
    /// Fenster ohne Platz darunter (bodentief) – zur Erklärung im UI.
    public var floorToCeilingWindows: Int
    public var totalPowerW: Double { items.reduce(0) { $0 + $1.powerW } }
    public var coverage: Double { demandW > 0 ? totalPowerW / demandW : 1 }
}

/// Platziert Heizkörper nach der Monteur-Regel: unter jedes Fenster einen,
/// Länge höchstens Fensterbreite, Höhe passend unter die Fensterbank
/// (Brüstungshöhe kennt der Scan). Bodentiefe Elemente scheiden aus; was
/// unter den Fenstern nicht unterkommt, wird als Zusatzkörper an der
/// Außenwand ausgewiesen. Die Heizlast wird nach Fensterfläche verteilt –
/// das größte Fenster hat den stärksten Kaltluftabfall.
public enum RadiatorPlacementPlanner {

    /// Marktübliche Bauhöhen in m.
    public static let standardHeights: [Double] = [0.3, 0.4, 0.5, 0.6, 0.75, 0.9]
    /// Luft unten (~10 cm) plus Luft zur Fensterbank (~5 cm).
    public static let clearanceM: Double = 0.15
    /// Brüstungshöhe, wenn der Scan keine liefert (manuell angelegt).
    public static let defaultSillM: Double = 0.85

    public static func plan(room: Room, demandW: Double,
                            flow: Double, ret: Double, roomTemp: Double) -> RadiatorPlacementPlan? {
        guard demandW > 0 else { return nil }

        func perMeter(_ type: RadiatorType, height: Double) -> Double {
            Radiator(type: type, widthM: 1, heightM: height)
                .power(flow: flow, ret: ret, roomTemp: roomTemp)
        }
        func grid(_ raw: Double) -> Double {
            max(RadiatorSizing.minLengthM, (raw / 0.1).rounded(.up) * 0.1)
        }
        func power(_ type: RadiatorType, _ w: Double, _ h: Double) -> Double {
            Radiator(type: type, widthM: w, heightM: h).power(flow: flow, ret: ret, roomTemp: roomTemp)
        }
        guard perMeter(.typ33, height: 0.6) > 0 else { return nil }

        // Kandidaten: Fenster mit Platz darunter.
        struct Candidate { let index: Int; let window: Window; let height: Double; let maxLength: Double }
        var candidates: [Candidate] = []
        var floorToCeiling = 0
        for (index, window) in room.windows.enumerated() {
            let sill = window.sillHeight ?? defaultSillM
            let usable = sill - clearanceM
            guard let height = standardHeights.last(where: { $0 <= usable }) else {
                floorToCeiling += 1
                continue
            }
            let maxLength = max(RadiatorSizing.minLengthM, (window.width * 10).rounded(.down) / 10)
            candidates.append(Candidate(index: index, window: window, height: height, maxLength: maxLength))
        }

        var items: [RadiatorPlacement] = []
        var leftover = 0.0

        if candidates.isEmpty {
            leftover = demandW
        } else {
            let totalArea = candidates.reduce(0.0) { $0 + $1.window.area }
            for c in candidates {
                let share = totalArea > 0 ? c.window.area / totalArea : 1.0 / Double(candidates.count)
                let target = demandW * share
                let location = String(format: "unter Fenster %@ %.2f m", c.window.orientation.label, c.window.width)
                var placed: RadiatorPlacement?
                for type in RadiatorSizing.ladder {
                    let pm = perMeter(type, height: c.height)
                    guard pm > 0 else { continue }
                    let length = grid(target / pm)
                    if length <= c.maxLength {
                        placed = RadiatorPlacement(id: "window-\(c.index)", location: location,
                                                   type: type, widthM: length, heightM: c.height,
                                                   powerW: power(type, length, c.height),
                                                   targetW: target, note: nil)
                        break
                    }
                }
                if let placed {
                    items.append(placed)
                } else {
                    // Selbst Typ 33 in voller Fensterbreite reicht nicht – so viel
                    // wie möglich unters Fenster, Rest wird Zusatzkörper.
                    let p = power(.typ33, c.maxLength, c.height)
                    items.append(RadiatorPlacement(
                        id: "window-\(c.index)", location: location,
                        type: .typ33, widthM: c.maxLength, heightM: c.height,
                        powerW: p, targetW: target,
                        note: String(format: "deckt nur %.0f %% des Anteils – Rest als Zusatzkörper", p / target * 100)))
                    leftover += max(0, target - p)
                }
            }
        }

        // Rest (oder alles, wenn kein Fenster Platz bot) an die Außenwand.
        if leftover > max(50, demandW * 0.05),
           let extra = RadiatorSizing.suggest(demandW: leftover, flow: flow, ret: ret, roomTemp: roomTemp) {
            let where_ = floorToCeiling > 0 && candidates.isEmpty
                ? "an der Außenwand neben der bodentiefen Verglasung"
                : "zusätzlich an der Außenwand"
            for n in 0..<extra.count {
                items.append(RadiatorPlacement(
                    id: "wall-\(n)", location: where_,
                    type: extra.type, widthM: extra.widthM, heightM: extra.heightM,
                    powerW: extra.powerPerRadiatorW,
                    targetW: leftover / Double(extra.count),
                    note: candidates.isEmpty && floorToCeiling > 0
                        ? "Bodentiefe Fenster lassen keinen Platz darunter" : nil))
            }
        }

        return RadiatorPlacementPlan(items: items, demandW: demandW,
                                     floorToCeilingWindows: floorToCeiling)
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
