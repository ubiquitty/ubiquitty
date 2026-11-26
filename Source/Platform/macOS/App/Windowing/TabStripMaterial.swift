// Copyright (C) 2026 Stanislav Yaglo
// SPDX-License-Identifier: Apache-2.0

import AppKit

/// Keeps the native tab track translucent without changing tab contents.
///
/// Each release draws the track's solid fill as a layer of its own, beside the
/// blur and vibrancy that blend it with the titlebar. Only that fill is hidden,
/// so the track keeps its native blending over the themed titlebar, and AppKit
/// keeps every pill's fill, selection, hover and focus appearance.
@MainActor
@available(macOS 26.0, *)
package final class TabStripMaterial {
    private weak var glassBand: NSGlassEffectView?
    private weak var filterHost: CALayer?
    private var layerObservations: [NSKeyValueObservation] = []
    /// The band's layers being watched, for an observation to name by identity.
    private var watchedLayers: [ObjectIdentifier: CALayer] = [:]
    private var suppressedFills: [ObjectIdentifier: SuppressedFill] = [:]

    package init(glassBand: NSGlassEffectView) {
        self.glassBand = glassBand
        refreshBandFills()
    }

    package init(filterHost: CALayer) {
        self.filterHost = filterHost
        // AppKit replaces the material layer on focus and appearance changes.
        // Observe that replacement inside its transaction, before it is shown.
        layerObservations = [
            filterHost.observe(\.sublayers, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refreshFilterHostFills() }
            }
        ]
        refreshFilterHostFills()
    }

    func matches(glassBand: NSGlassEffectView?, filterHost: CALayer?) -> Bool {
        self.glassBand === glassBand && self.filterHost === filterHost
    }

    package func restore() {
        for observation in layerObservations { observation.invalidate() }
        layerObservations.removeAll()
        watchedLayers.removeAll()
        for fill in suppressedFills.values { fill.restore() }
        suppressedFills.removeAll()
    }

    private func refreshFilterHostFills() {
        // The macOS 27 subdued track separates its solid content fill from
        // blur, vibrancy, tab labels, and the selected pill. Only the fill is
        // suppressed; hiding its host would also remove native blending.
        suppress(filterHost?.sublayers?.filter { $0.name == "kCUIVariantContentBackgroundMaterial" } ?? [])
    }

    private func refreshBandFills() {
        // macOS 26 draws the track as a glass band whose pills are glass
        // inside it. The band's fill is shown while its window is key, and it
        // is the grey track. The band keeps its native style: its pills take
        // their variant from it, and a clear band leaves the selected pill
        // with no fill to show, focused or not.
        for observation in layerObservations { observation.invalidate() }
        layerObservations.removeAll()
        watchedLayers.removeAll()
        guard let glassBand, let root = Self.drawing(of: glassBand)?.layer else {
            suppress([])
            return
        }
        var fills: [CALayer] = []
        var layers: [CALayer] = []
        func collect(_ layer: CALayer) {
            layers.append(layer)
            if Self.isGlassFill(layer) { fills.append(layer) }
            for sublayer in layer.sublayers ?? [] { collect(sublayer) }
        }
        collect(root)
        // The glass rebuilds its layers as its state changes, and names and
        // filters a layer after adding it. Every layer of the drawing is
        // watched for all three, so a rebuilt fill is hidden inside the
        // transaction that makes it, before it is shown.
        watchedLayers = Dictionary(uniqueKeysWithValues: layers.map { (ObjectIdentifier($0), $0) })
        layerObservations = layers.flatMap { layer in
            let key = ObjectIdentifier(layer)
            return [
                layer.observe(\.sublayers) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.refreshBandFills() }
                },
                layer.observe(\.name) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.bandLayerDidChange(key) }
                },
                layer.observe(\.filters) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.bandLayerDidChange(key) }
                },
            ]
        }
        suppress(fills)
    }

    /// Walks the band again only when a layer became or stopped being a fill.
    private func bandLayerDidChange(_ key: ObjectIdentifier) {
        guard let layer = watchedLayers[key] else { return }
        if Self.isGlassFill(layer) != (suppressedFills[key] != nil) { refreshBandFills() }
    }

    /// Hides exactly these fills, and shows again any hidden before that are
    /// no longer among them.
    private func suppress(_ fills: [CALayer]) {
        let current = Set(fills.map(ObjectIdentifier.init))
        for key in Array(suppressedFills.keys) where !current.contains(key) {
            suppressedFills.removeValue(forKey: key)?.restore()
        }
        for layer in fills {
            let key = ObjectIdentifier(layer)
            if suppressedFills[key] == nil { suppressedFills[key] = SuppressedFill(layer) }
        }
    }

    /// The view a glass draws itself in, beside the one holding its content.
    ///
    /// - Parameter glass: The glass view.
    /// - Returns: The one subview that does not hold the glass's content, or
    ///   nil where there is no such single view.
    package static func drawing(of glass: NSGlassEffectView) -> NSView? {
        let drawings = glass.subviews.filter { subview in
            glass.contentView.map { !$0.isDescendant(of: subview) } ?? true
        }
        return drawings.count == 1 ? drawings.first : nil
    }

    /// Whether a layer is a glass's fill: the layer it draws over its
    /// backdrop under a vibrant colour matrix.
    ///
    /// The selected pill shows its fill whether or not its window is key, and
    /// the band shows its own only while the window is key.
    package static func isGlassFill(_ layer: CALayer) -> Bool {
        layer.name == "@2" && (layer.filters ?? []).contains { String(describing: $0) == "vibrantColorMatrix" }
    }

    /// Finds the subdued track's decoration without entering any tab button.
    package static func filterHost(in strip: NSView) -> CALayer? {
        if NSStringFromClass(type(of: strip)) == "NSTabButton" { return nil }
        if strip.layer?.name == "NSTabBarTrackFilterHost" { return strip.layer }
        for child in strip.subviews {
            if let layer = filterHost(in: child) { return layer }
        }
        return nil
    }

    private static func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    @MainActor
    private final class SuppressedFill {
        private weak var layer: CALayer?
        private let wasHidden: Bool
        private var observation: NSKeyValueObservation?

        init(_ layer: CALayer) {
            self.layer = layer
            wasHidden = layer.isHidden
            observation = layer.observe(\.isHidden, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.suppress() }
            }
            suppress()
        }

        private func suppress() {
            guard let layer, !layer.isHidden else { return }
            TabStripMaterial.withoutAnimation { layer.isHidden = true }
        }

        func restore() {
            observation?.invalidate()
            observation = nil
            guard let layer else { return }
            TabStripMaterial.withoutAnimation { layer.isHidden = wasHidden }
        }
    }
}
