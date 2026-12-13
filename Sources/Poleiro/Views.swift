import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let spring = Animation.spring(response: 0.38, dampingFraction: 0.82)

private let card = Color.white.opacity(0.07)

// MARK: - Raiz

struct IslandRoot: View {
    @ObservedObject var model: IslandModel
    let nowPlaying: NowPlaying
    let shelf: Shelf
    let notes: NotesStore
    let reminders: Reminders
    let clipboard: ClipboardHistory
    let system: SystemMonitor
    let launcher: Launcher
    let agenda: Agenda
    let queue: PlayQueue

    var body: some View {
        let size = model.size
        let r: CGFloat = model.expanded ? 24 : (model.popup != nil ? 18 : model.barHeight * 0.42)
        let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: r,
                                           bottomTrailingRadius: r, topTrailingRadius: 0,
                                           style: .continuous)
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                if model.expanded {
                    // Só existe aberta: invisível ele ainda faria o macOS recalcular o desfoque.
                    GlassBackground(radius: r).transition(.opacity)
                }
                if model.expanded, model.tab == .music {
                    ArtworkTint(np: nowPlaying, size: size)
                }
                shape.fill(Color.black.opacity(model.expanded ? 0.38 : 1))
                content
            }
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(model.expanded ? 0.12 : 0), lineWidth: 0.5))
            .overlay(shape.stroke(Color.accentColor.opacity(model.dropTargeted ? 0.9 : 0), lineWidth: 2))
            .shadow(color: .black.opacity(model.expanded ? 0.35 : 0.0), radius: 16, y: 6)
            .onDrop(of: [.fileURL], isTargeted: $model.dropTargeted, perform: drop)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(spring, value: model.expanded)
        .animation(spring, value: model.popup)
        .animation(spring, value: model.showsPlaying)
        .onChange(of: model.dropTargeted) { _, on in if on && model.tab != .launcher { model.tab = .shelf } }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.primary)
    }

    @ViewBuilder private var content: some View {
        if model.expanded {
            ExpandedView(model: model, nowPlaying: nowPlaying, shelf: shelf,
                         notes: notes, reminders: reminders, clipboard: clipboard, system: system,
                         launcher: launcher, agenda: agenda, queue: queue)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
        } else if let p = model.popup {
            PopupView(popup: p).transition(.opacity)
        } else {
            Group {
                if model.notchWidth > 0 {
                    NotchCollapsedView(nowPlaying: nowPlaying, playing: model.showsPlaying,
                                       height: model.barHeight, notch: model.notchWidth, side: model.notchSide)
                } else {
                    CollapsedView(nowPlaying: nowPlaying, playing: model.showsPlaying, height: model.barHeight)
                }
            }
            .transition(.opacity)
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        // Na aba Atalhos, apps soltos viram atalhos; o resto vai para a prateleira.
        let toLauncher = model.tab == .launcher
        if !toLauncher { model.tab = .shelf }
        for p in providers {
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if toLauncher && url.pathExtension == "app" { launcher.add([url]) } else { shelf.add([url]) }
                }
            }
        }
        return true
    }
}

/// Vidro fosco do macOS (o mesmo da Central de Controle), arredondado só embaixo.
struct GlassBackground: NSViewRepresentable {
    var radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {
        v.maskImage = Self.mask(radius)
    }

    private static func mask(_ r: CGFloat) -> NSImage {
        let side = r * 2 + 1
        let img = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            NSRect(x: 0, y: r, width: side, height: side - r).fill()   // topo reto
            return true
        }
        img.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        img.resizingMode = .stretch
        return img
    }
}

/// A capa borrada que tinge o fundo da aba de música.
struct ArtworkTint: View {
    @ObservedObject var np: NowPlaying
    let size: CGSize
    var body: some View {
        if let tint = np.artworkTint {
            // Uma capa de 12×12 px esticada já parece borrada, sem custo de desfoque.
            Image(nsImage: tint).resizable().interpolation(.high)
                .frame(width: size.width, height: size.height)
                .opacity(0.45)
                .clipped()
        }
    }
}

