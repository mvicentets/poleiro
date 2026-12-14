import EventKit
import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var controller: IslandController?
    private var statusItem: NSStatusItem?
    private var shelf: Shelf?
    private var spotify: SpotifyClient?
    private var demoBackdrop: NSWindow?
    private let loginItem = NSMenuItem(title: "Abrir ao iniciar o Mac", action: #selector(toggleLogin), keyEquivalent: "")

    /// Recebe poleiro://spotify-callback quando o login do Spotify termina no navegador.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: s), url.host == "spotify-callback" else { return }
        spotify?.handleCallback(url)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // POLEIRO_CHECK_PERMS=1: só imprime o estado das permissões (sem pedir nada) e sai.
        if ProcessInfo.processInfo.environment["POLEIRO_CHECK_PERMS"] != nil {
            for id in ["com.spotify.client", "com.apple.Music"] {
                let target = NSAppleEventDescriptor(bundleIdentifier: id)
                let st = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, false)
                print(id, st == noErr ? "permitido" : st == -1744 ? "ainda não perguntado" : st == -1743 ? "negado" : "código \(st)")
            }
            print("calendário", EKEventStore.authorizationStatus(for: .event).rawValue == 3 ? "permitido" : "não")
            print("lembretes", EKEventStore.authorizationStatus(for: .reminder).rawValue == 3 ? "permitido" : "não")
            exit(0)
        }
        // Só uma cópia por vez.
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).count > 1 {
            NSApp.terminate(nil)
            return
        }

        if Demo.on { Demo.seed() }
        let nowPlaying = NowPlaying()
        let model = IslandModel(nowPlaying: nowPlaying)
        let shelf = Shelf()
        let notes = NotesStore()
        let reminders = Reminders()
        let clipboard = ClipboardHistory()
        let system = SystemMonitor()
        let launcher = Launcher()
        let agenda = Agenda()
        let spotify = SpotifyClient()
        let queue = PlayQueue(np: nowPlaying, spotify: spotify)
        self.spotify = spotify
        self.shelf = shelf

        reminders.onFire = { [weak model] r, late in
            NSSound(named: "Glass")?.play()
            model?.show(IslandPopup(kind: .reminder, icon: "bell.fill",
                                    text: late ? "Você perdeu: \(r.title)" : r.title),
                        for: 60)
        }

        let root = IslandRoot(model: model, nowPlaying: nowPlaying, shelf: shelf,
                              notes: notes, reminders: reminders, clipboard: clipboard, system: system,
                              launcher: launcher, agenda: agenda, queue: queue)
        controller = IslandController(model: model, root: root)
        reminders.start()
        if let t = ProcessInfo.processInfo.environment["POLEIRO_PREVIEW"], let tab = IslandTab(rawValue: t) {
            model.tab = tab
            model.expanded = true
            controller?.pinnedOpen = true
        }
        if Demo.on {
            nowPlaying.applyDemo()
            queue.applyDemo()
            agenda.applyDemo()
            system.applyDemo()
            demoBackdrop = Demo.backdrop()
            switch Demo.detail {
            case "queue": queue.open = true
            case "cpu": system.detail = .cpu
            case "memory": system.detail = .memory
            case "popup":
                model.show(IslandPopup(kind: .reminder, icon: "bell.fill", text: "Ligar para a mãe"), for: 600)
            default: break
            }
        }
        if !Demo.on { LoginItem.setUpOnLaunch() }
        setUpStatusItem()
    }

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Poleiro")
        let menu = NSMenu()
        let header = NSMenuItem(title: "Poleiro — passe o mouse no topo da tela", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        loginItem.target = self
        loginItem.state = LoginItem.isOn ? .on : .off
        menu.addItem(loginItem)
        let clear = NSMenuItem(title: "Esvaziar a prateleira", action: #selector(clearShelf), keyEquivalent: "")
        clear.target = self
        menu.addItem(clear)
        let sp = NSMenuItem(title: "Desconectar o Spotify", action: #selector(disconnectSpotify), keyEquivalent: "")
        sp.target = self
        menu.addItem(sp)
        let folder = NSMenuItem(title: "Mostrar pasta de dados", action: #selector(showData), keyEquivalent: "")
        folder.target = self
        menu.addItem(folder)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Sair do Poleiro", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func toggleLogin() {
        do {
            try LoginItem.set(!LoginItem.isOn)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Não deu para mudar a abertura automática"
            alert.informativeText = "Coloque o Poleiro na pasta Aplicativos e tente de novo.\n\n\(error.localizedDescription)"
            alert.runModal()
        }
        loginItem.state = LoginItem.isOn ? .on : .off
    }

    @objc private func clearShelf() { shelf?.clear() }

    @objc private func disconnectSpotify() { spotify?.disconnect() }

    @objc private func showData() { NSWorkspace.shared.open(Store.dir) }
}

@main
enum PoleiroApp {
    @MainActor static var delegate: AppDelegate?

    @MainActor static func main() {
        let app = NSApplication.shared
        let d = AppDelegate()
        delegate = d
        app.delegate = d
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
