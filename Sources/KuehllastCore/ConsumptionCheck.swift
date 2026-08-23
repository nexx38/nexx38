import Foundation

/// Verbrauchs-Gegenprobe: prüft die BERECHNETE Gebäudeheizlast gegen den
/// REALEN Jahresverbrauch – der anerkannte Plausibilitätsweg (VDI 4645):
///
///     Ist-Heizlast ≈ (Jahresverbrauch − Warmwasseranteil) × Kesselwirkungsgrad
///                    ÷ Vollbenutzungsstunden
///
/// Weicht die Norm-Rechnung stark davon ab, steckt fast immer ein
/// Eingabefehler dahinter (falsche U-Werte, Wände doppelt, Baujahr nicht
/// gesetzt …) – genau die Fehlerklasse, die im Feldtest zweimal auftrat.
public struct ConsumptionCheckResult: Sendable {
    /// Eingegebener Jahresverbrauch in kWh (Brennstoff, Endenergie).
    public var annualKWh: Double
    /// Abgezogener Warmwasseranteil in kWh.
    public var dhwKWh: Double
    /// Angesetzter Kesselwirkungsgrad (0–1).
    public var efficiency: Double
    /// Angesetzte Vollbenutzungsstunden in h/a.
    public var fullLoadHours: Double
    /// Aus dem Verbrauch abgeleitete Ist-Heizlast in W.
    public var impliedLoadW: Double
    /// Berechnete Norm-Heizlast des Gebäudes in W.
    public var computedLoadW: Double
    /// berechnete ÷ verbrauchsbasierte Last (1,0 = deckungsgleich).
    public var ratio: Double

    public enum Verdict: String, Sendable {
        case plausibel
        case rechnungZuHoch     // Norm-Rechnung weit ÜBER dem Verbrauch
        case rechnungZuNiedrig  // Norm-Rechnung weit UNTER dem Verbrauch
    }

    public var verdict: Verdict {
        if ratio > ConsumptionCheck.upperBound { return .rechnungZuHoch }
        if ratio < ConsumptionCheck.lowerBound { return .rechnungZuNiedrig }
        return .plausibel
    }

    /// Fertiger deutscher Hinweistext für App und Bericht.
    public var advice: String? {
        switch verdict {
        case .plausibel:
            return nil
        case .rechnungZuHoch:
            return "Die berechnete Heizlast liegt weit über dem realen Verbrauch. Typische Ursachen: "
                 + "Baujahr-/U-Werte zu schlecht angesetzt, Innenwände als Außenwand, Raumhöhen doppelt. "
                 + "Vor der Gerätebestellung klären – sonst wird die Anlage zu groß."
        case .rechnungZuNiedrig:
            return "Die berechnete Heizlast liegt weit unter dem realen Verbrauch. Typische Ursachen: "
                 + "Räume fehlen noch, U-Werte zu gut angesetzt, oder das Haus wurde bisher nur teilbeheizt "
                 + "bzw. der alte Kessel lief sehr ineffizient."
        }
    }
}

public enum ConsumptionCheck {

    /// Übliche Vollbenutzungsstunden eines Wohngebäudes in Deutschland.
    public static let defaultFullLoadHours: Double = 1900
    /// Wirkungsgrad eines älteren Kessels (Endenergie → Nutzwärme).
    public static let defaultEfficiency: Double = 0.85
    /// Warmwasser-Anhaltswert je Person und Jahr in kWh.
    public static let dhwKWhPerPerson: Double = 800
    /// Umrechnung: 1 m³ Erdgas ≈ 10 kWh (Brennwertbereich 9,8–11,4).
    public static let kwhPerCubicMeterGas: Double = 10
    /// Toleranzband: außerhalb 0,7…1,3 gilt die Rechnung als auffällig.
    public static let lowerBound: Double = 0.7
    public static let upperBound: Double = 1.3

    /// nil, wenn die Eingaben keine Aussage hergeben (kein Verbrauch, kein
    /// Rechenwert, oder Warmwasser frisst den ganzen Verbrauch auf).
    public static func check(annualKWh: Double,
                             dhwPersons: Int,
                             computedLoadW: Double,
                             fullLoadHours: Double = defaultFullLoadHours,
                             efficiency: Double = defaultEfficiency) -> ConsumptionCheckResult? {
        guard annualKWh > 0, computedLoadW > 0, fullLoadHours > 0,
              efficiency > 0, efficiency <= 1 else { return nil }
        let dhw = Double(max(0, dhwPersons)) * dhwKWhPerPerson
        let heatingKWh = annualKWh - dhw
        guard heatingKWh > 0 else { return nil }
        let implied = heatingKWh * efficiency / fullLoadHours * 1000.0
        return ConsumptionCheckResult(annualKWh: annualKWh,
                                      dhwKWh: dhw,
                                      efficiency: efficiency,
                                      fullLoadHours: fullLoadHours,
                                      impliedLoadW: implied,
                                      computedLoadW: computedLoadW,
                                      ratio: computedLoadW / implied)
    }
}
