import XCTest
import Foundation
@testable import KuehllastCore

/// Tests für die automatische Raumprüfung – jede Regel entspricht einem
/// Fehler, der im Feldtest (EG-Scan 23.08.2026) von Hand gefunden wurde.
final class RoomAuditTests: XCTestCase {

    private func ids(_ room: Room, demand: Bool = true) -> Set<String> {
        Set(RoomAudit.findings(for: room, hasHeatingDemand: demand).map(\.id))
    }

    /// Wohnzimmer-Nachbau: zwei Fenster + Glastür, alle auf 100 % Sonne.
    private func livingRoom() -> Room {
        var room = Room(name: "Wohnzimmer", floorArea: 54.31, height: 2.61,
                        walls: [Wall(width: 5.5, height: 2.61, isExternal: true),
                                Wall(width: 4.0, height: 2.61, isExternal: false),
                                Wall(width: 5.5, height: 2.61, isExternal: false),
                                Wall(width: 4.0, height: 2.61, isExternal: false)],
                        doors: [Door(width: 1.99, height: 2.22, isExternal: true, isGlazed: true)],
                        windows: [Window(width: 4.47, height: 2.2, orientation: .sued),
                                  Window(width: 0.9, height: 1.29, orientation: .sued)])
        room.constructionEra = "1949_1968"
        room.usageProfile = UsageProfile.wohnen.rawValue
        for i in room.walls.indices { room.walls[i].uValue = 1.4 }
        return room
    }

    // MARK: Verschattung

    func testShadingDefaultIsFlaggedAndFixable() {
        let room = livingRoom()
        XCTAssertTrue(ids(room).contains("shading-default"))

        let fixed = RoomAudit.apply(.setShading(0.5), to: room)
        XCTAssertTrue(fixed.windows.allSatisfy { abs($0.shading - 0.5) < 0.001 })
        XCTAssertTrue(fixed.doors.filter(\.isGlazed).allSatisfy { abs($0.shading - 0.5) < 0.001 })
        XCTAssertFalse(ids(fixed).contains("shading-default"))
    }

    /// Schon EIN bewusst gesetzter Regler reicht – dann hat sich jemand
    /// Gedanken gemacht, kein Hinweis.
    func testShadingNotFlaggedWhenAnyIsSet() {
        var room = livingRoom()
        room.windows[0].shading = 0.6
        XCTAssertFalse(ids(room).contains("shading-default"))
    }

    func testShadingNotFlaggedWithoutGlass() {
        var room = livingRoom()
        room.windows = []
        room.doors = []
        XCTAssertFalse(ids(room).contains("shading-default"))
    }

    /// Der Verschattungs-Fix darf massive Türen nicht anfassen.
    func testShadingFixLeavesSolidDoorsAlone() {
        var room = livingRoom()
        room.doors.append(Door(width: 0.9, height: 2.0, isExternal: false, isGlazed: false))
        let before = room.doors[1].shading
        let fixed = RoomAudit.apply(.setShading(0.5), to: room)
        XCTAssertEqual(fixed.doors[1].shading, before, accuracy: 0.0001)
    }

    // MARK: Baujahr / U-Werte

    func testDefaultUWithoutEraIsAnError() {
        var room = livingRoom()
        room.constructionEra = nil
        for i in room.walls.indices { room.walls[i].uValue = 0.28 }
        let findings = RoomAudit.findings(for: room)
        let f = findings.first { $0.id == "era-missing" }
        XCTAssertNotNil(f)
        XCTAssertEqual(f?.severity, .fehler)
    }

    func testEraSetSilencesUWarning() {
        XCTAssertFalse(ids(livingRoom()).contains("era-missing"))
    }

    /// Baujahr fehlt, aber U-Wert wurde von Hand gesetzt → kein Fehler.
    func testManualUWithoutEraIsFine() {
        var room = livingRoom()
        room.constructionEra = nil
        XCTAssertFalse(ids(room).contains("era-missing"))
    }

    // MARK: Nutzung aus dem Namen

