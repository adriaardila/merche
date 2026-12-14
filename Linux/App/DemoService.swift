#if os(Linux)
import CAdwaita
import Foundation

/// A simulated Mercedes me connection for MERCHE_DEMO=1, so the Controls page and other
/// live-only screens can be tried and screenshotted without an account, like the simulated
/// connection behind the macOS README screenshots.
/// TODO: serve the garage, status, consumption, images and command capabilities from local data.
@MainActor
enum DemoService {
    /// With MERCHE_DEMO, a GarageStore whose services use the simulated transport
    /// (for example through GarageStore(directory:defaults:makeService:)); otherwise nil.
    static func makeStore() -> GarageStore? { nil }

    /// Connects the simulated account after the window appears.
    static func start(main: MainWindow) {
        main.toast("MERCHE_DEMO")
    }
}
#endif
