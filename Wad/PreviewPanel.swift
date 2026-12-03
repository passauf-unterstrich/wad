// PreviewPanel.swift
// Das Vorschau-Fenster für „Zwischenablage mit Vorschau“ und freies Diktieren (SPEC 1.10): ein kleiner
// Notizzettel. Zeigt live, was man diktiert, fertigen Text normal, vorläufigen grau dahinter. Der fertige
// Text lässt sich schon während des Diktats korrigieren, jedes weitere Diktat kommt auf denselben Zettel.
// „Einfügen“ legt den fertigen Zettel in die Zwischenablage, schließt das Fenster und beginnt einen neuen.
// Hängt unter Wads Symbol in der Menüleiste, liegt über allem, auch über Apps im Vollbild, und nimmt der
// App, in der man gerade ist, nicht den Fokus. Ein gewöhnliches eigenes Fenster, dafür braucht Wad keine
// Berechtigung. Was man in dieses Fenster tippt, sieht Wad wie jede App ihr eigenes Textfeld, nie mehr.

import SwiftUI

final class PreviewPanel {
    /// Was das Fenster zeigt. Liegt nur im Arbeitsspeicher, wie alle Diktate (SPEC 2.4).
    final class Content: ObservableObject {
        @Published var isListening = false
        /// Nimmt gerade eine Aufnahme für den Zettel auf? Danach, bis zum letzten Wort, ist nur noch `isListening` wahr.
        @Published var isRecording = false
        @Published var isCopied = false
        @Published var isEmpty = true
        @Published var hasDraft = false
        @Published var textHeight: CGFloat = 0
        /// Frühere Zettel aus „Letzte Diktate“, neuester zuerst. Leer, wenn dort nicht mitgeschrieben wird.
        @Published var history: [String] = []
        /// Welcher frühere Zettel gerade gezeigt wird. `nil` ist der aktuelle.
        @Published var historyIndex: Int?
        /// Beginn und spätestes Ende des laufenden Meetings, für die Uhr oben im Fenster. `nil` ohne Meeting.
        @Published var meetingStart: Date?
        @Published var meetingEnd: Date?
        /// Auf diesem Zettel lief ein Meeting. „Fortsetzen“ setzt dann das Meeting fort.
        @Published var isMeetingPage = false
        /// Meeting zu zweit: Spricht gerade man selbst (Taste gehalten)? `nil` bei einem einzigen Sprecher.
        @Published var speakerIsUser: Bool?
    }

    static let width: CGFloat = 360
    /// Abstand zur Menüleiste.
    private static let gap: CGFloat = 6

    /// Legt einen Text in die Zwischenablage, über den Knopf im Fenster.
    var onCopy: ((String) -> Void)?
    /// Ein Zettel soll unter „Letzte Diktate“: `old` ist seine dort schon abgelegte frühere Fassung.
    var onStore: ((_ old: String?, _ new: String) -> Void)?
    /// Bittet darum, eine laufende Aufnahme zu beenden, bevor der Zettel fertig ist oder schließt.
    var onStopRequest: (() -> Void)?
    /// Knopf „Diktat fortsetzen“: freies Diktieren starten, das ans Ende dieses Zettels schreibt.
    var onContinue: (() -> Void)?
    /// Die nächste Aufnahme schreibt ans Ende, egal wo der Cursor steht.
    var appendsAtEnd = false

    /// Ob gerade für den Zettel aufgenommen wird. Kommt von Wads Aufnahme-Automat, damit der Knopf
    /// immer stimmt, egal wodurch die Aufnahme endete (Tipp, Höchstdauer, Sperren, Mikrofon weg).
    var isRecording: Bool {
        get { content.isRecording }
        set { content.isRecording = newValue }
    }
    /// Das Diktat, das gerade auf den Zettel schreibt.
    private(set) var dictation: Int?
    /// Auf diesem Zettel lief ein Meeting.
    var isMeetingPage: Bool { content.isMeetingPage }

    /// Frühere Zettel, wie sie unter „Letzte Diktate“ stehen.
    var history: [String] {
        get { content.history }
        set {
            content.history = newValue
            if let index = content.historyIndex, index >= newValue.count { content.historyIndex = nil }
        }
    }

