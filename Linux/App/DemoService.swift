#if os(Linux)
import CAdwaita
import Foundation

/// A simulated Mercedes me connection for MERCHE_DEMO=1, so the Controls page and other
/// live-only screens can be tried and screenshotted without an account, like the simulated
/// connection behind the macOS README screenshots.
/// TODO: serve the garage, status, consumption, images and command capabilities from local data.
@MainActor
enum DemoService {
    static func start(main: MainWindow) {
        main.toast("MERCHE_DEMO")
    }
}
#endif
