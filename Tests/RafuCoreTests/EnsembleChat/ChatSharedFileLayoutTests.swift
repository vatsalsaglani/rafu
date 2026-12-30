import Foundation
import Testing

@testable import RafuCore

@Suite("Ensemble Chat: the rows of shared pictures")
struct ChatSharedFileLayoutTests {
    private typealias Layout = ChatSharedFileLayout

    @Test("No tile is empty, and no row is wider than the chat", arguments: [40.0, 400, 660, 740])
    func bounds(_ width: Double) {
        let shapes: [[Double?]] = [
            [1.6], [0.01], [500], [nil], [1.6, 1.6], [1.6, 1, 1.58, 1.33], [4.5, 4.5, 1.5],
            [0.23, 1.5, 1.5], [.nan, -1, 0, .infinity],
            (0..<24).map { [1.6, 1, 0.4, nil, 5][$0 % 5] },
        ]
        for aspects in shapes {
            let rows = Layout.rows(aspects, width: width)
            #expect(!rows.rows.isEmpty)
            #expect(rows.rows.flatMap(\.self).count + rows.hiddenCount == aspects.count)
            #expect(
                rows.rows.flatMap(\.self).map(\.index)
                    == Array(0..<(aspects.count - rows.hiddenCount)))
            for row in rows.rows {
                #expect(row.allSatisfy { $0.width >= 1 && $0.height >= 1 && $0.height.isFinite })
                #expect(Set(row.map(\.height)).count == 1)
                let used = row.reduce(0) { $0 + $1.width } + Layout.gap * Double(row.count - 1)
                #expect(used <= width || row.count > Int(width / 7))
            }
        }
        #expect(Layout.rows([], width: width).height == 0)
    }

    /// The numbers of the function `rowsOf` of the prototype page.
    @Test("The rows are the rows of the prototype")
    func prototype() {
        let one = Layout.rows([1.6], width: 660)
        #expect(one.rows == [[.init(index: 0, width: 512, height: 320)]])
        let four = Layout.rows([1_600.0 / 900, 1, 1_200.0 / 760, 1_280.0 / 960], width: 543)
        #expect(four.rows.map { $0.map(\.index) } == [[0, 1], [2, 3]])
        #expect(four.hiddenCount == 0)
        let twelve = Layout.rows(Array(repeating: 1.6, count: 12), width: 660)
        #expect(twelve.rows.count == 2)
        #expect(twelve.hiddenCount > 0)
        #expect(Layout.rows(Array(repeating: 1.6, count: 12), width: 398).rows.count == 3)
    }

    @Test("A very wide picture has a row of its own at the full width")
    func wide() {
        let aspect = 2_500.0 / 550
        #expect(
            Layout.rows([aspect], width: 740).rows == [[.init(index: 0, width: 740, height: 163)]])
        let rows = Layout.rows([aspect, 1.5, aspect], width: 740).rows
        #expect(rows.map { $0.map(\.index) } == [[0], [1], [2]])
        #expect(rows.first?.first?.width == 740 && rows.last?.first?.width == 740)
        #expect(Layout.rows([aspect, aspect, aspect], width: 740).hiddenCount == 0)
        #expect(Layout.rows([500], width: 740).rows[0][0].height == 44)
    }

    @Test("A very tall picture is cut, and a small one stays small")
    func tall() {
        let tall = Layout.rows([780.0 / 3_400], width: 660).rows[0][0]
        #expect(tall.width == 160 && tall.height == 320)
        #expect(Layout.rows([1], width: 660, pixelWidth: 64).rows[0][0].width == 120)
        #expect(Layout.rows([1], width: 660, pixelWidth: 200).rows[0][0].width == 200)
    }

    @Test("The cards of other files")
    func cards() {
        #expect(Layout.cards(count: 0, width: 660) == (1, 0))
        #expect(Layout.cards(count: 4, width: 660) == (3, 2))
        #expect(Layout.cards(count: 2, width: 90) == (1, 2))
    }
}
