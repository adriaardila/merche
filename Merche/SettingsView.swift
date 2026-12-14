import SwiftUI

enum SettingsTab { case general, accounts, advanced }

enum Theme: String, CaseIterable {
    case system = "Sistema", light = "Claro", dark = "Oscuro"
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum Accent: String, CaseIterable {
    case system = "Sistema", blue = "Azul", indigo = "Índigo", purple = "Violeta", pink = "Rosa"
    case orange = "Naranja", green = "Verde", turquoise = "Turquesa", graphite = "Grafito"
    var color: Color? {
        switch self {
        case .system: nil
        case .blue: .blue
        case .indigo: .indigo
        case .purple: .purple
        case .pink: .pink
        case .orange: .orange
        case .green: .green
        case .turquoise: .teal
        case .graphite: .gray
        }
    }
}

struct SettingsView: View {
    @Binding var tab: SettingsTab
    @EnvironmentObject private var store: GarageStore

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }.tag(SettingsTab.general)
            AccountSettings()
                .tabItem { Label("Cuentas", systemImage: "person.2") }.tag(SettingsTab.accounts)
            AdvancedSettings(defaults: store.defaults)
                .tabItem { Label("Avanzado", systemImage: "slider.horizontal.3") }.tag(SettingsTab.advanced)
        }
        .frame(width: 590, height: tab == .advanced ? 500 : 420)
    }
}

struct GeneralSettings: View {
    @AppStorage("tema") private var theme = Theme.system
    @AppStorage("acento") private var accent = Accent.system

    var body: some View {
        Form {
            Section {
                LanguagePicker()
            }
            Section("Apariencia") {
                Picker("Tema", selection: $theme) {
                    ForEach(Theme.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
                }.pickerStyle(.segmented)
                LabeledContent("Color de acento") {
                    HStack(spacing: 8) {
                        ForEach(Accent.allCases, id: \.self) { option in
                            Button { accent = option } label: {
                                ZStack {
                                    if let color = option.color {
                                        Circle().fill(color)
                                    } else {
                                        Circle().fill(AngularGradient(colors: [.pink, .orange, .yellow, .green, .blue, .purple, .pink], center: .center))
                                    }
                                    if option == accent {
                                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                                            .shadow(radius: 1)
                                    }
                                }.frame(width: 21, height: 21)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tr(option.rawValue))
                            .accessibilityAddTraits(option == accent ? .isSelected : [])
                            .help(tr(option.rawValue))
                        }
                    }
                }
            }
        }.formStyle(.grouped)
    }
}

struct AccountSettings: View {
    @EnvironmentObject private var store: GarageStore
    @EnvironmentObject private var access: MercedesSignIn
    @AppStorage("mostrarCuenta") private var showAccount = true
    @State private var edit: GarageStore.Account?
    @State private var close: GarageStore.Account?
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Mercedes me").font(.title2.bold())
                Spacer()
                if let phase = access.phase {
                    ProgressView().controlSize(.small)
                    Text(phase).foregroundStyle(.secondary)
                    Button("Cancelar") { access.cancel() }
                } else if case .file = store.source {
                    Button("Cerrar archivo") { access.closeFile(in: store) }
                } else {
                    Button { access.signIn(in: store) } label: {
                        Label("Añadir cuenta", systemImage: "plus")
                    }.buttonStyle(.bordered)
                }
            }
            if case .file(let name) = store.source {
                EmptyState(tr("Instantánea abierta"), description: tr("Cierra «%@» para volver a tus cuentas.", name))
            } else if store.accounts.isEmpty {
                EmptyState(tr("Sin cuentas"))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(store.accounts) { account in
                            if account.id != store.accounts.first?.id { Divider() }
                            row(account)
                        }
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary) }
                }
                if store.garage.vehicles.contains(where: { store.accounts(for: $0.id).count > 1 }) {
                    Text("En los vehículos compartidos, elige la cuenta junto a la matrícula.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Toggle("Mostrar el nombre de la cuenta bajo cada matrícula", isOn: $showAccount)
        }
        .padding(22)
        .alert(tr("Nombre de la cuenta en este Mac"), isPresented: Binding(get: { edit != nil }, set: { if !$0 { edit = nil } }),
               presenting: edit) { account in
            TextField("Nombre", text: $name)
            Button("Cancelar", role: .cancel) {}
            Button("Guardar") { store.renameAccount(account.id, name: name) }
                .disabled(!store.isNameAvailable(name, for: account.id))
        } message: { _ in
            if store.accounts.count > 1 { Text("Elige un nombre distinto para cada cuenta.") }
        }
        .alert(tr("¿Cerrar sesión en «%@»?", close?.name ?? ""), isPresented: Binding(get: { close != nil }, set: { if !$0 { close = nil } }),
               presenting: close) { account in
            Button("Cancelar", role: .cancel) {}
            Button("Cerrar sesión", role: .destructive) { access.signOut(in: store, account: account.id) }
        } message: { _ in
            Text("Se eliminarán el acceso del llavero y la instantánea de esta cuenta. El histórico seguirá en este Mac.")
        }
    }

    private func row(_ account: GarageStore.Account) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "person.crop.circle.fill").font(.system(size: 32))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(account.name).font(.headline).lineLimit(1).truncationMode(.middle)
                    Button {
                        name = account.name
                        edit = account
                    } label: { Label("Cambiar nombre", systemImage: "pencil").labelStyle(.iconOnly) }
                        .buttonStyle(.borderless).help(tr("Cambiar nombre"))
                }
                if account.isConnecting {
                    Text("Conectando…").foregroundStyle(.secondary)
                } else if let failure = account.failure {
                    Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if account.isConnected {
                    let count = account.vehicles.count
                    Text(count == 1 ? tr("Conectada · 1 vehículo") : tr("Conectada · %@ vehículos", count))
                        .foregroundStyle(.secondary)
                }
                if !account.vehicles.isEmpty {
                    Text(account.vehicles.map { $0.licensePlate ?? $0.name }.joined(separator: " · "))
                        .font(.callout).lineLimit(2).foregroundStyle(.secondary)
                }
                if let status = account.channelError {
                    Text(status).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            AccountDetailsButton(id: account.id, name: account.name)
            if !account.isConnecting && (account.failure != nil || account.channelError != nil) {
                Button("Reintentar") { Task { await access.recover(account.id, in: store) } }
            }
            Button("Cerrar sesión…") { close = account }
        }.padding(14)
    }
}

