import CoreGraphics
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Effort controls: positions and rules")
@MainActor
struct EffortRuleTests {
    @Test("The options give one style, and with no option it is the slider")
    func style() {
        #expect(EffortControlStyle(AppearanceValues()) == .slider)
        #expect(EnvironmentValues().effortControlStyle == .slider)
        var values = AppearanceValues()
        values.effortControl = .ladder
        #expect(EffortControlStyle(values) == .ladder)
        values.funMode = true
        #expect(EffortControlStyle(values) == .gearLever)
        values.effortFunControl = .stitches
        #expect(EffortControlStyle(values) == .stitches)
        // Increase Contrast turns Fun mode off, so the normal control shows.
        let effective = AppearanceResolver.resolve(
            values, built: AppearanceBuiltOptions.list, system: .init(increaseContrast: true))
        #expect(EffortControlStyle(effective) == .ladder)
        #expect(
            AppearanceBuiltOptions.list.isSuperset(of: [
                .effortControl, .funMode, .effortFunControl,
            ]))
    }

    @Test("Each stop has its own place, and the place gives the stop back")
    func positions() {
        for count in 1...6 {
            for stop in 0..<count {
                let rail = EffortRail.position(of: stop, count: count, length: 168)
                #expect(EffortRail.stop(at: rail, count: count, length: 168) == stop)
                let row = CGFloat(count - 1 - stop) * EffortLadder.rowHeight
                #expect(EffortLadder.stop(at: row + 1, count: count) == stop)
                #expect(EffortLadder.stop(at: row + 18, count: count) == stop)
                let stitch = EffortStitches.position(of: stop, count: count)
                #expect(EffortStitches.stop(at: stitch, count: count) == stop)
                let angle = EffortDialMath.angle(of: stop, count: count)
                #expect(EffortDialMath.stop(at: angle, count: count) == stop)
                let read = EffortDialMath.angle(at: EffortDialMath.point(at: angle))
                #expect(abs((read ?? 999) - angle) < 0.001)
                let box = EffortGearbox(count: count)
                #expect(box.gate(at: box.rest(stop)) == stop)
                #expect(box.gate(clicked: box.gates[stop]) == stop)
            }
        }
    }

    @Test("Past an end the last stop counts, and no stop gives none")
    func limits() {
        #expect(EffortRail.stop(at: -40, count: 5, length: 168) == 4)
        #expect(EffortRail.stop(at: 900, count: 5, length: 168) == 0)
        #expect(EffortLadder.stop(at: -40, count: 5) == 4)
        #expect(EffortLadder.stop(at: 900, count: 5) == 0)
        #expect(EffortStitches.stop(at: -40, count: 5) == 0)
        #expect(EffortStitches.stop(at: 900, count: 5) == 4)
        #expect(EffortRail.stop(at: 5, count: 0, length: 168) == nil)
        #expect(EffortLadder.stop(at: 5, count: 0) == nil)
        #expect(EffortStitches.stop(at: 5, count: 0) == nil)
        #expect(EffortDialMath.stop(at: 0, count: 0) == nil)
        #expect(EffortDialMath.angle(at: EffortDialMath.centre) == nil)
    }

    @Test("A drag through the gap of the dial does not jump from Ultra to Low")
    func dialGap() {
        let left = CGPoint(x: 30, y: 60)
        #expect(EffortDialMath.angle(at: left) == -135)
        #expect(EffortDialMath.angle(at: left, last: 130) == 135)
        #expect(EffortDialMath.angle(at: CGPoint(x: 36, y: 60), last: -130) == -135)
    }

    @Test("The plate has only the gates of the model, two in each column")
    func gearbox() {
        #expect(EffortGearbox(count: 0).gates.isEmpty)
        #expect(EffortGearbox(count: 0).rest(nil) == EffortGearbox(count: 0).neutral)
        #expect(EffortGearbox(count: 2).slots.count == 2)
        let five = EffortGearbox(count: 5)
        #expect(five.gates.count == 5 && Set(five.gates.map(\.x)).count == 3)
        // The last column has no gate at the bottom.
        #expect(five.slots.last?.to.y == EffortGearbox.middleY)
        for count in 0...6 {
            let plate = CGRect(origin: .zero, size: EffortGearbox.size)
            for gate in EffortGearbox(count: count).gates {
                #expect(plate.contains(EffortGearbox.area(gate)))
            }
        }
    }

    @Test("The lever stays in the slots and goes to another column through neutral")
    func lever() {
        let box = EffortGearbox(count: 6)
        for x in stride(from: -20.0, through: 240, by: 7) {
            for y in stride(from: -20.0, through: 84, by: 7) {
                let point = box.inSlot(CGPoint(x: x, y: y))
                let isInSlot =
                    abs(point.y - EffortGearbox.middleY) < 0.01
                    || box.gates.contains { abs($0.x - point.x) < 0.01 }
                #expect(isInSlot, "\(x),\(y)")
            }
        }
        let route = box.route(from: box.gates[0], to: box.gates[5])
        #expect(route.count == 4 && route[1].y == 32 && route[2].y == 32)
        #expect(box.route(from: box.gates[0], to: box.gates[1]).count == 2)
        #expect(box.route(from: box.neutral, to: box.gates[4]).count == 3)
        #expect(EffortGearbox.point(on: route, at: 0) == box.gates[0])
        #expect(EffortGearbox.point(on: route, at: 1) == box.gates[5])
        #expect(EffortGearbox.point(on: route, at: 0.5).y == 32)
        // A spring can pass its end.
        #expect(EffortGearbox.point(on: route, at: 1.02).y > box.gates[5].y)
    }

    @Test("A press on the lever holds it where the pointer took it")
    func grip() {
        let box = EffortGearbox(count: 6)
        let start = CGPoint(x: box.gates[2].x + 6, y: box.gates[2].y + 4)
        var press = EffortGearPress(at: start, lever: box.gates[2], in: box)
        #expect(press.target == .lever)
        func move(_ y: CGFloat) -> Bool {
            press.move(to: CGPoint(x: start.x, y: start.y + y), in: box)
        }
        #expect(!move(0))
        #expect(press.lever == box.gates[2])
        #expect(!press.hasShifted, "no hint yet")
        #expect(move(20))
        #expect(press.hasShifted)
        #expect(press.gate == nil && press.result(at: start, in: box) == nil)
        #expect(move(40))
        #expect(press.gate == 3 && press.result(at: start, in: box) == 3)
    }

    @Test("One tick for each stop that a drag enters, none for the press")
    func detent() {
        var detent = EffortDetent()
        let ticks = [2, 2, 3, nil, 3, 3, 1].map { detent.enter($0) }
        #expect(ticks == [false, false, true, false, true, false, true])
        detent.reset()
        let afterReset = detent.enter(4)
        #expect(!afterReset)
    }

    @Test("The words: Auto has no stop, one level is off, no level is fixed")
    func levels() {
        let auto = EffortLevels(steps: ["low", "high", "auto"], chosen: "auto")
        #expect(auto.stops == ["low", "high"] && auto.index == nil && auto.isAuto)
        #expect(auto.stop(movedBy: 1) == "low")
        let one = EffortLevels(steps: [], chosen: "xhigh")
        #expect(one.word == "Extra high only" && one.drawnStops == ["xhigh"])
        #expect(!one.isEnabled && one.stops.isEmpty && one.stop(movedBy: 1) == nil)
        let none = EffortLevels(steps: [], chosen: nil)
        #expect(none.word == "Fixed for this model" && none.shortWord == "Fixed")
        #expect(EffortLevels(steps: ["low"], chosen: nil, unlisted: "max").word == "Max")
        #expect(EffortLevels(steps: ["low"], chosen: nil).word == "Not set")
        let high = EffortLevels(steps: ["low", "medium", "high"], chosen: "high")
        #expect(high.stop(movedBy: 1) == "high" && high.stop(movedBy: -1) == "medium")
    }

    @Test("The rail is as long as the list permits, and never too short for its stops")
    func rail() {
        func length(_ rows: Int, _ stops: Int, _ hasAuto: Bool = false) -> CGFloat {
            EffortColumnMetrics(
                listHeight: EffortColumnMetrics.listHeight(rows: rows), maximumStops: stops,
                hasAuto: hasAuto
            ).railLength
        }
        #expect(length(9, 6) == 168)
        #expect(length(4, 5, true) == 90)
        #expect(length(2, 3) == 72)
    }

    @Test("The guard stops only a change to more usage")
    func speedGuard() {
        var speedGuard = CodexSpeedGuard()
        func ask(_ new: CodexSpeed, from old: CodexSpeed) -> Bool {
            speedGuard.permits(new, from: old)
        }
        #expect(ask(.normal, from: .fast))
        #expect(!ask(.fast, from: .normal))
        #expect(speedGuard.isOpen)
        #expect(ask(.fast, from: .normal))
        #expect(!speedGuard.isOpen)
        #expect(!ask(.ultrafast, from: .fast))
        speedGuard.close()
        #expect(!ask(.ultrafast, from: .fast))
        let all = CodexSpeed.allCases
        #expect(CodexSpeedGuard.covered(all, chosen: .normal) == 2)
        #expect(CodexSpeedGuard.covered(all, chosen: .fast) == 1)
        #expect(CodexSpeedGuard.covered(all, chosen: .ultrafast) == 0)
    }
}
