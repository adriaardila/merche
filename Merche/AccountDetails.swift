import SwiftUI

struct AccountDetailsButton: View {
    let id: String
    let name: String
    @EnvironmentObject private var store: GarageStore
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            Image(systemName: "info.circle").font(.system(size: 17)).frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(tr("Información de %@", name))
        .help(tr("Información de %@", name))
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            if let account = store.accounts.first(where: { $0.id == id }) {
                AccountDetails(account: account)
                    .id(account.revision)
            }
        }
    }
}

private struct AccountDetails: View {
    let account: GarageStore.Account
    @EnvironmentObject private var store: GarageStore
    @EnvironmentObject private var access: MercedesSignIn
    @State private var data = AccountInfo()
    @State private var saved: Bool?
    @State private var telemetryHistory: [String: HistorySummary]?
    @State private var historyError = false
    @State private var isLoading = true
    @State private var query = UUID()

    var body: some View {
        AccountCard(account: account, data: data, saved: saved,
                    telemetryHistory: telemetryHistory, historyError: historyError,
                    isLoading: isLoading || account.isConnecting) { query = UUID() }
            .task(id: query) {
                saved = access.saved(account.id)
                isLoading = true
                data = AccountInfo()
                await store.fetchDetails(account) { data.receive($0) }
                if !Task.isCancelled { isLoading = false }
            }
            .task(id: query) {
                let keys = store.historyKeys(for: account)
                historyError = false
                do {
                    let summary = try await store.telemetryHistory.summary(for: keys)
                    guard !Task.isCancelled else { return }
                    telemetryHistory = summary
                } catch {
                    if !Task.isCancelled { historyError = true }
                }
            }
            .onChange(of: account.isConnecting) { _, isConnecting in
                if !isConnecting { query = UUID() }
            }
    }
}

struct AccountCard: View {
    enum Category: String, CaseIterable {
        case profile = "Perfil", garage = "Vehículos", session = "Acceso", agreements = "Acuerdos"
    }

    let account: GarageStore.Account
    let data: AccountInfo
    let saved: Bool?
    let telemetryHistory: [String: HistorySummary]?
    var historyError = false
    var isLoading = false
    var update: () -> Void
    @State var category: Category = .profile
    @State private var showTaxDetails = false
    @State private var findAgreement = ""
    @Environment(\.dismiss) private var close