struct AdvancedSettings: View {
    let defaults: UserDefaults
    @EnvironmentObject private var store: GarageStore
    @AppStorage private var debug: Bool
    @State private var app: AppIdentifiers
    @State private var stored: AppIdentifiers

    init(defaults: UserDefaults) {
        self.defaults = defaults
        _debug = AppStorage(wrappedValue: false, DebugMode.key, store: defaults)
        let current = AppIdentifiers.read(from: defaults)
        _app = State(initialValue: current)
        _stored = State(initialValue: current)
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Toggle(isOn: DebugMode.forced ? .constant(true) : $debug) {
                        Text("Modo de depuración")
                        if DebugMode.forced {
                            Text("Para cambiar este ajuste, abre la app sin la variable MYMERCEDES_DEBUG.")
                        } else {
                            Text("Permite ver el detalle de las lecturas y copiar llamadas de red con credenciales.")
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(DebugMode.forced)
                }
                Section {
                    TextField("Aplicación", text: $app.name).help("X-ApplicationName")
                    TextField("Versión de la aplicación", text: $app.version).help("ris-application-version")
                    TextField("Sistema operativo", text: $app.system).help("ris-os-name")
                    TextField("Versión del sistema", text: $app.systemVersion).help("ris-os-version")
                    TextField("Versión del SDK", text: $app.sdk).help("ris-sdk-version")
                    TextField("User-Agent", text: $app.customUserAgent, prompt: Text(app.defaultUserAgent))
                        .help(tr("Deja User-Agent vacío para generarlo automáticamente."))
                } header: {
                    Text("Identificadores de las solicitudes")
                } footer: {
                    if !app.isValid {
                        Text("Completa los campos con caracteres ASCII imprimibles, sin espacios en los extremos y con un máximo de 512 caracteres por cabecera.")
                            .foregroundStyle(.red)
                    } else if app != stored {
                        Text("Los cambios se aplican a las próximas solicitudes de todas las cuentas.")
                        if store.accounts.contains(where: \.isConnected) {
                            Text("Pulsa Actualizar para reabrir los canales.")
                        }
                    }
                }
            }.formStyle(.grouped)
            Divider()
            HStack {
                Button("Restablecer valores") { app = AppIdentifiers() }
                    .disabled(app == AppIdentifiers())
                Spacer()
                Button("Descartar") { app = stored }.disabled(app == stored)
                Button("Guardar") {
                    app.save(in: defaults)
                    stored = app
                }.buttonStyle(.borderedProminent).disabled(!app.isValid || app == stored)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
    }
}
