import ElementaryUI
import FractalCore
import JavaScriptKit
import WingsClient

/// Everything that decides what is on screen. A change restarts the painting.
struct Job: Equatable {
    var request: FractalRequest
    var engine: Engine
}

@View
struct Explorer {
    @State var place = Place.mandelbrot.rawValue
    @State var region = Place.mandelbrot.region
    @State var iterations = "\(Place.mandelbrot.iterations)"
    @State var palette = Palette.ocean.rawValue
    @State var engine = Engine.webAssembly.rawValue
    /// The canvas in device pixels; 0 until the page is laid out.
    @State var width = 0
    @State var height = 0

    @State var isPainting = true
    /// Times for the picture on screen, by engine.
    @State var times: [(engine: Engine, milliseconds: Double)] = []
    @State var error = ""

    var job: Job {
        Job(
            request: FractalRequest(
                region: region, iterations: Int(iterations) ?? 500, palette: Palette(rawValue: palette) ?? .ocean,
                width: width, height: height
            ),
            engine: Engine(rawValue: engine) ?? .webAssembly
        )
    }

    var body: some View {
        header {
            Choice(name: "Place", id: "place", values: Place.allCases.map(\.rawValue), selection: $place)
            Choice(name: "Iterations", id: "iterations", values: ["250", "500", "1000", "2500", "5000"], selection: $iterations)
            Choice(name: "Colors", id: "palette", values: Palette.allCases.map(\.rawValue), selection: $palette)
            Choice(name: "Computed by", id: "engine", values: Engine.allCases.map(\.rawValue), selection: $engine)
            div(.class("buttons")) {
                button(.id("zoom-out"), .custom(name: "aria-label", value: "Zoom out")) { "−" }.onClick { region.zoom(by: 2) }
                button(.id("zoom-in"), .custom(name: "aria-label", value: "Zoom in")) { "+" }.onClick { region.zoom(by: 0.5) }
                button(.id("reset")) { "Reset" }.onClick { show(place) }
            }
        }
        canvas(.id("picture"), .custom(name: "role", value: "img"), .custom(name: "aria-label", value: "Fractal")) {}
            .onMouseMove { event in
                guard event.buttons == 1 else { return }
                let height = JSObject.global.document.getElementById("picture").clientHeight.number ?? 1
                region.drag(x: event.movementX / height, y: event.movementY / height)
            }
        footer {
            span(.id("times"), .data("state", value: isPainting ? "painting" : "done")) { timesText }
            span(.id("error"), .custom(name: "role", value: "alert")) { error }
            span(.id("zoom")) { "\(width) × \(height) · height \(region.span)" }
        }
        .onChange(of: place) { show(place) }
        .onAppear { followCanvas() }
        .task(id: job) { await paint(job) }
    }

    var timesText: String {
        if times.isEmpty { return "Computing…" }
        return times.map { "\($0.engine.rawValue): \(rounded($0.milliseconds)) ms" }.joined(separator: " · ")
    }

    func rounded(_ value: Double) -> String { value < 10 ? "\((value * 10).rounded() / 10)" : "\(Int(value.rounded()))" }

    func show(_ name: String) {
        guard let place = Place(rawValue: name) else { return }
        region = place.region
        iterations = "\(place.iterations)"
    }

    func paint(_ job: Job) async {
        guard job.request.isValid else { return } // not laid out yet
        isPainting = true
        do {
            let milliseconds = try await Painter().paint(job.request, with: job.engine)
            // Other engines' times stay as long as they are about the same picture.
            if painted != job.request { times = [] }
            painted = job.request
            times.removeAll { $0.engine == job.engine }
            times.append((job.engine, milliseconds))
            error = ""
            isPainting = false
        } catch is CancellationError {
            // A newer picture is on its way.
        } catch {
            guard !Task.isCancelled else { return }
            self.error = "\(error)"
            isPainting = false
        }
    }

    /// The picture `times` belong to.
    @State var painted: FractalRequest?

    /// Follows the canvas' size, and zooms with the wheel (ElementaryUI has no wheel event). The page lives as
    /// long as the app, so the listeners stay.
    func followCanvas() {
        let canvas = JSObject.global.document.getElementById("picture").object!
        let measure = JSClosure { _ in
            let scale = JSObject.global.devicePixelRatio.number ?? 1
            width = Int((canvas.clientWidth.number ?? 0) * scale)
            height = Int((canvas.clientHeight.number ?? 0) * scale)
            return .undefined
        }
        _ = JSObject.global.addEventListener!("resize", measure)
        _ = measure()

        let zoom = JSClosure { arguments in
            guard let event = arguments.first?.object, let delta = event.deltaY.number,
                  let x = event.offsetX.number, let y = event.offsetY.number,
                  let width = canvas.clientWidth.number, let height = canvas.clientHeight.number else { return .undefined }
            _ = event.preventDefault!()
            let factor = 1 + min(max(delta, -50), 50) / 200
            region.zoom(by: factor, x: x / width, y: y / height, aspectRatio: width / height)
            return .undefined
        }
        let options = JSObject()
        options["passive"] = .boolean(false)
        _ = canvas.addEventListener!("wheel", zoom, options)
    }
}

/// A labeled menu of names.
@View
struct Choice {
    var name: String
    var id: String
    var values: [String]
    @Binding var selection: String

    var body: some View {
        label {
            span { name }
            select(.id(id)) {
                ForEach(values, id: { $0 }) { value in option(.value(value)) { value } }
            }
            // ElementaryUI binds input elements only, so this is both directions by hand.
            .onInput { event in selection = event.targetValue ?? selection }
            .onChange(of: selection, initial: true) {
                JSObject.global.document.getElementById(id).object?.value = .string(selection)
            }
        }
    }
}
