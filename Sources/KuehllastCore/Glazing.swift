import Foundation

/// Schnellwahl gängiger Verglasungen – setzt U- und g-Wert zusammen,
/// damit „2-fach oder 3-fach?" nicht jedes Mal nachgeschlagen werden muss.
/// Gilt für Fenster UND verglaste Türen (Schiebetüren rechnen wie Fenster).
/// Werte nach Bekanntmachung vom 08.10.2020 (Fenster-Baualtersklassen) bzw.
/// Herstellerangaben für aktuelle 3-fach-Wärmeschutzverglasung.
public enum GlazingPreset: String, CaseIterable, Sendable {
    case einfach, zweifachAlt, zweifachWaerme, dreifach

    public var label: String {
        switch self {
        case .einfach:        return "Einfachglas (U 5,0)"
        case .zweifachAlt:    return "2-fach Isolierglas, alt (U 2,7)"
        case .zweifachWaerme: return "2-fach Wärmeschutz (U 1,3)"
        case .dreifach:       return "3-fach Wärmeschutz (U 0,95)"
        }
    }

    public var uValue: Double {
        switch self {
        case .einfach:        return 5.0
        case .zweifachAlt:    return 2.7
        case .zweifachWaerme: return 1.3
        case .dreifach:       return 0.95
        }
    }

    public var gValue: Double {
        switch self {
        case .einfach:        return 0.87
        case .zweifachAlt:    return 0.75
        case .zweifachWaerme: return 0.6
        case .dreifach:       return 0.5
        }
    }
}
