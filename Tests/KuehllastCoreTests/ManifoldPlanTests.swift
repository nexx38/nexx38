import XCTest
import Foundation
@testable import KuehllastCore

/// Tests für den Verteiler-Belegungsplan: fortlaufende Abgangs-Nummern,
/// Sortierung nach Geschoss und Name, und vor allem die Garantie, dass die
/// Zahlen EXAKT aus `UnderfloorHeating.check` kommen – der laminierte Zettel
/// im Verteilerkasten darf nie etwas anderes zeigen als die App.
final class ManifoldPlanTests: XCTestCase {

    /// Einstellungen wie im Handrechnungs-Beispiel der FBH-Tests: 35 °C
    /// Vorlauf, 7 K Spreizung – so lassen sich die Werte quer vergleichen.
    private let settings = BuildingSettings(underfloorFlowTemp: 35,
                                            underfloorReturnTemp: 28,
                                            spreadK: 7)

    private func loop(roomID: UUID,
                      name: String = "HK 1",
                      area: Double,
                      spacing: PipeSpacing = .va15,
                      covering: FloorCovering = .fliesen,
                      flowOverride: Double? = nil) -> UnderfloorLoop {
        UnderfloorLoop(roomID: roomID, name: name, areaSqm: area,
                       spacing: spacing, covering: covering,
                       flowTempOverride: flowOverride)
    }

    private func room(name: String, storey: Int?,
                      loops: [UnderfloorLoop]) -> Room {
        Room(name: name, floorArea: 20, height: 2.5,
             storey: storey, underfloorLoops: loops)
    }

    // MARK: - Nummerierung

