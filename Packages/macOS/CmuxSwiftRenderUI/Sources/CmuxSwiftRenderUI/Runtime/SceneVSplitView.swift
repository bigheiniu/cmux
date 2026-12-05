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
    /// Heights while a divider is held; written to storage once, on release.
    @State private var live: [Double]?

    private let minSection: CGFloat = 28
    private let handleHeight: CGFloat = 9

    private var sections: [String] {
        node.children.filter { store?.node($0)?.type != "contextMenu" }
    }

    private var key: String { node.string("id") ?? "default" }

    private var fractions: [Double] {
        if let live, live.count == max(0, sections.count - 1) { return live }
        return storedFractions
    }

    private var storedFractions: [Double] {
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
            .coordinateSpace(name: Self.space)
        }
    }

    /// Drags are measured here, not on the divider: the divider moves with the
    /// drag, so a translation in its own frame feeds back and the sections jitter.
    private static let space = "cmux.vsplit"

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
            DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                .onChanged { value in
                    let start = dragStart ?? storedFractions
                    if dragStart == nil { dragStart = start }
                    live = SceneVSplitMath.resized(
                        start, index: index, translation: Double(value.translation.height),
                        usable: Double(usable), minSection: Double(minSection)
                    )
                }
                .onEnded { _ in
                    if let live { store(live) }
                    live = nil
                    dragStart = nil
                }
        )
    }
}

/// Divider math for ``SceneVSplitView``: the heights after dragging divider
/// `index` by `translation` points from where the drag started. Section
/// `index` grows by what the one below it gives up (the fill section when
/// `index` is the last divider); no section goes below `minSection`.
enum SceneVSplitMath {
    static func resized(
        _ start: [Double], index: Int, translation: Double, usable: Double, minSection: Double
    ) -> [Double] {
        guard index >= 0, index < start.count, usable > 0 else { return start }
        var next = start
        let minFraction = minSection / usable
        let below = index + 1 < next.count ? next[index + 1] : 1 - next.reduce(0, +)
        let grow = min(max(translation / usable, minFraction - next[index]), below - minFraction)
        next[index] += grow
        if index + 1 < next.count { next[index + 1] -= grow }
        return next
    }
}
