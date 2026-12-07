import AppKit
import SwiftUI

/// `VSplit({ id, fractions }, [a, b, c])`: sections stacked top to bottom with
/// a draggable divider between each pair. Every section but the last has a
/// height fraction (persisted per `id`); the last takes the remaining space.
/// Each section scrolls on its own.
///
/// With `headers: true` each section's first child is its header: it stays put
/// while the rest scrolls, and dragging a divider until a section is shorter
/// than `collapseBelow` collapses that section to its header (VS Code's panes).
/// Dragging it back open past the threshold reopens it. Then every section has
/// a stored fraction (0 = collapsed) and the last open section fills.
struct SceneVSplitView: View {
    let node: SceneNode
    @Environment(\.sceneStore) private var store
    @AppStorage("cmux.customSidebar.vsplitFractions") private var storedJSON: String = "{}"
    @State private var dragStart: [Double]?
    /// Heights while a divider is held; written to storage once, on release.
    @State private var live: [Double]?

    private let minSection: CGFloat = 28
    private let collapseBelow: CGFloat = 44
    private let handleHeight: CGFloat = 9

    private var hasHeaders: Bool { node.bool("headers") }

    private var sections: [String] {
        node.children.filter { store?.node($0)?.type != "contextMenu" }
    }

    private var key: String { node.string("id") ?? "default" }

    private var fractions: [Double] {
        if let live, live.count == fractionCount { return live }
        return storedFractions
    }

    /// One per section with headers (the fill section's is used once a section
    /// below it collapses); otherwise all but the last.
    private var fractionCount: Int { hasHeaders ? sections.count : max(0, sections.count - 1) }

    private var storedFractions: [Double] {
        let legacy = legacyStoredFractions
        return hasHeaders ? SceneVSplitMath.allSections(storedAll ?? legacy, count: sections.count) : legacy
    }

    /// A stored entry that already covers every section (written with headers).
    private var storedAll: [Double]? {
        let stored = (try? JSONDecoder().decode([String: [Double]].self, from: Data(storedJSON.utf8)))?[key]
        return stored?.count == sections.count ? stored : nil
    }

    private var legacyStoredFractions: [Double] {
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
            let flex = hasHeaders ? SceneVSplitMath.flexIndex(fr) : nil
            VStack(spacing: 0) {
                ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                    if hasHeaders {
                        let collapsed = index < fr.count && fr[index] <= 0
                        headedSection(id, collapsed: collapsed)
                            .frame(height: collapsed || index == flex ? nil : max(minSection, CGFloat(fr[index]) * usable))
                            .frame(maxHeight: index == flex ? .infinity : nil, alignment: .top)
                    } else {
                        section(id)
                            .frame(height: index < fr.count ? max(minSection, CGFloat(fr[index]) * usable) : nil)
                            .frame(maxHeight: index < fr.count ? nil : .infinity)
                    }
                    if index < ids.count - 1 {
                        handle(index: index, usable: usable)
                    }
                }
                if hasHeaders, flex == nil {
                    Spacer(minLength: 0) // every section collapsed: headers stay on top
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

    /// A section whose first child is a fixed header (see ``SceneHeadedSection``);
    /// the section's VStack renders the split, so its own modifiers and menu stay.
    /// Sections that are not a VStack render as before.
    @ViewBuilder
    private func headedSection(_ id: String, collapsed: Bool) -> some View {
        if store?.node(id)?.type == "vstack" {
            SceneNodeView(nodeId: id)
                .environment(\.sceneHeadedSection, SceneHeadedSection(collapsed: collapsed))
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .clipped()
        } else {
            section(id)
        }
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
                    let translation = Double(value.translation.height)
                    live = hasHeaders
                        ? SceneVSplitMath.resizedCollapsing(
                            start, index: index, translation: translation, usable: Double(usable),
                            minSection: Double(minSection), collapseBelow: Double(collapseBelow)
                        )
                        : SceneVSplitMath.resized(
                            start, index: index, translation: translation,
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

    /// `resized` for sections with headers: `start` has a fraction for every
    /// section (0 = collapsed). The two sections around divider `index` trade
    /// height; one that would end up shorter than `collapseBelow` collapses and
    /// the other takes all of their height. A collapsed section reopens once it
    /// is dragged past `collapseBelow`.
    static func resizedCollapsing(
        _ start: [Double], index: Int, translation: Double, usable: Double,
        minSection: Double, collapseBelow: Double
    ) -> [Double] {
        guard index >= 0, index + 1 < start.count, usable > 0 else { return start }
        var heights = start.map { $0 * usable }
        if let flex = flexIndex(start) {
            // The fill section shows whatever the other open sections leave.
            let others = heights.indices.filter { $0 != flex && heights[$0] > 0 }.reduce(0) { $0 + heights[$1] }
            heights[flex] = max(minSection, usable - others)
        }
        let total = heights[index] + heights[index + 1]
        let threshold = max(collapseBelow, minSection)
        var above = min(max(heights[index] + translation, 0), total)
        var below = total - above
        if above < threshold, below >= threshold || above <= below {
            above = 0
            below = total
        } else if below < threshold {
            below = 0
            above = total
        }
        var next = start
        next[index] = above / usable
        next[index + 1] = below / usable
        return next
    }

    /// The section that takes the remaining height: the last open one.
    static func flexIndex(_ fractions: [Double]) -> Int? {
        fractions.lastIndex { $0 > 0 }
    }

    /// Stored fractions for every section; an entry saved without the fill
    /// section (all but the last) gets the remainder appended.
    static func allSections(_ stored: [Double], count: Int) -> [Double] {
        if stored.count == count { return stored }
        let head = Array(stored.prefix(max(0, count - 1)))
        let padded = head + Array(repeating: 1.0 / Double(max(1, count)), count: max(0, count - 1 - head.count))
        return padded + [max(0.05, 1 - padded.reduce(0, +))]
    }
}