    /// Der Text des Zettels ohne den grauen, vorläufigen Teil.
    var pageText: String { page.pageText }

    /// Hat der Nutzer in das Fenster geklickt? Dann gehört auch die nächste Aufnahme hierher.
    var isFocused: Bool { panel?.isKeyWindow == true }

    private let content = Content()
    private let page = PageTextView()
    private var panel: NSPanel?
    private var copiedReset: DispatchWorkItem?
    /// Die Fassung dieses Zettels, die schon unter „Letzte Diktate“ liegt.
    private var storedText: String?
    /// Was nach dem Ende der laufenden Aufnahme passieren soll.
    private var pending: PendingAction?

    private enum PendingAction {
        case copy, done, close
    }

    init() {
        page.onChange = { [weak self] in self?.pageChanged() }
    }

    /// Eine Aufnahme beginnt. Ihr Text kommt an die Cursor-Stelle, wenn man gerade im Fenster ist,
    /// sonst ans Ende. Sichtbar wird das Fenster erst, wenn sie kein versehentlicher Tipper war,
    /// sonst blitzte es bei jedem kurzen Antippen auf.
    /// - Parameter meeting: Beginn und spätestes Ende, wenn die Aufnahme ein Meeting ist.
    func begin(dictation: Int, meeting: (start: Date, end: Date)? = nil, twoPeople: Bool = false) {
        switch pending {
        case .copy: finishCopy()
        case .done: finishDone()
        case .close: finishClose()
        case nil: break
        }
        self.dictation = dictation
        content.historyIndex = nil
        content.isListening = true
        content.meetingStart = meeting?.start
        content.meetingEnd = meeting?.end
        if meeting != nil { content.isMeetingPage = true }
        content.speakerIsUser = meeting != nil && twoPeople ? false : nil
        setCopied(false)
        page.beginDictation(atCursor: !appendsAtEnd && isFocused && panel?.firstResponder === page)
        appendsAtEnd = false
        DispatchQueue.main.asyncAfter(deadline: .now() + DictationController.minDuration) { [weak self] in
            guard let self, self.dictation == dictation, content.isListening, pending == nil else { return }
            show()
        }
    }

    /// Ein fertiges Stück. Der vorläufige Text davor ist damit erledigt.
    func append(_ text: String, dictation: Int) {
        guard dictation == self.dictation else { return }
        page.appendFinal(text)
    }

    /// Ersetzt die letzte Stelle mit genau diesem Text, etwa die Kopfzeile eines Meetings. Hat man sie
    /// inzwischen selbst geändert, bleibt sie, wie sie ist.
    func replace(_ old: String, with new: String) {
        page.replaceLast(old, with: new)
    }

    /// Zu zweit: zeigt, wer gerade spricht.
    func showSpeaker(isUser: Bool) {
        guard content.speakerIsUser != nil else { return }
        content.speakerIsUser = isUser
    }

    func showDraft(_ draft: String, dictation: Int) {
        guard dictation == self.dictation, content.isListening else { return }
        page.setDraft(draft)
    }

    /// Das Diktat ist fertig. `isCopied` sagt, ob der Zettel schon in der Zwischenablage liegt.
    func finish(isCopied: Bool, dictation: Int) {
        guard dictation == self.dictation else { return }
        page.setDraft("")
        content.isListening = false
        setCopied(isCopied)
    }

    /// Keine Aufnahme mehr. Kam kein Text auf den Zettel (nur Stille, abgebrochen oder nur angetippt),
    /// verschwindet das Fenster wieder, statt leer stehen zu bleiben. Wartet „Einfügen“ oder ✕ auf das
    /// Ende der Aufnahme, geht es jetzt weiter.
    func settle() {
        if content.isListening {
            content.isListening = false
            page.setDraft("")
        }
        content.meetingStart = nil
        content.meetingEnd = nil
        content.speakerIsUser = nil
        switch pending {
        case .copy: finishCopy()
        case .done: finishDone()
        case .close: finishClose()
        case nil: break
        }
        if page.pageText.isEmpty { panel?.orderOut(nil) }
    }

