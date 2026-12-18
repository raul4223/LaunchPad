import AppKit

/// Item de menu que executa um closure (evita um `@objc` por ação).
final class ClosureMenuItem: NSMenuItem {
    private var handler: (() -> Void)?

    init(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], enabled: Bool = true, checked: Bool = false,
         handler: (() -> Void)? = nil) {
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        self.handler = handler
        keyEquivalentModifierMask = modifiers
        target = self
        isEnabled = enabled && handler != nil
        state = checked ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("init(coder:) não usado") }

    @objc private func fire() { handler?() }
}

extension NSMenu {
    @discardableResult
    func add(_ title: String, key: String = "", modifiers: NSEvent.ModifierFlags = [], enabled: Bool = true, checked: Bool = false,
             _ handler: (() -> Void)?) -> ClosureMenuItem {
        let item = ClosureMenuItem(title, key: key, modifiers: modifiers, enabled: enabled, checked: checked, handler: handler)
        addItem(item)
        return item
    }
}
