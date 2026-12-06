import Observation

// The real engine unless the Demo menu picked a scenario of made-up data.
@Observable
final class EngineChoice {
    let live = LiveEngine()
    private(set) var demo: StubEngine?

    var current: any Engine { demo ?? live }

    var scenario: Scenario? {
        get { demo?.scenario }
        set {
            guard let newValue else { return demo = nil }
            if demo == nil { demo = StubEngine() }
            demo?.show(newValue)
        }
    }
}
