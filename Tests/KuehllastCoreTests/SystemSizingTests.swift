import XCTest
@testable import KuehllastCore

/// Tests für WP-Auslegung, Multisplit-Planung, Heizkörper-Check und
/// hydraulischen Abgleich.
final class SystemSizingTests: XCTestCase {

    // MARK: - Wärmepumpe

    func testHeatPumpRecommendation() {
        // 8000 W Heizlast + 3 Personen (750 W WW), 2 h Sperrzeit (Faktor 1,0909)
        // → (8000+750)·1,0909 = 9545 W → 9,55 kW → nächste Größe 10 kW.
        let r = HeatPumpSizing.recommend(heatingLoadW: 8000, dhwPersons: 3, blockingHours: 2)
        XCTAssertEqual(r.dhwW, 750, accuracy: 0.01)
        XCTAssertEqual(r.blockingFactor, 24.0 / 22.0, accuracy: 0.0001)
        XCTAssertEqual(r.requiredKW, 9.545, accuracy: 0.01)
        XCTAssertEqual(r.suggestedKW, 10, accuracy: 0.001)
    }

    func testHeatPumpNoBlockingNoDHW() {
        let r = HeatPumpSizing.recommend(heatingLoadW: 5500, dhwPersons: 0, blockingHours: 0)
        XCTAssertEqual(r.requiredKW, 5.5, accuracy: 0.001)
        XCTAssertEqual(r.suggestedKW, 6, accuracy: 0.001)
    }

    // MARK: - Multisplit

    func testMultiSplitPlan() {
        let plan = MultiSplitSizing.plan(rooms: [("Wohnen", 1800), ("Schlafen", 2600)],
                                         simultaneity: 0.8)
        XCTAssertEqual(plan.indoorUnits[0].unitKW, 2.0, accuracy: 0.001)
        XCTAssertEqual(plan.indoorUnits[1].unitKW, 3.5, accuracy: 0.001)
        XCTAssertEqual(plan.indoorTotalKW, 5.5, accuracy: 0.001)
        XCTAssertEqual(plan.outdoorRequiredKW, 4.4, accuracy: 0.05)
    }

    // MARK: - Heizkörper

    func testRadiatorNormAndReducedPower() {
        // Typ 22, 1,0 × 0,6 m = 0,6 m² → Norm 1020 W (75/65/20).
        // Bei 55/45 und 20 °C Raum: Übertemperatur 30 K → Faktor (30/50)^1,3 ≈ 0,515.
        let rad = Radiator(type: .typ22, widthM: 1.0, heightM: 0.6)
        XCTAssertEqual(rad.normPower, 1020, accuracy: 0.5)
        XCTAssertEqual(rad.power(flow: 55, ret: 45, roomTemp: 20), 525, accuracy: 5)
    }

    func testRadiatorCheckVerdicts() {
        let ok = RadiatorCheckResult(capacity: 1100, demand: 1000)
        XCTAssertEqual(ok.verdict, .ausreichend)
        let knapp = RadiatorCheckResult(capacity: 900, demand: 1000)
        XCTAssertEqual(knapp.verdict, .knapp)
        let klein = RadiatorCheckResult(capacity: 500, demand: 1000)
        XCTAssertEqual(klein.verdict, .zuKlein)
    }

    // MARK: - Hydraulischer Abgleich

    func testValvePreset() {
        // 800 W bei 10 K Spreizung → 68,8 kg/h; kv = 0,0688/√0,1 ≈ 0,218 → Stufe 3.
        let p = HydraulicBalancing.preset(loadW: 800, spreadK: 10)
        XCTAssertEqual(p.flowKgPerH, 68.8, accuracy: 0.1)
        XCTAssertEqual(p.kvNeeded, 0.218, accuracy: 0.005)
        XCTAssertEqual(p.preset, 3)
    }

    func testValvePresetHugeLoadExceedsScale() {
        let p = HydraulicBalancing.preset(loadW: 20000, spreadK: 5)
        XCTAssertNil(p.preset)
        XCTAssertEqual(p.presetLabel, "> Stufe 8")
    }

