import SwiftUI
import UniformTypeIdentifiers

enum AboutPanel {
    static func credits(in language: Language) -> NSAttributedString {
        let email = "luis@luismedel.com"
        let credit = String(format: language.text("Versión para macOS: %@"), "Luis Medel <\(email)>")
        let notice = language.text("Merche es un cliente no oficial de Mercedes me. No está afiliado a Mercedes-Benz ni cuenta con su respaldo o patrocinio.")
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacing = 8
        let text = NSMutableAttributedString(string: credit + "\n" + notice, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ])
        text.addAttribute(.link, value: "mailto:" + email, range: (credit as NSString).range(of: email))
        return text
    }
}

extension EnvironmentValues {
    @Entry var debug = false
}

struct DebugMode: ViewModifier {
    static let key = "modoDepuracion"
    static let forced = ProcessInfo.processInfo.environment["MERCHE_DEBUG"] != nil
    @AppStorage(DebugMode.key) private var enabled = false

    func body(content: Content) -> some View {
        content.environment(\.debug, Self.forced || enabled)
    }
}

@main
struct MercheApp: App {
    @StateObject private var store = GarageStore()
    @StateObject private var access = MercedesSignIn()
    @State private var tab = SettingsTab.general
    @State private var importSnapshot = false
    @State private var showHistory = false
    @AppStorage("tema") private var theme = Theme.system
    @AppStorage("acento") private var accent = Accent.system

    var body: some Scene {
        let language = Language.current
        Window("Merche", id: "principal") {
            MainView(tab: $tab)
                .sheet(isPresented: $showHistory) { TelemetryArchive(initialVehicle: store.selected) }
                .modifier(DebugMode())
                .fileImporter(isPresented: $importSnapshot, allowedContentTypes: [.json]) { result in
                    do { try store.importSnapshot(result.get()) }
                    catch let e as CocoaError where e.code == .userCancelled {}
                    catch { store.warning = error.localizedDescription }
                }
                .environmentObject(store).environmentObject(access)
                .environment(\.locale, language.locale)
                .preferredColorScheme(theme.scheme).tint(accent.color)
                .onReceive(NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)) { _ in
                    LanguagePreferences.shared.updateSystemLanguage()
                }
                .frame(minWidth: 840, minHeight: 575)
        }
        .defaultSize(width: 1140, height: 770)
        .commands {
            SidebarCommands()
            CommandGroup(replacing: .appInfo) {
                Button(language.text("Acerca de Merche")) {
                    NSApp.orderFrontStandardAboutPanel(options: [.credits: AboutPanel.credits(in: language)])
                }
            }
            CommandGroup(after: .newItem) {
                Button(language.text("Importar instantánea…")) { importSnapshot = true }
                    .keyboardShortcut("o")
                    .disabled(access.phase != nil)
                if case .file = store.source {
                    Button(language.text("Cerrar archivo")) { access.closeFile(in: store) }
                }
                Button(language.text("Histórico local de telemetría…")) { showHistory = true }
            }
        }

        Settings {
            SettingsView(tab: $tab)
                .environmentObject(store).environmentObject(access)
                .environment(\.locale, language.locale)
                .preferredColorScheme(theme.scheme).tint(accent.color)
        }
    }
}

enum AppSection: String, CaseIterable { case summary = "Resumen", controls = "Mandos", status = "Telemetría" }

struct VehicleSidebar: View {
    let vehicle: Vehicle
    @Binding var section: AppSection
    @EnvironmentObject private var store: GarageStore

    var body: some View {
        let model = vehicle.model
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    title(model)
                    Spacer(minLength: 0)
                    selector
                }
                HStack(spacing: 18) {
                    licensePlate
                    details(model)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                title(model)
                HStack {
                    licensePlate
                    Spacer(minLength: 0)
                    selector
                }
                details(model)
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
        .background {
            FamilyBackground(vehicle: vehicle).opacity(0.18)
                .mask(LinearGradient(colors: [.clear, .black, .clear],
                                     startPoint: .leading, endPoint: .trailing))
        }
    }