    private var profile: AccountProfile { data.profile }
    private var vehicles: [Vehicle] { account.vehicles }
    private var status: String {
        if account.isConnecting { return tr("Conectando…") }
        if account.failure != nil { return tr("Revisar conexión") }
        return account.isConnected ? tr("Conectada") : tr("Sin conexión")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("Información de la cuenta", selection: $category) {
                ForEach(Category.allCases, id: \.self) { option in
                    Text(option == .garage ? tr("Vehículos (%@)", vehicles.count) : tr(option.rawValue)).tag(option)
                }
            }
            .labelsHidden().pickerStyle(.segmented)
            .padding(.horizontal, 18).padding(.bottom, 14)
            Divider()
            if category == .agreements && !data.agreements.isEmpty {
                agreementSearch
            }
            ScrollablePanel {
                VStack(alignment: .leading, spacing: 16) {
                    switch category {
                    case .profile: personalData
                    case .garage: garage
                    case .session: session
                    case .agreements: agreements
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
            }.id(category)
        }
        .frame(width: 446, height: 498)
        .privacySensitive()
        // Opening a document gives the browser focus. Keep the same details view,
        // search query and scroll position until the user returns.
        .interactiveDismissDisabled(category == .agreements)
        .onChange(of: category) { _, _ in showTaxDetails = false }
        .onChange(of: isLoading) { _, _ in showTaxDetails = false }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(.tint.opacity(0.13))
                if let photo = data.photo {
                    Image(decorative: photo, scale: 2).resizable().scaledToFill()
                } else if let name = profile.name {
                    Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                        .font(.title2.weight(.semibold)).foregroundStyle(.tint)
                } else {
                    Image(systemName: "person.fill").font(.title2).foregroundStyle(.tint)
                }
            }.frame(width: 52, height: 52).clipShape(Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: profile.name ?? account.name)
                    .font(.title3.bold()).lineLimit(2).textSelection(.enabled)
                HStack(spacing: 5) {
                    Circle().fill(account.failure != nil ? Color.orange : account.isConnected ? .green : .secondary)
                        .frame(width: 7, height: 7)
                    Text(verbatim: (profile.name == nil || profile.name == account.name) ? status : account.name + " · " + status)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 0)
            if isLoading {
                ProgressView().controlSize(.small).accessibilityLabel("Consultando la cuenta")
            } else {
                Button(action: update) {
                    Label("Actualizar ficha", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                }.buttonStyle(.borderless).help(tr("Volver a consultar la ficha"))
            }
            Button { close() } label: {
                Label("Cerrar", systemImage: "xmark.circle.fill").labelStyle(.iconOnly)
                    .font(.system(size: 17)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help(tr("Cerrar"))
        }.padding(18)
    }

    @ViewBuilder private var personalData: some View {
        if let reason = data.failures[.profile] {
            warning(tr("Perfil de Mercedes me"), reason)
        } else if !isLoading, profile.contact.isEmpty, let session = data.session, session.subject == nil,
                  let permissions = session.permissions, Set(permissions.split(separator: " ")).isDisjoint(with: ["profile", "email", "phone", "address"]) {
            Text("Vuelve a iniciar sesión para solicitar acceso a tus datos de contacto.")
                .foregroundStyle(.secondary).centerEmptyState()
        } else if !isLoading, profile.name == nil, profile.contact.isEmpty {
            Text("Sin datos de contacto para esta sesión.").foregroundStyle(.secondary).centerEmptyState()
        }
        section(tr("Contacto"), icon: "person.text.rectangle", rows: profile.contact)
        section(tr("Datos personales"), icon: "person", rows: profile.person)
        section(tr("Domicilio"), icon: "house", rows: profile.address)
        if let tax = profile.user["taxNumber"]?.trimmedText {
            HStack {
                Text("Identificación fiscal").foregroundStyle(.secondary)
                Spacer()
                if showTaxDetails { Text(verbatim: tax).textSelection(.enabled) }
                Button(showTaxDetails ? tr("Ocultar") : tr("Mostrar")) { showTaxDetails.toggle() }
                    .controlSize(.small)
            }
        }
        section(tr("Preferencias de contacto"), icon: "envelope", rows: profile.communications)
        section(tr("Unidades y ajustes del conductor"), icon: "slider.horizontal.3", rows: profile.preferences)
        if let reason = data.failures[.photo] { warning(tr("Foto de perfil"), reason) }
    }

    @ViewBuilder private var garage: some View {
        if let failure = account.failure { warning(tr("Garaje"), failure) }
        if vehicles.isEmpty {
            if !account.isConnecting && account.failure == nil {
                Text("Sin vehículos disponibles").foregroundStyle(.secondary).centerEmptyState()
            }
        } else {
            if historyError {
                warning(tr("Histórico local"), tr("No se pudo consultar la base de este Mac."))
            }
            ForEach(vehicles) { car in
                let title = car.model.description
                VStack(alignment: .leading, spacing: 10) {
                    section(title, rows: AccountProfile.permissions(car))
                    if !historyError, let telemetryHistory {
                        if let summary = telemetryHistory[car.id] {
                            statistics(summary)
                        } else {
                            Text("Sin lecturas guardadas en este Mac.").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private func statistics(_ summary: HistorySummary) -> some View {
        VStack(spacing: 10) {
            Text("Histórico local · Todas las cuentas").font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                digit(summary.signals.formatted(.number.locale(Language.current.locale)), tr("Señales distintas"))
                Divider()
                digit(summary.readings.formatted(.number.locale(Language.current.locale)), tr("Lecturas guardadas"))
            }
            if let first = summary.first, let last = summary.last {
                Divider()
                row(AccountDetail(tr("Primera recepción"), AccountProfile.formattedDate(first)))
                row(AccountDetail(tr("Última recepción"), AccountProfile.formattedDate(last)))
            }
        }.padding(12).background(.tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func digit(_ number: String, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(number).font(.title2.weight(.semibold)).monospacedDigit()
            Text(title).font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    @ViewBuilder private var session: some View {
        section(tr("Sesión en este Mac"), icon: "laptopcomputer", rows: localData)
        section(tr("Identidad y verificación"), icon: "checkmark.shield", rows: profile.identification)
        if let reason = data.failures[.openID] { warning(tr("Identidad OpenID"), reason) }
    }

    private var visibleAgreements: [AccountAgreement] {
        let filter = findAgreement.trimmingCharacters(in: .whitespacesAndNewlines)
        return data.agreements.filter { $0.matches(with: filter) }
    }

    private var agreementSearch: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar acuerdos", text: $findAgreement).textFieldStyle(.plain)
                if !findAgreement.isEmpty {
                    Button { findAgreement = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("Borrar búsqueda")
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
            let total = data.agreements.count
            let visibleItems = visibleAgreements.count
            Text(visibleItems == total ? (total == 1 ? tr("1 acuerdo") : tr("%@ acuerdos", total)) : tr("%@ de %@", visibleItems, total))
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
        }
        .padding(.horizontal, 18).padding(.top, 14)
    }

    @ViewBuilder private var agreements: some View {
        if let reason = data.failures[.agreements] { warning(reason) }
        if !data.agreements.isEmpty {
            let visibleItems = visibleAgreements
            if visibleItems.isEmpty {
                Text("Sin coincidencias").foregroundStyle(.secondary).centerEmptyState()
            } else {
                listedAt(visibleItems) { AgreementRow(agreement: $0) }
            }
        } else if !isLoading && data.failures[.agreements] == nil {
            Text("Sin datos sobre los acuerdos.").font(.callout).foregroundStyle(.secondary).centerEmptyState()
        }
    }

    private var localData: [AccountDetail] {
        var rows = [AccountDetail(tr("Sesión en el llavero"), saved.map { $0 ? tr("Sí") : tr("No") } ?? tr("Sin comprobar"))]
        if let session = data.session {
            rows.append(AccountDetail(tr("Renovación"), session.refreshable ? tr("Automática") : tr("No disponible")))
            if let expiresAt = session.expiresAt { rows.append(AccountDetail(tr("Acceso válido hasta"), AccountProfile.formattedDate(expiresAt))) }
            if let permissions = session.permissions, !permissions.isEmpty { rows.append(AccountDetail(tr("Permisos concedidos"), permissions)) }
        }
        if let channel = account.channelStatus { rows.append(AccountDetail(tr("Telemetría"), channel)) }
        return rows
    }

    @ViewBuilder private func section(_ title: String, icon: String? = nil, rows: [AccountDetail]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text(title)
                } icon: {
                    if let icon { Image(systemName: icon) }
                    else { MercedesStar(side: 16) }
                }.font(.headline).foregroundStyle(.primary, .tint)
                listedAt(rows, content: row)
            }
        }
    }

    private func listedAt<Item, Contents: View>(_ rows: [Item],
                                                content: @escaping (Item) -> Contents) -> some View {
        VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                if index > 0 { Divider() }
                content(rows[index]).padding(.vertical, 8)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 2)
        .background(.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary) }
    }

    private func row(_ itemValue: AccountDetail) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(verbatim: itemValue.title).foregroundStyle(.secondary)
                .frame(width: 140, alignment: .leading)
            Text(verbatim: itemValue.text).multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing).textSelection(.enabled)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ title: String, _ reason: String) -> some View {
        warning(title + " · " + reason)
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.secondary, .orange).fixedSize(horizontal: false, vertical: true)
    }
}

struct AgreementRow: View {
    let agreement: AccountAgreement

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let link = agreement.link {
                Link(destination: link) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: agreement.title)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "arrow.up.right.square").accessibilityHidden(true)
                    }
                    .foregroundStyle(.tint).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tr("Abrir en el navegador · ") + (link.host ?? ""))
                .accessibilityHint(tr("Abre el documento en el navegador"))
            } else {
                Text(verbatim: agreement.title).textSelection(.enabled)
            }
            Text(verbatim: agreement.text).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
