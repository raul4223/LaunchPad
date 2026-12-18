import AppKit
import LaunchPadCore

// Comando de depuração: imprime o layout importado do Launchpad do sistema e sai, sem abrir interface
// e sem gravar nada em disco.
if CommandLine.arguments.contains("--dump-layout") {
    exit(DumpLayout.run(arguments: Array(CommandLine.arguments.dropFirst())))
}

let application = NSApplication.shared
application.setActivationPolicy(.accessory)   // LSUIElement também está no Info.plist

// Autoverificação: monta o launcher fora da tela, simula eventos e grava um relatório + PNGs. Veja SelfTest.swift.
if CommandLine.arguments.contains("--selftest") {
    // Importante: rodar de um Timer (fonte do run loop) e não de `DispatchQueue.main.async`. Dentro de um bloco da fila
    // principal (serial), um run loop aninhado não consegue executar os outros blocos dessa fila (Tasks, FSEvents, ícones).
    Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { _ in
        MainActor.assumeIsolated { exit(SelfTest.run(arguments: Array(CommandLine.arguments.dropFirst()))) }
    }
    application.run()
}

let delegate = AppDelegate()
application.delegate = delegate
application.run()