    /// Zwei Räume, drei Kreise: die Abgänge müssen lückenlos 1, 2, 3
    /// durchnummeriert sein – über die Raumgrenze hinweg, in Raum- und
    /// Kreis-Reihenfolge.
    func testNumberingRunsAcrossRooms() {
        let badID = UUID()
        let wohnenID = UUID()
        let rooms = [
            room(name: "Wohnzimmer", storey: 0,
                 loops: [loop(roomID: wohnenID, name: "HK 1", area: 12),
                         loop(roomID: wohnenID, name: "HK 2", area: 10)]),
            room(name: "Bad", storey: 0,
                 loops: [loop(roomID: badID, name: "HK 1", area: 6)])
        ]
        let items = ManifoldPlanBuilder.build(rooms: rooms, settings: settings,
                                              demandPerRoom: [:])
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items.map { $0.abgang }, [1, 2, 3])
        // Gleiches Geschoss → alphabetisch: Bad vor Wohnzimmer.
        XCTAssertEqual(items[0].roomName, "Bad")
        XCTAssertEqual(items[0].loopName, "HK 1")
        XCTAssertEqual(items[1].roomName, "Wohnzimmer")
        XCTAssertEqual(items[1].loopName, "HK 1")
        XCTAssertEqual(items[2].roomName, "Wohnzimmer")
        XCTAssertEqual(items[2].loopName, "HK 2")
    }

    // MARK: - Sortierung

    /// Keller vor EG vor OG; ohne Geschossangabe wie EG behandelt; innerhalb
    /// eines Geschosses alphabetisch nach Raumname.
    func testSortingByStoreyThenName() {
        let rooms = [
            room(name: "Küche", storey: 1, loops: [loop(roomID: UUID(), area: 8)]),
            room(name: "Wohnen", storey: 0, loops: [loop(roomID: UUID(), area: 8)]),
            room(name: "Hobbyraum", storey: -1, loops: [loop(roomID: UUID(), area: 8)]),
            room(name: "Diele", storey: nil, loops: [loop(roomID: UUID(), area: 8)]),
            room(name: "Bad", storey: 0, loops: [loop(roomID: UUID(), area: 8)])
        ]
        let items = ManifoldPlanBuilder.build(rooms: rooms, settings: settings,
                                              demandPerRoom: [:])
        XCTAssertEqual(items.map { $0.roomName },
                       ["Hobbyraum", "Bad", "Diele", "Wohnen", "Küche"])
        XCTAssertEqual(items.map { $0.abgang }, [1, 2, 3, 4, 5])
    }

    // MARK: - Werte identisch mit dem Rechenkern

    /// Der Plan darf NICHTS neu rechnen: jede Zeile muss stellengenau die
    /// Werte des `UnderfloorHeating.check`-Ergebnisses tragen (gleiche
    /// Parameter: FBH-Vorlauf, Spreizung, Raumtemperatur-Rückfall 20 °C).
    func testValuesMatchUnderfloorCheck() {
        let roomID = UUID()
        let loops = [loop(roomID: roomID, name: "HK 1", area: 12,
                          spacing: .va15, covering: .fliesen),
                     loop(roomID: roomID, name: "HK 2", area: 9,
                          spacing: .va20, covering: .parkett)]
        var r = room(name: "Wohnzimmer", storey: 0, loops: loops)
        r.id = roomID
        let demand = 1500.0

        let items = ManifoldPlanBuilder.build(rooms: [r], settings: settings,
                                              demandPerRoom: [roomID: demand])
        let check = UnderfloorHeating.check(loops: loops, demandW: demand,
                                            roomTemp: 20,
                                            flowTemp: settings.underfloorFlowTemp,
                                            spreadK: settings.spreadK)

        XCTAssertEqual(items.count, check.loops.count)
        for (item, result) in zip(items, check.loops) {
            XCTAssertEqual(item.loopName, result.name)
            XCTAssertEqual(item.areaSqm, result.areaSqm, accuracy: 0.0001)
            XCTAssertEqual(item.pipeLengthM, result.pipeLengthM, accuracy: 0.0001)
            XCTAssertEqual(item.flowLPerMin, result.flowLPerMin, accuracy: 0.0001)
            XCTAssertEqual(item.flowTemp, result.flowTemp, accuracy: 0.0001)
            XCTAssertEqual(item.lengthWarning, result.warning)
        }
        // Verlegeabstand kommt aus dem Kreis selbst, nicht aus dem Ergebnis.
        XCTAssertEqual(items[0].spacingLabel, PipeSpacing.va15.label)
        XCTAssertEqual(items[1].spacingLabel, PipeSpacing.va20.label)
    }

    /// Handrechnungs-Anker (siehe UnderfloorHeatingTests): 20 m², VA 15,
    /// Fliesen, 35/28/20 → 202,48 kg/h → 3,375 l/min am Topmeter und
    /// 138,3 m Rohr.
    func testHandCalculatedTopmeterValue() {
        let roomID = UUID()
        var r = room(name: "Wohnzimmer", storey: 0,
                     loops: [loop(roomID: roomID, area: 20)])
        r.id = roomID
        let items = ManifoldPlanBuilder.build(rooms: [r], settings: settings,
                                              demandPerRoom: [roomID: 1600])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].flowLPerMin, 3.375, accuracy: 0.005)
        XCTAssertEqual(items[0].pipeLengthM, 138.333, accuracy: 0.01)
        XCTAssertEqual(items[0].flowTemp, 35, accuracy: 0.0001)
    }

    // MARK: - Leere Eingaben

    /// Räume ohne Heizkreise erzeugen keine Zeilen; ganz ohne Räume kommt
    /// eine leere Liste – kein Absturz, keine Geister-Abgänge.
    func testRoomsWithoutLoopsYieldNothing() {
        let empty = ManifoldPlanBuilder.build(rooms: [], settings: settings,
                                              demandPerRoom: [:])
        XCTAssertTrue(empty.isEmpty)

        let rooms = [room(name: "Flur", storey: 0, loops: []),
                     Room(name: "Abstellraum", floorArea: 4, height: 2.5)]
        let items = ManifoldPlanBuilder.build(rooms: rooms, settings: settings,
                                              demandPerRoom: [:])
        XCTAssertTrue(items.isEmpty)

        // Gemischt: nur der Raum MIT Kreisen liefert Zeilen, Nummerierung
        // beginnt trotzdem bei 1.
        let mixed = ManifoldPlanBuilder.build(
            rooms: rooms + [room(name: "Bad", storey: 0,
                                 loops: [loop(roomID: UUID(), area: 6)])],
            settings: settings, demandPerRoom: [:])
        XCTAssertEqual(mixed.count, 1)
        XCTAssertEqual(mixed[0].abgang, 1)
        XCTAssertEqual(mixed[0].roomName, "Bad")
    }

    // MARK: - Vorlauf-Override je Kreis

    /// Ein Kreis mit eigener Vorlauftemperatur (eigener Mischer) steht mit
    /// SEINEM Wert im Plan, die übrigen mit dem Gebäudewert – exakt das
    /// Verhalten von `UnderfloorHeating.loopResult`.
    func testFlowTempOverridePerLoop() {
        let roomID = UUID()
        let loops = [loop(roomID: roomID, name: "HK 1", area: 10),
                     loop(roomID: roomID, name: "HK 2", area: 10,
                          flowOverride: 45)]
        var r = room(name: "Bad", storey: 0, loops: loops)
        r.id = roomID
        let items = ManifoldPlanBuilder.build(rooms: [r], settings: settings,
                                              demandPerRoom: [roomID: 800])
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].flowTemp, 35, accuracy: 0.0001)
        XCTAssertEqual(items[1].flowTemp, 45, accuracy: 0.0001)
        // Der wärmere Kreis gibt mehr ab und braucht deshalb mehr Durchfluss.
        XCTAssertGreaterThan(items[1].flowLPerMin, items[0].flowLPerMin)
    }

    // MARK: - Längenwarnung

    /// Die Längenwarnung des Rechenkerns wird unverändert durchgereicht:
    /// zu langer Kreis → „Kreis teilen“, kurzer Kreis → keine Warnung.
    func testLengthWarningIsPassedThrough() {
        let roomID = UUID()
        // 20 m² bei VA 15 = 138,3 m Rohr → über der kritischen Länge von 16×2.
        let loops = [loop(roomID: roomID, name: "HK 1", area: 20),
                     loop(roomID: roomID, name: "HK 2", area: 6)]
        var r = room(name: "Wohnzimmer", storey: 0, loops: loops)
        r.id = roomID
        let items = ManifoldPlanBuilder.build(rooms: [r], settings: settings,
                                              demandPerRoom: [roomID: 2000])
        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].lengthWarning?.contains("teilen") == true,
                      "Warnung fehlt oder falsch: \(items[0].lengthWarning ?? "nil")")
        XCTAssertNil(items[1].lengthWarning)
    }
}
