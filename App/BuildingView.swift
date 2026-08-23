import SwiftUI
import UIKit
import KuehllastCore

/// Gebäude-/Anlagen-Bildschirm: Wärmepumpen-Auslegung, Multisplit-Klima,
/// Heizkörper-Check und hydraulischer Abgleich über alle Räume – plus der
/// Gesamtbericht als EIN PDF.
struct BuildingView: View {
    @EnvironmentObject var store: RoomStore
    @State private var pdfURL: URL?
    @State private var vdzURL: URL?

    private var wpAccent: Color { Color(red: 0.9, green: 0.4, blue: 0.1) }
    private var gasAccent: Color { Color(red: 0.15, green: 0.5, blue: 0.85) }
    private var acAccent: Color { Color(red: 0.33, green: 0.29, blue: 0.72) }

    private var heatingTotal: Double {
        store.currentRooms.reduce(0.0) { $0 + HeatingLoadCalculator().calculate($1).total }
    }
    private var coolingLoads: [(name: String, coolingLoadW: Double)] {
        store.currentRooms.map { room in
            let region = ClimateRegion.region(id: room.climateRegionID)
            return (room.name, CoolingLoadCalculator(region: region).calculate(room).total)
        }
    }
    private var heatPump: HeatPumpRecommendation {
        HeatPumpSizing.recommend(heatingLoadW: heatingTotal,
                                 dhwPersons: store.building.dhwPersons,
                                 blockingHours: store.building.blockingHours)
    }
    private var gasBoiler: GasBoilerRecommendation {
        GasBoilerSizing.recommend(heatingLoadW: heatingTotal,
                                  dhwPersons: store.building.dhwPersons,
                                  withStorage: store.building.gasWithStorage)
    }
    private var multiSplit: MultiSplitPlan {
        MultiSplitSizing.plan(rooms: coolingLoads,
                              simultaneity: store.building.simultaneity)
    }

    /// Gebäudeweite Prüfung: Baujahr-Klasse gesetzt? Welche Räume haben noch
    /// rote Funde? – damit niemand bei der Anlagenauslegung auf ungeprüften
    /// Räumen aufbaut.
    private struct RoomErrorCount: Identifiable {
        let id: UUID          // Room.id – zwei gleichnamige Räume bleiben unterscheidbar
        let name: String
        let count: Int
    }

    private var roomsWithErrors: [RoomErrorCount] {
        store.currentRooms.compactMap { room in
            let demand = HeatingLoadCalculator().calculate(room).total > 0
            let errors = RoomAudit.findings(for: room, hasHeatingDemand: demand)
                .filter { $0.severity == .fehler }.count
            return errors > 0 ? RoomErrorCount(id: room.id, name: room.name, count: errors) : nil
        }
    }

    var body: some View {
        Form {
            Section {
                if store.building.components.era == nil {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                        Text("Baujahr-Klasse nicht gesetzt – Bauteilwerte stehen auf Neubau-Standard. Unten bei „Bauteile“ wählen und auf alle Räume übertragen.")
                            .font(.footnote)
                    }
                    .listRowBackground(Color.red.opacity(0.10))
                }
                if store.currentRooms.isEmpty {
                    Text("Noch keine Räume im Projekt.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if roomsWithErrors.isEmpty {
                    Label("Alle \(store.currentRooms.count) Räume ohne rote Funde.", systemImage: "checkmark.seal.fill")
                        .font(.subheadline).foregroundStyle(.green)
                } else {
                    ForEach(roomsWithErrors) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text("\(item.name): \(item.count) Fehler in der Raumprüfung – Raum öffnen und beheben.")
                                .font(.footnote)
                        }
                        .listRowBackground(Color.orange.opacity(0.10))
                    }
                }
            } header: {
                Text("Automatische Prüfung")
            }

