import Foundation
import UIKit
import KuehllastCore

/// Erzeugt den Verteiler-Belegungsplan als A4-PDF: je Abgang am
/// FBH-Verteiler eine Zeile mit Raum, Kreis, Fläche, Verlegeabstand,
/// Rohrlänge, Topmeter-Einstellwert und Vorlauftemperatur.
///
/// Das ist der Zettel, der laminiert in den Verteilerkasten kommt – bei
/// jeder Wartung und jedem Nachjustieren die erste Anlaufstelle. Die
/// Zahlen kommen aus `ManifoldPlanBuilder` und damit aus GENAU demselben
/// Rechenweg wie die Deckungsprüfung in der App (kein zweiter Rechenpfad,
/// der auseinanderlaufen könnte).
enum ManifoldPlanPDF {

    private static let pageWidth: CGFloat = 595
    private static let pageHeight: CGFloat = 842
    private static let margin: CGFloat = 42

    static func generate(rooms: [Room],
                         settings: BuildingSettings,
                         project: Project?) -> URL {
        // Heizlast je Raum auf demselben Weg wie im VdZ-Bericht ermitteln –
        // die Kreiswerte selbst hängen davon nicht ab, aber die Prüfung
        // bleibt so deckungsgleich mit der App.
        let calculator = HeatingLoadCalculator()
        var demandPerRoom: [UUID: Double] = [:]
        for room in rooms {
            demandPerRoom[room.id] = calculator.calculate(room).total
        }
        let items = ManifoldPlanBuilder.build(rooms: rooms,
                                              settings: settings,
                                              demandPerRoom: demandPerRoom)

        let bounds = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        let accent = UIColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)

        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Verteiler-Belegungsplan.pdf")

