import Foundation

// MARK: - Funktionsheizen (Aufheizprotokoll)

/// Eine Stufe des Funktionsheizens: von Tag `dayFrom` bis Tag `dayTo`
/// (einschließlich) wird mit `flowTemp` °C Vorlauf gefahren.
public struct ScreedHeatUpStep: Sendable, Hashable {
    /// Erster Tag der Stufe (1 = erster Aufheiztag).
    public var dayFrom: Int
    /// Letzter Tag der Stufe (einschließlich).
    public var dayTo: Int
    /// Soll-Vorlauftemperatur dieser Stufe in °C.
    public var flowTemp: Double
    /// Klartext für das Protokoll, z. B. „konstant 25 °C“.
    public var label: String

    public init(dayFrom: Int, dayTo: Int, flowTemp: Double, label: String) {
        self.dayFrom = dayFrom
        self.dayTo = dayTo
        self.flowTemp = flowTemp
        self.label = label
    }
}

/// Funktionsheizen nach DIN EN 1264-4: das erste Aufheizen des Estrichs
/// nach der Verlegung, als Nachweis der Funktion der Heizfläche.
///
/// **Ablauf laut Norm:** Beginn frühestens 21 Tage nach Estricheinbau
/// (Zementestrich) bzw. 7 Tage (Anhydrit – Herstellerangabe beachten);
/// dann 3 Tage konstant 25 °C Vorlauf, anschließend mindestens 4 Tage
/// mit der maximalen Auslegungs-Vorlauftemperatur. Das Belegreifheizen
/// (Austrocknen bis zur Belegreife) ist ein EIGENER, längerer Vorgang
/// nach Vorgabe des Estrichlegers – dieses Protokoll deckt nur das
/// Funktionsheizen ab.
public enum ScreedHeatUp {

    /// Vorlauftemperatur der ersten Stufe in °C (Norm: konstant 25 °C).
    public static let startTemp: Double = 25
    /// Länge der ersten Stufe in Tagen.
    public static let startDays = 3
    /// Länge der zweiten Stufe in Tagen (Norm: mindestens 4).
    public static let maxTempDays = 4

    /// Die beiden Stufen des Funktionsheizens für eine Anlage mit der
    /// gegebenen Auslegungs-Vorlauftemperatur.
    ///
    /// Liegt die Auslegung UNTER 25 °C (sehr gut gedämmtes Gebäude), wird
    /// die zweite Stufe trotzdem mit 25 °C gefahren – die Norm verlangt
    /// mindestens die Temperatur der ersten Stufe, sonst wäre die zweite
    /// Stufe kein Aufheizen. Das Label sagt das ausdrücklich.
    public static func steps(designFlowTemp: Double) -> [ScreedHeatUpStep] {
        let maxTemp = max(designFlowTemp, startTemp)
        let secondLabel: String
        if designFlowTemp < startTemp {
            secondLabel = String(format: "maximale Auslegungs-Vorlauftemperatur "
                                 + "(Auslegung %.0f °C liegt unter 25 °C – "
                                 + "es gilt die Mindesttemperatur 25 °C)",
                                 designFlowTemp)
        } else {
            secondLabel = String(format: "maximale Auslegungs-Vorlauftemperatur %.0f °C",
                                 maxTemp)
        }
        return [
            ScreedHeatUpStep(dayFrom: 1, dayTo: startDays,
                             flowTemp: startTemp,
                             label: "konstant 25 °C Vorlauf"),
            ScreedHeatUpStep(dayFrom: startDays + 1,
                             dayTo: startDays + maxTempDays,
                             flowTemp: maxTemp,
                             label: secondLabel)
        ]
    }

    /// Soll-Vorlauftemperatur für einen einzelnen Protokolltag in °C;
    /// nil = Tag liegt außerhalb des Funktionsheizens.
    public static func flowTemp(day: Int, designFlowTemp: Double) -> Double? {
        steps(designFlowTemp: designFlowTemp)
            .first { day >= $0.dayFrom && day <= $0.dayTo }?
            .flowTemp
    }

    /// Letzter Tag des Funktionsheizens (bei Normablauf Tag 7).
    public static var totalDays: Int { startDays + maxTempDays }

    /// Hinweis für nachträglich eingefräste Systeme – dort ist der Estrich
    /// alt und die Norm-Aufheizregel greift nicht eins zu eins.
    public static let hinweisFraesen =
        "Bei in den Bestandsestrich gefrästen Systemen gelten die Aufheizvorgaben "
        + "des Systemherstellers; dieses Protokoll dient als Nachweis gegenüber "
        + "dem Bodenleger."
}
