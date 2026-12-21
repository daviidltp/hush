import BovedaCore
import KDBXKit
import SwiftUI

/// Base abierta: pestañas de cristal abajo (Contraseñas, Generador, Auditoría, Ajustes) y la búsqueda aparte.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var tab: AppTab = .entries
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    enum AppTab: Hashable { case entries, generator, audit, settings, search }

    var body: some View {
        @Bindable var model = model
        TabView(selection: $tab) {
            Tab("Contraseñas", systemImage: "key.horizontal", value: .entries) {
                EntriesTab()
            }
            Tab("Generador", systemImage: "dice", value: .generator) {
                NavigationStack { GeneratorScreen() }
            }
            Tab("Auditoría", systemImage: "checkmark.shield", value: .audit) {
                NavigationStack { AuditScreen() }
            }
            .badge(model.audit.map { auditBadge($0) } ?? 0)
            Tab("Ajustes", systemImage: "gearshape", value: .settings) {
                NavigationStack { SettingsScreen() }
            }
            Tab(value: .search, role: .search) {
                NavigationStack {
                    SearchScreen(query: query)
                        .navigationDestination(for: UUID.self) { EntryDetailView(id: $0) }
                }
                .searchable(text: $query, prompt: "Buscar en \(model.openDatabase?.name ?? "la base")")
                .searchFocused($searchFocused)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // Al entrar en Buscar, el teclado sale ya con la barra lista para escribir.
        .onChange(of: tab) { _, new in
            if new == .search { Task { try? await Task.sleep(for: .milliseconds(150)); searchFocused = true } }
        }
        .toast($model.toast)
        .task(id: model.version) { model.refreshAudit() }
    }

    private func auditBadge(_ audit: Audit) -> Int {
        audit.pwned.count
    }
}

// MARK: - Lista

/// Qué se está viendo en la lista: una categoría (como en la barra lateral del Mac) o una carpeta.
enum EntryFilter: Hashable {
    case category(EntryCategory), group(UUID)

    static let all = EntryFilter.category(.all)
}

/// Pestaña Contraseñas: por carpetas o todo junto con píldoras, según Ajustes → Estilo.
struct EntriesTab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.browseStyle == .folders {
            NavigationStack {
                FolderScreen(groupID: nil)
                    .navigationDestination(for: UUID.self) { EntryDetailView(id: $0) }
                    .navigationDestination(for: FolderRoute.self) { route in
                        switch route {
                        case let .group(id): FolderScreen(groupID: id)
                        }
                    }
            }
        } else {
            ChipsEntriesTab()
        }
    }
}

struct ChipsEntriesTab: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @State private var filter: EntryFilter = .all
    @State private var editing: EntryDraft?
    @State private var creatingFolder = false
    @State private var folderName = ""

    var body: some View {
        NavigationStack {
            EntryList(entries: entries, filter: $filter, editing: $editing)
                .navigationTitle(title)
                .navigationDestination(for: UUID.self) { EntryDetailView(id: $0) }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Bloquear", systemImage: "lock") { model.lock(manual: true) }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Nueva carpeta", systemImage: "folder.badge.plus") { folderName = ""; creatingFolder = true }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if filter != .category(.trash) && filter != .group(model.vault?.recycleBinUUID ?? UUID()) {
                        AddEntryButton { newEntry() }
                    }
                }
                .sheet(item: $editing) { EntryEditorView(draft: $0) }
                .alert("Nueva carpeta", isPresented: $creatingFolder) {
                    TextField("Nombre", text: $folderName)
                    Button("Cancelar", role: .cancel) {}
                    Button("Crear") {
                        if let id = model.createFolder(named: folderName, in: currentGroup) {
                            withAnimation(reduceMotion ? nil : Theme.spring) { filter = .group(id) }
                        }
                    }
                } message: {
                    Text(currentGroup.flatMap { model.vault?.root.group($0)?.displayName }.map { "Dentro de «\($0)»." } ?? "")
                }
        }
    }

    private var entries: [KDBX.Entry] {
        _ = model.version
        switch filter {
        case let .category(category): return model.entries(in: category)
        case let .group(id): return model.entries(in: id)
        }
    }

    private var title: String {
        switch filter {
        case let .category(category): return category.title
        case let .group(id): return model.vault?.root.group(id)?.displayName ?? "Grupo"
        }
    }

    /// Carpeta que se está viendo (donde se crean entradas y carpetas nuevas).
    private var currentGroup: UUID? {
        if case let .group(id) = filter, id != model.vault?.recycleBinUUID { return id }
        return nil
    }

    private func newEntry() {
        guard let vault = model.vault else { return }
        var group = vault.root.uuid
        if case let .group(id) = filter, id != vault.recycleBinUUID { group = id }
        var draft = EntryDraft(entry: .make(title: ""), groupID: group, isNew: true)
        if case let .category(category) = filter, let kind = category.kind { draft.kind = kind }
        editing = draft
    }
}