// MARK: - Fechada

struct CollapsedView: View {
    @ObservedObject var nowPlaying: NowPlaying
    let playing: Bool
    let height: CGFloat

    var body: some View {
        // Mesmo recuo em cima, embaixo e dos lados: a capa fica concêntrica com a curva da pílula.
        let inset = max(4, round(height * 0.17))
        let art = height - inset * 2
        HStack(alignment: .center, spacing: 0) {
            Group {
                if playing {
                    ArtworkView(image: nowPlaying.artwork, size: art, radius: max(3, art * 0.22))
                }
            }
            .frame(width: art, height: art)
            Spacer(minLength: 0)
            Clock(font: .system(size: 13, weight: .semibold))
            Spacer(minLength: 0)
            Group {
                if playing { EqualizerBars(height: art * 0.7) }
            }
            .frame(width: art, height: art)
        }
        .padding(.horizontal, inset + 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Pílula fechada em Macs com notch: nada no meio (fica atrás da câmera), conteúdo nos dois lados.
struct NotchCollapsedView: View {
    @ObservedObject var nowPlaying: NowPlaying
    let playing: Bool
    let height: CGFloat
    let notch: CGFloat
    let side: CGFloat

    var body: some View {
        let inset = max(4, round(height * 0.17))
        let art = height - inset * 2
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                if playing {
                    ArtworkView(image: nowPlaying.artwork, size: art, radius: max(3, art * 0.22))
                }
                Clock(font: .system(size: 12, weight: .semibold))
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.leading, inset + 4)
            .frame(width: side)
            Color.clear.frame(width: notch)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                if playing {
                    EqualizerBars(height: art * 0.7).frame(width: art, height: art)
                } else {
                    TimelineView(.everyMinute) { ctx in
                        Text(ctx.date, format: .dateTime.weekday(.abbreviated).day())
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1).fixedSize()
                    }
                }
            }
            .padding(.trailing, inset + 6)
            .frame(width: side)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct Clock: View {
    var font: Font
    var body: some View {
        TimelineView(.everyMinute) { ctx in
            Text(ctx.date, format: .dateTime.hour().minute()).font(font).monospacedDigit()
        }
    }
}

/// Barrinhas de "tocando". Animadas pelo Core Animation, que roda fora do app:
/// o Poleiro não redesenha nada a cada quadro.
struct EqualizerBars: NSViewRepresentable {
    var height: CGFloat = 12

    func makeNSView(context: Context) -> EqualizerNSView { EqualizerNSView() }
    func updateNSView(_ v: EqualizerNSView, context: Context) { v.barHeight = height }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: EqualizerNSView, context: Context) -> CGSize? {
        CGSize(width: 4 * 2.5 + 3 * 2, height: height)
    }
}

/// Atualiza as 4 barrinhas 10× por segundo, sem animação contínua:
/// o macOS só redesenha esse cantinho 10 vezes por segundo, em vez de 100+.
final class EqualizerNSView: NSView {
    var barHeight: CGFloat = 12 { didSet { if barHeight != oldValue { build() } } }
    private var bars: [CALayer] = []
    private var timer: Timer?
    private var t: Double = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let tm = Timer(timeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    override func layout() {
        super.layout()
        build()
    }

    private func build() {
        bars.forEach { $0.removeFromSuperlayer() }
        bars = []
        guard let root = layer else { return }
        let w: CGFloat = 2.5, gap: CGFloat = 2
        let x0 = (bounds.width - (4 * w + 3 * gap)) / 2
        let y0 = (bounds.height - barHeight) / 2
        for i in 0..<4 {
            let bar = CALayer()
            bar.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.9).cgColor
            bar.cornerRadius = w / 2
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)          // cresce a partir da base
            bar.position = CGPoint(x: x0 + CGFloat(i) * (w + gap) + w / 2, y: y0)
            root.addSublayer(bar)
            bars.append(bar)
        }
        step()
    }

