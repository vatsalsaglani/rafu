import Foundation
import JSONRenderCore
import RafuCore

/// Makes the swift-json-render spec of a view in a reply: one element, with the
/// rows of the block as its props.
///
/// The words of the agent go in only as `.string` values below fixed keys.
/// swift-json-render reads an expression only from an object with a `$` key, so
/// no word of an agent can become a binding, a template or an action. The spec
/// has no state, no events, no repeat and no children.
nonisolated enum ChatViewSpec {
    typealias Value = JSONRenderCore.JSONValue

    static let rootID = "view"

    /// A chat view is small. The parser permits 4 KiB for a block.
    static let limits = SpecLimits(
        maxBytes: 16 * 1_024, maxElements: 8, maxDepth: 3, maxRepeatRows: 0)

    static func make(_ block: ChatViewBlock) -> Spec {
        Spec(
            root: rootID,
            elements: [
                rootID: UIElement(
                    type: ChatViewCatalog.componentName(of: block.kind),
                    props: props(of: block.content))
            ])
    }

    private static func props(of content: ChatViewBlock.Content) -> [String: Value] {
        switch content {
        case .facts(let facts):
            [
                "items": rows(facts) {
                    ["mark": mark($0.mark), "label": text($0.label), "value": text($0.value)]
                }
            ]
        case .tests(let result):
            [
                "passed": number(result.passed), "failed": number(result.failed),
                "skipped": number(result.skipped), "time": text(result.time),
                "hasUnnamed": .bool(result.hasUnnamedFailures),
                "failures": rows(result.failures) {
                    [
                        "mark": mark($0.mark), "name": text($0.name),
                        "message": text($0.message), "place": text($0.place),
                    ]
                },
            ]
        case .steps(let steps):
            [
                "items": rows(steps) {
                    ["mark": mark($0.mark), "text": text($0.text), "note": text($0.note)]
                }
            ]
        case .files(let files):
            [
                "items": rows(files) {
                    [
                        "mark": mark($0.mark), "path": text($0.path),
                        "added": number($0.added), "removed": number($0.removed),
                        "note": text($0.note),
                    ]
                }
            ]
        case .compare(let comparison):
            [
                "heads": .array(comparison.heads.map(text)),
                "items": rows(comparison.rows) {
                    [
                        "isRecommended": .bool($0.isRecommended),
                        "cells": .array($0.cells.map(text)),
                    ]
                },
            ]
        case .chart(let chart):
            [
                "items": rows(chart.bars) {
                    ["label": text($0.label), "value": .number($0.value), "text": text($0.text)]
                }
            ]
        case .timeline(let events):
            [
                "items": rows(events) {
                    [
                        "mark": mark($0.mark), "time": text($0.time), "title": text($0.title),
                        "note": text($0.note),
                    ]
                }
            ]
        case .choice(let answers):
            [
                "items": rows(answers) {
                    [
                        "id": text($0.id), "label": text($0.label), "note": text($0.note),
                        "isRecommended": .bool($0.isRecommended),
                    ]
                }
            ]
        case .link(let links):
            [
                "items": rows(links) {
                    [
                        "title": text($0.title), "target": text($0.target),
                        "address": text(ChatViewAddress.shown($0)), "note": text($0.note),
                        "isFile": .bool($0.destination == .file),
                    ]
                }
            ]
        // `ChatSharedFilesRow` draws it.
        case .show: [:]
        // Its spec comes from `ChatViewStore` and has its own catalog.
        case .view: [:]
        }
    }

    private static func rows<Row>(_ rows: [Row], _ members: (Row) -> [String: Value]) -> Value {
        .array(rows.map { .object(members($0)) })
    }

    private static func text(_ text: String) -> Value { .string(text) }
    private static func text(_ text: String?) -> Value { text.map { .string($0) } ?? .null }
    private static func number(_ number: Int?) -> Value {
        number.map { .number(Double($0)) } ?? .null
    }
    private static func mark(_ mark: ChatViewMark?) -> Value {
        mark.map { .string(String($0.rawValue)) } ?? .null
    }
}

/// The address that a link card shows below its title.
nonisolated enum ChatViewAddress {
    /// The host that the link really goes to comes first: a user name before an
    /// `@` is not shown as if it were the site, and a host with letters that are
    /// not ASCII has its encoded form.
    static func shown(_ link: ChatViewBlock.Link) -> String {
        guard link.destination == .web, let parts = URLComponents(string: link.target),
            let host = parts.encodedHost, !host.isEmpty
        else { return link.target }
        return host + (parts.port.map { ":\($0)" } ?? "") + parts.percentEncodedPath
            + (parts.percentEncodedQuery.map { "?" + $0 } ?? "")
            + (parts.percentEncodedFragment.map { "#" + $0 } ?? "")
    }
}
