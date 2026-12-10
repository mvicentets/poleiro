import AppKit
import Combine

/// Música tocando no Spotify ou no app Música.
/// Escuta as notificações que esses apps já publicam e usa AppleScript para os controles.
@MainActor
final class NowPlaying: ObservableObject {
    enum Player: String {
        case spotify, music
        var appName: String { self == .spotify ? "Spotify" : "Music" }
        var displayName: String { self == .spotify ? "Spotify" : "Música" }
        var bundleID: String { self == .spotify ? "com.spotify.client" : "com.apple.Music" }
        var isRunning: Bool {
            !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        }
    }

    @Published private(set) var player: Player?
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var album = ""
    @Published private(set) var isPlaying = false
    @Published private(set) var artwork: NSImage? {
        didSet { artworkTint = artwork.map(Self.tiny) }
    }
    /// Versão minúscula da capa, para tingir o fundo sem desfoque caro.
    @Published private(set) var artworkTint: NSImage?
    @Published private(set) var duration: Double = 0
    @Published private(set) var position: Double = 0

    var hasTrack: Bool { player != nil && !title.isEmpty }
    /// Modo demonstração: ignora o player de verdade.
    var demoMode = Demo.on

    func setDemo(player: Player, title: String, artist: String, album: String,
                 artwork: NSImage, duration: Double, position: Double) {
        self.player = player; self.title = title; self.artist = artist; self.album = album
        self.artwork = artwork; self.duration = duration; self.position = position
        isPlaying = true
        artworkKey = "demo"
    }

    private var artworkKey = ""
    private var ticks = 0
    private var ticker: Timer?
    private let scriptQueue = DispatchQueue(label: "poleiro.applescript")

    init() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(forName: .init("com.spotify.client.PlaybackStateChanged"), object: nil, queue: .main) { [weak self] n in
            let info = n.userInfo
            MainActor.assumeIsolated { self?.handle(info, from: .spotify) }
        }
        dnc.addObserver(forName: .init("com.apple.Music.playerInfo"), object: nil, queue: .main) { [weak self] n in
            let info = n.userInfo
            MainActor.assumeIsolated { self?.handle(info, from: .music) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
        ) { [weak self] n in
            let id = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                if let self, let id, id == self.player?.bundleID { self.clear() }
            }
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        refresh()
    }

    // MARK: Controles

    func playPause() {
        send("playpause")
        if hasTrack { isPlaying.toggle() }
    }
    func next() { send("next track") }
    func previous() { send("previous track") }
    func seek(to seconds: Double) {
        position = seconds
        send("set player position to \(String(format: "%.1f", seconds))")
    }

