import AppKit
import SwiftUI

/// `VSplit({ id, fractions }, [a, b, c])`: sections stacked top to bottom with
/// a draggable divider between each pair. Every section but the last has a
/// height fraction (persisted per `id`); the last takes the remaining space.
/// Each section scrolls on its own.
struct SceneVSplitView: View {
    let node: SceneNode
    @Environment(\.sceneStore) private var store
    @AppStorage("cmux.customSidebar.vsplitFractions") private var storedJSON: String = "{}"
    @State private var dragStart: [Double]?

    private let minSection: CGFloat = 28
    private let handleHeight: CGFloat = 9

    private var sections: [String] {
        node.children.filter { store?.node($0)?.type != "contextMenu" }
    }

    private var key: String { node.string("id") ?? "default" }

    private var fractions: [Double] {
        let count = max(0, sections.count - 1)
        let stored = (try? JSONDecoder().decode([String: [Double]].self, from: Data(storedJSON.utf8)))?[key]
        let defaults = (node.string("fractions") ?? "")
            .split(separator: ",")
            .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        let source = (stored?.count == count ? stored : nil) ?? defaults
        return (0..<count).map { i in i < source.count ? source[i] : 1.0 / Double(sections.count) }
    }

    private func store(_ values: [Double]) {
        var all = (try? JSONDecoder().decode([String: [Double]].self, from: Data(storedJSON.utf8))) ?? [:]
        all[key] = values
        if let data = try? JSONEncoder().encode(all), let text = String(data: data, encoding: .utf8) {
            storedJSON = text
        }
    }

    var body: some View {
        GeometryReader { geo in
            let ids = sections
            let usable = max(1, geo.size.height - handleHeight * CGFloat(max(0, ids.count - 1)))
            let fr = fractions
            VStack(spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    section(id)
                        .frame(height: index < fr.count ? max(minSection, CGFloat(fr[index]) * usable) : nil)
                        .frame(maxHeight: index < fr.count ? nil : .infinity)
                    if index < ids.count - 1 {
                        handle(index: index, usable: usable)
                    }
                }
            }
        }
    }

    private func section(_ id: String) -> some View {
        ScrollView {
            SceneNodeView(nodeId: id)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.automatic)
        // A section whose rows fit must not rubber-band: scrolling it would
        // only bounce back, which reads as the list twitching.
        .scrollBounceBehavior(.basedOnSize)
        .clipped()
    }

    private func handle(index: Int, usable: CGFloat) -> some View {
        ZStack {
            Divider()
            Color.clear
        }
        .frame(height: handleHeight)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() }
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let start = dragStart ?? fractions
                    if dragStart == nil { dragStart = start }
                    var next = start
                    let minFraction = Double(minSection / usable)
                    let delta = Double(value.translation.height / usable)
                    // Growing section `index` takes from the one below it (or
                    // from the last, fill section when that is the neighbour).
                    let below = index + 1 < next.count ? next[index + 1] : 1 - next.reduce(0, +)
                    let grow = min(max(delta, minFraction - next[index]), below - minFraction)
                    next[index] += grow
                    if index + 1 < next.count { next[index + 1] -= grow }
                    store(next)
                }
                .onEnded { _ in dragStart = nil }
        )
    }
}
