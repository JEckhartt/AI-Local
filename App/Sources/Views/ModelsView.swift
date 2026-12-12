import SwiftUI
import UniformTypeIdentifiers

struct ModelsView: View {
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var chat: ChatController
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false
    @State private var toDelete: LocalModel?

    private var available: [CatalogModel] { CatalogModel.all.filter { !models.isInstalled($0) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(models.installed) { m in installedRow(m) }
                } header: { SectionHeader("Op dit toestel") }

                if !available.isEmpty {
                    Section {
                        ForEach(available) { m in availableRow(m) }
                    } header: { SectionHeader("Beschikbaar") }
                }

                Section {
                    Button { showImporter = true } label: {
                        HStack(spacing: 10) {
                            if models.isImporting { ProgressView() } else { Image(systemName: "plus") }
                            Text(models.isImporting ? "Importeren…" : "Importeer .gguf uit Bestanden").fontWeight(.semibold)
                        }
                        .foregroundColor(.primary)
                    }
                    .disabled(models.isImporting)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let e = models.lastError { Text(e).foregroundColor(.red) }
                        Text("Modellen gebruiken \(Format.bytes(models.usedBytes)) · \(Format.bytes(models.freeBytes)) vrij")
                        Text("Werkgeheugen voor deze app: \(Format.bytes(MemoryInfo.limit))")
                        Text("Tip: je kunt ook .gguf-bestanden in de map AI Local zetten via de Bestanden-app.")
                    }
                    .padding(.top, 8)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Modellen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }.fontWeight(.semibold)
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data, .data]) { result in
                if case .success(let url) = result { Task { await models.importFile(at: url) } }
            }
            .confirmationDialog("Model verwijderen?", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
                Button("Verwijder \(toDelete?.displayName ?? "")", role: .destructive) {
                    if let m = toDelete {
                        if m.fileName == chat.activeModel?.fileName {
                            chat.stop()
                            LlamaEngine.shared.unload()
                            settings.activeModelFile = ""
                        }
                        models.delete(m)
                        if let next = models.installed.first { chat.selectModel(next) }
                    }
                    toDelete = nil
                }
            } message: {
                Text("Je kunt het later opnieuw downloaden.")
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func installedRow(_ m: LocalModel) -> some View {
        let active = m.fileName == chat.activeModel?.fileName
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(m.displayName).font(.system(size: 16, weight: .semibold))
                Text("\(m.quant) · \(Format.bytes(m.sizeBytes))\(active ? " · actief" : "")")
                    .font(.system(size: 13)).foregroundColor(.secondary)
            }
            Spacer()
            if active {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).foregroundColor(.accentColor)
                    .accessibilityLabel("Actief")
            } else {
                Button("Gebruik") {
                    Haptics.tap(settings.haptics)
                    chat.selectModel(m)
                }
                .buttonStyle(PillButtonStyle())
            }
        }
        .padding(.vertical, 4)
        .swipeActions {
            Button("Verwijder", role: .destructive) { toDelete = m }
        }
    }

    private func availableRow(_ m: CatalogModel) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(m.name).font(.system(size: 16, weight: .semibold))
                    if let d = models.downloads[m.id] {
                        Text("Downloaden · \(Format.bytes(d.received)) van \(Format.bytes(d.total))")
                            .font(.system(size: 13).monospacedDigit()).foregroundColor(.secondary)
                    } else {
                        Text("Q4_K_M · \(Format.bytes(m.sizeBytes)) · \(MemoryInfo.fits(modelBytes: m.sizeBytes) ? m.note : "te groot voor geheugen")")
                            .font(.system(size: 13)).foregroundColor(.secondary)
                    }
                }
                Spacer()
                if models.downloads[m.id] != nil {
                    RoundIcon(systemName: "stop.fill", label: "Download annuleren") { models.cancel(m) }
                } else {
                    RoundIcon(systemName: "arrow.down", label: "Download \(m.name)") { models.download(m) }
                }
            }
            if let d = models.downloads[m.id] {
                ProgressView(value: d.fraction).tint(Color(.label))
            }
        }
        .padding(.vertical, 4)
    }
}

struct SectionHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundColor(.secondary)
    }
}

struct RoundIcon: View {
    let systemName: String
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.primary)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(.primary)
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Capsule().fill(Color(.secondarySystemBackground)))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
