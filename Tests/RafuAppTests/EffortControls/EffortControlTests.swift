import CoreGraphics
import RafuCore
import Testing

@testable import RafuApp

/// The draft and apply cases of the prototype (`selfTest` in
/// `docs/plans/look-and-feel/effort.html`), in the real picker, with real key events.
@Suite("Effort controls: draft and apply", .serialized)
@MainActor
struct EffortControlTests {
    private let six = EffortGearbox(count: 6)

    private func mount(_ style: EffortControlStyle, effort: String = "high") -> EffortMount {
        EffortMount(EffortFixtures.codex(effort: effort, hasFast: false), style)
    }

    @Test("Gear lever: a drag through the slots previews, and applies in a gate on release")
    func gearDrag() throws {
        let mounted = mount(.gearLever)
        defer { mounted.close() }
        let still = try mounted.picture()
        mounted.press(mounted.plate(six.gates[2]))
        mounted.drag(mounted.plate(CGPoint(x: six.gates[2].x, y: 32)))
        mounted.drag(mounted.plate(CGPoint(x: six.gates[5].x, y: 32)))
        mounted.drag(mounted.plate(CGPoint(x: six.gates[5].x, y: 55)))
        #expect(mounted.model.choices.isEmpty, "never in the middle of a drag")
        #expect(try mounted.picture() != still)
        mounted.release(mounted.plate(six.gates[5]))
        #expect(mounted.model.choices.map(\.effort) == ["ultra"])
        #expect(mounted.model.choices.first?.isPointer == true)
    }

    @Test("Gear lever: let go in neutral changes nothing, and the lever goes back")
    func gearNeutral() throws {
        let mounted = mount(.gearLever)
        defer { mounted.close() }
        let still = try mounted.picture()
        mounted.press(mounted.plate(six.gates[2]))
        mounted.drag(mounted.plate(six.gates[3]))
        mounted.drag(mounted.plate(CGPoint(x: six.gates[2].x + 20, y: 32)))
        #expect(try mounted.picture() != still)
        mounted.release(mounted.plate(CGPoint(x: six.gates[2].x + 20, y: 32)))
        #expect(mounted.model.choices.isEmpty)
        #expect(try mounted.picture() == still)
    }

    @Test("A drag that the system stops changes nothing")
    func cancelled() throws {
        let mounted = mount(.gearLever)
        defer { mounted.close() }
        mounted.press(mounted.plate(six.gates[2]))
        mounted.drag(mounted.plate(CGPoint(x: six.gates[2].x, y: 32)))
        mounted.cancel()
        mounted.release(mounted.plate(six.gates[2]))
        #expect(mounted.model.choices.isEmpty)
    }

    @Test("Gear lever: a click on a gate or its word applies; the plate does nothing")
    func gearClick() {
        let mounted = mount(.gearLever)
        defer { mounted.close() }
        mounted.click(mounted.plate(CGPoint(x: six.gates[0].x + 24, y: six.gates[0].y)))
        #expect(mounted.effort == "low")
        mounted.click(mounted.plate(CGPoint(x: 4, y: 32)))
        #expect(mounted.model.choices.count == 1)
        // The pointer left the gate before it let go.
        mounted.press(mounted.plate(six.gates[5]))
        mounted.release(mounted.plate(CGPoint(x: 4, y: 32)))
        #expect(mounted.model.choices.count == 1)
    }