    /// Zeigt den Text des zuletzt beendeten Diktats: den offenen Zettel, sonst den neuesten unter „Letzte Diktate“.
    /// Für den Hinweis nach einem ungewollten Ende. Gibt es nichts zu zeigen, bleibt das Fenster zu.
    func reveal() {
        if page.pageText.isEmpty {
            guard !content.history.isEmpty else { return }
            content.historyIndex = 0
        }
        show()
    }

    /// Wo das Fenster gerade steht, wenn es zu sehen ist.
    var visibleFrame: NSRect? { panel?.isVisible == true ? panel?.frame : nil }

    /// Schließt das Fenster. Der Zettel kommt unter „Letzte Diktate“, der nächste beginnt leer.
    /// Läuft noch eine Aufnahme, endet sie zuerst, und ihr Text kommt noch mit auf den Zettel.
    func close() {
        panel?.orderOut(nil)
        if content.isListening {
            pending = .close
            onStopRequest?()
        } else {
            finishClose()
        }
    }

    private func finishClose() {
        pending = nil
        store()
        clearPage()
    }

    /// Legt den Zettel unter „Letzte Diktate“ ab. Eine frühere Fassung desselben Zettels wird ersetzt.
    private func store() {
        let text = pageText
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text != storedText else { return }
        onStore?(storedText, text)
        storedText = text
    }

    private func clearPage() {
        dictation = nil
        content.isMeetingPage = false
        storedText = nil
        content.historyIndex = nil
        setCopied(false)
        page.reset()
    }

    /// Knopf „Einfügen“: Der Zettel ist fertig. Er kommt endgültig in die Zwischenablage und unter
    /// „Letzte Diktate“, das Fenster schließt, der nächste Zettel beginnt leer. Läuft noch eine Aufnahme,
    /// endet sie zuerst, und ihr letztes Wort kommt noch mit. Beim Blättern gilt das für den gezeigten Text,
    /// der aktuelle Zettel bleibt dann, wie er ist.
    private func doneTapped() {
        if let index = content.historyIndex, index < content.history.count {
            onCopy?(content.history[index])
            content.historyIndex = nil
            panel?.orderOut(nil)
        } else if content.isListening {
            pending = .done
            panel?.orderOut(nil)
            onStopRequest?()
        } else {
            finishDone()
        }
    }

    private func finishDone() {
        pending = nil
        panel?.orderOut(nil)
        if !pageText.isEmpty { onCopy?(pageText) }
        store()
        clearPage()
    }

    /// Knopf „Kopieren“: Der Zettel bleibt offen. Läuft noch eine Aufnahme, endet sie zuerst,
    /// kopiert wird mit ihrem letzten Wort.
    private func copyTapped() {
        if let index = content.historyIndex, index < content.history.count {
            onCopy?(content.history[index])
            setCopied(true)
        } else if content.isListening {
            pending = .copy
            onStopRequest?()
        } else {
            finishCopy()
        }
    }

    private func finishCopy() {
        pending = nil
        guard !pageText.isEmpty else { return }
        onCopy?(pageText)
        store()
        setCopied(true)
    }

    private func pageChanged() {
        content.isEmpty = page.pageText.isEmpty
        content.hasDraft = page.hasDraft
        content.textHeight = page.contentHeight
        // Eine Korrektur macht „Kopiert ✓“ ungültig.
        if page.isUserEdit { content.isCopied = false }
    }

