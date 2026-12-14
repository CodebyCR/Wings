//
//  ElementaryCounter
//
//  A Wings app whose frontend is written in Swift with ElementaryUI and runs as WebAssembly in the
//  system webview. The page is Web/index.html; Web/app/ is generated from ../Frontend.
//

import Foundation
import Wings

let web = Bundle.module.url(forResource: "Web", withExtension: nil)!
guard FileManager.default.fileExists(atPath: web.appending(path: "app/index.js").path) else {
    print("The Swift frontend isn't built yet. Run Scripts/build-elementary-example.sh first.")
    exit(1)
}

MainActor.assumeIsolated {
    let app = WingsApp(frontend: web, options: WindowOptions(title: "ElementaryUI on Wings", width: 480, height: 360))
    app.commands.register("hostInfo") { ProcessInfo.processInfo.operatingSystemVersionString }
    app.run()
}