    @Test(
        "Left and Right make a draft, Return applies it, for each control",
        arguments: EffortControlStyle.allCases)
    func keys(_ style: EffortControlStyle) throws {
        let mounted = mount(style, effort: "low")
        defer { mounted.close() }
        try mounted.right()
        try mounted.right()
        #expect(mounted.model.choices.isEmpty)
        try mounted.enter()
        #expect(
            mounted.model.choices == [.init(model: .unchanged, effort: "high", isPointer: false)])
    }

    @Test(
        "Up and Down stay with the model list, and Ultra fits to Max on a model with five levels",
        arguments: EffortControlStyle.allCases)
    func modelKeys(_ style: EffortControlStyle) throws {
        let mounted = mount(style, effort: "ultra")
        defer { mounted.close() }
        for _ in 0..<7 { try mounted.down() }
        #expect(mounted.model.choices.isEmpty)
        try mounted.enter()
        #expect(
            mounted.model.choices == [
                .init(model: .id("gpt-6-luna"), effort: "max", isPointer: false)
            ])
    }

    @Test("The height stays while the highlight goes to a model with fewer levels")
    func height() throws {
        for style in EffortControlStyle.allCases {
            let mounted = mount(style)
            defer { mounted.close() }
            let height = mounted.host.fittingSize.height
            for _ in 0..<8 { try mounted.down() }
            #expect(mounted.host.fittingSize.height == height, "\(style)")
        }
    }

    @Test("Dial: a drag follows the pointer and applies the nearest stop on release")
    func dial() {
        let mounted = mount(.dial, effort: "low")
        defer { mounted.close() }
        mounted.press(mounted.dial(33, 8))
        mounted.drag(mounted.dial(58, 45))
        #expect(mounted.model.choices.isEmpty)
        mounted.release(mounted.dial(50, 51))
        #expect(mounted.effort == "ultra")
        // The centre has no angle.
        mounted.click(mounted.dial(33, 33))
        #expect(mounted.model.choices.count == 1)
    }

    @Test("Stitches: a press at the left previews Low, and letting go applies it")
    func stitches() {
        let mounted = mount(.stitches, effort: "ultra")
        defer { mounted.close() }
        mounted.press(mounted.stitch(12))
        #expect(mounted.effort == "ultra")
        mounted.release(mounted.stitch(12))
        #expect(mounted.effort == "low")
    }

    @Test("Slider and Rail: the far end is the highest level")
    func sliders() {
        let slider = mount(.slider)
        defer { slider.close() }
        slider.press(slider.slider(30))
        slider.drag(slider.slider(400))
        #expect(slider.model.choices.isEmpty)
        slider.release(slider.slider(400))
        #expect(slider.model.choices.map(\.effort) == ["ultra"])

        let rail = mount(.rail)
        defer { rail.close() }
        rail.click(rail.rail(2))
        #expect(rail.effort == "ultra")
        rail.click(rail.rail(166))
        #expect(rail.effort == "low")
    }

    @Test("Ladder: a click on a word applies it, the bottom one is Low")
    func ladder() {
        let mounted = mount(.ladder)
        defer { mounted.close() }
        mounted.click(mounted.ladder(110))
        #expect(mounted.effort == "low")
        mounted.press(mounted.ladder(100))
        mounted.drag(mounted.ladder(25))
        #expect(mounted.effort == "low")
        mounted.release(mounted.ladder(25))
        #expect(mounted.effort == "max")
    }

    @Test("A model with no level to set takes no press")
    func fixed() {
        for style in EffortControlStyle.allCases {
            let mounted = EffortMount(EffortFixtures.antigravity(model: "orch-neon"), style)
            defer { mounted.close() }
            for y in stride(from: CGFloat(5), through: 100, by: 9) {
                mounted.click(CGPoint(x: 30, y: y))
            }
            #expect(mounted.model.choices.isEmpty, "\(style)")
        }
    }

    @Test("Fun mode: the first click lifts the guard, the second one sets Fast")
    func speedGuard() {
        for (style, clicks) in [(EffortControlStyle.slider, 1), (.gearLever, 2)] {
            let mounted = EffortMount(EffortFixtures.codex(), style)
            defer { mounted.close() }
            for click in 1...clicks {
                #expect(mounted.model.choices.isEmpty, "\(style) \(click)")
                mounted.speed(.fast)
            }
            #expect(mounted.model.choices.map(\.speed) == [.fast], "\(style)")
            // Off is free.
            mounted.speed(.normal)
            #expect(mounted.model.choices.last?.speed == .normal)
        }
    }
}
