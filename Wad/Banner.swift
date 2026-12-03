// Banner.swift
// Wads eigener Hinweis oben rechts, wie eine Mitteilung von macOS: Symbol, Titel, ein Satz. Für alles, was man
// nicht verpassen darf, etwa wenn eine Aufnahme ungewollt endete. Anders als bei macOS bleibt er stehen, bis man
// ihn anklickt, ✕ drückt oder das nächste Diktat beginnt. Er nimmt der App, in der man schreibt, nie den Fokus.
// Ein gewöhnliches eigenes Fenster: keine Mitteilungen von macOS, also auch keine neue Berechtigung.

import SwiftUI

final class Banner {
    static let width: CGFloat = 344
    private var panel: NSPanel?
    /// Steht gerade eine Frage mit Knöpfen da, etwa die Stundenfrage im freien Diktat?
    private(set) var hasActions = false

    /// Ein neuer Hinweis ersetzt den alten, es steht nie mehr als einer da.
    /// - Parameters:
    ///   - onClick: Klick auf den Hinweis. Er schließt sich danach von selbst.
    ///   - actions: Knöpfe rechts, etwa „Beenden“ und „Weiter“. Jeder schließt den Hinweis.
    func show(title: String, text: String, onClick: @escaping () -> Void = {},
              actions: [(title: String, action: () -> Void)] = [], below avoid: NSRect? = nil) {
        close()
        hasActions = !actions.isEmpty
        let panel = BannerPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        let view = BannerView(title: title, text: text,
                              actions: actions.map { item in (item.title, { [weak self] in self?.close(); item.action() }) },
                              click: { [weak self] in self?.close(); onClick() },
                              close: { [weak self] in self?.close() })
        let hosting = ClickThroughHostingView(rootView: view)
        panel.contentView = hosting
        panel.setContentSize(hosting.fittingSize)
        place(panel, avoiding: avoid)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
        hasActions = false
    }

    /// Oben rechts unter der Menüleiste, wo macOS seine Mitteilungen zeigt. Steht dort schon das Vorschau-Fenster,
    /// darunter.
    private func place(_ panel: NSPanel, avoiding avoid: NSRect?) {
        guard let visible = (NSScreen.screens.first ?? NSScreen.main)?.visibleFrame else { return }
        let size = panel.frame.size
        let x = visible.maxX - size.width - 12
        var top = visible.maxY - 12
        if let avoid, avoid.intersects(NSRect(x: x, y: top - size.height, width: size.width, height: size.height)) {
            top = avoid.minY - 8
        }
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: top))
    }
}

/// Wird nie zum Schlüsselfenster: Wer gerade tippt, tippt weiter in seiner App.
private final class BannerPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Der erste Klick zählt, auch wenn Wad nicht die aktive App ist.
private final class ClickThroughHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct BannerView: View {
    let title: String
    let text: String
    let actions: [(title: String, action: () -> Void)]
    let click: () -> Void
    let close: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(verbatim: text)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if !actions.isEmpty {
                VStack(spacing: 6) {
                    ForEach(actions.indices, id: \.self) { index in
                        Button(action: actions[index].action) {
                            Text(actions[index].title).frame(maxWidth: .infinity)
                        }
                        .controlSize(.small)
                    }
                }
                .frame(width: 76)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(width: Banner.width)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.quaternary, lineWidth: 0.5))
        .overlay(alignment: .topLeading) {
            // ✕ wie bei macOS: erst beim Darüberfahren, oben links am Rand.
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
                    .background(.regularMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(.quaternary, lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .offset(x: -6, y: -6)
            .opacity(isHovering ? 1 : 0)
            .accessibilityLabel(L10n.t("preview.close"))
        }
        .padding(8)
        .contentShape(Rectangle())
        .onTapGesture { if actions.isEmpty { click() } }
        .onHover { isHovering = $0 }
    }
}
