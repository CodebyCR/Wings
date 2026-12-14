// Tauri's helloworld: the page invokes a command on DOMContentLoaded, the command quits the app.
import Foundation
import Wings

MainActor.assumeIsolated {
    let app = WingsApp(frontend: Bundle.module.url(forResource: "web", withExtension: nil)!, options: WindowOptions(title: "Welcome to Wings!"))
    app.commands.register("app_loaded_successfully") { () -> NoOutput in exit(0) }
    app.run()
}
