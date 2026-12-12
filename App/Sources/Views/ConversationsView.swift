import SwiftUI

struct ConversationsView: View {
    @EnvironmentObject var store: ConversationStore
    @EnvironmentObject var chat: ChatController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [Conversation] {
        let all = store.sorted.filter { !$0.messages.isEmpty }
        guard !query.isEmpty else { return all }
        return all.filter { c in
            c.title.localizedCaseInsensitiveContains(query) ||
            c.messages.contains { $0.content.localizedCaseInsensitiveContains(query) }
        }
    }

    private var groups: [(String, [Conversation])] {
        let cal = Calendar.current
        var today: [Conversation] = [], yesterday: [Conversation] = [], week: [Conversation] = [], older: [Conversation] = []
        let weekAgo = cal.date(byAdding: .day, value: -7, to: Date())!
        for c in filtered {
            if cal.isDateInToday(c.updatedAt) { today.append(c) }
            else if cal.isDateInYesterday(c.updatedAt) { yesterday.append(c) }
            else if c.updatedAt > weekAgo { week.append(c) }
            else { older.append(c) }
        }
        return [("Vandaag", today), ("Gisteren", yesterday), ("Vorige week", week), ("Ouder", older)].filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationStack {
            List {
                if filtered.isEmpty {
                    Text(query.isEmpty ? "Nog geen gesprekken." : "Niets gevonden.")
                        .foregroundColor(.secondary)
                        .listRowSeparator(.hidden)
                }
                ForEach(groups, id: \.0) { title, items in
                    Section {
                        ForEach(items) { c in
                            Button {
                                chat.open(c)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(c.title).font(.system(size: 16, weight: .semibold)).foregroundColor(.primary).lineLimit(1)
                                    Text(c.preview).font(.system(size: 14)).foregroundColor(.secondary).lineLimit(1)
                                }
                                .padding(.vertical, 4)
                            }
                            .swipeActions {
                                Button("Verwijder", role: .destructive) {
                                    if chat.conversation.id == c.id { chat.newConversation() }
                                    store.delete(c.id)
                                }
                            }
                        }
                    } header: { SectionHeader(title) }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Zoeken")
            .navigationTitle("Gesprekken")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        chat.newConversation()
                        dismiss()
                    } label: { Image(systemName: "square.and.pencil") }
                    .accessibilityLabel("Nieuw gesprek")
                }
                ToolbarItem(placement: .bottomBar) {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("Instellingen", systemImage: "gearshape").labelStyle(.titleAndIcon)
                    }
                    .foregroundColor(.primary)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}