    /// Traz o player para a frente, no que está tocando.
    /// No app Música, mostra a faixa dentro da playlist/álbum de onde ela veio.
    func showInPlayer() {
        guard let p = player, p.isRunning else { openPlayer(); return }
        if p == .music {
            run("tell application \"Music\" to reveal current track") { _ in }
        }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: p.bundleID).first {
            app.unhide()
            app.activate()
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: p.bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())   // reabre a janela se estiver fechada
        }
    }

    func openPlayer() {
        let id = (player ?? (Player.spotify.isRunning ? .spotify : .music)).bundleID
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func send(_ command: String) {
        guard let p = player ?? [Player.spotify, .music].first(where: { $0.isRunning }), p.isRunning else { return }
        runKeepingFocus("tell application \"\(p.appName)\" to \(command)")
    }

    // MARK: Estado

    private func handle(_ info: [AnyHashable: Any]?, from p: Player) {
        guard let info, !demoMode else { return }
        let state = info["Player State"] as? String ?? ""
        if state == "Stopped" {
            if player == p { clear() }
            return
        }
        // Se outro player está tocando, ignora pausas deste.
        if let current = player, current != p, isPlaying, state != "Playing" { return }

        player = p
        if let name = info["Name"] as? String { title = name }
        artist = info["Artist"] as? String ?? ""
        album = info["Album"] as? String ?? ""
        isPlaying = state == "Playing"
        let durationKey = p == .spotify ? "Duration" : "Total Time"
        if let ms = (info[durationKey] as? NSNumber)?.doubleValue { duration = ms / 1000 }
        if let pos = (info["Playback Position"] as? NSNumber)?.doubleValue {
            position = pos
        } else {
            syncPosition()
        }
        loadArtworkIfNeeded()
    }

    private func clear() {
        player = nil
        title = ""; artist = ""; album = ""
        isPlaying = false
        artwork = nil; artworkKey = ""
        duration = 0; position = 0
    }

    private func tick() {
        if demoMode { return }
        if isPlaying {
            position += 1
            if duration > 0 { position = min(position, duration) }
        }
        ticks += 1
        if ticks % 15 == 0 { refresh() }
    }

    /// Pergunta diretamente aos apps abertos (nunca abre um app que está fechado).
    func refresh() {
        guard !demoMode else { return }
        for p in [Player.spotify, .music] where p.isRunning {
            let script = """
            tell application "\(p.appName)"
                if player state is stopped then return ""
                set t to current track
                return (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & ((duration of t) as string) & linefeed & ((player position) as string) & linefeed & ((player state) as string)
            end tell
            """
            run(script) { [weak self] d in
                guard let self, let s = d?.stringValue else { return }
                let parts = s.components(separatedBy: "\n")
                guard parts.count >= 6, !parts[0].isEmpty else {
                    if self.player == p, s.isEmpty { self.clear() }
                    return
                }
                let playing = parts[5] == "playing"
                if let current = self.player, current != p, self.isPlaying, !playing { return }
                self.player = p
                self.title = parts[0]
                self.artist = parts[1]
                self.album = parts[2]
                var dur = Self.number(parts[3])
                if p == .spotify { dur /= 1000 }
                self.duration = dur
                self.position = Self.number(parts[4])
                self.isPlaying = playing
                self.loadArtworkIfNeeded()
            }
        }
    }

    private func syncPosition() {
        guard let p = player, p.isRunning else { return }
        run("tell application \"\(p.appName)\" to (player position) as string") { [weak self] d in
            if let s = d?.stringValue { self?.position = Self.number(s) }
        }
    }

    private func loadArtworkIfNeeded() {
        guard let p = player else { return }
        let key = "\(p.rawValue)|\(title)|\(album)"
        guard key != artworkKey else { return }
        artworkKey = key
        artwork = nil
        switch p {
        case .spotify:
            run("tell application \"Spotify\" to artwork url of current track") { [weak self] d in
                guard let s = d?.stringValue, let url = URL(string: s) else { return }
                URLSession.shared.dataTask(with: url) { data, _, _ in
                    guard let data, let img = NSImage(data: data) else { return }
                    Task { @MainActor in
                        if self?.artworkKey == key { self?.artwork = img }
                    }
                }.resume()
            }
        case .music:
            run("tell application \"Music\" to get raw data of artwork 1 of current track") { [weak self] d in
                guard let data = d?.data, let img = NSImage(data: data), self?.artworkKey == key else { return }
                self?.artwork = img
            }
        }
    }

    /// Manda um comando ao player sem deixar ele roubar a frente da tela:
    /// o Spotify se ativa sozinho com "play track"; aqui o foco volta para o app que você usava.
    func runKeepingFocus(_ source: String) {
        let previous = NSWorkspace.shared.frontmostApplication
        run(source) { _ in
            guard let previous, let playerID = self.player?.bundleID ?? previous.bundleIdentifier,
                  previous.bundleIdentifier != playerID else { return }
            for delay in [0.05, 0.3, 0.8] {        // o Spotify às vezes se ativa com atraso
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == playerID {
                        previous.activate()
                    }
                }
            }
        }
    }

    func run(_ source: String, completion: @escaping @MainActor (NSAppleEventDescriptor?) -> Void) {
        if demoMode { return }   // modo demonstração: nunca consulta o player de verdade
        scriptQueue.async {
            var error: NSDictionary?
            let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
            let value = error == nil ? result : nil
            Task { @MainActor in completion(value) }
        }
    }

    private static func tiny(_ img: NSImage) -> NSImage {
        let size = NSSize(width: 12, height: 12)
        let out = NSImage(size: size)
        out.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        img.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        out.unlockFocus()
        return out
    }

    private static func number(_ s: String) -> Double {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) ?? 0
    }
}
