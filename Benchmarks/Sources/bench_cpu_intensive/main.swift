// Tauri's cpu_intensive: a web worker counts the primes up to 10,000,000, then the app quits.
import Foundation
import Wings

MainActor.assumeIsolated {
    let app = WingsApp(frontend: Bundle.module.url(forResource: "web", withExtension: nil)!, options: WindowOptions(title: "Hello World!"))
    app.commands.register("app_completed_successfully") { () -> NoOutput in exit(0) }
    app.run()
}