        try? renderer.writePDF(to: url) { ctx in
            ctx.beginPage()
            var y: CGFloat = margin

            y = draw("Verteiler-Belegungsplan",
                     at: CGPoint(x: margin, y: y),
                     font: .systemFont(ofSize: 20, weight: .semibold), color: accent)
            y = drawWrapped("Fußbodenheizung – Belegung des Heizkreisverteilers mit "
                            + "Einstellwerten für die Inbetriebnahme und den "
                            + "hydraulischen Abgleich.",
                            at: CGPoint(x: margin, y: y + 2), width: contentWidth,
                            font: .systemFont(ofSize: 9), color: .darkGray)
            y += 8

            if let project {
                y = row("Objekt", [project.name, project.customerName, project.address]
                            .filter { !$0.isEmpty }.joined(separator: " · "), y: y)
            }
            y = row("Erstellt am", dateString(), y: y)
            y = row("Auslegung Fußbodenheizung",
                    String(format: "%.0f / %.0f °C · Spreizung %.0f K",
                           settings.underfloorFlowTemp,
                           settings.underfloorReturnTemp,
                           settings.spreadK), y: y)
            y = row("Anzahl Abgänge", "\(items.count)", y: y)
            y += 10

            // ---- Belegungstabelle ----
            let header = ["Abgang", "Raum", "Kreis", "Fläche m²", "VA",
                          "Rohrlänge m", "Einstellwert l/min", "Vorlauf °C"]
            y = tableRow(header, y: y, bold: true)

            if items.isEmpty {
                y = drawWrapped("Keine Fußbodenheizkreise erfasst – Heizkreise "
                                + "im jeweiligen Raum anlegen, dann füllt sich "
                                + "dieser Plan von selbst.",
                                at: CGPoint(x: margin, y: y + 4), width: contentWidth,
                                font: .systemFont(ofSize: 10), color: .darkGray)
            }

            for item in items {
                if y > pageHeight - 110 {
                    ctx.beginPage(); y = margin
                    y = tableRow(header, y: y, bold: true)
                }
                let lengthText = String(format: "%.1f", item.pipeLengthM)
                    + (item.lengthWarning != nil ? " (!)" : "")
                y = tableRow(["\(item.abgang)",
                              item.roomName,
                              item.loopName,
                              String(format: "%.1f", item.areaSqm),
                              item.spacingLabel,
                              lengthText,
                              String(format: "%.1f", item.flowLPerMin),
                              String(format: "%.0f", item.flowTemp)], y: y)
            }

            // ---- Längenwarnungen gesammelt unter der Tabelle ----
            let warnings = items.compactMap { item in
                item.lengthWarning.map { "Abgang \(item.abgang) – \(item.roomName) \(item.loopName): \($0)" }
            }
            if !warnings.isEmpty {
                y += 8
                if y > pageHeight - 110 { ctx.beginPage(); y = margin }
                y = draw("Hinweise (!)", at: CGPoint(x: margin, y: y),
                         font: .systemFont(ofSize: 11, weight: .semibold),
                         color: UIColor(red: 0.7, green: 0.45, blue: 0, alpha: 1))
                for warning in warnings {
                    if y > pageHeight - 90 { ctx.beginPage(); y = margin }
                    y = drawWrapped("• " + warning, at: CGPoint(x: margin, y: y + 2),
                                    width: contentWidth,
                                    font: .systemFont(ofSize: 9.5),
                                    color: UIColor(red: 0.7, green: 0.45, blue: 0, alpha: 1))
                }
            }

            // ---- Fußzeile ----
            let footer = "Einstellwerte am Durchflussmesser (Topmeter); laminiert "
                + "in den Verteilerkasten legen. Berechnung mit LastScan "
                + "(Kurzverfahren angelehnt an DIN EN 1264); die Auslegungstabelle "
                + "des Systemherstellers bleibt maßgebend."
            _ = drawWrapped(footer, at: CGPoint(x: margin, y: pageHeight - margin - 26),
                            width: contentWidth,
                            font: .systemFont(ofSize: 7.5), color: .gray)
        }
        return url
    }

    // MARK: - Zeichen-Helfer (Muster VdZPDFReport)

    private static var contentWidth: CGFloat { pageWidth - 2 * margin }

    private static func dateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "dd.MM.yyyy"
        return formatter.string(from: Date())
    }

    @discardableResult
    private static func draw(_ text: String, at point: CGPoint,
                             font: UIFont, color: UIColor) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        (text as NSString).draw(at: point, withAttributes: attrs)
        return point.y + font.lineHeight
    }

    private static func drawWrapped(_ text: String, at point: CGPoint, width: CGFloat,
                                    font: UIFont, color: UIColor) -> CGFloat {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let bounding = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs, context: nil)
        (text as NSString).draw(
            with: CGRect(x: point.x, y: point.y, width: width, height: ceil(bounding.height)),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs, context: nil)
        return point.y + ceil(bounding.height) + 2
    }

    private static func row(_ label: String, _ value: String, y: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 11)
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.darkGray]
        let valueAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11, weight: .medium),
                                                         .foregroundColor: UIColor.black]
        (label as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: labelAttrs)
        let size = (value as NSString).size(withAttributes: valueAttrs)
        (value as NSString).draw(at: CGPoint(x: pageWidth - margin - size.width, y: y),
                                 withAttributes: valueAttrs)
        return y + font.lineHeight + 3
    }

    /// Achtspaltige Tabellenzeile: Abgang, Raum, Kreis, Fläche, VA,
    /// Rohrlänge, Einstellwert, Vorlauf.
    private static func tableRow(_ columns: [String], y: CGFloat, bold: Bool = false) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 9, weight: bold ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        let shares: [CGFloat] = [0, 0.08, 0.25, 0.35, 0.45, 0.57, 0.69, 0.86]
        for (index, text) in columns.enumerated() where index < shares.count {
            let x = margin + contentWidth * shares[index]
            (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: attrs)
        }
        return y + font.lineHeight + 4
    }
}
