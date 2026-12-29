import Foundation
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("The catalog of the rich views in replies", .serialized)
@MainActor
struct ChatRichCatalogTests {
    /// One spec with one element, and what is around it.
    static func spec(
        _ type: String, _ props: [String: Any] = [:], children: [String] = [],
        on: [String: Any]? = nil, more: [String: Any] = [:], state: [String: Any] = [:]
    ) throws -> String {
        var element: [String: Any] = ["type": type, "props": props, "children": children]
        if let on { element["on"] = on }
        element.merge(more) { _, new in new }
        let spec: [String: Any] = [
            "root": "x", "state": state,
            "elements": [
                "x": element, "t": ["type": "Text", "props": ["text": "Words"], "children": []],
            ],
        ]
        return String(decoding: try JSONSerialization.data(withJSONObject: spec), as: UTF8.self)
    }

    private func refusal(_ text: String) throws -> ChatRichCatalog.Refusal {
        try #require(throws: ChatRichCatalog.Refusal.self) { try ChatRichCatalog.check(text) }
    }

    private static let points: [[String: Any]] = [["a": "One", "b": 3], ["a": "Two", "b": 5]]
    private static let list: [[String: Any]] = [
        ["label": "One", "value": "1"], ["label": "Two", "value": "2"],
    ]

    /// One use of each permitted component. A new component of the package or of
    /// Rafu fails the test below until somebody decides about it here.
    static let uses: [String: (props: [String: Any], children: [String])] = [
        "Accordion": (["items": [["title": "One", "content": "Words"]]], []),
        "Alert": (["title": "Stopped"], []),
        "AreaChart": (["data": points, "x": "a", "y": "b"], []),
        "Avatar": (["name": "A B"], []),
        "Badge": (["text": "good"], []),
        "BarChart": (["data": points, "x": "a", "y": "b"], []),
        "BoxPlot": (
            [
                "data": [["g": "One", "values": [1, 2, 3, 4, 5]]], "group": "g", "values": "values",
            ], []
        ),
        "Button": (["label": "Press"], []),
        "ButtonGroup": (["buttons": list], []),
        "Callout": (["kind": "note", "title": "Read"], ["t"]),
        "Candlestick": (
            [
                "data": [
                    ["d": "2026-01-01", "o": 1, "h": 4, "l": 1, "c": 3],
                    ["d": "2026-01-02", "o": 3, "h": 5, "l": 2, "c": 4],
                ],
                "x": "d", "open": "o", "high": "h", "low": "l", "close": "c",
            ], []
        ),
        "Card": (["title": "Card"], ["t"]),
        "Checkbox": (["label": "Yes", "name": "c"], []),
        "Checklist": (["items": [["text": "One", "done": true]]], []),
        "Code": (["text": "let a = 1"], []),
        "Collapsible": (["title": "More"], ["t"]),
        "ComboChart": (["data": points, "x": "a", "bars": "b", "line": "b"], []),
        "DiffSummary": (["files": [["path": "a.swift", "added": 1, "removed": 2]]], []),
        "DropdownMenu": (["label": "Menu", "items": list], []),
        "FileLink": (["path": "a.swift"], []),
        "FileTree": (["entries": [["path": "a.swift"]]], []),
        "Funnel": (["sort": "none", "data": points, "label": "a", "value": "b"], []),
        "Gauge": (["value": 4, "max": 10], []),
        "Grid": (["columns": 2], ["t"]),
        "Heading": (["text": "Head"], []),
        "Heatmap": (
            ["data": [["a": "One", "c": "Mon", "b": 3]], "x": "a", "y": "c", "value": "b"], []
        ),
        "Histogram": (["values": [1, 2, 2, 3, 4, 5, 5]], []),
        "Input": (["label": "Name", "name": "n"], []),
        "KeyValue": (["items": [["key": "One", "value": 1]]], []),
        "LineChart": (["data": points, "x": "a", "y": "b"], []),
        "Link": (["label": "Page", "href": "https://example.com"], []),
        "Markdown": (["text": "**Words** and ![p](https://example.com/p.png)"], []),
        "Pagination": (["totalPages": 4], []),
        "PieChart": (["data": points, "label": "a", "value": "b"], []),
        "Progress": (["value": 3], []),
        "Questions": (["items": [["question": "Which?", "status": "open"]]], []),
        "Radio": (["label": "One of", "name": "r", "options": ["A", "B"]], []),
        "ScatterChart": (
            ["data": [["a": 1, "b": 3], ["a": 2, "b": 5]], "x": "a", "y": "b"], []
        ),
        "Select": (["label": "One of", "name": "s", "options": ["A", "B"]], []),
        "Separator": ([:], []),
        "Skeleton": (["width": "100px", "height": "20px"], []),
        "Slider": (["label": "Part", "min": 0, "max": 10], []),
        "Sparkline": (["values": [1, 4, 2]], []),
        "Spinner": (["label": "Wait"], []),
        "Stack": (["direction": "horizontal"], ["t"]),
        "Stat": (["label": "Tests", "value": 8609], []),
        "Switch": (["label": "On", "name": "w"], []),
        "Table": (["columns": ["A"], "rows": [["1"]]], []),
        "Tabs": (["tabs": list], ["t"]),
        "Text": (["text": "Words"], []),
        "Textarea": (["label": "Note", "name": "t"], []),
        "Timeline": (["events": [["time": "21:02", "title": "Start"]]], []),
        "Toggle": (["label": "On"], []),
        "ToggleGroup": (["items": list], []),
        "Tooltip": (["text": "Words", "content": "More words"], []),
        "Treemap": (["data": points, "label": "a", "value": "b"], []),
        "Waterfall": (["data": points, "label": "a", "value": "b"], []),
    ]