    private func title(_ model: Vehicle.Model) -> some View {
        HStack(spacing: 8) {
            Text(model.description).font(.system(size: 27, weight: .semibold))
                .lineLimit(2).minimumScaleFactor(0.75).help(model.description)
                .textSelection(.enabled)
            VehicleDetailsButton(vehicle: vehicle)
                .id(vehicle.id)
            if let code = model.code {
                Text(code).font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityLabel(tr("Código de modelo %@", code)).help(tr("Código de modelo"))
            }
        }
    }

    private var selector: some View {
        Picker("Vista", selection: $section) {
            ForEach(AppSection.allCases, id: \.self) { Text(tr($0.rawValue)).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize(horizontal: true, vertical: false).frame(minWidth: 265)
    }

    private var licensePlate: some View {
        HStack {
            Text(vehicle.licensePlate ?? tr("Matrícula no disponible"))
                .font(.callout.weight(.medium)).textSelection(.enabled)
            let options = store.accounts(for: vehicle.id)
            if options.count > 1, let account = store.account(for: vehicle.id) {
                Picker("Cuenta", selection: Binding(get: { account.id }, set: {
                    store.selectAccount($0, for: vehicle.id)
                })) {
                    ForEach(options) { Text($0.name).tag($0.id) }
                }.labelsHidden().controlSize(.small).frame(maxWidth: 145)
                    .help(tr("Cuenta para consultar el vehículo y usar sus mandos"))
            }
        }
    }

    private func details(_ model: Vehicle.Model) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            detail(tr("Acabado"), model.trimLevel)
            detail(tr("Color"), model.color)
            detail(tr("Tapicería"), model.upholstery)
        }.font(.callout).textSelection(.enabled)
    }

    @ViewBuilder private func detail(_ name: String, _ value: String?) -> some View {
        if let value {
            Text("\(Text(name).foregroundStyle(.secondary))  \(value)")
                .lineLimit(3).help(value)
        }
    }
}

