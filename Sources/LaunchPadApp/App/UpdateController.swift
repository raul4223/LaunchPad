import AppKit
import CryptoKit
import LaunchPadCore

/// Busca a última release no GitHub e, se houver versão nova, baixa o DMG, confere o SHA-256,
/// troca o app no lugar e reabre. Só acessa a rede quando o usuário pede.
@MainActor
final class UpdateController {
    /// Repositório das releases ("dono/repo"); forks podem trocar em `LaunchPadUpdateRepo` no Info.plist.
    nonisolated static var repository: String {
        (Bundle.main.object(forInfoDictionaryKey: "LaunchPadUpdateRepo") as? String) ?? "raul4223/LaunchPad"
    }

    private(set) var isBusy = false
    private var progressPanel: NSPanel?
    private var progressText: NSTextField?
    /// Avisado quando o estado muda (tela Sobre mostra "Procurando…" e o resultado).
    var onStatus: ((String) -> Void)?

    static var currentVersion: AppVersion? {
        AppVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
    }

    func checkForUpdates() {
        guard !isBusy else { return }
        isBusy = true
        onStatus?("Procurando atualizações…")
        Task {
            defer { isBusy = false }
            do {
                let release = try await Self.fetchLatest()
                guard let current = Self.currentVersion else {
                    onStatus?("Versão de desenvolvimento: a última publicada é a \(release.version).")
                    offer(release, current: nil)
                    return
                }
                if release.version > current {
                    onStatus?("Nova versão disponível: \(release.version).")
                    offer(release, current: current)
                } else {
                    onStatus?("Você já tem a versão mais recente (\(current)).")
                    let alert = NSAlert()
                    alert.messageText = "O LaunchPad está atualizado"
                    alert.informativeText = "Você já tem a versão mais recente (\(current))."
                    alert.runModal()
                }
            } catch {
                onStatus?("Não foi possível procurar atualizações.")
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Não foi possível procurar atualizações"
                alert.informativeText = "Verifique a conexão com a internet e tente de novo.\n\n\(error.localizedDescription)"
                alert.runModal()
            }
        }
    }

    // MARK: Rede

    struct UpdateError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    nonisolated static func fetchLatest() async throws -> ReleaseInfo {
        let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("LaunchPad-Updater", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw UpdateError(message: "O GitHub respondeu com o código \(status).") }
        guard let info = ReleaseInfo.parse(data) else { throw UpdateError(message: "Resposta do GitHub em formato inesperado.") }
        return info
    }

    // MARK: Oferta e instalação

    private func offer(_ release: ReleaseInfo, current: AppVersion?) {
        let alert = NSAlert()
        alert.messageText = "LaunchPad \(release.version) disponível"
        var notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if notes.count > 700 { notes = String(notes.prefix(700)) + "…" }
        alert.informativeText = (current.map { "Você tem a versão \($0).\n\n" } ?? "") + notes
        let canInstall = release.dmgURL != nil && release.checksumURL != nil && Self.canReplaceBundle
        if canInstall { alert.addButton(withTitle: "Instalar e reabrir") }
        alert.addButton(withTitle: "Ver no GitHub")
        alert.addButton(withTitle: "Agora não")
        NSApp.activate()
        let response = alert.runModal()
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        switch (canInstall, index) {
        case (true, 0): install(release)
        case (true, 1), (false, 0): NSWorkspace.shared.open(release.pageURL)
        default: break
        }
    }

    static var canReplaceBundle: Bool {
        let parent = Bundle.main.bundleURL.deletingLastPathComponent().path
        return Bundle.main.bundleURL.pathExtension == "app" && FileManager.default.isWritableFile(atPath: parent)
    }