    private func step() {
        t += 1.0 / 12.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)                 // sem transição: nada de animar a 100 Hz
        for (i, bar) in bars.enumerated() {
            let k = 0.25 + 0.75 * abs(sin(t * (2.3 + Double(i) * 0.8) + Double(i) * 1.3))
            bar.bounds = CGRect(x: 0, y: 0, width: 2.5, height: barHeight * CGFloat(k))
        }
        CATransaction.commit()
    }

    deinit { timer?.invalidate() }
}

struct PopupView: View {
    let popup: IslandPopup
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: popup.icon)
                .foregroundStyle(popup.kind == .reminder ? .yellow : .green)
                .font(.system(size: 15, weight: .semibold))
            Text(popup.text).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ArtworkView: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [.purple.opacity(0.7), .blue.opacity(0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).opacity(0.8)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - Aberta

struct ExpandedView: View {
    @ObservedObject var model: IslandModel
    let nowPlaying: NowPlaying
    let shelf: Shelf
    let notes: NotesStore
    let reminders: Reminders
    let clipboard: ClipboardHistory
    let system: SystemMonitor
    let launcher: Launcher
    let agenda: Agenda
    let queue: PlayQueue

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                TabSwitcher(selection: $model.tab)
                Spacer()
                TimelineView(.everyMinute) { ctx in
                    Text(ctx.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                         + "  " + ctx.date.formatted(.dateTime.hour().minute()))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(height: 26)

            Group {
                switch model.tab {
                case .music: MusicTab(np: nowPlaying, queue: queue)
                case .shelf: ShelfTab(shelf: shelf)
                case .notes: NotesTab(notes: notes, reminders: reminders, model: model)
                case .clipboard: ClipboardTab(clipboard: clipboard, model: model)
                case .system: SystemTab(monitor: system)
                case .launcher: LauncherTab(launcher: launcher)
                case .agenda: AgendaTab(agenda: agenda)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 20)
        // A faixa da barra de menus não recebe cliques (o macOS fica com eles): nada clicável ali.
        .padding(.top, model.barHeight + 6)
        .padding(.bottom, 20)
    }
}

/// Controle segmentado com ícones, como os do macOS.
struct TabSwitcher: View {
    @Binding var selection: IslandTab

    var body: some View {
        HStack(spacing: 2) {
            ForEach(IslandTab.allCases) { tab in
                let on = selection == tab
                Button { selection = tab } label: {
                    Image(systemName: tab.icon)
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 34, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.white.opacity(on ? 0.2 : 0))
                        )
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(tab.title)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.07)))
    }
}

// MARK: Música

struct MusicTab: View {
    @ObservedObject var np: NowPlaying
    @ObservedObject var queue: PlayQueue
    private let art: CGFloat = 132

    var body: some View {
        if queue.open && np.hasTrack {
            QueueView(queue: queue, spotify: queue.spotify)
        } else {
            player
        }
    }

