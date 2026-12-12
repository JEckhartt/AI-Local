import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var store: ConversationStore
    @EnvironmentObject var chat: ChatController
    @State private var confirmDelete = false
    @State private var showModels = false
    @State private var contextAtOpen = 0

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Systeemprompt")
                    TextField("Instructie voor het model", text: $settings.systemPrompt, axis: .vertical)
                        .lineLimit(2...6)
                        .font(.system(size: 15))
                        .foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Creativiteit")
                        Spacer()
                        Text(String(format: "%.1f", settings.temperature).replacingOccurrences(of: ".", with: ","))
                            .foregroundColor(.secondary).monospacedDigit()
                    }
                    Slider(value: $settings.temperature, in: 0...1.5, step: 0.1)
                        .tint(Color(.label))
                        .accessibilityLabel("Creativiteit")
                }
                .padding(.vertical, 4)
                Picker("Geheugen (context)", selection: $settings.contextLength) {
                    ForEach(AppSettings.contextOptions, id: \.self) { Text("\($0) tokens").tag($0) }
                }
                if settings.systemPrompt != AppSettings.defaultSystemPrompt {
                    Button("Standaardprompt herstellen") { settings.systemPrompt = AppSettings.defaultSystemPrompt }
                }
            } header: { SectionHeader("Gedrag") } footer: {
                Text("Meer context onthoudt langere gesprekken, maar gebruikt meer geheugen.")
            }

            Section {
                Picker("Thema", selection: Binding(get: { settings.theme }, set: { settings.theme = $0 })) {
                    ForEach(ThemeChoice.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Snelheid tonen", isOn: $settings.showSpeed)
                Toggle("Trillingen", isOn: $settings.haptics)
            } header: { SectionHeader("Weergave") }
            .tint(.accentColor)

            Section {
                Button { showModels = true } label: {
                    HStack {
                        Text("Modellen beheren").foregroundColor(.primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundColor(Color(.tertiaryLabel))
                    }
                }
                Button("Alle gesprekken wissen", role: .destructive) { confirmDelete = true }
            } header: { SectionHeader("Gegevens") } footer: {
                Text("Alles draait op je toestel. Geen account, geen tracking.\nAI Local · versie \(version)")
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .padding(.top, 24)
            }
        }
        .navigationTitle("Instellingen")
        .sheet(isPresented: $showModels) { ModelsView() }
        .confirmationDialog("Alle gesprekken wissen?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Wis alles", role: .destructive) {
                chat.newConversation()
                store.deleteAll()
            }
        } message: {
            Text("Dit kan niet ongedaan worden gemaakt.")
        }
        .onAppear { contextAtOpen = settings.contextLength }
        .onDisappear {
            if settings.contextLength != contextAtOpen { chat.reloadForSettingsChange() }
        }
    }
}
