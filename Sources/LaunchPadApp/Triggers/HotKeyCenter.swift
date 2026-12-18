import AppKit
import Carbon.HIToolbox
import LaunchPadCore

/// Atalho global via Carbon `RegisterEventHotKey` (A3). Falhas (atalho já usado por outro app, como o LaunchOS
/// com ⌥Espaço) viram um resultado, nunca um erro fatal.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    enum Failure: Equatable {
        case inUse
        case other(Int32)
        var message: String {
            switch self {
            case .inUse: return "já está em uso por outro app"
            case .other(let code): return "erro do sistema (\(code))"
            }
        }
    }

    var onTrigger: (() -> Void)?
    private(set) var current: HotKeySpec?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// Registra (trocando o atalho anterior). Devolve `nil` se deu certo.
    @discardableResult
    func register(_ spec: HotKeySpec) -> Failure? {
        unregister()
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x4C50_4144), id: 1)       // 'LPAD'
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(spec.keyCode, spec.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
            current = spec
            return nil
        }
        current = nil
        return Self.failure(for: status)
    }

    static func failure(for status: OSStatus) -> Failure {
        status == OSStatus(eventHotKeyExistsErr) ? .inUse : .other(status)
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        current = nil
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeyCenter.shared.onTrigger?() } }
            return noErr
        }, 1, &eventType, nil, &handlerRef)
    }
}