            Section {
                Stepper(value: $store.building.dhwPersons, in: 0...12) {
                    Text("Personen (Warmwasser): \(store.building.dhwPersons)")
                }
                SettingStepper(label: "EVU-Sperrzeit", value: $store.building.blockingHours,
                               unit: "h", step: 1, range: 0...6, decimals: 0)
                SettingStepper(label: "Vorlauf Heizkörper", value: $store.building.flowTemp,
                               unit: "°C", step: 5, range: 30...75, decimals: 0)
                SettingStepper(label: "Rücklauf Heizkörper", value: $store.building.returnTemp,
                               unit: "°C", step: 5, range: 25...65, decimals: 0)
                SettingStepper(label: "Vorlauf Fußboden", value: $store.building.underfloorFlowTemp,
                               unit: "°C", step: 1, range: 25...50, decimals: 0)
                SettingStepper(label: "Rücklauf Fußboden", value: $store.building.underfloorReturnTemp,
                               unit: "°C", step: 1, range: 20...45, decimals: 0)
                SettingStepper(label: "Spreizung Abgleich", value: $store.building.spreadK,
                               unit: "K", step: 1, range: 5...20, decimals: 0)
                SettingStepper(label: "Gleichzeitigkeit Klima", value: $store.building.simultaneity,
                               unit: "", step: 0.05, range: 0.5...1.0, decimals: 2)
            } header: {
                Text("Anlagen-Einstellungen")
            } footer: {
                Text("Heizkörper und Fußbodenheizung laufen in derselben Anlage mit unterschiedlichen Temperaturen – deshalb zwei Paare.")
            }

            componentsSection

            Section {
                row("Heizlast Gebäude", String(format: "%.0f W", heatingTotal.rounded()))
                row("Warmwasser-Zuschlag", String(format: "+ %.0f W", heatPump.dhwW))
                row("Sperrzeit-Faktor", String(format: "× %.2f", heatPump.blockingFactor))
                row("Erforderlich", String(format: "%.1f kW", heatPump.requiredKW))
                HStack {
                    Image(systemName: "heat.waves")
                        .foregroundStyle(wpAccent)
                    Text("Empfehlung")
                    Spacer()
                    Text(String(format: "%.0f-kW-Wärmepumpe", heatPump.suggestedKW))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(wpAccent)
                }
            } header: {
                Text("Wärmepumpen-Auslegung")
            } footer: {
                Text("Überschlägig nach VDI 4645 (Heizlast + Warmwasser, hochgerechnet um die Sperrzeit). Bivalenzpunkt und Modulation klärt die Fachplanung.")
            }

