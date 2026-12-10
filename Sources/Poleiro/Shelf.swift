import AppKit
import SwiftUI

struct ShelfItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var path: String
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
}

/// A prateleira só lembra onde os arquivos estão; não copia nada.
@MainActor
final class Shelf: ObservableObject {
    @Published private(set) var items: [ShelfItem]

    init() {
        items = (Store.load([ShelfItem].self, "shelf.json") ?? [])
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ urls: [URL]) {
        for url in urls where url.isFileURL {
            let path = url.standardizedFileURL.path
            if !items.contains(where: { $0.path == path }) {
                items.append(ShelfItem(path: path))
            }
        }
        save()
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    private func save() { Store.save(items, "shelf.json") }
}

/// Área que inicia o arrastar de um arquivo para fora da ilha (Finder, Mail, navegador…).
final class FileDragView: NSView, NSDraggingSource {
    var url: URL?
    var moveMode = false
    var onMoved: (() -> Void)?
    private var downEvent: NSEvent?
    private var dragging = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        downEvent = event
        dragging = false
        if event.clickCount == 2, let url { NSWorkspace.shared.open(url) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let down = downEvent, let url else { return }
        let dx = event.locationInWindow.x - down.locationInWindow.x
        let dy = event.locationInWindow.y - down.locationInWindow.y
        guard hypot(dx, dy) > 3 else { return }
        dragging = true
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 56, height: 56)
        let p = convert(down.locationInWindow, from: nil)
        item.setDraggingFrame(NSRect(x: p.x - 28, y: p.y - 28, width: 56, height: 56), contents: icon)
        beginDraggingSession(with: [item], event: down, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Soltar na própria ilha não faz nada.
        guard context == .outsideApplication else { return [] }
        return moveMode ? [.move, .copy, .generic] : [.copy]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        if operation == .move { onMoved?() }
    }
}

struct FileDragSource: NSViewRepresentable {
    let url: URL
    let moveMode: Bool
    let onMoved: () -> Void

    func makeNSView(context: Context) -> FileDragView { FileDragView() }
    func updateNSView(_ v: FileDragView, context: Context) {
        v.url = url
        v.moveMode = moveMode
        v.onMoved = onMoved
    }
}
