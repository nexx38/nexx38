import Foundation

/// Nordung des Scans: Das Scan-Koordinatensystem (RoomPlan/ARKit) ist
/// nicht genordet – „vorn" (−Z) ist die Blickrichtung beim Sitzungsstart.
/// Die App sammelt während des Scans Paare aus (Kamerarichtung im Scan-
/// System, Kompass-Peilung der Kamera) und mittelt daraus EINEN Versatz.
/// Mit dem Versatz wird aus der Lage jedes Fensters seine Himmelsrichtung.
///
/// Winkelkonvention hier: **Grad im Uhrzeigersinn**, Scan-Winkel von −Z aus
/// (θ = atan2(dx, −dz)), Kompass-Peilung von Nord aus. Bearing = θ + Versatz.
///
/// Genauigkeit: Kompass in Gebäuden typisch ±10–20°. Da das Modell nur vier
/// Richtungen kennt (90°-Sektoren), reicht das – der Nutzer kann im Editor
/// nachkorrigieren; nur bei Fenstern nahe einer Sektorgrenze kippt es.
public enum ScanHeading {

    /// Himmelsrichtung aus einer Kompass-Peilung (0 = Nord, 90 = Ost …).
    public static func orientation(bearingDegrees: Double) -> Orientation {
        let b = normalizedDegrees(bearingDegrees)
        switch b {
        case 45..<135:  return .ost
        case 135..<225: return .sued
        case 225..<315: return .west
        default:        return .nord
        }
    }

    /// Winkel einer horizontalen Richtung im Scan-System, im Uhrzeigersinn
    /// von „vorn" (−Z) aus, 0…360.
    public static func scanAngleDegrees(dx: Double, dz: Double) -> Double {
        normalizedDegrees(atan2(dx, -dz) * 180.0 / .pi)
    }

    /// Zirkulärer Mittelwert (Grad), nil ohne Stichproben. Zirkulär, damit
    /// 359° und 1° zu 0° mitteln und nicht zu 180°.
    public static func circularMeanDegrees(_ angles: [Double]) -> Double? {
        guard !angles.isEmpty else { return nil }
        var sx = 0.0, sy = 0.0
        for a in angles {
            let r = a * .pi / 180.0
            sx += cos(r); sy += sin(r)
        }
        guard abs(sx) > 1e-9 || abs(sy) > 1e-9 else { return nil }
        return normalizedDegrees(atan2(sy, sx) * 180.0 / .pi)
    }

    /// Kompass-Peilung der nach AUSSEN zeigenden Normalen eines Wandstücks
    /// (Fenster/Tür/Wand) bei gegebenem Raum-Schwerpunkt und Versatz.
    public static func outwardBearing(of position: WallPosition,
                                      centroidX: Double, centroidZ: Double,
                                      offsetDegrees: Double) -> Double {
        let dx = position.x2 - position.x1
        let dz = position.z2 - position.z1
        let midX = (position.x1 + position.x2) / 2
        let midZ = (position.z1 + position.z2) / 2
        // Zwei mögliche Normalen (±90° zur Wandrichtung) – die nimmt, die
        // vom Schwerpunkt weg zeigt.
        var nx = dz, nz = -dx
        if nx * (midX - centroidX) + nz * (midZ - centroidZ) < 0 {
            nx = -nx; nz = -nz
        }
        return normalizedDegrees(scanAngleDegrees(dx: nx, dz: nz) + offsetDegrees)
    }

    /// Schwerpunkt aller Wand-Endpunkte (nur Wände mit Lage). nil, wenn
    /// keine Lage bekannt ist – dann kann nichts genordet werden.
    public static func centroid(of room: Room) -> (x: Double, z: Double)? {
        let positions = room.walls.compactMap(\.position)
        guard !positions.isEmpty else { return nil }
        var sx = 0.0, sz = 0.0
        for p in positions {
            sx += p.x1 + p.x2
            sz += p.z1 + p.z2
        }
        let n = Double(positions.count * 2)
        return (sx / n, sz / n)
    }

    /// Setzt die Himmelsrichtung aller Fenster und verglasten Türen mit
    /// bekannter Lage. Öffnungen ohne Lage (manuell angelegt) bleiben wie
    /// sie sind.
    public static func assigningOrientations(to room: Room, offsetDegrees: Double) -> Room {
        guard let c = centroid(of: room) else { return room }
        var r = room
        for i in r.windows.indices {
            guard let p = r.windows[i].position else { continue }
            let bearing = outwardBearing(of: p, centroidX: c.x, centroidZ: c.z,
                                         offsetDegrees: offsetDegrees)
            r.windows[i].orientation = orientation(bearingDegrees: bearing)
        }
        for i in r.doors.indices where r.doors[i].isGlazed {
            guard let p = r.doors[i].position else { continue }
            let bearing = outwardBearing(of: p, centroidX: c.x, centroidZ: c.z,
                                         offsetDegrees: offsetDegrees)
            r.doors[i].orientation = orientation(bearingDegrees: bearing)
        }
        return r
    }

    public static func normalizedDegrees(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d < 0 { d += 360 }
        if d >= 360 { d -= 360 }
        return d
    }
}
