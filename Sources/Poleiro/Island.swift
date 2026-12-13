import AppKit
import Combine
import SwiftUI

enum IslandTab: String, CaseIterable, Identifiable {
    case music, agenda, notes, shelf, clipboard, launcher, system
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .music: return "music.note"
        case .shelf: return "tray.full"
        case .notes: return "note.text"
        case .clipboard: return "doc.on.clipboard"
        case .system: return "gauge.with.dots.needle.50percent"
        case .agenda: return "calendar"
        case .launcher: return "square.grid.2x2"
        }
    }
    var title: String {
        switch self {
        case .music: return "Música"
        case .shelf: return "Prateleira"
        case .notes: return "Notas"
        case .clipboard: return "Copiados"
        case .system: return "Sistema"
        case .agenda: return "Agenda"
        case .launcher: return "Atalhos"
        }
    }
}

struct IslandPopup: Equatable {
    enum Kind { case reminder, info }
    var id = UUID()
    var kind: Kind
    var icon: String
    var text: String
}

/// Estado da ilha: aberta ou fechada, aba atual, aviso momentâneo.
@MainActor
final class IslandModel: ObservableObject {
    @Published var expanded = false
    @Published var tab: IslandTab {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab") }
    }
    @Published var popup: IslandPopup?
    @Published var dropTargeted = false
    /// Altura da barra de menus da tela principal (a pílula fechada usa a mesma).
    @Published var barHeight: CGFloat = 24
    /// Largura do notch da câmera (0 em telas sem notch). A pílula fechada se abre para os lados dele.
    @Published var notchWidth: CGFloat = 0
    /// Largura de cada lado da pílula ao redor do notch.
    var notchSide: CGFloat { showsPlaying ? 100 : 72 }
    /// Texto digitado nos campos (o @State do SwiftUI não compila só com as Command Line Tools).
    @Published var reminderInput = ""
    @Published var clipQuery = ""

    let nowPlaying: NowPlaying
    /// Preenchido pelo controlador: fecha a ilha mesmo com o mouse em cima.
    var requestCollapse: (() -> Void)?
    private var bag = Set<AnyCancellable>()

    init(nowPlaying: NowPlaying) {
        self.nowPlaying = nowPlaying
        tab = IslandTab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .music
        nowPlaying.$isPlaying.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
        nowPlaying.$title.removeDuplicates().dropFirst()
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &bag)
    }

    var showsPlaying: Bool { nowPlaying.hasTrack && nowPlaying.isPlaying }

    var size: CGSize {
        if expanded { return CGSize(width: 580, height: 222 + barHeight) }
        if popup != nil { return CGSize(width: 400, height: barHeight + 22) }
        if notchWidth > 0 { return CGSize(width: notchWidth + notchSide * 2, height: barHeight) }
        if showsPlaying { return CGSize(width: 260, height: barHeight) }
        return CGSize(width: 180, height: barHeight)
    }

    func show(_ p: IslandPopup, for seconds: Double) {
        popup = p
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.popup?.id == p.id { self?.popup = nil }
        }
    }
}

final class IslandPanel: NSPanel {
    static let debug = ProcessInfo.processInfo.environment["POLEIRO_DEBUG"] != nil
    static func log(_ line: String) {
        let url = Store.dir.appendingPathComponent("debug.log")
        let data = (line + "\n").data(using: .utf8)!
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }

    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        // Depois de isFloatingPanel (que muda o nível para "flutuante", abaixo da barra de menus).
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        isReleasedWhenClosed = false
        ignoresMouseEvents = true
        acceptsMouseMovedEvents = true
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Todo clique já vale: a ilha fica ativa e o clique segue para o botão,
    /// em vez de o primeiro clique só "acordar" a janela.
    override func sendEvent(_ event: NSEvent) {
        if Self.debug, event.type != .mouseMoved {
            let hit = contentView?.hitTest(contentView!.convert(event.locationInWindow, from: nil))
            Self.log("evento \(event.type.rawValue) screen=\(NSEvent.mouseLocation) key=\(isKeyWindow) hit=\(hit.map { String(describing: type(of: $0)) } ?? "nil")")
        }
        if !isKeyWindow,
           [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            makeKey()
        }
        super.sendEvent(event)
    }
    /// Não deixa o macOS empurrar a ilha para baixo da barra de menus.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Deixa o primeiro clique funcionar mesmo com o app em segundo plano.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Posiciona a ilha no topo da tela principal e abre/fecha conforme o mouse.
@MainActor
final class IslandController {
    static let canvas = CGSize(width: 760, height: 380)

