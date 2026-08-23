import SwiftUI
import UIKit
import KuehllastCore

/// Bearbeitet einen Raum: Baujahr, Fenster + Ausrichtung, innere Lasten,
/// Klimastandort. Zeigt am Ende das Ergebnis und den Weg zum PDF-Bericht.
/// Ziel für den Vollbild-Foto-Viewer (Identifiable für fullScreenCover).
private struct PhotoViewerTarget: Identifiable {
    let index: Int
    var id: Int { index }
}

struct RoomEditView: View {
    @EnvironmentObject var store: RoomStore
    @Binding var room: Room
    @State private var viewerTarget: PhotoViewerTarget?
    @State private var pipeViewerTarget: PhotoViewerTarget?
    @State private var showPipeCamera = false

    private var region: ClimateRegion { ClimateRegion.region(id: room.climateRegionID) }
    private var result: CoolingLoadResult {
        CoolingLoadCalculator(region: region).calculate(room)
    }
    private var heatingResult: HeatingLoadResult {
        HeatingLoadCalculator().calculate(room)
    }

    /// Automatische Prüfung (Regeln im Kern, siehe RoomAudit) – ersetzt die
    /// frühere Einzel-Warnung „fast alle Wände außen" und bündelt alle Funde.
    private var auditFindings: [AuditFinding] {
        RoomAudit.findings(for: room, hasHeatingDemand: heatingResult.total > 0)
    }

    /// Binding auf die (optionale) Heizkörperliste – leer = Feld bleibt nil.
    private var radiatorsBinding: Binding<[Radiator]> {
        Binding(
            get: { room.radiators ?? [] },
            set: { room.radiators = $0.isEmpty ? nil : $0 }
        )
    }

    /// Binding auf die (optionale) Heizkreisliste – leer = Feld bleibt nil.
    private var loopsBinding: Binding<[UnderfloorLoop]> {
        Binding(
            get: { room.underfloorLoops ?? [] },
            set: { room.underfloorLoops = $0.isEmpty ? nil : $0 }
        )
    }

    /// Heizkörper-Vorschlag MIT PLATZ für Räume ohne erfasste Heizkörper:
    /// unter jedes Fenster einen (Länge ≤ Fensterbreite, Höhe unter die
    /// Fensterbank), Rest an der Außenwand – Typ und Baugröße so, dass die
    /// Raumheizlast bei den Gebäude-Temperaturen gedeckt ist.
    private var radiatorPlan: RadiatorPlacementPlan? {
        guard radiatorsBinding.wrappedValue.isEmpty else { return nil }
        return RadiatorPlacementPlanner.plan(room: room, demandW: heatingResult.total,
                                             flow: store.building.flowTemp,
                                             ret: store.building.returnTemp,
                                             roomTemp: room.heating?.indoorTemperature ?? 20)
    }

    private func placementLabel(_ p: RadiatorPlacement) -> String {
        String(format: "%@: %@, %.0f × %.0f cm (%.0f W)",
               p.location, p.type.label, p.widthM * 100, p.heightM * 100, p.powerW)
    }

    /// Richtwert, in wie viele gleich große Kreise dieser Raum aufgeteilt
    /// werden sollte, damit keiner die Rohr-Höchstlänge reißt (Standard-
    /// Verlegeabstand VA15 / Rohr 16×2 – der Monteur kann beides je Kreis
    /// noch ändern, das hier ist nur der erste Vorschlag).
    private var suggestedLoopCount: Int {
        UnderfloorHeating.suggestedLoopCount(areaSqm: room.floorArea,
                                             spacing: .va15, pipe: .pex16x2)
    }

    /// Fußbodenheizungs-Check bei der Gebäude-Vorlauftemperatur des Fußbodens.
    private var underfloorCheck: UnderfloorCheckResult? {
        guard let loops = room.underfloorLoops, !loops.isEmpty else { return nil }
        return UnderfloorHeating.check(loops: loops,
                                       demandW: heatingResult.total,
                                       roomTemp: room.heating?.indoorTemperature ?? 20,
                                       flowTemp: store.building.underfloorFlowTemp,
                                       spreadK: store.building.spreadK)
    }