    @ViewBuilder private var player: some View {
        if np.hasTrack {
            HStack(alignment: .center, spacing: 18) {
                Button { queue.open = true } label: {
                    ArtworkView(image: np.artwork, size: art, radius: 10)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                }
                .buttonStyle(PressableStyle())
                .help("Ver a playlist e o que vem a seguir")

                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        Button { queue.open = true } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(np.title)
                                    .font(.system(size: 15, weight: .semibold))
                                    .lineLimit(1)
                                Text(np.artist)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .help("Ver a playlist e o que vem a seguir")
                        Spacer(minLength: 8)
                        Button { queue.open = true } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "list.bullet").font(.system(size: 10, weight: .semibold))
                                PlayerBadge(player: np.player)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(PressableStyle())
                        .help("Ver a playlist e o que vem a seguir")
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 8) {
                        Text(Self.time(np.position))
                            .frame(width: 36, alignment: .leading)
                        ProgressBar(position: np.position, duration: np.duration) { np.seek(to: $0) }
                        Text("-" + Self.time(max(np.duration - np.position, 0)))
                            .frame(width: 36, alignment: .trailing)
                    }
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                    HStack(spacing: 26) {
                        MediaButton(icon: "backward.fill", size: 17) { np.previous() }
                        MediaButton(icon: np.isPlaying ? "pause.fill" : "play.fill", size: 24) { np.playPause() }
                        MediaButton(icon: "forward.fill", size: 17) { np.next() }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                }
                .frame(height: art)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "music.note").font(.system(size: 26)).foregroundStyle(.secondary)
                Text("Nada tocando").font(.system(size: 14, weight: .semibold))
                Text("Toque algo no Spotify ou no app Música.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Button("Abrir player") { np.openPlayer() }
                    .controlSize(.small)
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func time(_ s: Double) -> String {
        guard s.isFinite, s > 0 else { return "0:00" }
        let t = Int(s)
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Ícone do app que está tocando.
/// Botão sem fundo que só escurece um pouco ao clicar.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct PlayerBadge: View {
    let player: NowPlaying.Player?
    var body: some View {
        if let player,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .frame(width: 16, height: 16)
        }
    }
}

/// Botão de mídia com círculo ao passar o mouse.
struct MediaButton: View {
    let icon: String
    let size: CGFloat
    let action: () -> Void
    @StateObject private var hover = HoverState()

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size))
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.white.opacity(hover.on ? 0.12 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hover.on = $0 }
    }
}

/// Substitui @State (que não compila só com as Command Line Tools).
final class HoverState: ObservableObject {
    @Published var on = false
}

struct ProgressBar: View {
    var position: Double
    var duration: Double
    var onSeek: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let frac = duration > 0 ? min(max(position / duration, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2)).frame(height: 4)
                Capsule().fill(Color.white.opacity(0.85)).frame(width: max(4, g.size.width * frac), height: 4)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                guard duration > 0, g.size.width > 0 else { return }
                onSeek(min(max(v.location.x / g.size.width, 0), 1) * duration)
            })
        }
        .frame(height: 12)
    }
}

// MARK: Prateleira

struct ShelfTab: View {
    @ObservedObject var shelf: Shelf
    @AppStorage("shelfMoveMode") private var moveMode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("", selection: $moveMode) {
                    Text("Arrastar copia").tag(false)
                    Text("Arrastar move").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .frame(width: 230)
                Spacer()
                if !shelf.items.isEmpty {
                    Button("Limpar") { shelf.clear() }
                        .buttonStyle(.plain).font(.system(size: 12)).opacity(0.6)
                }
            }
            if shelf.items.isEmpty {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                    .foregroundStyle(.white.opacity(0.25))
                    .overlay(
                        VStack(spacing: 6) {
                            Image(systemName: "tray.and.arrow.down").font(.system(size: 28)).opacity(0.6)
                            Text("Arraste arquivos até aqui").font(.system(size: 14, weight: .semibold))
                            Text("Eles ficam onde estão — a prateleira só lembra deles.")
                                .font(.system(size: 12)).opacity(0.5)
                        }
                    )
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.items) { item in
                            ShelfCard(item: item, moveMode: moveMode) { shelf.remove(item) }
                        }
                    }
                }
            }
        }
    }
}

struct ShelfCard: View {
    let item: ShelfItem
    let moveMode: Bool
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.path))
                    .resizable().frame(width: 48, height: 48)
                Text(item.name)
                    .font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: 84)
            }
            .padding(8)
            .frame(width: 100, height: 112)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(card))
            .overlay(FileDragSource(url: item.url, moveMode: moveMode, onMoved: onRemove))
            .help("\(item.path)\nArraste para uma pasta ou app · clique duas vezes para abrir")

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 14)).opacity(0.55)
            }
            .buttonStyle(.plain)
            .padding(5)
        }
    }
}

