import XCTest
import Foundation
@testable import KuehllastCore

/// Tests für die Nordung des Scans (Kompass-Versatz → Himmelsrichtung).
final class ScanHeadingTests: XCTestCase {

    // MARK: Sektoren

    func testBearingSectors() {
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 0), .nord)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 44.9), .nord)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 45), .ost)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 90), .ost)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 180), .sued)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 270), .west)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 359), .nord)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: -90), .west, "negative Winkel normalisieren")
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: 540), .sued, "über 360 normalisieren")
    }

    // MARK: Scan-Winkel

    /// „Vorn" = −Z = 0°, rechts (+X) = 90°, hinten (+Z) = 180°, links = 270°.
    func testScanAngleConvention() {
        XCTAssertEqual(ScanHeading.scanAngleDegrees(dx: 0, dz: -1), 0, accuracy: 1e-9)
        XCTAssertEqual(ScanHeading.scanAngleDegrees(dx: 1, dz: 0), 90, accuracy: 1e-9)
        XCTAssertEqual(ScanHeading.scanAngleDegrees(dx: 0, dz: 1), 180, accuracy: 1e-9)
        XCTAssertEqual(ScanHeading.scanAngleDegrees(dx: -1, dz: 0), 270, accuracy: 1e-9)
    }

    // MARK: Zirkulärer Mittelwert

    func testCircularMeanWrapsAroundNorth() {
        let mean = ScanHeading.circularMeanDegrees([350, 10, 355, 5])
        XCTAssertNotNil(mean)
        // Um 0 herum – NICHT 180 wie beim arithmetischen Mittel.
        XCTAssertTrue(mean! < 5 || mean! > 355, "Mittel war \(mean!)")
        XCTAssertNil(ScanHeading.circularMeanDegrees([]))
    }

    func testCircularMeanOfOppositeAnglesIsNil() {
        XCTAssertNil(ScanHeading.circularMeanDegrees([0, 180]))
    }

    // MARK: Außen-Normale

    /// Quadratischer Raum um den Ursprung, Versatz 0 (vorn = Nord):
    /// Wand bei z = +2 liegt „hinten" → Außen-Normale zeigt +Z → Süd.
    /// Wand bei x = +2 rechts → Ost. Die Richtung der Wandlinie (p1→p2
    /// oder umgekehrt) darf das Ergebnis NICHT ändern.
    func testOutwardBearingSquareRoom() {
        let south = WallPosition(x1: -2, z1: 2, x2: 2, z2: 2)
        let southReversed = WallPosition(x1: 2, z1: 2, x2: -2, z2: 2)
        let east = WallPosition(x1: 2, z1: -2, x2: 2, z2: 2)
        let north = WallPosition(x1: -2, z1: -2, x2: 2, z2: -2)
        let west = WallPosition(x1: -2, z1: -2, x2: -2, z2: 2)
        XCTAssertEqual(ScanHeading.outwardBearing(of: south, centroidX: 0, centroidZ: 0, offsetDegrees: 0), 180, accuracy: 1e-6)
        XCTAssertEqual(ScanHeading.outwardBearing(of: southReversed, centroidX: 0, centroidZ: 0, offsetDegrees: 0), 180, accuracy: 1e-6)
        XCTAssertEqual(ScanHeading.outwardBearing(of: east, centroidX: 0, centroidZ: 0, offsetDegrees: 0), 90, accuracy: 1e-6)
        XCTAssertEqual(ScanHeading.outwardBearing(of: north, centroidX: 0, centroidZ: 0, offsetDegrees: 0), 0, accuracy: 1e-6)
        XCTAssertEqual(ScanHeading.outwardBearing(of: west, centroidX: 0, centroidZ: 0, offsetDegrees: 0), 270, accuracy: 1e-6)
    }

    /// Versatz 90° (Nutzer blickte beim Start nach Osten): die „hintere"
    /// Wand (+Z) zeigt dann nach Westen.
    func testOutwardBearingWithOffset() {
        let back = WallPosition(x1: -2, z1: 2, x2: 2, z2: 2)
        let b = ScanHeading.outwardBearing(of: back, centroidX: 0, centroidZ: 0, offsetDegrees: 90)
        XCTAssertEqual(b, 270, accuracy: 1e-6)
        XCTAssertEqual(ScanHeading.orientation(bearingDegrees: b), .west)
    }

    // MARK: Ganzer Raum

    private func scannedRoom() -> Room {
        var back = Wall(width: 4, height: 2.6, isExternal: true)
        back.position = WallPosition(x1: -2, z1: 2, x2: 2, z2: 2)
        var right = Wall(width: 4, height: 2.6, isExternal: true)
        right.position = WallPosition(x1: 2, z1: -2, x2: 2, z2: 2)
        var front = Wall(width: 4, height: 2.6, isExternal: false)
        front.position = WallPosition(x1: -2, z1: -2, x2: 2, z2: -2)
        var left = Wall(width: 4, height: 2.6, isExternal: false)
        left.position = WallPosition(x1: -2, z1: -2, x2: -2, z2: 2)

        var windowBack = Window(width: 1.5, height: 1.3, orientation: .sued)
        windowBack.position = WallPosition(x1: -1, z1: 2, x2: 0.5, z2: 2)
        var windowRight = Window(width: 1.0, height: 1.3, orientation: .sued)
        windowRight.position = WallPosition(x1: 2, z1: -1, x2: 2, z2: 0)
        var manual = Window(width: 1.0, height: 1.0, orientation: .nord)   // keine Lage

        var glassDoor = Door(width: 2.0, height: 2.2, isExternal: true, isGlazed: true)
        glassDoor.position = WallPosition(x1: 0.8, z1: 2, x2: 1.9, z2: 2)
        var solidDoor = Door(width: 0.9, height: 2.0, isExternal: false, isGlazed: false)
        solidDoor.position = WallPosition(x1: -2, z1: -1, x2: -2, z2: -0.1)
        solidDoor.orientation = .nord

        manual.orientation = .nord
        return Room(name: "Test", floorArea: 16, height: 2.6,
                    walls: [back, right, front, left],
                    doors: [glassDoor, solidDoor],
                    windows: [windowBack, windowRight, manual])
    }

    /// Versatz 0: hinteres Fenster → Süd, rechtes → Ost, Glastür hinten → Süd;
    /// manuelles Fenster ohne Lage und massive Tür bleiben unangetastet.
    func testAssignOrientationsOffsetZero() {
        let r = ScanHeading.assigningOrientations(to: scannedRoom(), offsetDegrees: 0)
        XCTAssertEqual(r.windows[0].orientation, .sued)
        XCTAssertEqual(r.windows[1].orientation, .ost)
        XCTAssertEqual(r.windows[2].orientation, .nord, "ohne Lage unverändert")
        XCTAssertEqual(r.doors[0].orientation, .sued)
        XCTAssertEqual(r.doors[1].orientation, .nord, "massive Tür unverändert")
    }

    /// Versatz 180 (Nutzer blickte beim Start nach Süden): alles dreht sich.
    func testAssignOrientationsOffset180() {
        let r = ScanHeading.assigningOrientations(to: scannedRoom(), offsetDegrees: 180)
        XCTAssertEqual(r.windows[0].orientation, .nord)
        XCTAssertEqual(r.windows[1].orientation, .west)
        XCTAssertEqual(r.doors[0].orientation, .nord)
    }

    /// Raum ohne Wand-Lagen (Import/manuell): nichts passiert.
    func testAssignOrientationsWithoutPositionsIsNoop() {
        let room = Room(name: "Manuell", floorArea: 20, height: 2.5,
                        walls: [Wall(width: 4, height: 2.5, isExternal: true)],
                        windows: [Window(width: 1, height: 1, orientation: .west)])
        let r = ScanHeading.assigningOrientations(to: room, offsetDegrees: 90)
        XCTAssertEqual(r.windows[0].orientation, .west)
    }
}