    let model: IslandModel
    let panel = IslandPanel()
    private var timer: Timer?
    private var hoverSince: Date?
    private var outsideSince: Date?
    private var wasDown = false
    private var pressStartedInside = false
    private var mustLeaveBeforeReopen = false
    /// Só para testes: POLEIRO_PREVIEW=music|shelf|notes|clipboard deixa a ilha aberta.
    var pinnedOpen = false

    init<V: View>(model: IslandModel, root: V) {
        self.model = model
        let host = FirstMouseHostingView(rootView: root)
        host.sizingOptions = []
        panel.contentView = host
        placePanel()
        panel.orderFrontRegardless()

        model.requestCollapse = { [weak self] in
            self?.mustLeaveBeforeReopen = true
            self?.collapse()
        }

        let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.placePanel() }
        }
    }

    /// A tela com a barra de menus.
    private var screen: NSScreen? { NSScreen.screens.first }

    private func placePanel() {
        guard let scr = screen else { return }
        let f = scr.frame
        // Altura real da barra de menus; se ela se esconde sozinha, usa a altura padrão.
        let bar = f.maxY - scr.visibleFrame.maxY
        model.barHeight = bar >= 20 && bar <= 50 ? bar : NSStatusBar.system.thickness
        model.notchWidth = Self.notchWidth(of: scr)
        if model.notchWidth > 0, scr.safeAreaInsets.top > 0 {
            model.barHeight = max(model.barHeight, scr.safeAreaInsets.top)
        }
        let c = Self.canvas
        panel.setFrame(NSRect(x: f.midX - c.width / 2, y: f.maxY - c.height,
                              width: c.width, height: c.height), display: true)
    }

    /// Largura do notch: o espaço entre as duas áreas livres no topo da tela (Macs com notch).
    /// POLEIRO_FAKE_NOTCH=<largura> simula um notch para testar em outras telas.
    static func notchWidth(of scr: NSScreen) -> CGFloat {
        if let fake = ProcessInfo.processInfo.environment["POLEIRO_FAKE_NOTCH"], let w = Double(fake) {
            return CGFloat(w)
        }
        guard scr.safeAreaInsets.top > 0,
              let l = scr.auxiliaryTopLeftArea, let r = scr.auxiliaryTopRightArea else { return 0 }
        let w = scr.frame.width - l.width - r.width
        return w > 0 && w < 400 ? w : 0
    }

    private func islandRect() -> NSRect {
        guard let f = screen?.frame else { return .zero }
        let s = model.size
        return NSRect(x: f.midX - s.width / 2, y: f.maxY - s.height, width: s.width, height: s.height)
    }

    private func tick() {
        let mouse = NSEvent.mouseLocation
        let inside = islandRect().insetBy(dx: -4, dy: -4).contains(mouse)
        let down = NSEvent.pressedMouseButtons & 1 != 0
        if down && !wasDown { pressStartedInside = inside }
        wasDown = down

        if panel.ignoresMouseEvents == inside {
            panel.ignoresMouseEvents = !inside
            if IslandPanel.debug { IslandPanel.log("inside=\(inside) mouse=\(mouse) rect=\(islandRect()) expanded=\(model.expanded) frame=\(panel.frame) visible=\(panel.isVisible) key=\(panel.isKeyWindow)") }
        }
        if pinnedOpen { return }

        if !model.expanded {
            outsideSince = nil
            if panel.isKeyWindow && !down { releaseKeyboard() }
            if mustLeaveBeforeReopen {
                if !inside { mustLeaveBeforeReopen = false }
                return
            }
            guard inside else { hoverSince = nil; return }
            if hoverSince == nil { hoverSince = Date() }
            if Date().timeIntervalSince(hoverSince!) > 0.12 {
                expand(draggingIn: down && !pressStartedInside)
            }
        } else {
            hoverSince = nil
            if inside || (down && pressStartedInside) {
                outsideSince = nil
            } else {
                if outsideSince == nil { outsideSince = Date() }
                if Date().timeIntervalSince(outsideSince!) > 0.45 { collapse() }
            }
        }
    }

    private func expand(draggingIn: Bool) {
        if let p = model.popup {
            if p.kind == .reminder { model.tab = .notes }
            model.popup = nil
        }
        if draggingIn,
           NSPasteboard(name: .drag).types?.contains(.fileURL) == true {
            model.tab = .shelf
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            model.expanded = true
        }
    }

    private func collapse() {
        outsideSince = nil
        withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) {
            model.expanded = false
        }
        releaseKeyboard()
    }

    /// Devolve o teclado para o app que estava em uso.
    private func releaseKeyboard() {
        guard panel.isKeyWindow else { return }
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        panel.orderFrontRegardless()
    }
}