            Section {
                HStack {
                    Text("Jahresverbrauch")
                    Spacer()
                    TextField("kWh", value: Binding(
                        get: { store.building.annualConsumptionKWh ?? 0 },
                        set: { store.building.annualConsumptionKWh = $0 > 0 ? $0 : nil }),
                              format: .number)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                    Text("kWh").foregroundStyle(.secondary)
                }
                if let kwh = store.building.annualConsumptionKWh,
                   let check = ConsumptionCheck.check(annualKWh: kwh,
                                                      dhwPersons: store.building.dhwPersons,
                                                      computedLoadW: heatingTotal) {
                    row("Warmwasser-Abzug", String(format: "− %.0f kWh (%d Pers.)",
                                                   check.dhwKWh, store.building.dhwPersons))
                    row("Ist-Heizlast aus Verbrauch", String(format: "≈ %.1f kW", check.impliedLoadW / 1000))
                    HStack {
                        Text("Berechnung ÷ Verbrauch")
                        Spacer()
                        Text(String(format: "× %.2f", check.ratio))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(check.verdict == .plausibel ? .green : .red)
                    }
                    if let advice = check.advice {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            Text(advice).font(.footnote)
                        }
                        .listRowBackground(Color.red.opacity(0.10))
                    } else {
                        Label("Berechnung passt zum realen Verbrauch.", systemImage: "checkmark.seal.fill")
                            .font(.subheadline).foregroundStyle(.green)
                    }
                } else if store.building.annualConsumptionKWh != nil {
                    Text("Keine Aussage möglich – Verbrauch zu klein für die Personenzahl oder noch keine Räume erfasst.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("Verbrauchs-Gegenprobe")
            } footer: {
                Text(String(format: "Gasrechnung der letzten Jahre gemittelt eintragen (m³ Gas × %.0f = kWh; Heizöl: Liter × 10). Rechnung: (Verbrauch − Warmwasser) × Kesselwirkungsgrad %.0f %% ÷ %.0f Vollbenutzungsstunden. Das ist der anerkannte Plausibilitätsweg – weicht die Norm-Rechnung stark ab, steckt fast immer ein Eingabefehler dahinter.",
                            ConsumptionCheck.kwhPerCubicMeterGas,
                            ConsumptionCheck.defaultEfficiency * 100,
                            ConsumptionCheck.defaultFullLoadHours))
            }

            Section {
                if heatingTotal <= 0 {
                    Text("Erst Räume mit Heizlast erfassen – ohne Gebäudeheizlast keine Gerätempfehlung.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Toggle("Warmwasser über Speicher", isOn: $store.building.gasWithStorage)
                    row("Heizlast Gebäude", String(format: "%.0f W", heatingTotal.rounded()))
                    if store.building.gasWithStorage {
                        if let liters = gasBoiler.storageLiters {
                            row("Speicher-Empfehlung",
                                String(format: "≈ %.0f l (%d Pers.)", liters, store.building.dhwPersons))
                        }
                    } else {
                        row("Zapf-Spitzenlast (Dusche)",
                            String(format: "%.0f kW", GasBoilerSizing.dhwCombiKW))
                    }
                    row("Modulation bis mind.", String(format: "≤ %.1f kW herunter", gasBoiler.modulationFloorKW))
                    HStack {
                        Image(systemName: "flame")
                            .foregroundStyle(gasAccent)
                        Text("Empfehlung")
                        Spacer()
                        // Kombigeräte tragen ZWEI Leistungen (Heizen/Warmwasser)
                        // – die Empfehlung benennt ausdrücklich, welche gemeint
                        // ist, sonst wird das falsche Gerät bestellt.
                        Text(store.building.gasWithStorage
                             ? String(format: "ab %.0f kW Heizleistung", gasBoiler.suggestedKW)
                             : String(format: "Kombi ab %.0f kW Zapfleistung", gasBoiler.suggestedKW))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(gasAccent)
                    }
                    if gasBoiler.dhwGoverns {
                        Text("Hier bestimmt die Warmwasser-Zapfleistung die Gerätegröße, nicht die Heizlast – fürs Heizen moduliert das Gerät weit herunter.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if store.building.returnTemp >= 55 {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            Text(String(format: "Rücklauf %.0f °C liegt über dem Abgastaupunkt (~55 °C): praktisch kein Brennwertnutzen, das Gerät liefe wie ein Heizwertkessel. Rücklauf absenken – Heizkörper-Check nutzen.",
                                        store.building.returnTemp))
                                .font(.footnote)
                        }
                        .listRowBackground(Color.red.opacity(0.12))
                    } else if store.building.returnTemp >= 50 {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            Text(String(format: "Rücklauf %.0f °C: Brennwertnutzen nur eingeschränkt – spürbar wird er erst unter ~50 °C, ideal sind 30–35 °C (Fußbodenheizung).",
                                        store.building.returnTemp))
                                .font(.footnote)
                        }
                        .listRowBackground(Color.orange.opacity(0.12))
                    }
                }
            } header: {
                Text("Gas-Brennwert (Alternative)")
            } footer: {
                Text("Ohne Sperrzeit-Faktor. Eine Kombitherme bedient nur eine Zapfstelle gleichzeitig – ab zwei Bädern Speicher wählen; bei Badewanne eine Speicherstufe größer, Mindest-Ladeleistung laut Speicherdatenblatt beachten. ⚠️ Vor Einbau einer neuen Gasheizung gilt die gesetzliche Beratungspflicht (GModG, früher § 71 GEG); kommunale Wärmeplanung prüfen – in ausgewiesenen Wärmenetz-Gebieten ist reines Erdgas ggf. unzulässig, steigende Biomethan-Pflichtanteile einplanen. Herstellerunterlagen bleiben maßgebend.")
            }

            Section {
                ForEach(multiSplit.indoorUnits, id: \.roomName) { unit in
                    HStack {
                        Text(unit.roomName)
                        Spacer()
                        Text(String(format: "%.0f W → %.1f kW", unit.coolingLoadW.rounded(), unit.unitKW))
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Image(systemName: "air.conditioner.horizontal")
                        .foregroundStyle(acAccent)
                    Text("Außengerät")
                    Spacer()
                    Text(String(format: "ab %.1f kW", multiSplit.outdoorRequiredKW))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(acAccent)
                }
            } header: {
                Text("Klima / Multisplit")
            } footer: {
                Text(String(format: "Innengeräte-Summe %.1f kW × Gleichzeitigkeit %.2f. Bei nur einem Raum gilt die Einzelgerät-Empfehlung.",
                            multiSplit.indoorTotalKW, multiSplit.simultaneity))
            }

            radiatorSection
            underfloorSection
            fundingSection

            Section {
                if roomsWithRadiators.isEmpty {
                    Text("Heizkörper in den Räumen erfassen, dann erscheinen hier Volumenstrom und Ventil-Voreinstellung je Heizkörper.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(roomsWithRadiators, id: \.room.id) { entry in
                        ForEach(Array(entry.presets.enumerated()), id: \.offset) { index, item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(entry.room.name) · HK \(index + 1)")
                                        .font(.subheadline)
                                    Text(item.radiator.type.label)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    let selection = valveSelection(flowKgPerH: item.preset.flowKgPerH)
                                    Text(selection?.settingLabel ?? item.preset.presetLabel)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(selection?.isUsable == false ? .red : .primary)
                                    Text(String(format: "%.0f kg/h", item.preset.flowKgPerH))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let hint = selection?.hint {
                                        Text(hint)
                                            .font(.caption2)
                                            .foregroundStyle(.orange)
                                            .multilineTextAlignment(.trailing)
                                    }
                                }
                            }
                        }
                    }
                }
                valvePicker
            } header: {
                Text("Hydraulischer Abgleich (Verfahren B)")
            } footer: {
                Text(selectedValve.map {
                    "Voreinstellwerte für \($0.displayName) – \($0.quality.label), Quelle: \($0.source). Regeldifferenz \(Int($0.controlDeviationK)) K."
                } ?? "Ohne Ventilauswahl werden generische Stufen gezeigt. Wähle dein Fabrikat, dann stehen hier die Werte aus dem Herstellerdatenblatt.")
            }
        }
        .navigationTitle("Gebäude / Anlage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let pdfURL {
                    ShareLink(item: pdfURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
            // Die Dezimal-Tastatur hat keinen eigenen Schließen-Knopf.
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Fertig") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
                }
            }
        }
        .task {
            regeneratePDFs()
        }
        .onChange(of: store.building) { _, _ in
            // Rücklauf muss unter dem Vorlauf bleiben (sonst Unsinnswerte).
            if store.building.returnTemp >= store.building.flowTemp {
                store.building.returnTemp = max(25, store.building.flowTemp - 10)
            }
            // Entprellt: bei vollen Projekten dauert die PDF-Erzeugung spürbar –
            // ohne Bremse ruckelt jeder einzelne Stepper-Tipp (Feld-Befund).
            pdfDebounce?.cancel()
            pdfDebounce = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled else { return }
                regeneratePDFs()
            }
        }
    }

    @State private var pdfDebounce: Task<Void, Never>?
    @State private var manifoldURL: URL?
    @State private var heatUpURL: URL?

    private func regeneratePDFs() {
        pdfURL = BuildingPDFReport.generate(rooms: store.currentRooms, settings: store.building,
                                            project: store.currentProject)
        vdzURL = VdZPDFReport.generate(rooms: store.currentRooms, settings: store.building,
                                       project: store.currentProject)
        if store.currentRooms.contains(where: { !($0.underfloorLoops ?? []).isEmpty }) {
            manifoldURL = ManifoldPlanPDF.generate(rooms: store.currentRooms,
                                                   settings: store.building,
                                                   project: store.currentProject)
            heatUpURL = ScreedHeatUpPDF.generate(settings: store.building,
                                                 project: store.currentProject)
        } else {
            manifoldURL = nil
            heatUpURL = nil
        }
    }

    // MARK: - Förderunterlagen (VdZ / BEG)

    private var vdzReport: VdZReport {
        VdZReportBuilder.build(rooms: store.currentRooms, settings: store.building)
    }

    @ViewBuilder
    private var fundingSection: some View {
        Section {
            ComponentField(label: "Beheizte Wohnfläche (Unterlagen)",
                           value: $store.building.vdz.totalLivingAreaSqm, unit: "m²")
            Toggle("Ausdehnungsgefäß geprüft", isOn: $store.building.vdz.expansionVesselChecked)
            ComponentField(label: "Fülldruck", value: $store.building.vdz.fillPressureBar, unit: "bar")
            ComponentField(label: "Vordruck AG", value: $store.building.vdz.vesselPrePressureBar, unit: "bar")
            ComponentField(label: "Enddruck AG", value: $store.building.vdz.vesselEndPressureBar, unit: "bar")
            Toggle("Differenzdruckregler vorhanden", isOn: $store.building.vdz.differentialPressureController)
            Toggle("Durchflussregler / Strangventil", isOn: $store.building.vdz.flowController)
            ComponentField(label: "Erzeugerleistung eingestellt",
                           value: $store.building.vdz.generatorSetPowerKW, unit: "kW")
            TextField("Heizkurve / Regelung (z. B. Steigung 0,4)",
                      text: $store.building.vdz.heatingCurveNote)
            TextField("Bemerkungen", text: $store.building.vdz.remarks)

            Group {
                ComponentField(label: "Ungünstigster Strang",
                               value: $store.building.pump.longestCircuitM, unit: "m")
                ComponentField(label: "Druckverlust Erzeuger",
                               value: $store.building.pump.generatorDpMbar, unit: "mbar")
                ComponentField(label: "Restförderhöhe lt. Datenblatt",
                               value: $store.building.pump.availableHeadM, unit: "m")
            }

            let report = vdzReport
            ForEach(report.circuits) { circuit in
                HStack {
                    Text(circuit.kind.label)
                    Spacer()
                    Text(String(format: "%.0f l/h · %.1f m", circuit.totalFlowLPerH, circuit.pumpHeadM))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(report.hints, id: \.self) { hint in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "doc.badge.ellipsis").foregroundStyle(.orange)
                    Text(hint).font(.footnote)
                }
                .listRowBackground(Color.orange.opacity(0.12))
            }

            if let vdzURL {
                ShareLink(item: vdzURL) {
                    Label("Abgleich-Unterlage teilen (PDF)", systemImage: "square.and.arrow.up")
                }
            }
            // Baustellen-Dokumente der Fußbodenheizung – nur anbieten, wenn
            // es überhaupt Heizkreise gibt.
            if store.currentRooms.contains(where: { !($0.underfloorLoops ?? []).isEmpty }) {
                if let manifoldURL {
                    ShareLink(item: manifoldURL) {
                        Label("Verteiler-Belegungsplan (PDF)", systemImage: "list.number")
                    }
                }
                if let heatUpURL {
                    ShareLink(item: heatUpURL) {
                        Label("Aufheizprotokoll (PDF)", systemImage: "thermometer.sun")
                    }
                }
            }
        } header: {
            Text("Förderunterlagen – Hydraulischer Abgleich Verfahren B")
        } footer: {
            Text("Liefert die Werte fürs VdZ-Bestätigungsformular und die Anlage (raumweise Heizlast, Abgleichwerte je Heizfläche). Das VdZ-Formular selbst bleibt Pflicht und wird vom Fachbetrieb unterschrieben – die BzA entsteht im KfW-Portal.")
        }
    }

    // MARK: - Ventilauswahl

    private var selectedValve: ValveModel? {
        store.building.valveModelID.flatMap { ValveDatabase.model(id: $0) }
    }

    /// Voreinstellung für einen Volumenstrom – nur wenn ein Fabrikat gewählt ist.
    private func valveSelection(flowKgPerH: Double) -> ValveSelectionResult? {
        guard let model = selectedValve else { return nil }
        let kv = ValveDatabase.kvNeeded(flowKgPerH: flowKgPerH)
        return model.setting(forKv: kv)
    }

    /// Auswahlliste: nur Hersteller mit hinterlegten Modellen (Taconova führt
    /// kein Heizkörperventil mit kv-Tabelle und taucht deshalb nicht auf).
    private var valvePicker: some View {
        Picker("Thermostatventil", selection: Binding(
            get: { store.building.valveModelID ?? "" },
            set: { store.building.valveModelID = $0.isEmpty ? nil : $0 }
        )) {
            Text("generische Stufen").tag("")
            ForEach(ValveDatabase.populatedManufacturers, id: \.rawValue) { manufacturer in
                Section(manufacturer.label) {
                    ForEach(ValveDatabase.models(of: manufacturer), id: \.id) { model in
                        Text("\(model.name), \(model.size.label)").tag(model.id)
                    }
                }
            }
        }
    }

    // MARK: - Fußbodenheizung

    /// Alle Räume mit Heizkreisen samt Prüfergebnis.
    private var roomsWithLoops: [(room: Room, check: UnderfloorCheckResult)] {
        store.currentRooms.compactMap { room in
            guard let loops = room.underfloorLoops, !loops.isEmpty else { return nil }
            let check = UnderfloorHeating.check(
                loops: loops,
                demandW: HeatingLoadCalculator().calculate(room).total,
                roomTemp: room.heating?.indoorTemperature ?? 20,
                flowTemp: store.building.underfloorFlowTemp,
                spreadK: store.building.spreadK)
            return (room, check)
        }
    }

    /// Höchste im Gebäude erforderliche Vorlauftemperatur – sie bestimmt, wie
    /// warm die Wärmepumpe fahren muss, und damit die Arbeitszahl der Anlage.
    private var maxRequiredFlowTemp: Double? {
        roomsWithLoops.compactMap { $0.check.requiredFlowTemp }.max()
    }

    @ViewBuilder
    private var underfloorSection: some View {
        Section {
            if roomsWithLoops.isEmpty {
                Text("Noch keine Heizkreise erfasst – im Raum-Editor unter 'Fußbodenheizung' anlegen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(roomsWithLoops, id: \.room.id) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.room.name)
                            Spacer()
                            Text(String(format: "%.0f %% – %@",
                                        entry.check.coverage * 100, entry.check.verdict.label))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(entry.check.verdict == .zuKlein ? .red :
                                                 entry.check.verdict == .knapp ? .orange : .green)
                        }
                        ForEach(entry.check.loops) { loop in
                            HStack {
                                Text("  \(loop.name) · \(Int(loop.areaSqm)) m²")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(String(format: "%.0f m · %.1f l/min · %.0f W",
                                            loop.pipeLengthM, loop.flowLPerMin, loop.outputW))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(loop.lengthVerdict == .zuLang ? .red : .secondary)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                if let required = maxRequiredFlowTemp {
                    HStack {
                        Image(systemName: "thermometer.medium")
                            .foregroundStyle(wpAccent)
                        Text("Erforderlicher Vorlauf (höchster Raum)")
                        Spacer()
                        Text(String(format: "%.1f °C", required))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(required > store.building.underfloorFlowTemp ? .red : wpAccent)
                    }
                }
            }
        } header: {
            Text(String(format: "Fußbodenheizung bei %.0f/%.0f °C",
                        store.building.underfloorFlowTemp, store.building.underfloorReturnTemp))
        } footer: {
            Text("Der höchste erforderliche Vorlauf bestimmt die Auslegung der ganzen Anlage – ein einziger unterversorgter Raum zwingt die Wärmepumpe dauerhaft höher und kostet Arbeitszahl.")
        }
    }

    // MARK: - Zentrale Bauteilwerte ("Bauteilbibliothek")

    /// Einmal fürs Gebäude festlegen statt in jedem Raum – im Feldtest war
    /// das Nachtragen je Raum die lästigste und fehleranfälligste Stelle.
    @ViewBuilder
    private var componentsSection: some View {
        Section {
            Picker("Baujahr-Klasse", selection: Binding(
                get: { store.building.components.era ?? "" },
                set: { raw in
                    if let era = BuildingEra(rawValue: raw) {
                        store.building.components = BuildingComponents.fromEra(era)
                    }
                }
            )) {
                Text("eigene Werte").tag("")
                ForEach(BuildingEra.allCases, id: \.rawValue) { era in
                    Text(era.label).tag(era.rawValue)
                }
            }

            ComponentField(label: "Außenwand", value: $store.building.components.wallU, unit: "W/(m²K)")
            ComponentField(label: "Fenster", value: $store.building.components.windowU, unit: "W/(m²K)")
            ComponentField(label: "Fenster g-Wert", value: $store.building.components.windowG, unit: "")
            ComponentField(label: "Außentür", value: $store.building.components.doorU, unit: "W/(m²K)")
            ComponentField(label: "Dach / Decke", value: $store.building.components.roofU, unit: "W/(m²K)")
            ComponentField(label: "Boden", value: $store.building.components.floorU, unit: "W/(m²K)")

            Button {
                let components = store.building.components
                for index in store.rooms.indices
                where store.rooms[index].projectID == store.currentProjectID {
                    store.rooms[index] = components.applied(to: store.rooms[index])
                }
            } label: {
                Label("Auf alle \(store.currentRooms.count) Räume übertragen",
                      systemImage: "square.and.arrow.down.on.square")
            }
            .disabled(store.currentRooms.isEmpty)
        } header: {
            Text("Bauteilwerte (Gebäude)")
        } footer: {
            Text("Baujahr-Klasse wählen oder Werte selbst eintragen, dann übertragen. Einzelne Räume dürfen danach abweichen (neuer Anbau, erneuerte Fenster). Decke und Boden werden nur dort gesetzt, wo sie im Raum schon angesetzt sind.")
        }
    }

    // MARK: - Heizkörper-Check

    private struct RadiatorRoomEntry {
        let room: Room
        let check: RadiatorCheckResult
        let presets: [(radiator: Radiator, preset: ValvePreset)]
    }

    private var roomsWithRadiators: [RadiatorRoomEntry] {
        store.currentRooms.compactMap { room in
            guard let radiators = room.radiators, !radiators.isEmpty else { return nil }
            let roomTemp = room.heating?.indoorTemperature ?? 20
            let demand = HeatingLoadCalculator().calculate(room).total
            let capacity = radiators.reduce(0.0) {
                $0 + $1.power(flow: store.building.flowTemp,
                              ret: store.building.returnTemp, roomTemp: roomTemp)
            }
            // Raumlast anteilig nach Norm-Leistung auf die Heizkörper verteilen.
            let normTotal = radiators.reduce(0.0) { $0 + $1.normPower }
            let presets = radiators.map { radiator in
                let share = normTotal > 0 ? radiator.normPower / normTotal : 0
                return (radiator,
                        HydraulicBalancing.preset(loadW: demand * share,
                                                  spreadK: store.building.spreadK))
            }
            return RadiatorRoomEntry(room: room,
                                     check: RadiatorCheckResult(capacity: capacity, demand: demand),
                                     presets: presets)
        }
    }

    @ViewBuilder
    private var radiatorSection: some View {
        Section {
            if roomsWithRadiators.isEmpty {
                Text("Noch keine Heizkörper erfasst – im Raum-Editor unter 'Heizkörper (Bestand)' hinzufügen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(roomsWithRadiators, id: \.room.id) { entry in
                    HStack {
                        Text(entry.room.name)
                        Spacer()
                        Text(String(format: "%.0f %% – %@",
                                    entry.check.coverage * 100, entry.check.verdict.label))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(entry.check.verdict == .zuKlein ? .red :
                                             entry.check.verdict == .knapp ? .orange : .green)
                    }
                }
            }
        } header: {
            Text(String(format: "Heizkörper-Check bei %.0f/%.0f °C",
                        store.building.flowTemp, store.building.returnTemp))
        } footer: {
            Text("Grün = Bestand reicht für Wärmepumpe, Orange = knapp (Einzelfall prüfen), Rot = Heizkörper vergrößern oder Vorlauf anheben.")
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

/// Zahlenfeld für einen zentralen Bauteilwert.
private struct ComponentField: View {
    let label: String
    @Binding var value: Double
    let unit: String

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            TextField(label, value: $value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .frame(width: 70)
                .multilineTextAlignment(.trailing)
            if !unit.isEmpty {
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct SettingStepper: View {
    let label: String
    @Binding var value: Double
    let unit: String
    let step: Double
    let range: ClosedRange<Double>
    let decimals: Int

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(String(format: "%.\(decimals)f %@", value, unit))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Stepper("", value: $value, in: range, step: step)
                .labelsHidden()
        }
    }
}