    private func setCopied(_ copied: Bool) {
        copiedReset?.cancel()
        content.isCopied = copied
        guard copied else { return }
        let reset = DispatchWorkItem { [weak self] in self?.content.isCopied = false }
        copiedReset = reset
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: reset)
    }

    private func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        place(panel)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 100),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        // Auf jedem Schreibtisch und über Vollbild-Apps, nicht in Mission Control oder beim App-Wechsel.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Wad ist nie die aktive App. Ohne das verschwände das Fenster sofort wieder.
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        let view = PreviewView(content: content, page: page,
                               onClose: { [weak self] in self?.close() },
                               onCopy: { [weak self] in self?.copyTapped() },
                               onDone: { [weak self] in self?.doneTapped() },
                               onStop: { [weak self] in self?.onStopRequest?() },
                               onContinue: { [weak self] in self?.onContinue?() },
                               onResize: { [weak self, weak panel] size in
                                   guard let self, let panel else { return }
                                   panel.setContentSize(size)
                                   place(panel)
                               })
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []          // die Größe setzt `onResize`, damit das Fenster oben hängen bleibt
        panel.contentView = hosting
        return panel
    }

    /// Mittig unter Wads Symbol. Ist das Symbol nicht zu finden, oben rechts unter der Menüleiste.
    /// Ist die Menüleiste ausgeblendet (Vollbild), knapp unter dem oberen Bildschirmrand.
    private func place(_ panel: NSPanel) {
        let size = panel.frame.size
        let icon = NSApp.windows.first { $0.className == "NSStatusBarWindow" }?.frame
        let screen = icon.flatMap { icon in NSScreen.screens.first { $0.frame.intersects(icon) } } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let top = min(icon?.minY ?? .infinity, visible.maxY) - Self.gap
        let preferredX = icon.map { $0.midX - size.width / 2 } ?? visible.maxX - size.width
        let x = min(max(preferredX, visible.minX + 8), visible.maxX - size.width - 8)
        panel.setFrameTopLeftPoint(NSPoint(x: x, y: top))
    }
}

/// Darf Tastatur-Fokus bekommen, damit man im Zettel schreiben kann, aber nur auf Klick.
/// Wad wird dabei nicht zur aktiven App.
private final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Der Zettel selbst. Fertiger Text ist frei bearbeitbar, der graue vorläufige Text steht an der Stelle,
/// an der das laufende Diktat schreibt, und lässt sich nicht anfassen. Diese Stelle (`anchor`) wandert mit,
/// wenn man davor etwas ändert, und rückt hinter jedes fertige Stück. So landet Diktiertes nie mitten in
/// dem, was man gerade selbst tippt.
final class PageTextView: NSTextView, NSTextViewDelegate, NSTextStorageDelegate {
    /// Meldet jede Änderung an Text oder Höhe.
    var onChange: (() -> Void)?
    /// Kam die letzte Änderung vom Nutzer statt von Wad?
    private(set) var isUserEdit = false

    private var anchor = 0
    private var draftLength = 0
    private var isOwnEdit = false

