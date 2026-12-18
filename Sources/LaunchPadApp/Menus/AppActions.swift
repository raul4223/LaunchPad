import AppKit
import LaunchPadCore

/// Ações que a interface pede ao controlador do app (abrir Ajustes, sair, etc.).
@MainActor
final class AppActions {
    var openSettings: () -> Void = {}
    var quit: () -> Void = {}
    var importSystemLaunchpad: () -> Void = {}
    var undo: () -> Void = {}
    var canUndo: () -> Bool = { false }
    /// Fecha o launcher (com animação) antes de uma ação que abre outra janela por cima (Finder, alertas).
    var hideLauncher: () -> Void = {}
    var setSortMode: (LauncherSortMode) -> Void = { _ in }
    var setNavigationMode: (LauncherNavigationMode) -> Void = { _ in }
    var setDisplayMode: (LauncherDisplayMode) -> Void = { _ in }
    var exportBackup: () -> Void = {}
    var importBackup: () -> Void = {}
    var restoreDefaultLayout: () -> Void = {}
    var reorganizeLayout: () -> Void = {}
    var groupSystemUtilities: () -> Void = {}
    /// Move o app para o Lixo (pede confirmação).
    var moveToTrash: (AppItem) -> Void = { _ in }
}