    // MARK: - Abwärtskompatibilität

    func testRoomDecodesWithoutRadiators() throws {
        let room = Room(floorArea: 20, height: 2.5)
        var dict = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(room)) as! [String: Any]
        dict.removeValue(forKey: "radiators")
        let data = try JSONSerialization.data(withJSONObject: dict)
        let decoded = try JSONDecoder().decode(Room.self, from: data)
        XCTAssertNil(decoded.radiators)
    }

    func testBuildingSettingsDecodeWithMissingKeys() throws {
        let decoded = try JSONDecoder().decode(BuildingSettings.self,
                                               from: "{}".data(using: .utf8)!)
        XCTAssertEqual(decoded.dhwPersons, 3)
        XCTAssertEqual(decoded.flowTemp, 55, accuracy: 0.001)
        XCTAssertEqual(decoded.simultaneity, 0.8, accuracy: 0.001)
        XCTAssertTrue(decoded.gasWithStorage,
                      "Alte Dateien ohne das Feld fallen auf Speicherbetrieb zurück")
    }

    // MARK: - Heizkörper-Vorschlag

    /// Von Hand: Faktor (30/50)^1,3 = 0,5148 bei 55/45/20. Typ 11, 0,6 m
    /// hoch → 324,3 W je Meter. 300 W Bedarf → 0,93 m → Raster 1,0 m.
    func testRadiatorSuggestSmallLoadPicksSlimType() throws {
        let s = try XCTUnwrap(RadiatorSizing.suggest(demandW: 300, flow: 55, ret: 45,
                                                     roomTemp: 20))
        XCTAssertEqual(s.type, .typ11)
        XCTAssertEqual(s.widthM, 1.0, accuracy: 0.001)
        XCTAssertEqual(s.count, 1)
        XCTAssertGreaterThanOrEqual(s.totalPowerW, 300)
    }

    /// 1000 W: Typ 11 bräuchte 3,08 m, Typ 21 2,4 m – beides über der
    /// 2-m-Wunschlänge; Typ 22 kommt mit 2,0 m aus (1050 W).
    func testRadiatorSuggestClimbsLadderWhenTooLong() throws {
        let s = try XCTUnwrap(RadiatorSizing.suggest(demandW: 1000, flow: 55, ret: 45,
                                                     roomTemp: 20))
        XCTAssertEqual(s.type, .typ22)
        XCTAssertEqual(s.widthM, 2.0, accuracy: 0.001)
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.powerPerRadiatorW, 1050.09, accuracy: 0.5)
    }

    /// 4000 W sprengen auch Typ 33 (5,5 m nötig) → 3 gleiche Körper
    /// à 1,9 m, zusammen 4137 W ≥ Bedarf.
    func testRadiatorSuggestSplitsIntoMultiple() throws {
        let s = try XCTUnwrap(RadiatorSizing.suggest(demandW: 4000, flow: 55, ret: 45,
                                                     roomTemp: 20))
        XCTAssertEqual(s.type, .typ33)
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.widthM, 1.9, accuracy: 0.001)
        XCTAssertLessThanOrEqual(s.widthM, 2.0)
        XCTAssertGreaterThanOrEqual(s.totalPowerW, 4000)
    }

    /// Winzige Last: unter die Mindest-Baulänge 0,4 m geht kein Vorschlag.
    func testRadiatorSuggestClampsToMinimumLength() throws {
        let s = try XCTUnwrap(RadiatorSizing.suggest(demandW: 50, flow: 55, ret: 45,
                                                     roomTemp: 20))
        XCTAssertEqual(s.widthM, 0.4, accuracy: 0.001)
        XCTAssertEqual(s.count, 1)
    }

    /// Keine Last oder kein nutzbarer Wärmestrom (Mitteltemperatur unter
    /// Raumtemperatur) → kein Vorschlag statt Unsinnszahlen.
    func testRadiatorSuggestRefusesImpossibleInput() {
        XCTAssertNil(RadiatorSizing.suggest(demandW: 0, flow: 55, ret: 45, roomTemp: 20))
        XCTAssertNil(RadiatorSizing.suggest(demandW: 800, flow: 24, ret: 20, roomTemp: 24))
    }

    // MARK: - Gas-Brennwert

    /// Kombitherme im sanierten Altbau: 8 kW Heizlast, aber die Dusche
    /// verlangt 24 kW → Empfehlung 25 kW, und das Gerät „weiß", dass das
    /// Warmwasser die Größe bestimmt hat.
    func testGasCombiDhwGovernsSmallLoad() {
        let r = GasBoilerSizing.recommend(heatingLoadW: 8000, dhwPersons: 3,
                                          withStorage: false)
        XCTAssertEqual(r.requiredKW, 24, accuracy: 0.001)
        XCTAssertEqual(r.suggestedKW, 25, accuracy: 0.001)
        XCTAssertTrue(r.dhwGoverns)
        XCTAssertNil(r.storageLiters)
    }

    /// Große Heizlast über der Zapfleistung: die Heizlast gewinnt.
    func testGasCombiLargeLoadGoverns() {
        let r = GasBoilerSizing.recommend(heatingLoadW: 28000, dhwPersons: 3,
                                          withStorage: false)
        XCTAssertEqual(r.requiredKW, 28, accuracy: 0.001)
        XCTAssertEqual(r.suggestedKW, 30, accuracy: 0.001)
        XCTAssertFalse(r.dhwGoverns)
    }

    /// Speicherbetrieb mit Vorrangschaltung: das Gerät muss nur die
    /// Heizlast können – 9,4 kW → kleinste passende Marktgröße 11 kW
    /// (Vitodens-Reihe beginnt dort); Speicher für 4 Personen = 160 l.
    func testGasWithStorageUsesHeatingLoadAndSizesStorage() {
        let r = GasBoilerSizing.recommend(heatingLoadW: 9400, dhwPersons: 4,
                                          withStorage: true)
        XCTAssertEqual(r.requiredKW, 9.4, accuracy: 0.001)
        XCTAssertEqual(r.suggestedKW, 11, accuracy: 0.001)
        XCTAssertFalse(r.dhwGoverns)
        XCTAssertEqual(r.storageLiters ?? 0, 160, accuracy: 0.001)
    }

    /// Takt-Faustregel: Mindestleistung des Geräts soll ≤ 30 % der
    /// Heizlast sein – bei 8 kW Heizlast also ≤ 2,4 kW. Negative Last
    /// darf keinen negativen Grenzwert liefern.
    func testGasModulationFloor() {
        let r = GasBoilerSizing.recommend(heatingLoadW: 8000, dhwPersons: 3,
                                          withStorage: true)
        XCTAssertEqual(r.modulationFloorKW, 2.4, accuracy: 0.001)
        let leer = GasBoilerSizing.recommend(heatingLoadW: -500, dhwPersons: 3,
                                             withStorage: true)
        XCTAssertEqual(leer.modulationFloorKW, 0, accuracy: 0.001)
    }

    /// Kleiner Haushalt: unter 3 Personen greift das Mindestvolumen 120 l –
    /// kleinere indirekt beheizte Speicher gibt es praktisch nicht.
    func testGasStorageMinimumVolume() {
        let r = GasBoilerSizing.recommend(heatingLoadW: 6000, dhwPersons: 1,
                                          withStorage: true)
        XCTAssertEqual(r.storageLiters ?? 0, 120, accuracy: 0.001)
    }

    /// Jenseits der Größenliste wird auf volle 5 kW aufgerundet, und
    /// negative Heizlast (leeres Projekt) stürzt nicht ab.
    func testGasEdgeCases() {
        let big = GasBoilerSizing.recommend(heatingLoadW: 42000, dhwPersons: 3,
                                            withStorage: true)
        XCTAssertEqual(big.suggestedKW, 45, accuracy: 0.001)

        let empty = GasBoilerSizing.recommend(heatingLoadW: -500, dhwPersons: 0,
                                              withStorage: false)
        XCTAssertEqual(empty.requiredKW, 24, accuracy: 0.001)
        XCTAssertEqual(empty.suggestedKW, 25, accuracy: 0.001)
    }
}