    private static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    private static let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
    private static let draft: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]

    let scrollView = NSScrollView()

    init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: PreviewPanel.width - 28, height: .greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: NSRect(x: 0, y: 0, width: PreviewPanel.width - 28, height: 0), textContainer: container)
        storage.delegate = self
        delegate = self
        isRichText = true                   // nötig für den grauen Teil, eingefügt wird trotzdem nur reiner Text
        importsGraphics = false
        allowsUndo = true
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = true
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        isHorizontallyResizable = false
        autoresizingMask = .width
        typingAttributes = Self.normal
        scrollView.documentView = self
        scrollView.drawsBackground = false
        // Ein schmaler Rollbalken, der nur beim Scrollen erscheint, wie überall in macOS.
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.verticalScrollElasticity = .none
    }

    required init?(coder: NSCoder) { nil }

    /// Fremde Formatierung bleibt draußen: Eingefügt wird immer nur reiner Text.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    var pageText: String {
        let text = string as NSString
        // Nie über das Ende hinaus, auch wenn Schreibstelle und Text einmal nicht zusammenpassen sollten.
        let location = min(anchor, text.length)
        let draft = NSRange(location: location, length: min(draftLength, text.length - location))
        return text.replacingCharacters(in: draft, with: "")
    }

    var hasDraft: Bool { draftLength > 0 }

    var contentHeight: CGFloat {
        guard let layoutManager, let textContainer else { return 0 }
        layoutManager.ensureLayout(for: textContainer)
        return ceil(layoutManager.usedRect(for: textContainer).height)
    }

    /// Ein neues Diktat schreibt an den Cursor, wenn der Nutzer ihn gesetzt hat, sonst ans Ende.
    func beginDictation(atCursor: Bool) {
        setDraft("")
        let length = (string as NSString).length
        anchor = atCursor ? min(selectedRange().upperBound, length) : length
    }

    func appendFinal(_ text: String) {
        clampAnchor()
        let follows = followsWriting
        setDraft("", follows: false)
        let spaced = spaced(text)
        guard !spaced.isEmpty else { return }
        replace(NSRange(location: anchor, length: 0), with: NSAttributedString(string: spaced, attributes: Self.normal))
        anchor += (spaced as NSString).length
        if follows { scrollRangeToVisible(NSRange(location: anchor, length: 0)) }
        changed()
    }

    func setDraft(_ text: String) {
        setDraft(text, follows: nil)
    }

    /// Ersetzt das letzte Vorkommen von `old` vor der Schreibstelle. Fehlt es, passiert nichts.
    func replaceLast(_ old: String, with new: String) {
        clampAnchor()
        let all = string as NSString
        let found = all.range(of: old, options: .backwards, range: NSRange(location: 0, length: anchor))
        guard found.location != NSNotFound else { return }
        replace(found, with: NSAttributedString(string: new, attributes: Self.normal))
        anchor += (new as NSString).length - found.length
        clampAnchor()
        changed()
    }

    /// - Parameter follows: ob die Ansicht mitrückt. `nil` entscheidet nach `followsWriting`.
    private func setDraft(_ text: String, follows: Bool?) {
        clampAnchor()
        let spaced = text.isEmpty ? "" : spaced(text)
        guard draftLength > 0 || !spaced.isEmpty else { return }
        let follows = follows ?? followsWriting
        replace(NSRange(location: anchor, length: draftLength), with: NSAttributedString(string: spaced, attributes: Self.draft))
        draftLength = (spaced as NSString).length
        if follows, draftLength > 0 { scrollRangeToVisible(NSRange(location: anchor + draftLength, length: 0)) }
        changed()
    }

    /// Rückt die Ansicht mit, wenn neuer Text kommt? Nur, wenn man unten ist oder die Schreibstelle sieht.
    /// Wer hochgescrollt hat, um nachzulesen, bleibt dort, bis er selbst wieder nach unten scrollt.
    var followsWriting: Bool {
        let visible = scrollView.contentView.documentVisibleRect
        guard visible.height > 0 else { return true }
        if visible.maxY >= bounds.height - Self.followSlack { return true }
        guard let layoutManager, let textContainer else { return true }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: anchor, length: 0), actualCharacterRange: nil)
        let spot = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        return spot.minY >= visible.minY - Self.followSlack && spot.minY <= visible.maxY
    }

    /// So nah am unteren Rand gilt man noch als „unten“.
    private static let followSlack: CGFloat = 24

    func reset() {
        replace(NSRange(location: 0, length: (string as NSString).length), with: NSAttributedString())
        anchor = 0
        draftLength = 0
        setSelectedRange(NSRange(location: 0, length: 0))
        changed()
    }

    /// Setzt bei Bedarf ein Leerzeichen davor und dahinter, damit Diktiertes nicht an Wörtern klebt.
    private func spaced(_ text: String) -> String {
        let all = string as NSString
        // Ganze Zeichen: Manche chinesischen Zeichen belegen zwei Stellen.
        let before = anchor > 0 ? all.substring(with: all.rangeOfComposedCharacterSequence(at: anchor - 1)) : ""
        let afterIndex = anchor + draftLength
        let after = afterIndex < all.length ? all.substring(with: all.rangeOfComposedCharacterSequence(at: afterIndex)) : ""
        // Steht davor schon ein Umbruch, kommt keine zweite Leerzeile dazu.
        var result = TextSpacing.trimmingLeadingBreak(text, after: before.first)
        let beforeIsSpace = before.isEmpty || before.first!.isWhitespace
        if beforeIsSpace {
            result = String(result.drop { $0 == " " })
        } else if TextSpacing.needsSpace(between: before.first, and: result.first) {
            result = " " + result
        }
        if TextSpacing.needsSpace(between: result.last, and: after.first) {
            result += " "
        }
        return result
    }

    /// Ändert den Text im Namen von Wad. Der Cursor des Nutzers bleibt, wo er war, und rückt nur weiter,
    /// wenn er hinter der Änderung steht. Rückgängig machen gilt danach nur für die eigenen Änderungen
    /// ab hier, sonst passten die gemerkten Stellen nicht mehr zum Text.
    /// Meldet die Änderung nicht selbst: Erst müssen Schreibstelle und grauer Teil wieder stimmen (`changed`).
    private func replace(_ range: NSRange, with text: NSAttributedString) {
        guard let textStorage else { return }
        let delta = text.length - range.length
        let selections = selectedRanges.map { $0.rangeValue }.map { selection -> NSRange in
            var selection = selection
            if selection.location >= range.upperBound {
                selection.location += delta
            } else if selection.location > range.location {
                selection = NSRange(location: range.location + text.length, length: 0)
            }
            return selection
        }
        isOwnEdit = true
        textStorage.replaceCharacters(in: range, with: text)
        isOwnEdit = false
        let length = textStorage.length
        setSelectedRanges(selections.map { NSValue(range: NSRange(location: min($0.location, length),
                                                                     length: min($0.length, length - min($0.location, length)))) },
                          affinity: .downstream, stillSelecting: false)
        undoManager?.removeAllActions()
    }

    /// Meldet eine eigene Änderung, sobald Text, Schreibstelle und grauer Teil wieder zusammenpassen.
    private func changed() {
        isUserEdit = false
        onChange?()
    }

    /// Der graue Teil ist tabu. Was davor geändert wird, schiebt die Schreibstelle mit.
    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        guard draftLength > 0 else { return true }
        let draftEnd = anchor + draftLength
        if range.length == 0 { return range.location <= anchor || range.location >= draftEnd }
        return range.upperBound <= anchor || range.location >= draftEnd
    }

    func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard !isOwnEdit, editedMask.contains(.editedCharacters) else { return }
        let oldLength = editedRange.length - delta
        if editedRange.location + oldLength <= anchor {
            anchor += delta
        } else if editedRange.location < anchor {
            // Die Änderung reicht über die Schreibstelle hinweg: Weiter geht es direkt hinter dem neuen Text.
            anchor = editedRange.upperBound
        }
        clampAnchor()
    }

    /// Schreibstelle und grauer Teil liegen immer innerhalb des Textes, was auch passiert.
    private func clampAnchor() {
        let length = (string as NSString).length
        anchor = min(max(anchor, 0), length)
        draftLength = min(max(draftLength, 0), length - anchor)
    }

    func textDidChange(_ notification: Notification) {
        isUserEdit = true
        onChange?()
    }

    /// Getippter Text ist immer normal, auch direkt vor dem grauen Teil.
    func textViewDidChangeSelection(_ notification: Notification) {
        typingAttributes = Self.normal
    }
}

