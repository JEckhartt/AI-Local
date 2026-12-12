import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            ModelManager.shared.backgroundCompletionHandler = completionHandler
        }
    }
}

@main
struct AILocalApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var settings: AppSettings
    @StateObject private var store: ConversationStore
    @StateObject private var models: ModelManager
    @StateObject private var chat: ChatController

    init() {
        let settings = AppSettings()
        let store = ConversationStore()
        let models = ModelManager.shared
        _settings = StateObject(wrappedValue: settings)
        _store = StateObject(wrappedValue: store)
        _models = StateObject(wrappedValue: models)
        _chat = StateObject(wrappedValue: ChatController(store: store, settings: settings, models: models))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(store)
                .environmentObject(models)
                .environmentObject(chat)
                .preferredColorScheme(settings.theme.colorScheme)
                .tint(Color.accentColor)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var chat: ChatController
    @EnvironmentObject var store: ConversationStore
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if models.installed.isEmpty {
                OnboardingView()
            } else {
                ChatView()
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .background:
                // Metal work is not allowed in the background.
                chat.stop()
                store.saveNow()
            case .active:
                models.refresh()
            default: break
            }
        }
    }
}