struct EntryList: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let entries: [KDBX.Entry]
    @Binding var filter: EntryFilter
    @Binding var editing: EntryDraft?

    var body: some View {
        List {
            Section {
                ForEach(entries, id: \.uuid) { entry in
                    NavigationLink(value: entry.uuid) { EntryRow(entry: entry) }
                        .listRowBackground(Theme.backgroundSubtle)
                .listRowSeparator(.hidden)
                        .entryActions(entry, editing: $editing)
                }
            } header: {
                GroupChips(filter: $filter)
                    .textCase(nil)
                    .listRowInsets(EdgeInsets())
                    .padding(.top, 4)
                    .padding(.bottom, 14)
            }
            if entries.isEmpty {
                let category: EntryCategory = if case let .category(c) = filter { c } else { .all }
                ContentUnavailableView(category.emptyTitle, systemImage: category.symbol.replacingOccurrences(of: ".fill", with: ""),
                                       description: Text(category.emptyMessage))
                    .listRowBackground(Color.clear)
            }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, AddEntryButton.clearance, for: .scrollContent)
        .background(HushBackground())
        .animation(reduceMotion ? nil : Theme.spring, value: entries.map(\.uuid))
        .refreshable { await model.reload() }
    }
}

/// Píldoras de grupos encima de la lista.
struct GroupChips: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    @Binding var filter: EntryFilter
    @State private var renaming: UUID?
    @State private var deleting: UUID?
    @State private var newName = ""

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(.all)
                ForEach(EntryCategory.browsable, id: \.self) { chip($0) }
                ForEach(groups, id: \.uuid) { group in
                    FilterChip(title: group.displayName, symbol: "folder.fill", tint: Theme.iconBlue, selected: filter == .group(group.uuid)) {
                        withAnimation(reduceMotion ? nil : Theme.spring) { filter = .group(group.uuid) }
                    }
                    .id(EntryFilter.group(group.uuid))
                    .contextMenu {
                        Button("Renombrar", systemImage: "pencil") { newName = group.name ?? ""; renaming = group.uuid }
                        Button("Borrar carpeta", systemImage: "trash", role: .destructive) { deleting = group.uuid }
                    }
                }
                if model.hasTrash { chip(.trash) }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
        .onChange(of: filter) { _, new in withAnimation(reduceMotion ? nil : Theme.spring) { proxy.scrollTo(new, anchor: .center) } }
        }
        .alert("Renombrar carpeta", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nombre", text: $newName)
            Button("Cancelar", role: .cancel) {}
            Button("Guardar") { if let id = renaming { model.renameFolder(id, to: newName) } }
        }
        .confirmationDialog("¿Borrar la carpeta?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Borrar", role: .destructive) {
                guard let id = deleting else { return }
                if filter == .group(id) { filter = .all }
                model.deleteFolder(id)
            }
        } message: {
            Text("Se mueve a la papelera con todo lo que tiene dentro.")
        }
    }

    private var groups: [KDBX.Group] {
        guard let vault = model.vault else { return [] }
        _ = model.version
        let bin = vault.recycleBinUUID
        return vault.root.flattened(excluding: bin.map { [$0] } ?? []).dropFirst().map(\.group)
    }

    private func chip(_ category: EntryCategory) -> some View {
        let value = EntryFilter.category(category)
        return FilterChip(title: category.shortTitle, symbol: category.symbol, tint: category.tint, selected: filter == value) {
            withAnimation(reduceMotion ? nil : Theme.spring) { filter = value }
        }
        .id(value)
    }
}

