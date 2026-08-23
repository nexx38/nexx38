import Foundation

/// Automatische Prüfung eines Raums auf die Eingabefehler, die im Feldtest
/// IMMER WIEDER von Hand gefunden werden mussten: Verschattung auf Standard
/// trotz Rollläden, Neubau-U-Werte im Altbau, Nutzung nicht gesetzt obwohl
/// der Name sie verrät, fast alle Wände außen, gemischte Verglasung, keine
/// Heizfläche erfasst. Jeder Fund trägt – wo möglich – eine Korrektur, die
/// die App mit einem Tipp ausführen kann. Die Regeln liegen im Kern, damit
/// die CI sie testet; die App zeigt nur an.
public struct AuditFinding: Identifiable, Sendable, Equatable {
    public enum Severity: Sendable { case fehler, hinweis }

    /// Korrektur, die `RoomAudit.apply` ausführen kann. `.none` = nur Hinweis,
    /// der Fix liegt woanders (Gebäude-Bildschirm, Grundriss, Nachmessen).
    public enum Fix: Sendable, Equatable {
        case none
        /// Verschattung ALLER Glasflächen (Fenster + verglaste Türen) setzen.
        case setShading(Double)
        /// Nutzungsprofil übernehmen (setzt Temperaturen/Lasten beider Seiten).
        case applyUsage(UsageProfile)
        /// Alle Wandhöhen auf die Raumhöhe setzen.
        case alignWallHeights
    }

    public var id: String
    public var severity: Severity
    public var message: String
    /// Knopftext, nil wenn kein Ein-Tipp-Fix.
    public var fixLabel: String?
    public var fix: Fix

    public init(id: String, severity: Severity, message: String,
                fixLabel: String? = nil, fix: Fix = .none) {
        self.id = id
        self.severity = severity
        self.message = message
        self.fixLabel = fixLabel
        self.fix = fix
    }
}

public enum RoomAudit {

    /// Standard-U-Wert neuer Wände (Neubau-Niveau) – steht er im Altbau noch
    /// überall, wurde die Baujahr-Klasse nie gesetzt.
    public static let defaultWallU: Double = 0.28
    /// Verschattung, die der Rollladen-Fix setzt („meistens unten").
    public static let shutterShading: Double = 0.5
    /// Ab diesem Anteil Außenwände (bei ≥ 4 Wänden) wird nachgefragt.
    public static let externalShareThreshold: Double = 0.8
    /// Außenwandfläche / Grundfläche, ab der „fast alle außen" unplausibel ist.
    public static let externalAreaFactor: Double = 1.4

