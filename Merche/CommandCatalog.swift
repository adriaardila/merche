import Foundation

struct CommandDefinition: Identifiable {
    let id: String
    let group: String
    private let titleKey: String
    var title: String { tr(titleKey) }

    static let all: [Self] = {
        let groups: [(String, [(String, String)])] = [
            (
                "Climatización",
                [
                    ("ZEV_PRECONDITIONING_START", "Iniciar preclimatización"),
                    ("ZEV_PRECONDITIONING_STOP", "Detener preclimatización"),
                    ("TEMPERATURE_CONFIGURE", "Ajustar temperatura por zona"),
                    ("ZEV_PRECONDITION_CONFIGURE", "Programar preclimatización"),
                    ("ZEV_PRECONDITION_CONFIGURE_SEATS", "Preacondicionar asientos"),
                    ("AUXHEAT_START", "Encender calefacción auxiliar"),
                    ("AUXHEAT_STOP", "Apagar calefacción auxiliar"),
                    ("AUXHEAT_CONFIGURE", "Programar calefacción auxiliar"),
                    ("WEEK_PROFILE_CONFIGURE", "Configurar salidas semanales"),
                    ("WEEK_PROFILE_CONFIGURE_V2", "Configurar perfiles de salida"),
                ]
            ),
            (
                "Carga y batería",
                [
                    ("BATTERY_MAX_SOC_CONFIGURE", "Cambiar límite de carga"),
                    ("CHARGING_CONFIGURE", "Gestionar la carga"),
                    ("BATTERY_CHARGE_PROGRAM_CONFIGURE", "Seleccionar programa de batería"),
                    ("CHARGE_PROGRAM_CONFIGURE", "Configurar programa de carga"),
                    ("CHARGING_CLOCK_TIMER_CONFIGURE", "Programar horarios de carga"),
                    ("CHARGE_COUPLER_STOP", "Detener la carga en el conector"),
                    ("HVBATTERY_START_CONDITIONING", "Acondicionar batería de alta tensión"),
                    ("HVBATTERY_STOP_CONDITIONING", "Detener acondicionamiento de batería"),
                ]
            ),
            (
                "Acceso y aperturas",
                [
                    ("DOORS_LOCK", "Bloquear puertas"), ("DOORS_UNLOCK", "Desbloquear puertas"),
                    ("WINDOWS_OPEN", "Abrir ventanillas"), ("WINDOWS_CLOSE", "Cerrar ventanillas"),
                    ("WINDOWS_VENTILATE", "Entreabrir ventanillas"), ("WINDOWS_MOVE", "Ajustar ventanillas"),
                    ("WINDOWS_BLIND_MOVE", "Mover cortinillas de las ventanillas"),
                    ("SUNROOF_OPEN", "Abrir techo solar"), ("SUNROOF_CLOSE", "Cerrar techo solar"),
                    ("SUNROOF_LIFT", "Inclinar techo solar"), ("SUNROOF_MOVE", "Ajustar techo solar"),
                    ("SUNROOF_BLIND_MOVE", "Mover cortinilla del techo"),
                ]
            ),
            (
                "Localización y avisos",
                [
                    ("SIGPOS_START", "Señalizar la posición del vehículo"),
                    ("SPEEDALERT_START", "Activar aviso de velocidad"), ("SPEEDALERT_STOP", "Desactivar aviso de velocidad"),
                ]
            ),
            (
                "Protección y cámaras",
                [
                    ("THEFTALARM_START", "Activar alarma antirrobo"), ("THEFTALARM_STOP", "Detener alarma antirrobo"),
                    ("THEFTALARM_SELECT_DAMAGEDETECTION", "Activar detección de daños"),
                    ("THEFTALARM_DESELECT_DAMAGEDETECTION", "Desactivar detección de daños"),
                    ("THEFTALARM_SELECT_INTERIOR", "Activar vigilancia del habitáculo"),
                    ("THEFTALARM_DESELECT_INTERIOR", "Desactivar vigilancia del habitáculo"),
                    ("THEFTALARM_SELECT_TOW", "Activar detección de remolcado"),
                    ("THEFTALARM_DESELECT_TOW", "Desactivar detección de remolcado"),
                    ("THEFTALARM_SELECT_PICTURE_TAKING", "Activar fotos de alarma"),
                    ("THEFTALARM_DESELECT_PICTURE_TAKING", "Desactivar fotos de alarma"),
                    ("INTERIOR_MONITORING_TAKE_PICTURE", "Tomar foto del habitáculo"),
                    ("EXTERIOR_MONITORING_TAKE_PICTURE", "Tomar foto del exterior"),
                    ("CHILDPRESENCEDETECTION_TAKEPICTURE", "Solicitar foto por presencia infantil"),
                    ("CHILDPRESENCEDETECTION_DEACTIVATEALARM", "Desactivar aviso de presencia infantil"),
                ]
            ),
            (
                "Motor y equipamiento",
                [
                    ("ENGINE_START", "Arrancar el motor"), ("ENGINE_STOP", "Parar el motor"),
                    ("REMOTE_SEAT_BALLET_CONFIGURE", "Elegir disposición de los asientos"),
                    ("STAGEMODE_START", "Iniciar modo de exhibición AMG"), ("STAGEMODE_STOP", "Detener modo de exhibición AMG"),
                ]
            ),
            (
                "Actualizaciones",
                [
                    ("REMOTE_UPDATE_START", "Iniciar actualización de software"),
                    ("REMOTE_UPDATE_DOWNLOAD", "Descargar actualización"),
                    ("REMOTE_UPDATE_INSTALLATION", "Instalar actualización"),
                ]
            ),
        ]
        return groups.flatMap { group, entries in entries.map { Self(id: $0.0, group: group, titleKey: $0.1) } }
    }()
}