struct EntryRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var model
    let entry: KDBX.Entry

    var body: some View {
        HStack(spacing: 12) {
            EntryIcon(entry: entry, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(entry.title.isEmpty ? "Sin título" : entry.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    if entry.isFavorite {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(Theme.star)
                            .accessibilityLabel("Favorito")
                    }
                }
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            }
            Spacer(minLength: 0)
            if let totp = TOTP.from(entry) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    CountdownRing(fraction: Double(totp.secondsRemaining(at: context.date)) / Double(totp.period), size: 20)
                }
                .accessibilityLabel("Tiene código 2FA")
            }
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        switch entry.kind {
        case .card:
            let last4 = FormFill.cardSummary(entry, resolve: { model.vault?.resolve($0) ?? $0 }).last4
            return last4.isEmpty ? "Tarjeta" : "•••• " + last4
        case .identity: return entry.identitySubtitle(resolve: { model.vault?.resolve($0) ?? $0 })
        case .note: return "Nota segura"
        case .login: return entry.userName.isEmpty ? (URL(string: entry.url)?.host() ?? " ") : entry.userName
        }
    }
}

extension View {
    /// Deslizar y mantener pulsado sobre una entrada: copiar, favorito, editar y borrar.
    func entryActions(_ entry: KDBX.Entry, editing: Binding<EntryDraft?>) -> some View {
        modifier(EntryActions(entry: entry, editing: editing))
    }
}

private struct EntryActions: ViewModifier {
    @Environment(AppModel.self) private var model
    let entry: KDBX.Entry
    @Binding var editing: EntryDraft?

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading) {
                Button("Contraseña", systemImage: "doc.on.doc") { copyPassword() }
                    .tint(Theme.blue)
            }
            .swipeActions(edge: .trailing) {
                Button(inBin ? "Borrar" : "A la papelera", systemImage: "trash", role: .destructive) {
                    model.mutate { $0.deleteEntry(entry.uuid) }
                }
                Button(entry.isFavorite ? "Quitar" : "Favorito", systemImage: entry.isFavorite ? "star.slash" : "star") {
                    model.mutate { $0.toggleFavorite(entry.uuid) }
                }
                .tint(Theme.amber)
            }
            .contextMenu {
                if !entry.userName.isEmpty {
                    Button("Copiar usuario", systemImage: "person") { model.copy(entry.userName, label: "Usuario") }
                }
                if !entry.string(FieldKey.password).isEmpty {
                    Button("Copiar contraseña", systemImage: "key.horizontal") { copyPassword() }
                }
                if let totp = TOTP.from(entry) {
                    Button("Copiar código 2FA", systemImage: "clock") { model.copy(totp.code(), label: "Código") }
                }
                Divider()
                Button(entry.isFavorite ? "Quitar de favoritos" : "Añadir a favoritos", systemImage: entry.isFavorite ? "star.slash" : "star") {
                    model.mutate { $0.toggleFavorite(entry.uuid) }
                }
                Button("Editar", systemImage: "pencil") {
                    if let group = model.vault?.locate(entry.uuid)?.group.uuid {
                        editing = EntryDraft(entry: entry, groupID: group, isNew: false)
                    }
                }
                Button(inBin ? "Borrar para siempre" : "Mover a la papelera", systemImage: "trash", role: .destructive) {
                    model.mutate { $0.deleteEntry(entry.uuid) }
                }
            }
    }

    private var inBin: Bool { model.vault?.isInRecycleBin(entry.uuid) ?? false }

    private func copyPassword() {
        model.copy(model.vault?.resolve(entry.string(FieldKey.password)) ?? "", label: "Contraseña")
    }
}

// MARK: - Búsqueda

