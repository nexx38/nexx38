import Foundation
import RoomPlan
import KuehllastCore

/// Entwurfssicherung für den Mehrraum-Scan plus die gemeinsame
/// Speicher-Pipeline (erfasste Räume → Räume im Store).
///
/// Warum: Die erfassten Räume lagen bisher nur im RAM und wurden erst ganz am
/// Ende der Sitzung gespeichert. Ein Anruf, die Display-Sperre oder ein
/// Speicher-Kill von iOS mitten in einem 8-Zimmer-Haus warf damit 20 bis 30
/// Minuten Arbeit weg. Jetzt wird jeder fertig verarbeitete Raum sofort als
/// Entwurf auf Platte gelegt (Documents/ScanDrafts/[Sitzung]/room-N.json plus
/// room-N-photo-M.jpg) und beim nächsten Erscheinen der Raumliste zur
/// Übernahme angeboten.
///
/// Die Übernahme nutzt DIESELBE Pipeline wie der reguläre Abschluss
/// (`persist`): Konvertierung, Trennwand-Erkennung, Öffnungs-Normalisierung,
/// Fotos, USDZ-Modell. Einziger Unterschied: im Entwurfsfall gibt es keinen
/// Kompass-Versatz mehr (die AR-Sitzung ist tot) – Fenster stehen dann auf
/// Süd und müssen im Editor geprüft werden.
enum ScanDraftStore {

    // MARK: - Ablage

    private static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Wurzel aller Entwurfs-Sitzungen.
    static var draftsRootURL: URL {
        documentsURL.appendingPathComponent("ScanDrafts", isDirectory: true)
    }

