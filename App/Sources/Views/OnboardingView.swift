import SwiftUI
import UniformTypeIdentifiers

struct OnboardingView: View {
    @EnvironmentObject var models: ModelManager
    @EnvironmentObject var settings: AppSettings
    @State private var choice: String = MemoryInfo.fits(modelBytes: 2_497_281_120) ? "qwen3-4b" : "qwen3-1.7b"
    @State private var showImporter = false

    private var selected: CatalogModel { CatalogModel.all.first { $0.id == choice } ?? CatalogModel.all[0] }
    private let options: [(id: String, title: String)] = [("qwen3-4b", "Gebalanceerd"), ("qwen3-1.7b", "Snel")]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(.label))
                .frame(width: 56, height: 56)
                .overlay(Image(systemName: "cpu").font(.system(size: 26, weight: .medium)).foregroundColor(Color(.systemBackground)))
                .accessibilityHidden(true)

            Text("Jouw AI.\nOp je toestel.")
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.5)
                .padding(.top, 28)
            Text("Kies een model om te downloaden. Daarna werkt alles offline — niets verlaat je iPhone.")
                .font(.body)
                .foregroundColor(.secondary)
                .padding(.top, 12)

            VStack(spacing: 10) {
                ForEach(options, id: \.id) { opt in
                    let m = CatalogModel.all.first { $0.id == opt.id }!
                    OptionCard(title: opt.title,
                               subtitle: "\(m.name) · ± \(Format.bytes(m.sizeBytes)) · \(MemoryInfo.fits(modelBytes: m.sizeBytes) ? m.note : "te groot voor geheugen")",
                               selected: choice == opt.id,
                               trailing: .radio) { choice = opt.id }
                }
                OptionCard(title: "Eigen bestand", subtitle: "Importeer een .gguf uit Bestanden", selected: false, trailing: .chevron) {
                    showImporter = true
                }
            }
            .padding(.top, 32)
            .disabled(isBusy)

            Spacer(minLength: 16)

            if let error = models.lastError {
                Text(error).font(.footnote).foregroundColor(.red).padding(.bottom, 12)
            }

            primaryButton
            Text(footerText)
                .font(.footnote)
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 12)
        }
        .padding(.horizontal, 24)
        .padding(.top, 48)
        .padding(.bottom, 12)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType(filenameExtension: "gguf") ?? .data, .data]) { result in
            if case .success(let url) = result {
                Task { await models.importFile(at: url) }
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var isBusy: Bool { models.downloads[choice] != nil || models.isImporting }

    @ViewBuilder private var primaryButton: some View {
        if models.isImporting {
            ProgressCapsule(label: "Importeren…", fraction: nil)
        } else if let state = models.downloads[choice] {
            Button { models.cancel(selected) } label: {
                ProgressCapsule(label: "\(Format.bytes(state.received)) van \(Format.bytes(state.total))", fraction: state.fraction)
            }
            .accessibilityHint("Tik om te annuleren")
        } else {
            Button {
                Haptics.tap(settings.haptics)
                settings.activeModelFile = selected.fileName
                models.download(selected)
            } label: {
                Text(models.partialBytes(selected) > 0 ? "Hervat download" : "Download (\(Format.bytes(selected.sizeBytes)))")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .foregroundColor(Color(.systemBackground))
                    .background(Capsule().fill(Color(.label)))
            }
        }
    }

    private var footerText: String {
        models.downloads[choice] != nil ? "Laat de app open voor de snelste download" : "Wifi aanbevolen · eenmalig"
    }
}

struct ProgressCapsule: View {
    let label: String
    let fraction: Double?

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(Color(.secondarySystemBackground))
            if let fraction {
                GeometryReader { geo in
                    Capsule().fill(Color(.label)).frame(width: max(54, geo.size.width * fraction))
                }
            }
            Text(label)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundColor(fraction ?? 0 > 0.5 ? Color(.systemBackground) : Color(.label))
                .frame(maxWidth: .infinity)
        }
        .frame(height: 54)
        .clipShape(Capsule())
    }
}

struct OptionCard: View {
    enum Trailing { case radio, chevron }
    let title: String
    let subtitle: String
    let selected: Bool
    let trailing: Trailing
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundColor(.primary)
                    Text(subtitle).font(.system(size: 13)).foregroundColor(.secondary)
                }
                Spacer()
                switch trailing {
                case .radio:
                    ZStack {
                        Circle().strokeBorder(selected ? Color(.label) : Color(.systemGray3), lineWidth: 1.5)
                        if selected {
                            Circle().fill(Color(.label))
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(Color(.systemBackground))
                        }
                    }
                    .frame(width: 22, height: 22)
                case .chevron:
                    Image(systemName: "chevron.right").foregroundColor(.secondary)
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? Color(.label) : Color(.separator), lineWidth: selected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