    func testUsageGuessedFromNameAndApplied() {
        var room = livingRoom()
        room.name = "Gäste-WC"
        room.usageProfile = nil
        let finding = RoomAudit.findings(for: room).first { $0.id == "usage-from-name" }
        XCTAssertNotNil(finding)
        guard case .applyUsage(let profile)? = finding?.fix else {
            return XCTFail("Fix muss applyUsage sein")
        }
        XCTAssertEqual(profile, .bad)

        let fixed = RoomAudit.apply(.applyUsage(profile), to: room)
        XCTAssertEqual(fixed.usageProfile, UsageProfile.bad.rawValue)
        XCTAssertEqual(fixed.heating?.indoorTemperature ?? 0, UsageProfile.bad.heatingIndoorTemp, accuracy: 0.001)
        XCTAssertFalse(ids(fixed).contains("usage-from-name"))
    }

    func testUsageNotGuessedFromUnknownName() {
        var room = livingRoom()
        room.name = "Raum 3"
        room.usageProfile = nil
        XCTAssertFalse(ids(room).contains("usage-from-name"))
    }

    // MARK: Fast alle Wände außen

    /// Feldtest Wohnzimmer: 17 von 18 außen – die alte „alle außen"-Prüfung
    /// blieb stumm. Hier: 3 von 4 = 75 % < 80 % → kein Fund; 4 von 4 → Fund.
    func testMostlyExternalWallsFlagged() {
        var room = livingRoom()            // 1 von 4 außen → nichts
        XCTAssertFalse(ids(room).contains("walls-mostly-external"))
        for i in room.walls.indices { room.walls[i].isExternal = true }
        // 4 × ~12 m² = 49,6 m² > 54,31 × 1,4 = 76? nein → Grundfläche kleiner machen
        room.floorArea = 20
        XCTAssertTrue(ids(room).contains("walls-mostly-external"))
    }

    // MARK: Verglasungs-Mix

    func testMixedGlazingIsHinted() {
        var room = livingRoom()
        room.windows[0].uValue = 0.95
        room.windows[1].uValue = 1.3
        room.doors[0].uValue = 0.95
        XCTAssertTrue(ids(room).contains("glazing-mixed"))
        room.windows[1].uValue = 0.95
        XCTAssertFalse(ids(room).contains("glazing-mixed"))
    }

    // MARK: Geometrie

    func testStrayWallHeightsGetAlignFix() {
        var room = livingRoom()
        room.walls[0].height = 3.6
        let finding = RoomAudit.findings(for: room).first { $0.fix == .alignWallHeights }
        XCTAssertNotNil(finding)
        let fixed = RoomAudit.apply(.alignWallHeights, to: room)
        XCTAssertTrue(fixed.walls.allSatisfy { abs($0.height - 2.61) < 0.001 })
    }

    // MARK: Flur ohne Haustür

    func testHallWithoutEntranceDoorIsHinted() {
        var room = livingRoom()
        room.name = "Flur"
        room.usageProfile = nil
        room.doors = [Door(width: 0.89, height: 2.18, isExternal: false, isGlazed: false)]
        XCTAssertTrue(ids(room).contains("hall-no-entrance"))
        room.doors[0].isExternal = true
        XCTAssertFalse(ids(room).contains("hall-no-entrance"))
    }

    // MARK: Heizfläche

    func testMissingHeatingSurfaceIsHinted() {
        let room = livingRoom()
        XCTAssertTrue(ids(room).contains("no-heating-surface"))
        var withLoop = room
        withLoop.underfloorLoops = [UnderfloorLoop(roomID: room.id, areaSqm: 40)]
        XCTAssertFalse(ids(withLoop).contains("no-heating-surface"))
        XCTAssertFalse(ids(room, demand: false).contains("no-heating-surface"))
    }

    /// Ein sauber gepflegter Raum hat keine Fehler mehr – nur noch Hinweise,
    /// die bewusst stehen bleiben dürfen.
    func testCleanRoomHasNoErrors() {
        var room = livingRoom()
        room = RoomAudit.apply(.setShading(0.5), to: room)
        room.underfloorLoops = [UnderfloorLoop(roomID: room.id, areaSqm: 45)]
        let errors = RoomAudit.findings(for: room).filter { $0.severity == .fehler }
        XCTAssertTrue(errors.isEmpty, "unerwartete Fehler: \(errors.map(\.id))")
    }
}