    private func install(_ release: ReleaseInfo) {
        guard let dmgURL = release.dmgURL, let sumURL = release.checksumURL else { return }
        isBusy = true
        showProgress("Baixando o LaunchPad \(release.version)…")
        let target = Bundle.main.bundleURL
        let bundleID = Bundle.main.bundleIdentifier ?? ""
        Task {
            defer { isBusy = false }
            do {
                let staged = try await Self.download(dmg: dmgURL, checksum: sumURL, bundleID: bundleID) { [weak self] text in
                    Task { @MainActor in self?.progressText?.stringValue = text }
                }
                progressText?.stringValue = "Reabrindo…"
                try Self.scheduleReplace(target: target, with: staged)
                NSApp.terminate(nil)
            } catch {
                hideProgress()
                onStatus?("A atualização falhou.")
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Não foi possível instalar a atualização"
                alert.informativeText = "\(error.localizedDescription)\n\nVocê pode baixar o DMG pela página da release."
                alert.addButton(withTitle: "Abrir página da release")
                alert.addButton(withTitle: "Fechar")
                if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.pageURL) }
            }
        }
    }

    /// Baixa, confere o SHA-256, monta o DMG e copia o app para uma pasta temporária. Devolve o app copiado.
    nonisolated static func download(dmg: URL, checksum: URL, bundleID: String,
                                     progress: @escaping @Sendable (String) -> Void) async throws -> URL {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("LaunchPad-update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let (sumData, _) = try await URLSession.shared.data(from: checksum)
        guard let expected = String(decoding: sumData, as: UTF8.self).split(whereSeparator: { $0 == " " || $0 == "\n" }).first.map(String.init)?.lowercased(),
              expected.count == 64 else { throw UpdateError(message: "O arquivo de verificação (.sha256) está inválido.") }
        let (tempDMG, response) = try await URLSession.shared.download(from: dmg)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError(message: "O download do DMG falhou.") }
        let dmgFile = work.appendingPathComponent("LaunchPad.dmg")
        try FileManager.default.moveItem(at: tempDMG, to: dmgFile)
        progress("Conferindo o arquivo…")
        let digest = SHA256.hash(data: try Data(contentsOf: dmgFile, options: .mappedIfSafe)).map { String(format: "%02x", $0) }.joined()
        guard digest == expected else { throw UpdateError(message: "O arquivo baixado não confere com o SHA-256 publicado.") }

        progress("Preparando a instalação…")
        let mount = work.appendingPathComponent("mnt")
        try run("/usr/bin/hdiutil", ["attach", dmgFile.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path])
        defer { try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let apps = (try? FileManager.default.contentsOfDirectory(at: mount, includingPropertiesForKeys: nil)) ?? []
        guard let app = apps.first(where: { $0.pathExtension == "app" }) else { throw UpdateError(message: "O DMG não contém o app.") }
        guard Bundle(url: app)?.bundleIdentifier == bundleID else { throw UpdateError(message: "O app do DMG não é o LaunchPad.") }
        let staged = work.appendingPathComponent(app.lastPathComponent)
        try run("/usr/bin/ditto", [app.path, staged.path])
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", staged.path])
        return staged
    }

    /// Um script espera este processo sair, troca o app e o reabre.
    nonisolated static func scheduleReplace(target: URL, with staged: URL) throws {
        let pid = ProcessInfo.processInfo.processIdentifier
        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        backup="$2.antigo-$$"
        mv "$2" "$backup" || exit 1
        if /usr/bin/ditto "$1" "$2"; then rm -rf "$backup"; else rm -rf "$2"; mv "$backup" "$2"; fi
        /usr/bin/xattr -dr com.apple.quarantine "$2" 2>/dev/null
        rm -rf "$(dirname "$1")"
        /usr/bin/open "$2"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "launchpad-update", staged.path, target.path]
        try process.run()
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ args: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError(message: "\((tool as NSString).lastPathComponent) falhou: \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return output
    }

    // MARK: Progresso

    private func showProgress(_ text: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 90), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "Atualizando o LaunchPad"
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: text)
        let stack = NSStackView(views: [spinner, label])
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        panel.contentView = stack
        panel.center()
        panel.level = .floating
        panel.makeKeyAndOrderFront(nil)
        progressPanel = panel
        progressText = label
    }

    private func hideProgress() {
        progressPanel?.orderOut(nil)
        progressPanel = nil
        progressText = nil
    }
}
