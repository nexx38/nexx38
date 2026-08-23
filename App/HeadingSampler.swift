import Foundation
import CoreMotion
import simd
import KuehllastCore

/// Sammelt während eines Scans Paare aus Kamerarichtung (Scan-System) und
/// Kompass-Peilung derselben Kamerarichtung und mittelt daraus den Versatz,
/// mit dem `ScanHeading` Fenster nordet.
///
/// Warum CoreMotion statt CLHeading: `CMDeviceMotion` mit magnetisch
/// genordetem Referenzrahmen liefert die volle Lage des Geräts – daraus
/// folgt die Blickrichtung der RÜCKKAMERA neigungskompensiert, egal ob das
/// Handy aufrecht oder schräg gehalten wird. CLHeading meint je nach Lage
/// mal die Oberkante, mal die Rückseite des Geräts. Magnetisch statt wahr
/// genordet, weil der wahre Norden Ortungsdienste bräuchte; die Missweisung
/// in Deutschland (~2–3°) ist für 90°-Sektoren bedeutungslos.
///
/// Braucht KEINE Berechtigung (Bewegungssensoren ohne Standort).
final class HeadingSampler {
    private let motion = CMMotionManager()
    private var timer: Timer?
    private var offsets: [Double] = []

    /// Liefert die aktuelle Kameratransformation der AR-Sitzung.
    var cameraTransform: (() -> simd_float4x4?)?

    /// Mindestzahl brauchbarer Stichproben, bevor ein Versatz gilt.
    static let minimumSamples = 6

    var isAvailable: Bool {
        motion.isDeviceMotionAvailable
            && CMMotionManager.availableAttitudeReferenceFrames().contains(.xMagneticNorthZVertical)
    }

    /// Gemittelter Versatz (Kompass-Peilung − Scan-Winkel) in Grad, nil
    /// solange zu wenig brauchbare Stichproben vorliegen.
    var offsetDegrees: Double? {
        guard offsets.count >= Self.minimumSamples else { return nil }
        return ScanHeading.circularMeanDegrees(offsets)
    }

    var sampleCount: Int { offsets.count }

    func start() {
        guard isAvailable, timer == nil else { return }
        motion.deviceMotionUpdateInterval = 0.2
        motion.startDeviceMotionUpdates(using: .xMagneticNorthZVertical)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.sample()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        motion.stopDeviceMotionUpdates()
    }

    /// Alles vergessen – für eine neue Scan-Sitzung mit neuem Weltursprung.
    func reset() { offsets.removeAll() }

    private func sample() {
        guard let dm = motion.deviceMotion,
              dm.magneticField.accuracy != .uncalibrated,
              let transform = cameraTransform?() else { return }

        // Kamera „vorn" im Scan-System = −Z-Achse der Kamera.
        let fx = Double(-transform.columns.2.x)
        let fz = Double(-transform.columns.2.z)
        // Nur wenn die Kamera einigermaßen waagerecht blickt – beim Blick auf
        // den Boden ist die horizontale Richtung bedeutungslos.
        guard (fx * fx + fz * fz).squareRoot() > 0.5 else { return }
        let scanAngle = ScanHeading.scanAngleDegrees(dx: fx, dz: fz)

        // Rückkamera-Richtung im Referenzrahmen: −Z-Achse des Geräts, d. h.
        // minus dritte Spalte der Rotationsmatrix (Spalten = Geräteachsen im
        // Referenzrahmen). Referenz: X = magnetisch Nord, Y = West, Z = oben.
        let m = dm.attitude.rotationMatrix
        let north = -m.m13
        let west  = -m.m23
        let east  = -west
        guard (north * north + east * east).squareRoot() > 0.5 else { return }
        let bearing = ScanHeading.normalizedDegrees(atan2(east, north) * 180.0 / .pi)

        offsets.append(ScanHeading.normalizedDegrees(bearing - scanAngle))
    }
}
