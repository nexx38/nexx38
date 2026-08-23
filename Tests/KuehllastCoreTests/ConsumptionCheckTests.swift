import XCTest
import Foundation
@testable import KuehllastCore

/// Tests für die Verbrauchs-Gegenprobe (Heizlast vs. realer Jahresverbrauch).
final class ConsumptionCheckTests: XCTestCase {

    /// Von Hand: 18.000 kWh Gas, 3 Personen → 18.000 − 2.400 = 15.600 kWh
    /// Heizanteil × 0,85 ÷ 1.900 h = 6,98 kW. Rechnung 12 kW → Faktor 1,72
    /// → „Rechnung zu hoch".
    func testHandExampleFlagsOversizedCalculation() throws {
        let r = try XCTUnwrap(ConsumptionCheck.check(annualKWh: 18000, dhwPersons: 3,
                                                     computedLoadW: 12000))
        XCTAssertEqual(r.dhwKWh, 2400, accuracy: 0.1)
        XCTAssertEqual(r.impliedLoadW, 6978.9, accuracy: 1)
        XCTAssertEqual(r.ratio, 1.719, accuracy: 0.01)
        XCTAssertEqual(r.verdict, .rechnungZuHoch)
        XCTAssertNotNil(r.advice)
    }

    /// Passende Rechnung: 7 kW berechnet bei 6,98 kW aus Verbrauch → plausibel.
    func testMatchingCalculationIsPlausible() throws {
        let r = try XCTUnwrap(ConsumptionCheck.check(annualKWh: 18000, dhwPersons: 3,
                                                     computedLoadW: 7000))
        XCTAssertEqual(r.verdict, .plausibel)
        XCTAssertNil(r.advice)
    }

    /// Rechnung weit UNTER dem Verbrauch → „zu niedrig" (fehlende Räume o. ä.).
    func testUndersizedCalculationIsFlagged() throws {
        let r = try XCTUnwrap(ConsumptionCheck.check(annualKWh: 18000, dhwPersons: 3,
                                                     computedLoadW: 4000))
        XCTAssertEqual(r.verdict, .rechnungZuNiedrig)
    }

    /// Bandgrenzen: genau 1,3 bzw. 0,7 sind noch plausibel (kein > / <-Dreher).
    func testToleranceBandEdges() throws {
        let implied = 15600.0 * 0.85 / 1900.0 * 1000.0
        let high = try XCTUnwrap(ConsumptionCheck.check(annualKWh: 18000, dhwPersons: 3,
                                                        computedLoadW: implied * 1.3))
        XCTAssertEqual(high.verdict, .plausibel)
        let low = try XCTUnwrap(ConsumptionCheck.check(annualKWh: 18000, dhwPersons: 3,
                                                       computedLoadW: implied * 0.7))
        XCTAssertEqual(low.verdict, .plausibel)
    }

    /// Unsinnige Eingaben liefern nil statt Unsinnszahlen: kein Verbrauch,
    /// keine Rechenlast, Warmwasser übersteigt den Gesamtverbrauch.
    func testInvalidInputsReturnNil() {
        XCTAssertNil(ConsumptionCheck.check(annualKWh: 0, dhwPersons: 3, computedLoadW: 8000))
        XCTAssertNil(ConsumptionCheck.check(annualKWh: 18000, dhwPersons: 3, computedLoadW: 0))
        XCTAssertNil(ConsumptionCheck.check(annualKWh: 2000, dhwPersons: 4, computedLoadW: 8000),
                     "3.200 kWh Warmwasser > 2.000 kWh Gesamt → keine Aussage")
    }

    /// Personen zählen nicht negativ, und eigene Stunden/Wirkungsgrade greifen.
    func testCustomParameters() throws {
        let r = try XCTUnwrap(ConsumptionCheck.check(annualKWh: 20000, dhwPersons: -2,
                                                     computedLoadW: 9000,
                                                     fullLoadHours: 2100,
                                                     efficiency: 0.95))
        XCTAssertEqual(r.dhwKWh, 0, accuracy: 0.001)
        XCTAssertEqual(r.impliedLoadW, 20000.0 * 0.95 / 2100.0 * 1000.0, accuracy: 0.5)
    }
}
