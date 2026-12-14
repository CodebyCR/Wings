import ElementaryUI

@View
struct Counter {
    @State var count = 0

    var body: some View {
        div {
            p(.id("count")) { "Count: \(count)" }
            button(.id("increment")) { "+1" }
                .onClick { count += 1 }
        }
    }
}

Application(Counter()).mount(in: .body)