    /// Heizkörper-Check des Raums bei den Gebäude-Vorlauftemperaturen.
    private var radiatorCheck: RadiatorCheckResult? {
        guard let radiators = room.radiators, !radiators.isEmpty else { return nil }
        let roomTemp = room.heating?.indoorTemperature ?? 20
        let capacity = radiators.reduce(0.0) {
            $0 + $1.power(flow: store.building.flowTemp,
                          ret: store.building.returnTemp, roomTemp: roomTemp)
        }
        return RadiatorCheckResult(capacity: capacity, demand: heatingResult.total)
    }

    var body: some View {
        Form {
            Section {
                let findings = auditFindings
                if findings.isEmpty {
                    Label("Keine Auffälligkeiten – Eingaben sind stimmig.", systemImage: "checkmark.seal.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                } else {
                    ForEach(findings) { finding in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: finding.severity == .fehler
                                      ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(finding.severity == .fehler ? .red : .orange)
                                Text(finding.message)
                                    .font(.footnote)
                            }
                            if let label = finding.fixLabel {
                                Button {
                                    room = RoomAudit.apply(finding.fix, to: room)
                                } label: {
                                    Label(label, systemImage: "wand.and.stars")
                                        .font(.footnote.weight(.medium))
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        .listRowBackground((finding.severity == .fehler ? Color.red : Color.orange).opacity(0.10))
                    }
                }
            } header: {
                Text("Automatische Prüfung")
            } footer: {
                Text("Prüft die Eingaben auf die typischen Scan-Fehler. Rote Funde beheben; orange Hinweise dürfen bewusst stehen bleiben.")
            }

            Section("Raum") {
                TextField("Name", text: $room.name)
                LabeledStepper(label: "Fläche", value: $room.floorArea, unit: "m²", step: 0.5, range: 1...500)
                LabeledStepper(label: "Höhe", value: $room.height, unit: "m", step: 0.05, range: 1.8...6)

                // Ohne diesen Knopf müsste man die Höhe bei jedem einzelnen
                // Wandstück nachtragen – im Feldtest waren das 21 Stück.
                if room.walls.contains(where: { abs($0.height - room.height) > 0.01 }) {
                    Button {
                        for index in room.walls.indices {
                            room.walls[index].height = room.height
                        }
                    } label: {
                        Label(String(format: "Alle Wandhöhen auf %.2f m setzen", room.height),
                              systemImage: "arrow.up.and.down.square")
                    }
                }
            }

            Section {
                Picker("Nutzung", selection: Binding(
                    get: { room.usageProfile ?? "" },
                    set: { raw in
                        if raw.isEmpty {
                            room.usageProfile = nil
                        } else if let profile = UsageProfile(rawValue: raw) {
                            room = profile.applied(to: room)
                        }
                    }
                )) {
                    Text("keine Vorgabe").tag("")
                    ForEach(UsageProfile.allCases, id: \.rawValue) { profile in
                        Text(profile.label).tag(profile.rawValue)
                    }
                }
                Picker("Etage", selection: Binding(
                    get: { room.storey ?? 0 },
                    set: { room.storey = $0 }
                )) {
                    Text("Keller").tag(-1)
                    Text("Erdgeschoss").tag(0)
                    Text("1. OG").tag(1)
                    Text("2. OG").tag(2)
                    Text("3. OG").tag(3)
                    Text("Dachgeschoss").tag(4)
                }
            } header: {
                Text("Nutzung")
            } footer: {
                Text("Das Profil setzt Norm-Innentemperatur (Bad 24 °C, Wohnen 20 °C) sowie Personen, Geräte, Licht und Luftwechsel für die Kühllast. Einzelwerte bleiben danach änderbar.")
            }

            Section {
                Picker("Baujahr-Klasse", selection: Binding(
                    get: { room.constructionEra ?? "" },
                    set: { raw in
                        if raw.isEmpty {
                            room.constructionEra = nil
                        } else if let era = BuildingEra(rawValue: raw) {
                            room = era.applied(to: room)
                        }
                    }
                )) {
                    Text("keine Vorgabe").tag("")
                    ForEach(BuildingEra.allCases, id: \.rawValue) { era in
                        Text(era.label).tag(era.rawValue)
                    }
                }
            } header: {
                Text("Gebäude")
            } footer: {
                Text("Setzt typische U-Werte für Wände, Fenster und Türen der Epoche (überschreibt vorhandene Werte). Die Annahme wird im PDF-Bericht ausgewiesen und ist vom Fachbetrieb zu prüfen.")
            }

            if room.walls.contains(where: { $0.position != nil }) || room.modelFilename != nil {
                Section {
                    if room.walls.contains(where: { $0.position != nil }) {
                        NavigationLink {
                            Room3DScreen(room: $room)
                        } label: {
                            Label("3D-Ansicht (farbig, Wände antippbar)", systemImage: "cube.fill")
                        }
                    }
                    if let modelName = room.modelFilename {
                        NavigationLink {
                            ModelViewerScreen(url: store.modelURL(named: modelName))
                        } label: {
                            Label("Foto-Modell (AR)", systemImage: "arkit")
                        }
                    }
                } header: {
                    Text("3D")
                } footer: {
                    Text("Farbige Ansicht: Wand antippen schaltet außen/innen um. Foto-Modell: Apples Original-Scan, über den AR-Knopf in den echten Raum stellbar.")
                }
            }

            if let photos = room.photoFilenames, !photos.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(photos.enumerated()), id: \.element) { index, name in
                                if let image = UIImage(contentsOfFile: store.photoURL(named: name).path) {
                                    Image(uiImage: image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 92, height: 92)
                                        .clipShape(RoundedRectangle(cornerRadius: 10))
                                        .onTapGesture {
                                            viewerTarget = PhotoViewerTarget(index: index)
                                        }
                                        .contextMenu {
                                            Button(role: .destructive) {
                                                store.removePhotoFile(named: name)
                                                room.photoFilenames?.removeAll { $0 == name }
                                            } label: {
                                                Label("Foto löschen", systemImage: "trash")
                                            }
                                        }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Fotos vom Scan")
                } footer: {
                    Text("Antippen zum Vergrößern, gedrückt halten zum Löschen.")
                }
            }

            Section("Klimastandort") {
                Picker("Region", selection: $room.climateRegionID) {
                    ForEach(ClimateRegion.all) { r in
                        Text(r.name).tag(r.id)
                    }
                }
                HStack {
                    Text("Auslegung außen")
                    Spacer()
                    Text(String(format: "%.0f °C", region.designOutdoorTemperature))
                        .foregroundStyle(.secondary)
                }
                LabeledStepper(label: "Raumtemperatur", value: $room.indoorTemperature,
                               unit: "°C", step: 1, range: 20...28)
            }

            Section {
                ForEach($room.windows) { $window in
                    WindowEditor(window: $window)
                }
                .onDelete { room.windows.remove(atOffsets: $0) }
                Button {
                    room.windows.append(Window(width: 1.2, height: 1.4))
                } label: {
                    Label("Fenster hinzufügen", systemImage: "plus")
                }
            } header: {
                Text("Fenster · Ausrichtung")
            } footer: {
                Text("Die Himmelsrichtung bestimmt den solaren Eintrag – bei der Kühllast der größte Posten. Beim Scan wird sie per Kompass vorbelegt (in Gebäuden ±20° ungenau) – bitte prüfen.")
            }

            Section {
                ForEach($room.doors) { $door in
                    DoorEditor(door: $door)
                }
                .onDelete { room.doors.remove(atOffsets: $0) }
                Button {
                    room.doors.append(Door(width: 2.4, height: 2.2, isExternal: true,
                                           isGlazed: true))
                } label: {
                    Label("Tür / Schiebefenster hinzufügen", systemImage: "plus")
                }
            } header: {
                Text("Türen")
            } footer: {
                Text("Große Schiebefenster erkennt der Scan oft als Tür. Als 'verglast' markiert zählen sie wie ein Fenster (Sonneneintrag). Massive Haustüren als 'führt nach außen' markieren, damit sie in die Heizlast eingehen.")
            }

            Section {
                if room.walls.contains(where: { $0.position != nil }) {
                    NavigationLink {
                        FloorPlanScreen(walls: $room.walls)
                    } label: {
                        Label("Im Grundriss zuordnen", systemImage: "square.split.bottomrightquarter")
                    }
                }
                ForEach($room.walls) { $wall in
                    WallEditor(wall: $wall)
                }
                .onDelete { room.walls.remove(atOffsets: $0) }
                Button {
                    room.walls.append(Wall(width: 4.0, height: room.height, isExternal: true))
                } label: {
                    Label("Wand hinzufügen", systemImage: "plus")
                }
            } header: {
                Text("Wände")
            } footer: {
                Text("Nur Außenwände tragen Transmissionslast. Der U-Wert bestimmt den Verlust – bei Altbau deutlich höher (Baujahr-Klasse setzt Vorgaben).")
            }

            Section {
                ForEach(radiatorsBinding) { $radiator in
                    RadiatorEditor(radiator: $radiator,
                                   flowTemp: store.building.flowTemp,
                                   returnTemp: store.building.returnTemp,
                                   roomTemp: room.heating?.indoorTemperature ?? 20)
                }
                .onDelete { radiatorsBinding.wrappedValue.remove(atOffsets: $0) }
                if let plan = radiatorPlan, !plan.items.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Vorschlag (Platz + Größe):")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(plan.items) { item in
                            HStack(alignment: .top, spacing: 6) {
                                Image(systemName: "mappin.and.ellipse")
                                    .font(.caption)
                                    .foregroundStyle(Color(red: 0.9, green: 0.4, blue: 0.1))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(placementLabel(item)).font(.footnote)
                                    if let note = item.note {
                                        Text(note).font(.caption2).foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                        if plan.floorToCeilingWindows > 0 {
                            Text("\(plan.floorToCeilingWindows) bodentiefe Glasfläche(n) ohne Platz darunter.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    Button {
                        radiatorsBinding.wrappedValue = plan.items.map(\.radiator)
                    } label: {
                        Label(String(format: "Vorschlag übernehmen (%d Heizkörper, deckt %.0f %%)",
                                     plan.items.count, plan.coverage * 100),
                              systemImage: "wand.and.stars")
                    }
                }
                Button {
                    radiatorsBinding.wrappedValue.append(Radiator(type: .typ22, widthM: 1.0, heightM: 0.6))
                } label: {
                    Label("Heizkörper hinzufügen", systemImage: "plus")
                }
                if let check = radiatorCheck {
                    HStack {
                        Text("Deckung bei WP-Vorlauf")
                        Spacer()
                        Text(String(format: "%.0f %% – %@", check.coverage * 100, check.verdict.label))
                            .foregroundStyle(check.verdict == .zuKlein ? .red :
                                             check.verdict == .knapp ? .orange : .green)
                            .font(.subheadline.weight(.medium))
                    }
                }
            } header: {
                Text("Heizkörper (Bestand)")
            } footer: {
                Text(String(format: "Prüft, ob die vorhandenen Heizkörper bei Wärmepumpen-Vorlauf %.0f/%.0f °C reichen. Temperaturen im Gebäude-Bildschirm einstellbar.",
                            store.building.flowTemp, store.building.returnTemp))
            }

            Section {
                ForEach(loopsBinding) { $loop in
                    UnderfloorLoopEditor(loop: $loop)
                }
                .onDelete { loopsBinding.wrappedValue.remove(atOffsets: $0) }
                if loopsBinding.wrappedValue.isEmpty && room.floorArea > 0 {
                    Button {
                        let count = suggestedLoopCount
                        let areaPerLoop = room.floorArea / Double(count)
                        loopsBinding.wrappedValue = (1...count).map { number in
                            UnderfloorLoop(roomID: room.id, name: "HK \(number)",
                                           areaSqm: areaPerLoop)
                        }
                    } label: {
                        Label(suggestedLoopCount == 1
                              ? "1 Heizkreis vorschlagen (\(String(format: "%.1f", room.floorArea)) m²)"
                              : "\(suggestedLoopCount) Heizkreise vorschlagen (je \(String(format: "%.1f", room.floorArea / Double(suggestedLoopCount))) m²)",
                              systemImage: "wand.and.stars")
                    }
                }
                Button {
                    let number = loopsBinding.wrappedValue.count + 1
                    loopsBinding.wrappedValue.append(
                        UnderfloorLoop(roomID: room.id, name: "HK \(number)",
                                       areaSqm: max(1, room.floorArea)))
                } label: {
                    Label("Heizkreis hinzufügen", systemImage: "plus")
                }
                if let check = underfloorCheck {
                    HStack {
                        Text("Deckung bei \(Int(store.building.underfloorFlowTemp)) °C")
                        Spacer()
                        Text(String(format: "%.0f %% – %@", check.coverage * 100, check.verdict.label))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(check.verdict == .zuKlein ? .red :
                                             check.verdict == .knapp ? .orange : .green)
                    }
                    if let required = check.requiredFlowTemp {
                        HStack {
                            Text("Erforderlicher Vorlauf")
                            Spacer()
                            Text(String(format: "%.1f °C", required))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(required > store.building.flowTemp ? .red : .primary)
                        }
                    }
                    if check.exceedsSurfaceLimit {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "thermometer.sun.fill").foregroundStyle(.red)
                            Text(String(format: "Bodenoberfläche über der Grenze (%.1f °C rechnerisch). Verlegeabstand enger wählen oder Fläche vergrößern.",
                                        check.surfaceTemp))
                                .font(.footnote)
                        }
                        .listRowBackground(Color.red.opacity(0.12))
                    }
                    // Hydraulischer Abgleich: Einstellwert je Kreis am
                    // Verteiler-Durchflussmesser (Topmeter, Skala in l/min).
                    ForEach(check.loops) { loop in
                        HStack {
                            Image(systemName: "dial.medium")
                                .foregroundStyle(.secondary)
                                .font(.caption)
                            Text("\(loop.name) – Topmeter")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(String(format: "%.1f l/min", loop.flowLPerMin))
                                .font(.caption.monospacedDigit().weight(.medium))
                        }
                    }
                    ForEach(check.loops) { loop in
                        if let warning = loop.warning {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text("\(loop.name): \(warning)").font(.footnote)
                            }
                            .listRowBackground(Color.orange.opacity(0.12))
                        }
                    }
                }
            } header: {
                Text("Fußbodenheizung")
            } footer: {
                Text("Kurzverfahren angelehnt an DIN EN 1264. Die erforderliche Vorlauftemperatur ist bei Wärmepumpen die wichtigste Zahl – je niedriger, desto besser die Arbeitszahl. Der Kreis-Vorschlag teilt die Raumfläche so auf, dass kein Kreis die Rohr-Höchstlänge reißt (VA 15, 16 × 2); Randstreifen und Möbelzonen anschließend je Kreis abziehen. Herstellerauslegung bleibt maßgebend.")
            }

            if room.underfloorLoops?.isEmpty == false || room.pipePhotoFilenames?.isEmpty == false {
                Section {
                    if let photos = room.pipePhotoFilenames, !photos.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(photos, id: \.self) { name in
                                    if let image = UIImage(contentsOfFile: store.photoURL(named: name).path) {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 92, height: 92)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                            .onTapGesture {
                                                pipeViewerTarget = PhotoViewerTarget(
                                                    index: photos.firstIndex(of: name) ?? 0)
                                            }
                                            .contextMenu {
                                                Button(role: .destructive) {
                                                    store.removePhotoFile(named: name)
                                                    room.pipePhotoFilenames?.removeAll { $0 == name }
                                                } label: {
                                                    Label("Foto löschen", systemImage: "trash")
                                                }
                                            }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    if CameraPicker.isAvailable {
                        Button {
                            showPipeCamera = true
                        } label: {
                            Label("Rohr-Foto aufnehmen (vor Verguss)", systemImage: "camera.fill")
                        }
                    }
                } header: {
                    Text("Bohrschutz – verlegte Rohre")
                } footer: {
                    Text("Die verlegten Rohre VOR dem Verguss fotografieren – möglichst senkrecht von oben, mit Türen/Fenstern im Bild als Bezugspunkt. Die Fotos landen als Seite „Bohrverbot“ im Raum-PDF: wer in zwei Jahren die Küche bohrt, sieht wo die Rohre liegen.")
                }
            }

            Section("Innere Lasten") {
                Stepper(value: $room.internalLoads.persons, in: 0...50) {
                    Text("Personen: \(room.internalLoads.persons)")
                }
                LabeledStepper(label: "Geräte", value: $room.internalLoads.equipmentWatt,
                               unit: "W", step: 50, range: 0...5000)
                LabeledStepper(label: "Beleuchtung", value: $room.internalLoads.lightingWattPerSqm,
                               unit: "W/m²", step: 1, range: 0...30)
                LabeledStepper(label: "Luftwechsel", value: $room.airChangeRate,
                               unit: "1/h", step: 0.1, range: 0...5)
            }

            Section("Heizlast-Parameter (Winter)") {
                Picker("Standort", selection: Binding(
                    get: { room.heating?.climateName ?? "Berlin" },
                    set: { value in
                        if room.heating == nil { room.heating = HeatingParameters() }
                        room.heating?.climateName = value
                    }
                )) {
                    ForEach(HeatingClimate.all, id: \.name) { climate in
                        Text(climate.name).tag(climate.name)
                    }
                }
                LabeledStepper(label: "Raumtemp.", value: Binding(
                    get: { room.heating?.indoorTemperature ?? 20 },
                    set: { value in
                        if room.heating == nil { room.heating = HeatingParameters() }
                        room.heating?.indoorTemperature = value
                    }
                ), unit: "°C", step: 1, range: 15...25)
                LabeledStepper(label: "Wärmebrücken", value: Binding(
                    get: { room.heating?.thermalBridgePercent ?? 5 },
                    set: { value in
                        if room.heating == nil { room.heating = HeatingParameters() }
                        room.heating?.thermalBridgePercent = value
                    }
                ), unit: "%", step: 0.5, range: 0...20)
                LabeledStepper(label: "Wärmerückgew.", value: Binding(
                    get: { room.heating?.heatRecoveryPercent ?? 0 },
                    set: { value in
                        if room.heating == nil { room.heating = HeatingParameters() }
                        room.heating?.heatRecoveryPercent = value
                    }
                ), unit: "%", step: 5, range: 0...95)
                Group {
                    Text("Decke").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        CompactField(label: "U", value: Binding(
                            get: { room.heating?.ceilingUValue ?? 0 },
                            set: { value in
                                if room.heating == nil { room.heating = HeatingParameters() }
                                room.heating?.ceilingUValue = value > 0 ? value : nil
                            }
                        ), unit: "W/(m²K)")
                        CompactField(label: "T°", value: Binding(
                            get: { room.heating?.ceilingAdjacentTemp ?? 10 },
                            set: { value in
                                if room.heating == nil { room.heating = HeatingParameters() }
                                room.heating?.ceilingAdjacentTemp = value
                            }
                        ), unit: "°C")
                    }
                }
                Group {
                    Text("Boden").font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 12) {
                        CompactField(label: "U", value: Binding(
                            get: { room.heating?.floorUValue ?? 0 },
                            set: { value in
                                if room.heating == nil { room.heating = HeatingParameters() }
                                room.heating?.floorUValue = value > 0 ? value : nil
                            }
                        ), unit: "W/(m²K)")
                        CompactField(label: "T°", value: Binding(
                            get: { room.heating?.floorAdjacentTemp ?? 10 },
                            set: { value in
                                if room.heating == nil { room.heating = HeatingParameters() }
                                room.heating?.floorAdjacentTemp = value
                            }
                        ), unit: "°C")
                    }
                }
            }

            Section {
                NavigationLink {
                    ResultView(room: room)
                } label: {
                    HStack {
                        Text("Kühllast")
                        Spacer()
                        Text(String(format: "%.0f W", result.total.rounded()))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color(red: 0.33, green: 0.29, blue: 0.72))
                    }
                }
                NavigationLink {
                    HeatingResultView(room: room)
                } label: {
                    HStack {
                        Text("Heizlast")
                        Spacer()
                        Text(String(format: "%.0f W", heatingResult.total.rounded()))
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Color(red: 0.9, green: 0.4, blue: 0.1))
                    }
                }
            }
        }
        .navigationTitle(room.name)
        .navigationBarTitleDisplayMode(.inline)
        // Automatik: Wer den Raum „Gäste-WC" oder „Küche" nennt, bekommt das
        // passende Nutzungsprofil sofort – solange noch keins gesetzt ist.
        // Im Feldtest musste das jedes Mal von Hand nachgetragen werden.
        .onChange(of: room.name) { _, newName in
            guard room.usageProfile == nil,
                  let guess = UsageProfile.guessed(fromName: newName) else { return }
            room = guess.applied(to: room)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: RoomJSONExport.fileURL(for: room)) {
                    Image(systemName: "square.and.arrow.up")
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
        // Öffnungsabzüge folgen der Außen/Innen-Auswahl – egal ob sie in der
        // Liste, im Grundriss oder in der 3D-Ansicht geändert wurde.
        .onChange(of: room.walls.map(\.isExternal)) { _, _ in
            room.walls = WallAreaNormalizer.redistributeIfScanned(
                walls: room.walls, doors: room.doors, windows: room.windows)
        }
        .fullScreenCover(item: $viewerTarget) { target in
            PhotoViewerView(photoNames: room.photoFilenames ?? [],
                            startIndex: target.index,
                            urlFor: { store.photoURL(named: $0) })
        }
        .fullScreenCover(item: $pipeViewerTarget) { target in
            PhotoViewerView(photoNames: room.pipePhotoFilenames ?? [],
                            startIndex: target.index,
                            urlFor: { store.photoURL(named: $0) })
        }
        .sheet(isPresented: $showPipeCamera) {
            CameraPicker { data in
                if let name = store.savePhotoData(data) {
                    var list = room.pipePhotoFilenames ?? []
                    list.append(name)
                    room.pipePhotoFilenames = list
                }
            }
            .ignoresSafeArea()
        }
    }
}