// MARK: Notas e lembretes

struct NotesTab: View {
    @ObservedObject var notes: NotesStore
    @ObservedObject var reminders: Reminders
    @ObservedObject var model: IslandModel

    private var input: String { model.reminderInput }
    private var parsed: ReminderParser.Result? { ReminderParser.parse(input) }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Notas", systemImage: "note.text").font(.system(size: 11, weight: .semibold)).opacity(0.5)
                TextEditor(text: $notes.text)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(card))
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("Lembretes", systemImage: "bell").font(.system(size: 11, weight: .semibold)).opacity(0.5)
                TextField("ex.: ligar mãe 18h", text: $model.reminderInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(card))
                    .onSubmit(add)
                Text(preview)
                    .font(.system(size: 11))
                    .foregroundStyle(parsed == nil ? Color.white.opacity(0.35) : Color.green.opacity(0.9))
                    .lineLimit(1)
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(reminders.upcoming) { r in
                            HStack {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(r.title).font(.system(size: 12)).lineLimit(1)
                                    Text(ReminderParser.describe(r.date)).font(.system(size: 10)).opacity(0.5)
                                }
                                Spacer()
                                Button { reminders.remove(r) } label: {
                                    Image(systemName: "xmark").font(.system(size: 10)).opacity(0.5)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(card))
                        }
                    }
                }
            }
            .frame(width: 250)
        }
    }

    private var preview: String {
        if input.trimmingCharacters(in: .whitespaces).isEmpty { return "Escreva o quê e quando, depois Enter" }
        guard let p = parsed else { return "Ainda não entendi quando…" }
        return "→ \(p.title) · \(ReminderParser.describe(p.date))"
    }

    private func add() {
        guard let p = parsed else { return }
        reminders.add(title: p.title, date: p.date)
        model.reminderInput = ""
    }
}

// MARK: Copiados

struct ClipboardTab: View {
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var model: IslandModel
    private var query: String { model.clipQuery }

    private var filtered: [ClipItem] {
        let all = clipboard.sorted
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? all : all.filter { $0.text.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").opacity(0.5)
                    TextField("Buscar no que você copiou", text: $model.clipQuery).textFieldStyle(.plain)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(card))
                Button("Limpar") { clipboard.clearUnpinned() }
                    .buttonStyle(.plain).font(.system(size: 12)).opacity(0.6)
            }
            if filtered.isEmpty {
                Text(query.isEmpty ? "Nada copiado ainda. Copie um texto com ⌘C." : "Nada encontrado.")
                    .font(.system(size: 12)).opacity(0.45)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filtered) { item in row(item) }
                    }
                }
            }
        }
    }

    private func row(_ item: ClipItem) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(item.text.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 12)).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.date, style: .relative).font(.system(size: 10)).opacity(0.35).lineLimit(1)
                .frame(width: 70, alignment: .trailing)
            Button { clipboard.togglePin(item) } label: {
                Image(systemName: item.pinned ? "pin.fill" : "pin").font(.system(size: 11))
                    .foregroundStyle(item.pinned ? Color.yellow : Color.white.opacity(0.4))
            }
            .buttonStyle(.plain).help(item.pinned ? "Desafixar" : "Fixar")
            Button { clipboard.delete(item) } label: {
                Image(systemName: "xmark").font(.system(size: 10)).opacity(0.4)
            }
            .buttonStyle(.plain).help("Apagar")
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(card))
        .contentShape(Rectangle())
        .onTapGesture {
            clipboard.copy(item)
            model.requestCollapse?()
            model.show(IslandPopup(kind: .info, icon: "checkmark.circle.fill",
                                   text: "Copiado — é só colar com ⌘V"), for: 1.6)
        }
        .help("Clique para copiar de novo")
    }
}
