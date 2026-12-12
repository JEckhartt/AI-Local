import SwiftUI

enum ThemeChoice: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "Systeem"
        case .light: return "Licht"
        case .dark: return "Donker"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let defaultSystemPrompt = "Je bent een behulpzame assistent. Antwoord kort en in het Nederlands."

    @AppStorage("systemPrompt") var systemPrompt: String = AppSettings.defaultSystemPrompt
    @AppStorage("temperature") var temperature: Double = 0.7
    @AppStorage("contextLength") var contextLength: Int = 4096
    @AppStorage("theme") var themeRaw: String = ThemeChoice.system.rawValue
    @AppStorage("showSpeed") var showSpeed: Bool = true
    @AppStorage("haptics") var haptics: Bool = true
    @AppStorage("activeModel") var activeModelFile: String = ""

    var theme: ThemeChoice {
        get { ThemeChoice(rawValue: themeRaw) ?? .system }
        set { themeRaw = newValue.rawValue }
    }

    static let contextOptions = [2048, 4096, 8192]
}

enum Haptics {
    @MainActor static func tap(_ enabled: Bool) {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    @MainActor static func success(_ enabled: Bool) {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
