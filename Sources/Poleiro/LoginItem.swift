import Foundation
import ServiceManagement

/// Abrir ao iniciar o Mac, com um item comum em ~/Library/LaunchAgents.
/// Não usa SMAppService: num app sem assinatura paga, o registro dele se perde a cada versão nova.
enum LoginItem {
    static let label = "app.poleiro.island"
    static var plist: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isOn: Bool { FileManager.default.fileExists(atPath: plist.path) }

    static func set(_ on: Bool) throws {
        if on {
            let dict: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", Bundle.main.bundlePath],
                "RunAtLoad": true,
                "ProcessType": "Interactive",
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try FileManager.default.createDirectory(at: plist.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: plist, options: .atomic)
        } else if isOn {
            try FileManager.default.removeItem(at: plist)
        }
    }

    /// Na primeira vez, liga sozinho (se o app estiver em Aplicativos) e remove o registro antigo.
    static func setUpOnLaunch() {
        if SMAppService.mainApp.status != .notRegistered { try? SMAppService.mainApp.unregister() }
        let inApplications = Bundle.main.bundlePath.hasPrefix("/Applications/")
        let d = UserDefaults.standard
        if !d.bool(forKey: "loginItemSetUp") {
            d.set(true, forKey: "loginItemSetUp")
            if inApplications { try? set(true) }
        } else if isOn, inApplications {
            try? set(true)   // atualiza o caminho, se o app mudou de lugar
        }
    }
}