private struct PreviewView: View {
    @ObservedObject var content: PreviewPanel.Content
    let page: PageTextView
    let onClose: () -> Void
    let onCopy: () -> Void
    let onDone: () -> Void
    let onStop: () -> Void
    let onContinue: () -> Void
    let onResize: (CGSize) -> Void

    /// Ab dieser Höhe scrollt der Text.
    private static let maxTextHeight: CGFloat = 220
    /// So hoch ist der Textbereich mindestens: Drei bis vier Zeilen sind sofort überblickbar.
    private static let minTextHeight: CGFloat = 72
    /// Höhe eines früheren Textes beim Blättern, gemessen wie der Zettel selbst.
    @State private var historyHeight: CGFloat = 0
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .background(.quaternary, in: Circle())
                }
                .buttonStyle(.plain)
                .help(L10n.t("preview.closeHelp"))
                .accessibilityLabel(L10n.t("preview.close"))
                if content.isRecording, let start = content.meetingStart, let end = content.meetingEnd {
                    MeetingClock(start: start, end: end)
                    if let isUser = content.speakerIsUser {
                        // Wer gerade spricht: „User“ hervorgehoben, solange man die Taste hält.
                        Text(isUser ? SpeakerTrack.user : SpeakerTrack.partner)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isUser ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(isUser ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                                        in: Capsule())
                    }
                }
                Spacer()
                if !content.history.isEmpty {
                    arrow("chevron.left", help: L10n.t("preview.earlier"), disabled: (content.historyIndex ?? -1) >= content.history.count - 1) {
                        content.historyIndex = (content.historyIndex ?? -1) + 1
                    }
                    arrow("chevron.right", help: L10n.t("preview.newer"), disabled: content.historyIndex == nil) {
                        content.historyIndex = content.historyIndex.flatMap { $0 > 0 ? $0 - 1 : nil }
                    }
                }
            }

            Group {
                if let index = content.historyIndex, index < content.history.count {
                    ScrollView {
                        Text(content.history[index])
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
                    }
                    .onPreferenceChange(HeightKey.self) { historyHeight = $0 }
                    .scrollIndicators(.never)
                } else {
                    PageView(page: page)
                        .overlay(alignment: .topLeading) {
                            if content.isEmpty && !content.hasDraft && content.isListening {
                                Text(L10n.t("preview.listening")).foregroundStyle(.tertiary).allowsHitTesting(false)
                            }
                        }
                }
            }
            .frame(height: min(max(content.historyIndex == nil ? content.textHeight : historyHeight, Self.minTextHeight),
                               Self.maxTextHeight))

            HStack {
                // Zeigt immer, ob Wad noch zuhört, damit man eine laufende Aufnahme nicht vergisst.
                if content.historyIndex == nil {
                    if content.isRecording {
                        Button(L10n.t(content.meetingStart != nil ? "preview.meeting.stop" : "preview.stop"), action: onStop)
                    } else if content.isListening {
                        Button(L10n.t("preview.stopping")) {}.disabled(true)
                    } else {
                        Button(L10n.t(content.isMeetingPage ? "preview.meeting.continue" : "preview.continue"), action: onContinue)
                    }
                }
                Spacer()
                Button(L10n.t(content.isCopied ? "preview.copied" : "preview.copy"), action: onCopy)
                    .disabled(!hasText)
                Button(L10n.t("preview.done"), action: onDone)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .help(L10n.t("preview.doneHelp"))
                    .disabled(!hasText)
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: PreviewPanel.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .background(GeometryReader { Color.clear.preference(key: SizeKey.self, value: $0.size) })
        .onPreferenceChange(SizeKey.self, perform: onResize)
    }

    /// Während Wad zuhört, gehen beide Knöpfe immer: Sie beenden die Aufnahme zuerst.
    private var hasText: Bool { content.historyIndex != nil || !content.isEmpty || content.isListening }

    private func arrow(_ symbol: String, help: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? .tertiary : .secondary)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Die Uhr eines Meetings oben im Fenster: wie lange es schon läuft. In den letzten zehn Minuten stattdessen
/// in Orange, wie lange es noch läuft, damit man das Ende nicht verpasst.
private struct MeetingClock: View {
    let start: Date
    let end: Date
    @ObservedObject private var l10n = L10n.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = end.timeIntervalSince(context.date)
            let isEnding = remaining <= DictationController.meetingWarnings[0]
            Text(isEnding ? L10n.t("preview.meeting.left", Self.clock(remaining))
                          : L10n.t("preview.meeting.elapsed", Self.clock(context.date.timeIntervalSince(start))))
                .font(.caption.monospacedDigit())
                .foregroundStyle(isEnding ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
    }

    /// „1:02:15“, unter einer Stunde „12:05“.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Bettet den Zettel in die Oberfläche ein. Es ist immer derselbe, damit Text und Cursor beim Blättern bleiben.
private struct PageView: NSViewRepresentable {
    let page: PageTextView

    func makeNSView(context: Context) -> NSScrollView { page.scrollView }
    func updateNSView(_ view: NSScrollView, context: Context) {}
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct SizeKey: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) { value = nextValue() }
}