    /// Legt einen frischen Sitzungsordner an (ein Ordner je Scan-Sitzung).
    static func newSessionURL() -> URL {
        let url = draftsRootURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Sichert einen fertig verarbeiteten Raum als Entwurf. `index` ist
    /// 1-basiert und fortlaufend (room-1.json, room-2.json …), die Fotos des
    /// Raums folgen demselben Muster (room-1-photo-1.jpg …).
    /// Bewusst best effort (`try?`): eine fehlgeschlagene Sicherung darf den
    /// laufenden Scan niemals stören – sie kostet dann nur das Sicherheitsnetz.
    static func saveRoom(_ room: CapturedRoom, photos: [Data], index: Int, in sessionURL: URL) {
        guard let data = try? JSONEncoder().encode(room) else { return }
        try? data.write(to: sessionURL.appendingPathComponent("room-\(index).json"),
                        options: .atomic)
        for (offset, photo) in photos.enumerated() {
            try? photo.write(
                to: sessionURL.appendingPathComponent("room-\(index)-photo-\(offset + 1).jpg"),
                options: .atomic)
        }
    }

    /// Löscht eine Sitzung – nach erfolgreicher Übernahme oder bewusstem Verwerfen.
    static func clear(sessionURL: URL) {
        try? FileManager.default.removeItem(at: sessionURL)
        removeRootIfEmpty()
    }

    private static func removeRootIfEmpty() {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: draftsRootURL, includingPropertiesForKeys: nil)) ?? []
        if contents.isEmpty {
            try? FileManager.default.removeItem(at: draftsRootURL)
        }
    }

    // MARK: - Entwurf laden

    /// Ein wiedergefundener, unterbrochener Mehrraum-Scan.
    struct Draft: Identifiable {
        let sessionURL: URL
        let rooms: [CapturedRoom]
        /// Fotos je Raum, gleiche Reihenfolge wie `rooms`.
        let photosPerRoom: [[Data]]
        var id: String { sessionURL.lastPathComponent }
    }

    /// Sucht die jüngste Entwurfs-Sitzung mit mindestens einem lesbaren Raum.
    /// Sitzungen ohne lesbare Räume werden dabei gleich weggeräumt, damit sie
    /// nicht bei jedem Start erneut geprüft werden.
    static func loadDraft() -> Draft? {
        let fm = FileManager.default
        guard let sessions = try? fm.contentsOfDirectory(
            at: draftsRootURL,
            includingPropertiesForKeys: [.contentModificationDateKey]) else { return nil }

        let sorted = sessions.sorted { a, b in
            let dateA = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            let dateB = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            return dateA > dateB
        }

        for session in sorted {
            var rooms: [CapturedRoom] = []
            var photos: [[Data]] = []
            var index = 1
            while true {
                let roomURL = session.appendingPathComponent("room-\(index).json")
                guard fm.fileExists(atPath: roomURL.path) else { break }
                if let data = try? Data(contentsOf: roomURL),
                   let room = try? JSONDecoder().decode(CapturedRoom.self, from: data) {
                    rooms.append(room)
                    photos.append(loadPhotos(roomIndex: index, in: session))
                }
                index += 1
            }
            if !rooms.isEmpty {
                return Draft(sessionURL: session, rooms: rooms, photosPerRoom: photos)
            }
            // Leere oder unlesbare Sitzung: aufräumen statt liegen lassen.
            try? fm.removeItem(at: session)
        }
        removeRootIfEmpty()
        return nil
    }

    private static func loadPhotos(roomIndex: Int, in sessionURL: URL) -> [Data] {
        var result: [Data] = []
        var photoNumber = 1
        while true {
            let url = sessionURL
                .appendingPathComponent("room-\(roomIndex)-photo-\(photoNumber).jpg")
            guard let data = try? Data(contentsOf: url) else { break }
            result.append(data)
            photoNumber += 1
        }
        return result
    }

    // MARK: - Gemeinsame Speicher-Pipeline

    struct SaveOutcome {
        let roomCount: Int
        /// Anzahl automatisch erkannter Trennwand-Paare.
        let pairCount: Int
    }

    /// Wandelt erfasste Räume um, erkennt Trennwände und legt sie im Store ab.
    /// Wird vom regulären Mehrraum-Abschluss UND von der Entwurfs-Übernahme
    /// genutzt – Logik unverändert aus dem bisherigen `persist` des
    /// Mehrraum-Scans übernommen.
    @MainActor
    @discardableResult
    static func persist(captured: [CapturedRoom], photosPerRoom: [[Data]],
                        headingOffsetDegrees: Double?, store: RoomStore) -> SaveOutcome {
        var taken = Set(store.currentRooms.map(\.name))
        var rooms: [Room] = []

        for (offset, capturedRoom) in captured.enumerated() {
            let name = freeName(preferred: offset + 1, taken: &taken)
            var room = RoomPlanConverter.room(from: capturedRoom, name: name,
                                              headingOffsetDegrees: headingOffsetDegrees)

            let roomPhotos = photosPerRoom.indices.contains(offset) ? photosPerRoom[offset] : []
            let photoNames = roomPhotos.compactMap { store.savePhotoData($0) }
            if !photoNames.isEmpty { room.photoFilenames = photoNames }

            // 3D-Modell je Raum sichern. Der USDZ-Export funktioniert auch aus
            // einem dekodierten CapturedRoom – er braucht keine laufende
            // Scan-Sitzung. Schlägt er fehl, bleibt der Raum trotzdem erhalten.
            let modelName = UUID().uuidString + ".usdz"
            if (try? capturedRoom.export(to: store.modelURL(named: modelName))) != nil {
                room.modelFilename = modelName
            }
            rooms.append(room)
        }

        // Kernstück: Wände, die einer Wand eines Nachbarraums gegenüberstehen,
        // werden zu Innenwänden. Bewusst NUR innerhalb EINER Scan-Sitzung –
        // Räume aus anderen Sitzungen haben ein eigenes Koordinatensystem.
        // Deshalb läuft auch die Entwurfs-Übernahme immer über genau eine Sitzung.
        let pairCount = RoomAdjacency.detect(in: rooms).pairCount
        var adjusted = RoomAdjacency.applied(to: rooms)

        // Öffnungsabzüge (Fenster/Türen) neu auf die verbliebenen Außenwände
        // verteilen – gleiche Normalisierung wie im Raum-Editor.
        for index in adjusted.indices {
            adjusted[index].walls = WallAreaNormalizer.redistributeIfScanned(
                walls: adjusted[index].walls,
                doors: adjusted[index].doors,
                windows: adjusted[index].windows)
        }

        for room in adjusted { store.add(room) }
        return SaveOutcome(roomCount: adjusted.count, pairCount: pairCount)
    }

    /// Vergibt fortlaufende, im Projekt noch freie Raumnamen (Raum 1, Raum 2 …).
    private static func freeName(preferred: Int, taken: inout Set<String>) -> String {
        var number = max(1, preferred)
        while taken.contains("Raum \(number)") { number += 1 }
        let name = "Raum \(number)"
        taken.insert(name)
        return name
    }
}
