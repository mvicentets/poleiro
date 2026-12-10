import AppKit
import Combine
import SwiftUI

/// A lista do que está tocando: "A seguir" e a playlist/álbum de onde a música veio.
@MainActor
final class PlayQueue: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id: String
        let name: String
        let artist: String
        let image: URL?
        let spotifyURI: String?
        let musicID: Int?
        let isCurrent: Bool
    }

    @Published var open = false {
        didSet { if open && !oldValue { load() } }
    }
    @Published private(set) var contextName = ""
    @Published private(set) var contextKind = ""      // "playlist", "álbum"…
    @Published private(set) var upNext: [Item] = []
    @Published private(set) var context: [Item] = []
    @Published private(set) var loading = false
    @Published private(set) var message: String?
    /// Aviso quando a playlist não pôde ser lida (a fila ainda aparece).
    @Published private(set) var contextNote: String?

    let np: NowPlaying
    let spotify: SpotifyClient
    private var contextURI: String?
    private var bag = Set<AnyCancellable>()

    init(np: NowPlaying, spotify: SpotifyClient) {
        self.np = np
        self.spotify = spotify
        // Recarrega quando a música muda ou quando o Spotify acaba de ser conectado.
        np.$title.removeDuplicates().dropFirst()
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] _ in if self?.open == true { self?.load() } }
            .store(in: &bag)
        spotify.$connected.removeDuplicates().dropFirst()
            .sink { [weak self] on in if on, self?.open == true { self?.load() } }
            .store(in: &bag)
    }

    var needsSpotifySetup: Bool { !demoMode && np.player == .spotify && !spotify.connected }

    private var demoMode = false

    func setDemo(name: String, kind: String, upNext: [Item], context: [Item]) {
        demoMode = true
        contextName = name; contextKind = kind
        self.upNext = upNext; self.context = context
        message = nil; contextNote = nil
    }

    func load() {
        guard !demoMode else { return }
        message = nil
        switch np.player {
        case .music: loadMusic()
        case .spotify:
            guard spotify.connected else { return }
            Task { await loadSpotify() }
        case nil:
            message = "Nada tocando."
        }
    }

    /// Conta sem Premium: a API não aceita comandos de tocar; usa o AppleScript.
    @Published private(set) var apiPlayUnavailable = UserDefaults.standard.bool(forKey: "spotifyNoPremium")

    /// Se tocar ainda vai fazer o Spotify piscar na tela (e por quê).
    var flashHint: String? {
        guard np.player == .spotify, spotify.connected else { return nil }
        if apiPlayUnavailable { return nil }   // nada a fazer: sem Premium
        return spotify.canControlPlayback ? nil : "reconnect"
    }

    func play(_ item: Item) {
        guard !demoMode else { return }
        // Item de "A seguir": avança até ele, sem trocar a playlist/álbum que está tocando.
        if item.spotifyURI != nil, let i = upNext.firstIndex(where: { $0.id == item.id }) {
            skip(times: i + 1)
            return
        }
        if let uri = item.spotifyURI {
            let ctx = context.contains(where: { $0.id == item.id }) ? contextURI : nil
            Self.log("clique: permissão de controle=\(spotify.canControlPlayback) semPremium=\(apiPlayUnavailable) contexto=\(ctx != nil)")
            if spotify.canControlPlayback && !apiPlayUnavailable {
                // Pela API: o Spotify toca sem aparecer na tela.
                let body: [String: Any] = ctx.map { ["context_uri": $0, "offset": ["uri": uri]] } ?? ["uris": [uri]]
                Task {
                    do {
                        try await spotify.send("PUT", "/me/player/play", json: body)
                        Self.log("API: tocou sem abrir o Spotify")
                    } catch let e as SpotifyClient.APIError where e.status == 403 {
                        Self.log("API recusou (403): \(e.errorDescription ?? "")")
                        // Sem Premium (ou player recusou): lembra e cai para o AppleScript.
                        apiPlayUnavailable = true
                        UserDefaults.standard.set(true, forKey: "spotifyNoPremium")
                        playWithScript(uri: uri, context: ctx)
                    } catch {
                        Self.log("API falhou: \(error.localizedDescription)")
                        playWithScript(uri: uri, context: ctx)
                    }
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    load()
                }
                return
            }
            playWithScript(uri: uri, context: ctx)
        } else if let id = item.musicID {
            np.runKeepingFocus("tell application \"Music\" to play (some track of current playlist whose database ID is \(id))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.load() }
    }

    private func skip(times: Int) {
        Self.log("pular \(times) música(s) até o item de \"A seguir\"")
        Task {
            for _ in 0..<times {
                if spotify.canControlPlayback {
                    do { try await spotify.send("POST", "/me/player/next") }
                    catch { np.runKeepingFocus("tell application \"Spotify\" to next track") }
                } else {
                    np.runKeepingFocus("tell application \"Spotify\" to next track")   // "next" não faz o Spotify aparecer
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            try? await Task.sleep(nanoseconds: 900_000_000)
            load()
        }
    }

    /// Registro simples do caminho de cada clique (sem tokens), para diagnóstico.
    static func log(_ line: String) {
        let url = Store.dir.appendingPathComponent("spotify.log")
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        let data = "\(f.string(from: Date())) \(line)\n".data(using: .utf8)!
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }

    /// AppleScript: funciona sem Premium, mas o Spotify pisca na tela por um instante.
    private func playWithScript(uri: String, context: String?) {
        Self.log("tocando por AppleScript (o Spotify pisca)")
        let cmd = context.map { "play track \"\(uri)\" in context \"\($0)\"" } ?? "play track \"\(uri)\""
        np.runKeepingFocus("tell application \"Spotify\" to \(cmd)")
    }

    // MARK: App Música (direto, sem login)

    private func loadMusic() {
        loading = true
        let script = """
        tell application "Music"
            set p to current playlist
            set k to count of tracks of p
            if k = 0 then return (name of p)
            if k > 300 then set k to 300
            set nm to name of tracks 1 thru k of p
            set ar to artist of tracks 1 thru k of p
            set ids to database ID of tracks 1 thru k of p
            set AppleScript's text item delimiters to (ASCII character 31)
            return (name of p) & linefeed & (database ID of current track) & linefeed & (nm as text) & linefeed & (ar as text) & linefeed & (ids as text)
        end tell
        """
        np.run(script) { [weak self] d in
            guard let self else { return }
            self.loading = false
            guard let s = d?.stringValue else { self.message = "Não deu para ler a playlist do app Música."; return }
            let lines = s.components(separatedBy: "\n")
            self.contextName = lines[0]
            self.contextKind = "playlist"
            self.upNext = []
            guard lines.count >= 5 else { self.context = []; return }
            let sep = Character(UnicodeScalar(31))
            let current = Int(lines[1])
            let names = lines[2].split(separator: sep, omittingEmptySubsequences: false).map(String.init)
            let artists = lines[3].split(separator: sep, omittingEmptySubsequences: false).map(String.init)
            let ids = lines[4].split(separator: sep, omittingEmptySubsequences: false).compactMap { Int($0) }
            self.context = ids.indices.map { i in
                Item(id: "m\(ids[i])-\(i)", name: names[safe: i] ?? "", artist: artists[safe: i] ?? "",
                     image: nil, spotifyURI: nil, musicID: ids[i], isCurrent: ids[i] == current)
            }
        }
    }

    // MARK: Spotify (API oficial)

    private func loadSpotify() async {
        loading = true
        defer { loading = false }
        contextNote = nil

        // 1) Fila e o que está tocando. Se isto falhar, não há o que mostrar.
        let q: [String: Any], p: [String: Any]
        do {
            async let queueJSON = spotify.get("/me/player/queue")
            async let playerJSON = spotify.get("/me/player")
            (q, p) = try await (queueJSON, playerJSON)
        } catch let e as SpotifyClient.APIError where e.status == 403 {
            message = Self.explain403(e)
            return
        } catch {
            message = error.localizedDescription
            return
        }

        let currentJSON = q["currently_playing"] as? [String: Any]
        let currentURI = currentJSON?["uri"] as? String
        upNext = (q["queue"] as? [[String: Any]] ?? []).prefix(15).enumerated().compactMap { i, t in
            Self.item(t, id: "q\(i)", current: nil)
        }

        let ctx = p["context"] as? [String: Any]
        let type = ctx?["type"] as? String ?? ""
        let uri = ctx?["uri"] as? String
        contextURI = uri
        let cid = uri?.split(separator: ":").last.map(String.init) ?? ""

        // 2) A playlist/álbum. Pode ser bloqueada sem afetar a fila.
        do {
            switch type {
            case "playlist":
                contextKind = "playlist"
                contextName = "Playlist"
                let meta = try await spotify.get("/playlists/\(cid)?fields=name")
                contextName = meta["name"] as? String ?? "Playlist"
                let tracks = try await spotify.get("/playlists/\(cid)/tracks?limit=100&fields=items(track(name,uri,artists(name),album(images)))")
                context = (tracks["items"] as? [[String: Any]] ?? []).enumerated().compactMap { i, it in
                    (it["track"] as? [String: Any]).flatMap { Self.item($0, id: "c\(i)", current: currentURI) }
                }
            case "album":
                contextKind = "álbum"
                let album = try await spotify.get("/albums/\(cid)")
                contextName = album["name"] as? String ?? "Álbum"
                let images = album["images"] as? [[String: Any]] ?? []
                let tracks = (album["tracks"] as? [String: Any])?["items"] as? [[String: Any]] ?? []
                context = tracks.enumerated().compactMap { i, t in
                    var t = t
                    t["album"] = ["images": images]
                    return Self.item(t, id: "c\(i)", current: currentURI)
                }
            default:
                contextKind = ""
                contextName = "Fila"
                context = []
            }
        } catch let e as SpotifyClient.APIError where e.status == 403 || e.status == 404 {
            context = []
            if contextName.isEmpty || contextName == "Playlist" { contextName = "Fila" }
            contextNote = type == "playlist"
                ? "O Spotify não deixa apps lerem esta playlist (as criadas pelo próprio Spotify, como \"This Is\", \"Daily Mix\" e rádios, são bloqueadas). Playlists suas aparecem normalmente."
                : (e.errorDescription ?? "")
        } catch {
            context = []
            contextNote = error.localizedDescription
        }

        if context.isEmpty && type.isEmpty {
            // Música tocando solta (sem playlist/álbum): mostra pelo menos ela.
            if let cur = currentJSON.flatMap({ Self.item($0, id: "now", current: currentURI) }) {
                context = [cur]
                contextName = "Tocando agora"
                contextKind = ""
            }
            if upNext.isEmpty {
                contextNote = "Esta música está tocando sozinha, fora de uma playlist ou álbum, então o Spotify não tem fila para mostrar. Toque uma playlist ou álbum no Spotify e a lista aparece aqui."
            }
        }
        message = (upNext.isEmpty && context.isEmpty && contextNote == nil)
            ? "Nada tocando no Spotify agora." : nil
    }

    private static func explain403(_ e: SpotifyClient.APIError) -> String {
        let base = e.errorDescription ?? "O Spotify recusou."
        return base + "\n\nNo painel do Spotify, no app que você criou: confira em \"User Management\" se o seu e-mail está lá. Depois desconecte e conecte de novo (menu do Poleiro na barra de menus)."
    }

    private static func item(_ d: [String: Any], id: String, current: String?) -> Item? {
        guard let name = d["name"] as? String else { return nil }
        let uri = d["uri"] as? String
        let artist = (d["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String }.joined(separator: ", ")
            ?? ((d["show"] as? [String: Any])?["name"] as? String ?? "")
        let images = ((d["album"] as? [String: Any])?["images"] as? [[String: Any]])
            ?? (d["images"] as? [[String: Any]]) ?? []
        let small = images.min { ($0["width"] as? Int ?? 9999) < ($1["width"] as? Int ?? 9999) }
        return Item(id: id, name: name, artist: artist,
                    image: (small?["url"] as? String).flatMap(URL.init(string:)),
                    spotifyURI: uri, musicID: nil, isCurrent: uri != nil && uri == current)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - Tela

struct QueueView: View {
    @ObservedObject var queue: PlayQueue
    @ObservedObject var spotify: SpotifyClient

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { queue.open = false } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left")
                        Text("Tocando agora")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Text(queue.needsSpotifySetup ? "Conectar o Spotify" : queue.contextName)
                    .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer()
                Button { queue.np.showInPlayer() } label: {
                    Text("Abrir no \(queue.np.player?.displayName ?? "player")")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if queue.needsSpotifySetup {
                SpotifySetupView(spotify: spotify)
            } else if queue.loading && queue.upNext.isEmpty && queue.context.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let m = queue.message {
                Text(m).font(.system(size: 11)).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if !queue.upNext.isEmpty {
                        header("A seguir")
                        ForEach(queue.upNext) { row($0) }
                    }
                    if queue.flashHint != nil {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle").font(.system(size: 10))
                            Text("Para tocar sem o Spotify piscar na tela, reconecte uma vez.")
                                .font(.system(size: 10))
                            Spacer(minLength: 4)
                            Button("Reconectar") { spotify.connect() }.controlSize(.mini)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8).padding(.bottom, 4)
                    }
                    if let note = queue.contextNote {
                        Text(note).font(.system(size: 10)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8).padding(.top, 6)
                    }
                    if !queue.context.isEmpty {
                        header(queue.contextKind.isEmpty ? "Músicas" : "Na \(queue.contextKind == "álbum" ? "álbum" : "playlist") · \(queue.context.count)")
                            .padding(.top, queue.upNext.isEmpty ? 0 : 6)
                        ForEach(queue.context) { row($0) }
                    }
                }
            }
            .onAppear { scrollToCurrent(proxy) }
            .onChange(of: queue.context) { _, _ in scrollToCurrent(proxy) }
        }
    }

    private func scrollToCurrent(_ proxy: ScrollViewProxy) {
        if let cur = queue.context.first(where: \.isCurrent) {
            DispatchQueue.main.async { proxy.scrollTo(cur.id, anchor: .center) }
        }
    }

    private func header(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
            .padding(.leading, 8)
    }

    private func row(_ item: PlayQueue.Item) -> some View {
        Button { queue.play(item) } label: {
            HStack(spacing: 8) {
                Group {
                    if let url = item.image {
                        AsyncImage(url: url) { img in img.resizable() } placeholder: { Color.white.opacity(0.08) }
                    } else {
                        Image(systemName: "music.note").font(.system(size: 10)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.white.opacity(0.06))
                    }
                }
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.system(size: 12, weight: item.isCurrent ? .semibold : .regular))
                        .foregroundStyle(item.isCurrent ? Color.green : Color.primary)
                        .lineLimit(1)
                    Text(item.artist).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if item.isCurrent {
                    Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).foregroundStyle(.green)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.white.opacity(item.isCurrent ? 0.1 : 0.04)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .id(item.id)
        .help("Tocar \(item.name)")
    }
}

/// Passo a passo para conectar a conta do Spotify (só uma vez).
struct SpotifySetupView: View {
    @ObservedObject var spotify: SpotifyClient

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("O Spotify só mostra a fila e a playlist para apps conectados à sua conta. Faça isto uma vez:")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            step("1", "Crie um app grátis no painel do Spotify") {
                Button("Abrir painel") { NSWorkspace.shared.open(URL(string: "https://developer.spotify.com/dashboard")!) }
            }
            step("2", "Redirect URI: \(SpotifyClient.redirect) · marque \"Web API\"") {
                Button("Copiar") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(SpotifyClient.redirect, forType: .string)
                }
            }
            HStack(spacing: 6) {
                Text("3").font(.system(size: 10, weight: .bold)).frame(width: 16, height: 16)
                    .background(Circle().fill(Color.white.opacity(0.12)))
                TextField("Cole aqui o Client ID do app", text: $spotify.clientID)
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                    .onSubmit { spotify.connect() }
                Button(spotify.waitingForBrowser ? "Esperando…" : "Conectar") { spotify.connect() }
                    .controlSize(.small)
            }
            if let e = spotify.authError {
                Text(e).font(.system(size: 10)).foregroundStyle(.red.opacity(0.9)).lineLimit(2)
            }
        }
        .controlSize(.small)
    }

    private func step<B: View>(_ n: String, _ text: String, @ViewBuilder button: () -> B) -> some View {
        HStack(spacing: 6) {
            Text(n).font(.system(size: 10, weight: .bold)).frame(width: 16, height: 16)
                .background(Circle().fill(Color.white.opacity(0.12)))
            Text(text).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            button()
        }
    }
}