struct CommandParameter: Decodable, Equatable {
    let parameterName: String?
    let allowedEnums: [String]?
    let allowedBools: String?
    let minValue: Double?
    let maxValue: Double?
    let steps: Double?
}

struct CommandCapability: Decodable, Equatable {
    let commandName: String?
    let isAvailable: Bool?
    let parameters: [CommandParameter]?
    var capabilityInformation: [String]? = nil
    var additionalInformation: [String]? = nil
}

struct CommandCapabilities: Decodable {
    let commands: [CommandCapability]

    var availableCommands: [String: CommandCapability] {
        let groups = Dictionary(grouping: commands, by: \.commandName)
        var result: [String: CommandCapability] = [:]
        for control in CommandDefinition.all {
            guard let entries = groups[control.id], let first = entries.first,
                first.isAvailable == true, entries.allSatisfy({ $0 == first })
            else { continue }
            result[control.id] = first
        }
        return result
    }
}

struct VehicleUpdates: Decodable {
    struct Update: Decodable {
        struct Start: Decodable {
            let packageId: String?
            let startable: Bool?
        }
        let title: String?
        let installed: Bool?
        let status: String?
        let retryable: Bool?
        let campaignId: String?
        let remoteUpdateStart: Start?

        func identifier(for control: String) -> String? {
            guard installed != true,
                status == "PENDING" || (status == "FAILED" && retryable == true) || status == nil
            else { return nil }
            let value: String?
            switch control {
            case "REMOTE_UPDATE_START":
                guard remoteUpdateStart?.startable == true else { return nil }
                value = remoteUpdateStart?.packageId
            case "REMOTE_UPDATE_DOWNLOAD", "REMOTE_UPDATE_INSTALLATION":
                value = campaignId
            default: return nil
            }
            guard let value, !value.isEmpty else { return nil }
            return value
        }
    }

    let updates: [Update]?

    func options(for control: String) -> [Option] {
        var ids = Set<String>()
        return (updates ?? []).compactMap { update in
            guard let id = update.identifier(for: control), ids.insert(id).inserted else { return nil }
            return Option(id: id, title: update.title)
        }
    }

    struct Option: Identifiable {
        let id: String
        let title: String?
    }
}
