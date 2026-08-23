import Foundation
import UIKit
import KuehllastCore

/// Erzeugt das Aufheizprotokoll für die Fußbodenheizung (Funktionsheizen
/// nach DIN EN 1264-4) als A4-PDF: Stufenplan, eine Protokollzeile je Tag
/// zum handschriftlichen Ausfüllen auf der Baustelle und die
/// Belegreif-Bestätigung mit Unterschriften von Heizungsbauer und
/// Bodenleger.
///
/// Die Stufen kommen aus `ScreedHeatUp` (Kern) – die Vorlauftemperatur der
/// zweiten Stufe ist die Auslegungs-Vorlauftemperatur der Anlage
/// (`settings.underfloorFlowTemp`), mindestens aber 25 °C.
enum ScreedHeatUpPDF {

    private static let pageWidth: CGFloat = 595
    private static let pageHeight: CGFloat = 842
    private static let margin: CGFloat = 42

    static func generate(settings: BuildingSettings,
                         project: Project?) -> URL {
        let designFlow = settings.underfloorFlowTemp
        let steps = ScreedHeatUp.steps(designFlowTemp: designFlow)

        let bounds = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        let accent = UIColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)

        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Aufheizprotokoll-Fussbodenheizung.pdf")

        try? renderer.writePDF(to: url) { ctx in
            let cg = ctx.cgContext
            ctx.beginPage()
            var y: CGFloat = margin

            y = draw("Aufheizprotokoll Fußbodenheizung",
                     at: CGPoint(x: margin, y: y),
                     font: .systemFont(ofSize: 20, weight: .semibold), color: accent)
            y = draw("Funktionsheizen nach DIN EN 1264-4",
                     at: CGPoint(x: margin, y: y + 2),
                     font: .systemFont(ofSize: 12, weight: .medium), color: .darkGray)
            y += 10

            // ---- Projekt/Anlage-Kopf ----
            if let project {
                y = row("Objekt", [project.name, project.customerName, project.address]
                            .filter { !$0.isEmpty }.joined(separator: " · "), y: y)
            }
            y = row("Erstellt am", dateString(), y: y)
            y = row("Auslegung Fußbodenheizung",
                    String(format: "%.0f / %.0f °C Vorlauf/Rücklauf",
                           settings.underfloorFlowTemp,
                           settings.underfloorReturnTemp), y: y)
            // Vor-Ort-Angaben, die keine Software wissen kann – zum
            // handschriftlichen Ergänzen.
            y = fillInRow("Estrichart (Zement/Calciumsulfat)", y: y, cg: cg)
            y = fillInRow("Estrich eingebaut am", y: y, cg: cg)
            y += 10

            // ---- Stufenplan ----
            y = draw("Aufheizstufen", at: CGPoint(x: margin, y: y),
                     font: .systemFont(ofSize: 14, weight: .semibold), color: .black)
            y += 2
            for step in steps {
                y = drawWrapped(String(format: "Tag %d–%d:  %.0f °C Vorlauf – %@",
                                       step.dayFrom, step.dayTo,
                                       step.flowTemp, step.label),
                                at: CGPoint(x: margin, y: y + 2), width: contentWidth,
                                font: .systemFont(ofSize: 10.5), color: .black)
            }
            y = drawWrapped("Beginn bei Zementestrich frühestens 21 Tage, bei "
                            + "Calciumsulfatestrich frühestens 7 Tage nach dem "
                            + "Estricheinbau (Herstellerangabe beachten).",
                            at: CGPoint(x: margin, y: y + 2), width: contentWidth,
                            font: .systemFont(ofSize: 9), color: .darkGray)
            y += 10

            // ---- Protokolltabelle: eine Zeile je Tag ----
            y = draw("Protokoll", at: CGPoint(x: margin, y: y),
                     font: .systemFont(ofSize: 14, weight: .semibold), color: .black)
            y += 4
            let header = ["Tag", "Datum", "Soll-Vorlauf °C", "Ist-Vorlauf °C",
                          "Außentemp. °C", "Unterschrift"]
            y = protocolRow(header, y: y, cg: cg, bold: true, lineHeight: 16)
            for day in 1...ScreedHeatUp.totalDays {
                if y > pageHeight - 160 { ctx.beginPage(); y = margin
                    y = protocolRow(header, y: y, cg: cg, bold: true, lineHeight: 16)
                }
                let soll = ScreedHeatUp.flowTemp(day: day, designFlowTemp: designFlow)
                y = protocolRow(["\(day)", "",
                                 soll.map { String(format: "%.0f", $0) } ?? "",
                                 "", "", ""],
                                y: y, cg: cg, bold: false, lineHeight: 26)
            }
            y += 14

            // ---- Belegreif-Bestätigung ----
            if y > pageHeight - 200 { ctx.beginPage(); y = margin }
            y = draw("Belegreif-Bestätigung", at: CGPoint(x: margin, y: y),
                     font: .systemFont(ofSize: 14, weight: .semibold), color: .black)
            y = drawWrapped("Das Funktionsheizen wurde wie oben protokolliert "
                            + "durchgeführt. Es weist die Funktion der Heizflächen "
                            + "nach; die Belegreife des Estrichs ist gesondert "
                            + "festzustellen (CM-Messung durch den Bodenleger, "
                            + "ggf. Belegreifheizen nach dessen Vorgabe).",
                            at: CGPoint(x: margin, y: y + 2), width: contentWidth,
                            font: .systemFont(ofSize: 10), color: .black)
            y += 34
            y = signatureLine("Datum, Unterschrift Heizungsbauer", y: y, cg: cg)
            y += 30
            y = signatureLine("Datum, Unterschrift Bodenleger", y: y, cg: cg)
            y += 12

            // ---- Hinweis für gefräste Systeme ----
            y = drawWrapped("Hinweis: " + ScreedHeatUp.hinweisFraesen,
                            at: CGPoint(x: margin, y: y + 2), width: contentWidth,
                            font: .systemFont(ofSize: 9), color: .darkGray)

            // ---- Fußzeile ----
            let footer = "Vordruck erstellt mit LastScan. Funktionsheizen nach "
                + "DIN EN 1264-4; kein Ersatz für die Belegreifprüfung. Bei "
                + "Systemplatten und Rohren gelten ergänzend die Vorgaben des "
                + "Systemherstellers."
            _ = drawWrapped(footer, at: CGPoint(x: margin, y: pageHeight - margin - 20),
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

    /// Kopfzeile mit leerer Schreiblinie rechts – für Angaben, die erst auf
    /// der Baustelle bekannt sind.
    private static func fillInRow(_ label: String, y: CGFloat, cg: CGContext) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 11)
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.darkGray]
        (label as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: labelAttrs)
        let lineY = y + font.lineHeight
        cg.setStrokeColor(UIColor.gray.cgColor)
        cg.setLineWidth(0.5)
        cg.move(to: CGPoint(x: pageWidth - margin - 200, y: lineY))
        cg.addLine(to: CGPoint(x: pageWidth - margin, y: lineY))
        cg.strokePath()
        return y + font.lineHeight + 5
    }

    /// Sechsspaltige Protokollzeile mit Trennlinie darunter; die hohe
    /// Zeilenhöhe der Tageszeilen lässt Platz für Handschrift.
    private static func protocolRow(_ columns: [String], y: CGFloat, cg: CGContext,
                                    bold: Bool, lineHeight: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 9, weight: bold ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        let shares: [CGFloat] = [0, 0.07, 0.24, 0.41, 0.58, 0.75]
        for (index, text) in columns.enumerated() where index < shares.count {
            let x = margin + contentWidth * shares[index]
            (text as NSString).draw(at: CGPoint(x: x, y: y + 2), withAttributes: attrs)
        }
        let lineY = y + lineHeight
        cg.setStrokeColor(bold ? UIColor.black.cgColor : UIColor.lightGray.cgColor)
        cg.setLineWidth(bold ? 0.8 : 0.5)
        cg.move(to: CGPoint(x: margin, y: lineY))
        cg.addLine(to: CGPoint(x: pageWidth - margin, y: lineY))
        cg.strokePath()
        return lineY + 3
    }

    /// Unterschriftslinie mit Beschriftung darunter.
    private static func signatureLine(_ caption: String, y: CGFloat, cg: CGContext) -> CGFloat {
        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setLineWidth(0.6)
        cg.move(to: CGPoint(x: margin, y: y))
        cg.addLine(to: CGPoint(x: margin + 260, y: y))
        cg.strokePath()
        return draw(caption, at: CGPoint(x: margin, y: y + 3),
                    font: .systemFont(ofSize: 8.5), color: .darkGray)
    }
}