    /// Alle Funde für einen Raum. `hasHeatingDemand` = Raum hat eine
    /// Heizlast > 0 (wird von außen gereicht, damit der Kern nicht rechnen
    /// muss); `hasHeatingSurfaceCheck` schaltet die Heizflächen-Regel.
    public static func findings(for room: Room,
                                hasHeatingDemand: Bool = true) -> [AuditFinding] {
        var out: [AuditFinding] = []

        // --- Verschattung: alles auf 100 % Sonne? ---
        let glass = glassShadings(room)
        if !glass.isEmpty, glass.allSatisfy({ $0 >= 0.999 }) {
            out.append(AuditFinding(
                id: "shading-default",
                severity: .hinweis,
                message: "Alle \(glass.count) Glasflächen stehen auf 100 % Sonne (keine Verschattung). "
                       + "Rollläden, Markise oder Bäume vorhanden? Dann Kühllast deutlich überschätzt.",
                fixLabel: "Alle auf 50 % (Rollläden)",
                fix: .setShading(shutterShading)))
        }

        // --- U-Werte: Neubau-Standard ohne Baujahr-Klasse ---
        let externals = room.walls.filter(\.isExternal)
        if room.constructionEra == nil, !externals.isEmpty,
           externals.allSatisfy({ abs($0.uValue - defaultWallU) < 0.001 }) {
            out.append(AuditFinding(
                id: "era-missing",
                severity: .fehler,
                message: "Außenwände rechnen mit U 0,28 (Neubau-Standard), Baujahr-Klasse nicht gesetzt. "
                       + "Im Altbau ist die Heizlast damit viel zu niedrig – Gebäude-Bildschirm → Baujahr wählen → auf alle Räume übertragen."))
        }

        // --- Nutzung: Name verrät das Profil ---
        if room.usageProfile == nil, let guess = UsageProfile.guessed(fromName: room.name) {
            out.append(AuditFinding(
                id: "usage-from-name",
                severity: .hinweis,
                message: "Nutzung nicht gesetzt – der Name deutet auf „\(guess.label)“ "
                       + String(format: "(Heizen %.0f °C / Kühlen %.0f °C).", guess.heatingIndoorTemp, guess.coolingIndoorTemp),
                fixLabel: "Profil „\(guess.label)“ übernehmen",
                fix: .applyUsage(guess)))
        }

        // --- Fast alle Wände außen + Fläche unplausibel ---
        if room.walls.count >= 4 {
            let share = Double(externals.count) / Double(room.walls.count)
            let externalArea = externals.reduce(0.0) { $0 + $1.area }
            if share >= externalShareThreshold, externalArea > room.floorArea * externalAreaFactor {
                out.append(AuditFinding(
                    id: "walls-mostly-external",
                    severity: .fehler,
                    message: "\(externals.count) von \(room.walls.count) Wänden stehen auf Außenwand "
                           + String(format: "(%.0f m² Außenwand bei %.0f m² Grundfläche). ", externalArea, room.floorArea)
                           + "Innenwände im Grundriss/3D abwählen, sonst Heiz- und Kühllast deutlich überschätzt."))
            }
        }

        // --- Gemischte Verglasung ---
        let glassU = room.windows.map(\.uValue) + room.doors.filter(\.isGlazed).map(\.uValue)
        if let lo = glassU.min(), let hi = glassU.max(), lo > 0, hi / lo > 1.2 {
            out.append(AuditFinding(
                id: "glazing-mixed",
                severity: .hinweis,
                message: String(format: "Unterschiedliche Verglasungen im Raum (U %.2f bis %.2f). ", lo, hi)
                       + "Absicht (älteres Fenster) oder beim Erfassen vergessen?"))
        }

        // --- Geometrie (Höhen, Türen) ---
        for (index, note) in Plausibility.geometryNotes(for: room).enumerated() {
            let strays = room.walls.contains { abs($0.height - room.height) > 0.5 }
            let isStrayNote = note.contains("Wandstück")
            out.append(AuditFinding(
                id: "geometry-\(index)",
                severity: .hinweis,
                message: note,
                fixLabel: (isStrayNote && strays) ? String(format: "Alle Wandhöhen auf %.2f m", room.height) : nil,
                fix: (isStrayNote && strays) ? .alignWallHeights : .none))
        }

        // --- Flur/Diele ohne Haustür ---
        if room.usageProfile == UsageProfile.flur.rawValue
            || UsageProfile.guessed(fromName: room.name) == .flur {
            let hasExternalDoor = room.doors.contains(where: \.isExternal)
            if !hasExternalDoor, !room.doors.isEmpty {
                out.append(AuditFinding(
                    id: "hall-no-entrance",
                    severity: .hinweis,
                    message: "Flur/Diele ohne Tür nach außen – ist die Haustür als Zimmertür erfasst? "
                           + "Dann bei der Tür „Führt nach außen“ einschalten."))
            }
        }

        // --- Keine Heizfläche erfasst ---
        let hasRadiators = !(room.radiators ?? []).isEmpty
        let hasLoops = !(room.underfloorLoops ?? []).isEmpty
        if hasHeatingDemand, !hasRadiators, !hasLoops {
            out.append(AuditFinding(
                id: "no-heating-surface",
                severity: .hinweis,
                message: "Weder Heizkörper noch Fußbodenheizung erfasst – für Abgleich und Förderunterlage "
                       + "die Vorschlag-Knöpfe in den Abschnitten darunter nutzen."))
        }

        return out
    }

    /// Führt eine Korrektur aus und liefert den geänderten Raum.
    public static func apply(_ fix: AuditFinding.Fix, to room: Room) -> Room {
        var r = room
        switch fix {
        case .none:
            break
        case .setShading(let value):
            for i in r.windows.indices { r.windows[i].shading = value }
            for i in r.doors.indices where r.doors[i].isGlazed { r.doors[i].shading = value }
        case .applyUsage(let profile):
            r = profile.applied(to: r)
        case .alignWallHeights:
            for i in r.walls.indices { r.walls[i].height = r.height }
        }
        return r
    }

    private static func glassShadings(_ room: Room) -> [Double] {
        room.windows.map(\.shading) + room.doors.filter(\.isGlazed).map(\.shading)
    }
}
