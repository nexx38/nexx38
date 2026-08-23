import XCTest
import Foundation
@testable import KuehllastCore

/// Tests für das Funktionsheizen nach DIN EN 1264-4: Stufenfolge (3 Tage
/// 25 °C, dann 4 Tage maximale Auslegungs-Vorlauftemperatur), Klammerung
/// auf mindestens 25 °C und lückenlose Tageszählung.
final class ScreedHeatUpTests: XCTestCase {

    // MARK: - Stufenfolge

    /// Normablauf: genau zwei Stufen, Tage 1–3 konstant 25 °C, danach
    /// Tage 4–7 mit der Auslegungs-Vorlauftemperatur.
    func testStepSequence() {
        let steps = ScreedHeatUp.steps(designFlowTemp: 40)
        XCTAssertEqual(steps.count, 2)
        XCTAssertEqual(steps[0].dayFrom, 1)
        XCTAssertEqual(steps[0].dayTo, 3)
        XCTAssertEqual(steps[1].dayFrom, 4)
        XCTAssertEqual(steps[1].dayTo, 7)
    }

    /// Die Temperaturen der beiden Stufen: erst 25 °C, dann der
    /// Auslegungswert – nie andersherum.
    func testStepTemperatures() {
        let steps = ScreedHeatUp.steps(designFlowTemp: 40)
        XCTAssertEqual(steps[0].flowTemp, 25, accuracy: 0.0001)
        XCTAssertEqual(steps[1].flowTemp, 40, accuracy: 0.0001)
        // Andere Auslegung, gleiche Logik.
        XCTAssertEqual(ScreedHeatUp.steps(designFlowTemp: 35)[1].flowTemp,
                       35, accuracy: 0.0001)
        // Das Label der zweiten Stufe nennt den Auslegungswert.
        XCTAssertTrue(steps[1].label.contains("40"),
                      "Label muss die Auslegungstemperatur nennen: \(steps[1].label)")
    }

    // MARK: - Klammerung auf mindestens 25 °C

    /// Auslegung unter 25 °C (sehr gut gedämmtes Gebäude): die zweite Stufe
    /// fährt trotzdem 25 °C – und das Label sagt es ausdrücklich.
    func testDesignBelow25IsClampedAndLabelled() {
        let steps = ScreedHeatUp.steps(designFlowTemp: 22)
        XCTAssertEqual(steps[1].flowTemp, 25, accuracy: 0.0001)
        XCTAssertTrue(steps[1].label.contains("25"),
                      "Label muss die Mindesttemperatur nennen: \(steps[1].label)")
        XCTAssertTrue(steps[1].label.contains("22"),
                      "Label muss die (zu niedrige) Auslegung nennen: \(steps[1].label)")

        // Exakt 25 °C ist keine Klammerung – normales Label ohne Sonderhinweis.
        let exact = ScreedHeatUp.steps(designFlowTemp: 25)
        XCTAssertEqual(exact[1].flowTemp, 25, accuracy: 0.0001)
        XCTAssertFalse(exact[1].label.contains("liegt unter"))
    }

    /// Keine Stufe darf je unter 25 °C liegen – egal welche Auslegung.
    func testNoStepBelow25() {
        for design in [0.0, 20.0, 25.0, 30.0, 45.0, 55.0] {
            for step in ScreedHeatUp.steps(designFlowTemp: design) {
                XCTAssertGreaterThanOrEqual(step.flowTemp, 25,
                                            "Stufe unter 25 °C bei Auslegung \(design)")
            }
        }
    }

    // MARK: - Lückenlose Tageszählung

    /// Die Stufen müssen bei Tag 1 beginnen, nahtlos aneinanderschließen
    /// und alle 7 Protokolltage abdecken – jede Lücke wäre eine leere
    /// Zeile im unterschriebenen Nachweis.
    func testDaysAreGapless() {
        let steps = ScreedHeatUp.steps(designFlowTemp: 38)
        XCTAssertEqual(steps.first?.dayFrom, 1)
        XCTAssertEqual(steps.last?.dayTo, ScreedHeatUp.totalDays)
        XCTAssertEqual(ScreedHeatUp.totalDays, 7)
        for index in 1..<steps.count {
            XCTAssertEqual(steps[index].dayFrom, steps[index - 1].dayTo + 1,
                           "Lücke oder Überlappung zwischen Stufe \(index - 1) und \(index)")
        }
        for step in steps {
            XCTAssertLessThanOrEqual(step.dayFrom, step.dayTo)
        }
    }

    /// Der Tages-Helfer (für die Protokollzeilen im PDF): jeder Tag 1–7
    /// liefert die Temperatur seiner Stufe, Tag 0 und Tag 8 nichts.
    func testFlowTempPerDay() {
        for day in 1...3 {
            XCTAssertEqual(ScreedHeatUp.flowTemp(day: day, designFlowTemp: 40) ?? .nan,
                           25, accuracy: 0.0001, "Tag \(day)")
        }
        for day in 4...7 {
            XCTAssertEqual(ScreedHeatUp.flowTemp(day: day, designFlowTemp: 40) ?? .nan,
                           40, accuracy: 0.0001, "Tag \(day)")
        }
        XCTAssertNil(ScreedHeatUp.flowTemp(day: 0, designFlowTemp: 40))
        XCTAssertNil(ScreedHeatUp.flowTemp(day: 8, designFlowTemp: 40))
    }

    // MARK: - Hinweistext

    /// Der Fräs-Hinweis gehört aufs Protokoll: Herstellervorgaben und
    /// Nachweis-Funktion müssen genannt sein.
    func testHinweisFraesen() {
        XCTAssertFalse(ScreedHeatUp.hinweisFraesen.isEmpty)
        XCTAssertTrue(ScreedHeatUp.hinweisFraesen.contains("Systemherstellers"))
        XCTAssertTrue(ScreedHeatUp.hinweisFraesen.contains("Bodenleger"))
    }
}