    @Test("The names are the ones of the board without the excluded ones")
    func names() throws {
        let catalog = try ChatRichCatalog.buildThrowing()
        let board = Set(RafuCatalog.rafu.componentNames)
        let excluded = Set(CanvasAgentToolCatalog.replyViewExcludedComponents)
        #expect(Set(ChatRichCatalog.excluded.keys) == excluded)
        #expect(excluded.isSubset(of: board))
        #expect(Set(catalog.componentNames) == board.subtracting(excluded))
        #expect(Set(catalog.renderers.keys) == board.subtracting(excluded))
        #expect(Set(Self.uses.keys) == Set(catalog.componentNames))
        #expect(
            Set(catalog.actions.keys).subtracting(ChatRichCatalog.stateActions)
                == [ChatRichCatalog.openFile, ChatRichCatalog.draftAnswer])
        #expect(ChatRichCatalog.version == RafuCatalog.version + "+chat.1")
    }

    @Test(
        "Each permitted component passes the check and draws",
        arguments: ChatRichCatalog.shared.componentNames.sorted())
    func draws(type: String) throws {
        let use = try #require(Self.uses[type])
        let checked = try ChatRichCatalog.check(
            try Self.spec(type, use.props, children: use.children))
        let model = ChatRichViewModel(try ChatRichRig.view(checked.spec))
        let rig = ChatViewRig(width: 500, ChatRichRig.draw(model))
        #expect(rig.size.height > (type == "Separator" ? 0 : 6), "\(rig.size)")
        #expect(model.render.warnings.filter(\.isFallback).isEmpty)
    }

    @Test(
        "Each excluded component is refused with its reason",
        arguments: CanvasAgentToolCatalog.replyViewExcludedComponents)
    func excluded(type: String) throws {
        let reason = try #require(ChatRichCatalog.excluded[type])
        let refusal = try refusal(try Self.spec(type))
        #expect(refusal.codes.first == "unknown_component")
        #expect(
            refusal.messages.first
                == "Element \"x\": \"\(type)\" is not available in a reply (\(reason)).")
    }

    @Test("A column of a table is a word, or a key with its label")
    func columns() throws {
        for column in ["A", ["key": "a", "label": "A"]] as [Any] {
            _ = try ChatRichCatalog.check(
                try Self.spec("Table", ["columns": [column], "rows": [["1"]]]))
        }
        for column in [1, ["key": "a"], ["key": 1, "label": "A"]] as [Any] {
            #expect(
                try refusal(try Self.spec("Table", ["columns": [column], "rows": [["1"]]])).codes
                    == ["invalid_props"])
        }
    }

    @Test("The specs of the prototype: six pass, and the wrong one has its five faults")
    func prototype() throws {
        for name in ["dash", "table", "form", "live", "after", "plan"] {
            let checked = try ChatRichCatalog.check(try #require(ChatRichSamples.specs[name]))
            #expect(checked.warnings.isEmpty, "\(name)")
            #expect(checked.text.utf8.count <= ChatViewLimits.specBytes)
        }
        let refusal = try refusal(try #require(ChatRichSamples.specs["bad"]))
        #expect(
            refusal.codes.sorted() == [
                "custom_rule", "missing_child", "unknown_component", "unknown_component",
                "visible_in_props",
            ])
        #expect(
            refusal.reason.contains(
                "Element \"ask\": \"Dialog\" is not available in a reply (it opens above the chat)."
            ))
        // A prop value never goes into the reason.
        #expect(!refusal.reason.contains("Approve the plan"))
    }

    private static func press(_ action: String, _ params: [String: Any] = [:]) -> [String: Any] {
        ["press": ["action": action, "params": params]]
    }

    @Test("Refusals have exact words")
    func rules() throws {
        func words(
            _ type: String, _ props: [String: Any], on: [String: Any]? = nil,
            more: [String: Any] = [:]
        ) throws -> [String] {
            try refusal(try Self.spec(type, props, on: on, more: more)).messages
        }
        let input: [String: Any] = ["label": "A", "name": "a"]
        let button: [String: Any] = ["label": "B"]
        #expect(
            try words("Input", input.merging(["type": "password"]) { $1 }) == [
                "Element \"x\": a view in a reply cannot ask for a password."
            ])
        #expect(
            try words("Input", input.merging(["type": ["$state": "/kind"]]) { $1 }) == [
                "Element \"x\": \"type\" must be a fixed word in a reply."
            ])
        #expect(
            try words("Avatar", ["name": "A", "src": "https://example.com/a.png"]) == [
                "Element \"x\": a view in a reply loads no picture, so \"src\" is not available."
            ])
        #expect(
            try words(
                "Text", ["text": "A"],
                more: ["watch": ["/a": ["action": "setState", "params": ["statePath": "/b"]]]])
                == [
                    "Element \"x\": \"watch\" is not available in a reply. An action runs only after a press."
                ])
        #expect(
            try words("Button", button, on: Self.press("focus_node", ["node": "Lead"])) == [
                "Element \"x\": the action \"focus_node\" is not available in a reply (it moves the board)."
            ])
        #expect(
            try words("Button", button, on: Self.press("open_url", ["url": "https://a.example"]))
                == [
                    "Element \"x\": the action \"open_url\" is not available in a reply (use a Link, or a link in the text)."
                ])
        #expect(
            try words("Button", button, on: Self.press("run_command")) == [
                "Element \"x\" names the unknown action \"run_command\"."
            ])
        #expect(
            try words("Button", button, on: Self.press("open_file")) == [
                "Element \"x\": open_file needs a \"path\"."
            ])
        #expect(
            try words(
                "Input", input, on: ["blur": ["action": "open_file", "params": ["path": "a"]]])
                == ["Element \"x\": \"open_file\" runs only from \"press\" or \"select\"."])
        #expect(
            try words(
                "Button", button,
                on: [
                    "press": [
                        "action": "setState", "params": ["statePath": "/a", "value": 1],
                        "onSuccess": ["action": "open_file"],
                    ]
                ])
                == [
                    "Element \"x\": \"open_file\" runs only from a press, not after another action."
                ])
        #expect(
            try words(
                "Button", button,
                on: [
                    "press": [
                        ["action": "open_file", "params": ["path": "a"]],
                        ["action": "open_file", "params": ["path": "b"]],
                    ]
                ])
                == ["Element \"x\": one press does at most one \"open_file\" or \"draft_answer\"."])
        #expect(
            try words(
                "Button", button,
                on: [
                    "press": [
                        "action": "setState", "params": ["statePath": "/a", "value": 1],
                        "confirm": ["title": "Sure?", "message": "Really?"],
                    ]
                ])
                == [
                    "Element \"x\": \"confirm\" is not available in a reply (it opens above the chat)."
                ])
    }

    @Test("The fields of an answer have fixed labels with no agent name")
    func draftFields() throws {
        let message =
            "Element \"x\": draft_answer needs \"fields\": 1 to 8 items of {label, value}; a label is one line of at most 60 bytes with no @name."
        func check(_ fields: Any) throws {
            _ = try ChatRichCatalog.check(
                try Self.spec(
                    "Button", ["label": "Go"], on: Self.press("draft_answer", ["fields": fields])))
        }
        let good: [String: Any] = ["label": "Channel", "value": ["$state": "/a"]]
        try check([good])
        let wrong: [Any] = [
            [Any](), Array(repeating: good, count: 9), "text", [["label": "Channel"]],
            [["label": "Ask @codex", "value": 1]], [["label": "A\nB", "value": 1]],
            [["label": String(repeating: "a", count: 61), "value": 1]],
            [["label": ["$state": "/name"], "value": 1]],
        ]
        for fields in wrong {
            let error = try #require(throws: ChatRichCatalog.Refusal.self) { try check(fields) }
            #expect(error.messages == [message])
        }
    }

    @Test("A small spec cannot become a very large view")
    func sizes() throws {
        // Three repeats in each other would draw a million parts.
        let list = (0..<100).map { ["n": $0] }
        func level(_ child: String) -> [String: Any] {
            [
                "type": "Stack", "props": [String: Any](), "children": [child],
                "repeat": ["statePath": "/list"],
            ]
        }
        let nested: [String: Any] = [
            "root": "a", "state": ["list": list],
            "elements": [
                "a": level("b"), "b": level("c"), "c": level("t"),
                "t": ["type": "Text", "props": ["text": "A"], "children": []],
            ],
        ]
        let many = try refusal(
            String(decoding: try JSONSerialization.data(withJSONObject: nested), as: UTF8.self))
        #expect(
            many.messages == [
                "The view would draw more than 4000 parts. Use fewer repeated or shared elements."
            ])
        // Shared children: 2, 4, 8 … parts from few elements.
        let long = try refusal(
            try Self.spec(
                "Text",
                ["text": ["$template": String(repeating: "${/word}", count: 200)]],
                state: ["word": String(repeating: "a", count: 4_000)]))
        #expect(
            long.messages == [
                "The view would draw more than 256 KiB of text. Use fewer templates and shared values."
            ])
        let deep = (0...12).reduce(into: [String: Any]()) { elements, index in
            elements["e\(index)"] = [
                "type": "Stack", "props": [String: Any](),
                "children": index < 12 ? ["e\(index + 1)"] : [],
            ]
        }
        let data = try JSONSerialization.data(withJSONObject: ["root": "e0", "elements": deep])
        #expect(try refusal(String(decoding: data, as: UTF8.self)).codes.contains("depth_exceeded"))
    }

    @Test("Patches apply in order, and a wrong one changes nothing")
    func patches() async throws {
        let start = try ChatRichCatalog.check(try #require(ChatRichSamples.specs["live"]))
        var text = start.text
        for patches in ChatRichSamples.patches {
            text = try await ChatRichCatalog.applying(patches, to: text).text
        }
        let end = try ChatRichCatalog.check(text)
        #expect(end.spec.state?["ran"] == .number(8_611))
        #expect(end.spec.state?["events"]?.arrayValue?.count == 5)
        for (patch, words) in [
            (#"{"op":"test","path":"/state/ran","value":1}"#, "patch 1 (test /state/ran)"),
            ("not json", "line 1: not an object"),
            (#"{"op":"replace","path":"/elements/n1/type","value":"Dialog"}"#, "not available"),
        ] {
            let error = await #expect(throws: ChatRichCatalog.Refusal.self) {
                try await ChatRichCatalog.applying(patch, to: text)
            }
            #expect(error?.reason.contains(words) == true, "\(patch): \(error?.reason ?? "")")
        }
    }
}

/// A rich view with no chat round it.
@MainActor
enum ChatRichRig {
    static func view(_ spec: Spec, revision: Int = 1) throws -> ChatRichView {
        let id = "00000000-0000-0000-0000-000000000001"
        let envelope: [String: Any] = [
            "name": "k7m2q-9xdp4", "board": id, "card": id, "session": "fixture",
            "title": "Release", "catalogVersion": ChatRichCatalog.version, "revision": revision,
            "createdAt": 0, "changedAt": 0, "spec": "",
        ]
        return ChatRichView(
            envelope: try JSONDecoder().decode(
                ChatViewEnvelope.self, from: try JSONSerialization.data(withJSONObject: envelope)),
            isOpen: true, spec: ChatRichSpec(spec))
    }

    static func draw(_ model: ChatRichViewModel) -> some View {
        JSONRenderView(model: model.render)
            .chatRichStyles()
            .environment(\.chatRich, ChatRichContext(model: model))
    }
}