/// Lupa: vacía, las categorías y lo abierto hace poco; al escribir, los resultados por relevancia y agrupados por tipo.
struct SearchScreen: View {
    @Environment(AppModel.self) private var model
    let query: String
    @State private var editing: EntryDraft?
    @State private var openCategory: EntryCategory?

    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        List {
            if searching {
                let results = model.search(query)
                ForEach(groups(results), id: \.kind) { group in
                    Section {
                        rows(group.entries)
                    } header: {
                        ListHeader("\(EntryCategory.of(group.kind).title) · \(group.entries.count)")
                    }
                }
                if results.isEmpty {
                    ContentUnavailableView.search(text: query).listRowBackground(Color.clear)
                }
            } else {
                let recents = model.recentEntries
                Section {
                    CategoryGrid(categories: categories, selection: $openCategory)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                if !recents.isEmpty {
                    Section { rows(recents) } header: { ListHeader("Recientes") }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 12, for: .scrollContent)
        .background(HushBackground())
        .navigationTitle("Buscar")
        .navigationDestination(item: $openCategory) { CategoryScreen(category: $0) }
        .sheet(item: $editing) { EntryEditorView(draft: $0) }
    }

    /// Todas las categorías; la papelera, si la base la tiene.
    private var categories: [EntryCategory] {
        [.all] + EntryCategory.browsable + (model.hasTrash ? [.trash] : [])
    }

    /// Resultados por tipo, cada grupo en el sitio de su mejor resultado y sin perder el orden de relevancia.
    private func groups(_ results: [KDBX.Entry]) -> [(kind: EntryKind, entries: [KDBX.Entry])] {
        var order: [EntryKind] = []
        var byKind: [EntryKind: [KDBX.Entry]] = [:]
        for entry in results {
            if byKind[entry.kind] == nil { order.append(entry.kind) }
            byKind[entry.kind, default: []].append(entry)
        }
        return order.map { ($0, byKind[$0] ?? []) }
    }

    private func rows(_ entries: [KDBX.Entry]) -> some View {
        ForEach(entries, id: \.uuid) { entry in
            NavigationLink(value: entry.uuid) { EntryRow(entry: entry) }
                .listRowBackground(Theme.backgroundSubtle)
                .listRowSeparator(.hidden)
                .entryActions(entry, editing: $editing)
        }
    }
}

extension EntryCategory {
    static func of(_ kind: EntryKind) -> EntryCategory {
        switch kind {
        case .login: return .logins
        case .card: return .cards
        case .identity: return .identities
        case .note: return .notes
        }
    }
}

// MARK: - Carpetas

enum FolderRoute: Hashable {
    case group(UUID)
}

/// Una carpeta: sus subcarpetas arriba y sus contraseñas debajo. La raíz es «Contraseñas».
struct FolderScreen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model
    let groupID: UUID?
    @State private var editing: EntryDraft?
    @State private var creatingFolder = false
    @State private var folderName = ""
    @State private var renaming: UUID?
    @State private var deleting: UUID?
    @State private var newName = ""
    @State private var category: EntryCategory = .all

    private var isRoot: Bool { groupID == nil || groupID == model.vault?.root.uuid }
    private var inBin: Bool { groupID != nil && model.vault?.recycleBinUUID == groupID }

    var body: some View {
        let contents = model.folderContents(groupID)
        // En la raíz, píldoras con las categorías del Mac. La papelera ya sale como carpeta.
        let filtered = isRoot && category != .all ? model.entries(in: category) : nil
        List {
            if isRoot {
                CategoryChips(selection: $category)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                    .listRowSeparator(.hidden)
            }
            if let filtered {
                Section {
                    ForEach(filtered, id: \.uuid) { entry in
                        NavigationLink(value: entry.uuid) { EntryRow(entry: entry) }
                            .rowStyle()
                            .entryActions(entry, editing: $editing)
                    }
                }
                if filtered.isEmpty {
                    ContentUnavailableView(category.emptyTitle, systemImage: category.symbol.replacingOccurrences(of: ".fill", with: ""),
                                           description: Text(category.emptyMessage))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .padding(.top, 40)
                }
            } else {
            if !contents.folders.isEmpty {
                Section {
                    ForEach(contents.folders, id: \.uuid) { folder in
                        let isBin = folder.uuid == model.vault?.recycleBinUUID
                        NavigationLink(value: FolderRoute.group(folder.uuid)) {
                            FolderRow(symbol: isBin ? "trash.fill" : "folder.fill", tint: isBin ? Theme.textSecondary : Theme.iconBlue,
                                      title: isBin ? "Papelera" : folder.displayName, count: folder.allEntries().count)
                        }
                        .rowStyle()
                        .contextMenu {
                            if !isBin {
                                Button("Renombrar", systemImage: "pencil") { newName = folder.name ?? ""; renaming = folder.uuid }
                                Button("Borrar carpeta", systemImage: "trash", role: .destructive) { deleting = folder.uuid }
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if !isBin {
                                Button("Borrar", systemImage: "trash", role: .destructive) { deleting = folder.uuid }
                                Button("Renombrar", systemImage: "pencil") { newName = folder.name ?? ""; renaming = folder.uuid }
                                    .tint(Theme.blue)
                            }
                        }
                    }
                } header: {
                    ListHeader("Carpetas")
                }
            }
            if !contents.entries.isEmpty {
                Section {
                    ForEach(contents.entries, id: \.uuid) { entry in
                        NavigationLink(value: entry.uuid) { EntryRow(entry: entry) }
                            .rowStyle()
                            .entryActions(entry, editing: $editing)
                    }
                } header: {
                    if !contents.folders.isEmpty || isRoot { ListHeader(isRoot ? "Sin carpeta" : "Contraseñas") }
                }
            }
            if contents.folders.isEmpty && contents.entries.isEmpty {
                ContentUnavailableView(inBin ? "Papelera vacía" : "Carpeta vacía", systemImage: inBin ? "trash" : "folder",
                                       description: Text(inBin ? "" : "Pulsa + para añadir una contraseña."))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .padding(.top, 60)
            }
            }
        }
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 12, for: .scrollContent)
        .contentMargins(.bottom, AddEntryButton.clearance, for: .scrollContent)
        .background(HushBackground())
        .animation(reduceMotion ? nil : Theme.spring, value: (filtered ?? contents.entries).map(\.uuid) + contents.folders.map(\.uuid))
        .refreshable { await model.reload() }
        .navigationTitle(title)
        .toolbar {
            if isRoot {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Bloquear", systemImage: "lock") { model.lock(manual: true) }
                }
            }
            if !inBin {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Nueva carpeta", systemImage: "folder.badge.plus") { folderName = ""; creatingFolder = true }
                }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !inBin { AddEntryButton { newEntry() } }
        }
        .sheet(item: $editing) { EntryEditorView(draft: $0) }
        .alert("Nueva carpeta", isPresented: $creatingFolder) {
            TextField("Nombre", text: $folderName)
            Button("Cancelar", role: .cancel) {}
            Button("Crear") { model.createFolder(named: folderName, in: groupID) }
        }
        .alert("Renombrar carpeta", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nombre", text: $newName)
            Button("Cancelar", role: .cancel) {}
            Button("Guardar") { if let id = renaming { model.renameFolder(id, to: newName) } }
        }
        .confirmationDialog("¿Borrar la carpeta?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Borrar", role: .destructive) { if let id = deleting { model.deleteFolder(id) } }
        } message: {
            Text("Se mueve a la papelera con todo lo que tiene dentro.")
        }
    }

    private var title: String {
        guard !isRoot, let groupID else { return "Contraseñas" }
        if inBin { return "Papelera" }
        return model.vault?.root.group(groupID)?.displayName ?? "Carpeta"
    }

    private func newEntry() {
        guard let vault = model.vault else { return }
        var draft = EntryDraft(entry: .make(title: ""), groupID: groupID ?? vault.root.uuid, isNew: true)
        if isRoot, let kind = category.kind { draft.kind = kind }
        editing = draft
    }
}

/// Fila de carpeta: icono, nombre y cuántas contraseñas tiene dentro.
struct FolderRow: View {
    let symbol: String
    let tint: Color
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.fill))
            Text(title).font(.body.weight(.medium)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 0)
            Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textTertiary)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