private struct WindowEditor: View {
    @Binding var window: Window

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(format: "%.2f m²", window.area))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Picker("", selection: $window.orientation) {
                    ForEach(Orientation.allCases, id: \.self) { o in
                        Text(o.label).tag(o)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            HStack(spacing: 12) {
                CompactField(label: "B", value: $window.width, unit: "m")
                CompactField(label: "H", value: $window.height, unit: "m")
            }
            Menu {
                ForEach(GlazingPreset.allCases, id: \.self) { preset in
                    Button(preset.label) {
                        window.uValue = preset.uValue
                        window.gValue = preset.gValue
                    }
                }
            } label: {
                HStack {
                    Text("Verglasung wählen")
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                CompactField(label: "g", value: $window.gValue, unit: "")
                CompactField(label: "U", value: $window.uValue, unit: "W/(m²K)")
            }
            HStack {
                Text("Verschattung")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Slider(value: $window.shading, in: 0.2...1.0)
                Text(String(format: "%.0f %%", window.shading * 100))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct DoorEditor: View {
    @Binding var door: Door

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(String(format: "%.2f m²", door.area))
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(door.isGlazed ? "verglast" : "massiv")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                CompactField(label: "B", value: $door.width, unit: "m")
                CompactField(label: "H", value: $door.height, unit: "m")
                CompactField(label: "U", value: $door.uValue, unit: "")
            }
            Toggle("Führt nach außen", isOn: $door.isExternal)
                .font(.subheadline)
            Toggle("Verglast (zählt wie Fenster)", isOn: $door.isGlazed)
                .font(.subheadline)
            if door.isGlazed {
                HStack {
                    Text("Ausrichtung").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $door.orientation) {
                        ForEach(Orientation.allCases, id: \.self) { o in
                            Text(o.label).tag(o)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
                HStack(spacing: 12) {
                    CompactField(label: "g", value: $door.gValue, unit: "")
                    Text("Verschattung").font(.caption).foregroundStyle(.secondary)
                    Slider(value: $door.shading, in: 0.2...1.0)
                    Text(String(format: "%.0f %%", door.shading * 100))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct RadiatorEditor: View {
    @Binding var radiator: Radiator
    let flowTemp: Double
    let returnTemp: Double
    let roomTemp: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("", selection: $radiator.type) {
                    ForEach(RadiatorType.allCases, id: \.self) { t in
                        Text(t.label).tag(t)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                Spacer()
                Text(String(format: "%.0f W bei %.0f/%.0f",
                            radiator.power(flow: flowTemp, ret: returnTemp, roomTemp: roomTemp),
                            flowTemp, returnTemp))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                CompactField(label: "B", value: $radiator.widthM, unit: "m")
                CompactField(label: "H", value: $radiator.heightM, unit: "m")
                Text(String(format: "Norm %.0f W", radiator.normPower))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Einbauort (z. B. unter Fenster Süd)",
                          text: Binding(
                              get: { radiator.location ?? "" },
                              set: { radiator.location = $0.isEmpty ? nil : $0 }))
                    .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct UnderfloorLoopEditor: View {
    @Binding var loop: UnderfloorLoop

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name", text: $loop.name)
                    .font(.subheadline.weight(.medium))
                Spacer()
                Text(String(format: "%.0f m Rohr", loop.pipeLengthM))
                    .font(.caption)
                    .foregroundStyle(loop.lengthVerdict == .zuLang ? .red :
                                     loop.lengthVerdict == .grenzwertig ? .orange : .secondary)
            }
            HStack(spacing: 12) {
                CompactField(label: "Fläche", value: $loop.areaSqm, unit: "m²")
                Picker("", selection: $loop.spacing) {
                    ForEach(PipeSpacing.allCases, id: \.self) { spacing in
                        Text(spacing.label).tag(spacing)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            HStack {
                Picker("", selection: $loop.covering) {
                    ForEach(FloorCovering.allCases, id: \.self) { covering in
                        Text(covering.label).tag(covering)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                Spacer()
                Picker("", selection: $loop.pipe) {
                    ForEach(PipeType.allCases, id: \.self) { pipe in
                        Text(pipe.label).tag(pipe)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
        }
        .padding(.vertical, 4)
    }
}

private struct WallEditor: View {
    @Binding var wall: Wall

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $wall.isExternal) {
                Text(String(format: "Wand %.2f × %.2f m", wall.width, wall.height))
                    .font(.subheadline)
            }
            if wall.isExternal {
                HStack(spacing: 12) {
                    CompactField(label: "B", value: $wall.width, unit: "m")
                    CompactField(label: "H", value: $wall.height, unit: "m")
                    CompactField(label: "U", value: $wall.uValue, unit: "")
                }
                HStack {
                    Text("grenzt an").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Picker("", selection: $wall.adjacentTemp) {
                        Text("Außenluft").tag(Double?.none)
                        Text("Erdreich (10 °C)").tag(Double?.some(10))
                        Text("Unbeheizt (12 °C)").tag(Double?.some(12))
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct CompactField: View {
    let label: String
    @Binding var value: Double
    let unit: String

    var body: some View {
        HStack(spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(label, value: $value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .textFieldStyle(.roundedBorder)
                .frame(width: 56)
            if !unit.isEmpty {
                Text(unit).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct LabeledStepper: View {
    let label: String
    @Binding var value: Double
    let unit: String
    let step: Double
    let range: ClosedRange<Double>

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(String(format: unit == "°C" || unit == "W" || unit == "W/m²" ? "%.0f %@" : "%.2f %@",
                        value, unit))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Stepper("", value: $value, in: range, step: step)
                .labelsHidden()
        }
    }
}