struct MainView: View {
    @EnvironmentObject var store: GarageStore
    @Environment(\.debug) private var debug
    @State private var section = AppSection.summary
    @State private var history = false
    @State private var historyAccount: String?
    @EnvironmentObject private var access: MercedesSignIn
    @Binding var tab: SettingsTab
    @Environment(\.openSettings) private var openSettings
    @AppStorage("mostrarCuenta") private var showAccount = true
    @State private var visibility = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $visibility) {
            VStack(alignment: .leading, spacing: 0) {
                List(selection: $store.selected) {
                    Section {
                        ForEach(store.garage.vehicles) { v in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(v.licensePlate ?? v.name).fontWeight(.medium)
                                if showAccount, let account = store.account(for: v.id) {
                                    Text(account.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }.padding(.vertical, 4).tag(v.id)
                        }
                    } header: {
                        if !store.garage.vehicles.isEmpty { Text("Vehículos") }
                    }
                }.listStyle(.sidebar)
                Divider()
                if case .file(let name) = store.source {
                    Label(name, systemImage: "doc").lineLimit(2).padding()
                } else {
                    Button(action: manageAccounts) {
                        HStack(spacing: 9) {
                            Image(.mercedesStar)
                                .resizable().scaledToFit().frame(width: 24, height: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Mercedes me").fontWeight(.medium)
                                Text(accountSummary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "gearshape").foregroundStyle(.secondary)
                        }
                        .padding(14).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    .accessibilityLabel(store.accounts.isEmpty ? "Mercedes me" : tr("Gestionar cuentas de Mercedes me"))
                    .accessibilityValue(accountSummary)
                }
            }.navigationSplitViewColumnWidth(min: 185, ideal: 220, max: 300)
        } detail: {
            if let v = store.vehicle {
                VStack(spacing: 0) {
                    VehicleSidebar(vehicle: v, section: $section)
                    Divider()
                    switch section {
                    case .summary: Overview(v: v, section: $section)
                    case .controls:
                        if store.selectedAccount?.isConnected == true {
                            ControlsPanel(v: v, center: store.controls, account: store.selectedAccount?.name, data: store.data).id(store.session.uuidString + v.id)
                        } else if store.source == .service {
                            if store.selectedAccount?.isConnecting == true {
                                ProgressView("Conectando con Mercedes me…").centerEmptyState()
                            } else {
                                EmptyState(tr("Mandos sin conexión"),
                                    description: tr("Pulsa Actualizar para volver a conectar con Mercedes me."))
                            }
                        } else {
                            EmptyState(tr("Archivo de solo lectura")) {
                                Button("Cerrar archivo y volver a Mercedes me") { access.closeFile(in: store) }
                            }
                        }
                    case .status: SignalExplorer(v: v).id(store.session.uuidString + v.id)
                    }
                }
                .task(id: store.session.uuidString + v.id) { await store.loadConsumption(v.id) }
                .task(id: store.session.uuidString + v.id) { await store.monitorStatus(v.id) }
                .task(id: store.session.uuidString + v.id) { await store.controls.load(v.id) }
            } else if store.source == .empty {
                VStack(spacing: 16) {
                    MercedesStar()
                    if let phase = access.phase {
                        ProgressView(phase).controlSize(.small)
                        Button("Cancelar") { access.cancel() }
                    } else if access.canRestore {
                        Button("Reintentar conexión") { access.restore(in: store) }
                            .buttonStyle(.borderedProminent)
                    } else {
                        Button("Entrar con Mercedes me") { access.signIn(in: store) }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else if !store.garage.vehicles.isEmpty {
                EmptyState(tr("Selecciona un vehículo"))
            } else {
                EmptyState(store.source == .service ? tr("Sin vehículos disponibles") : tr("El archivo no contiene vehículos")) {
                    if store.source == .service { Button("Gestionar cuentas…", action: manageAccounts) }
                }
            }
        }
        .toolbar {
            if store.isConnecting || (access.phase != nil && store.source != .empty) { ProgressView().controlSize(.small) }
            if store.source == .service {
                Button { Task { await store.refresh() } } label: { Label("Actualizar", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").disabled(store.isConnecting)
            }
            if debug { networkCalls }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            SnapshotStore.waitForWrites()
            store.telemetryHistory.waitForWrites()
        }
        .sheet(isPresented: $history) {
            if let account = store.accounts.first(where: { $0.id == historyAccount }) {
                RequestHistory(log: account.log)
            } else if historyAccount == nil {
                RequestHistory(log: store.accessLog ?? store.log)
            }
        }
        .onChange(of: debug) { if !debug { history = false } }
        .onChange(of: store.accounts.map(\.id)) { _, ids in
            if historyAccount == nil { history = false }
            if let historyAccount, !ids.contains(historyAccount) { history = false }
        }
        .onAppear {
            // Keep the XCTest host from opening a real account during tests.
            if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
                access.restore(in: store)
            }
        }
        .alert(store.warning ?? "", isPresented: Binding(get: { store.warning != nil }, set: { if !$0 { store.warning = nil } })) {
            Button("Aceptar") { store.warning = nil }
        }
    }

    @ViewBuilder private var networkCalls: some View {
        if store.accounts.count > 1 || (!store.accounts.isEmpty && store.accessLog != nil) {
            Menu {
                if store.accessLog != nil {
                    Button("Último intento de acceso") { historyAccount = nil; history = true }
                    Divider()
                }
                ForEach(store.accounts) { account in
                    Button(account.name) { historyAccount = account.id; history = true }
                }
            } label: { Label("Llamadas de red", systemImage: "network") }
            .help(tr("Llamadas de red por cuenta"))
        } else {
            Button { historyAccount = store.accounts.first?.id; history = true } label: {
                Label("Llamadas de red", systemImage: "network")
            }.help(tr("Llamadas de red"))
        }
    }

    private func manageAccounts() {
        tab = .accounts
        openSettings()
    }

    private var accountSummary: String {
        let total = store.accounts.count
        if store.accounts.contains(where: { $0.failure != nil }) { return tr("Revisar conexión") }
        if total == 0 { return tr("Gestionar cuentas") }
        return total == 1 ? tr("1 cuenta") : tr("%@ cuentas", total)
    }
}
