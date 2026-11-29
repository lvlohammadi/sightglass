import AppKit
import Carbon.HIToolbox
import Observation

/// A key and its modifiers, stored in defaults and shown the way menus show shortcuts.
struct KeyCombo: Codable, Equatable, Sendable {
    /// A virtual key code (`kVK_ANSI_K`, …).
    var keyCode: UInt32
    /// Carbon modifier flags (`cmdKey`, `optionKey`, `controlKey`, `shiftKey`).
    var modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// From an AppKit key event, for the recorder. Nil without a modifier: a bare key would
    /// be taken from every app.
    init?(event: NSEvent) {
        var mods: UInt32 = 0
        let flags = event.modifierFlags
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        guard mods & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: mods)
    }

    /// "⌃⌥⌘K", in the order macOS menus use.
    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.keyName(keyCode)
    }

    static func keyName(_ code: UInt32) -> String {
        let names: [Int: String] = [
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
            kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
            kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
            kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_Space: String(localized: "Space"), kVK_ANSI_Slash: "/", kVK_ANSI_Period: ".",
        ]
        return names[Int(code)] ?? "#\(code)"
    }
}

/// A system-wide shortcut through Carbon's hot-key API: no Accessibility or Input Monitoring
/// permission, and the app is woken only when the shortcut is pressed (no event tap, no
/// polling, nothing while idle).
/// Registers a combination with the system, or says it could not.
@MainActor
protocol HotKeyRegistrar: AnyObject {
    /// Nil when the system refused the combination (another app holds it).
    func register(_ combo: KeyCombo, id: UInt32) -> AnyObject?
    func unregister(_ token: AnyObject)
}

/// Carbon's hot keys: no Accessibility or Input Monitoring permission, and the app is woken
/// only when the shortcut is pressed (no event tap, no polling, nothing while idle).
@MainActor
final class CarbonRegistrar: HotKeyRegistrar {
    private final class Token { let ref: EventHotKeyRef; init(_ ref: EventHotKeyRef) { self.ref = ref } }
    private var installed = false

    func register(_ combo: KeyCombo, id: UInt32) -> AnyObject? {
        installHandlerOnce()
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x5347_4C53), id: id)   // 'SGLS'
        guard RegisterEventHotKey(combo.keyCode, combo.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref) == noErr,
              let ref else { return nil }
        return Token(ref)
    }

    func unregister(_ token: AnyObject) {
        if let token = token as? Token { UnregisterEventHotKey(token.ref) }
    }

    private func installHandlerOnce() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let key = id.id
            MainActor.assumeIsolated { GlobalShortcut.shared.fire(key) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// The system-wide shortcuts, each stored per name and changeable in Settings › General.
@MainActor @Observable
final class GlobalShortcut {
    enum Name: String, CaseIterable, Sendable {
        case search, lens

        var defaultCombo: KeyCombo {
            switch self {
            case .search: KeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(controlKey | optionKey | cmdKey))
            case .lens: KeyCombo(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(controlKey | optionKey | cmdKey))
            }
        }

        var id: UInt32 { self == .search ? 1 : 2 }
        var defaultsKey: String { "shortcut.\(rawValue)" }

        var title: String {
            switch self {
            case .search: String(localized: "Search")
            case .lens: String(localized: "Lens")
            }
        }
    }

    /// What a change of combination came to.
    enum Outcome: Equatable {
        case changed
        /// The other Sightglass shortcut already uses it; nothing changed.
        case usedBy(Name)
        /// The system refused it (another app holds it); the previous combination stays.
        case refused
    }

    static let shared = GlobalShortcut(registrar: CarbonRegistrar())

    private let registrar: any HotKeyRegistrar
    private let defaults: UserDefaults
    @ObservationIgnored private var tokens: [Name: AnyObject] = [:]
    @ObservationIgnored private var handlers: [Name: @MainActor () -> Void] = [:]
    /// The combination each name uses now, and the names the system refused at registration.
    private(set) var combos: [Name: KeyCombo] = [:]
    private(set) var refused: Set<Name> = []

    init(registrar: any HotKeyRegistrar, defaults: UserDefaults = .standard) {
        self.registrar = registrar
        self.defaults = defaults
        for name in Name.allCases { combos[name] = Self.combo(name, defaults: defaults) }
    }

    /// The stored combination, or the default.
    static func combo(_ name: Name, defaults: UserDefaults = .standard) -> KeyCombo {
        guard let data = defaults.data(forKey: name.defaultsKey),
              let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) else { return name.defaultCombo }
        return combo
    }

    static func store(_ combo: KeyCombo, for name: Name, defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(combo), forKey: name.defaultsKey)
    }

    func combo(_ name: Name) -> KeyCombo { combos[name] ?? name.defaultCombo }

    /// Registers `name` with its stored combination. Returns false when the system refused it
    /// (another app holds the same combination); Settings then says so.
    @discardableResult
    func register(_ name: Name, handler: @escaping @MainActor () -> Void) -> Bool {
        handlers[name] = handler
        return install(name, combo(name))
    }

    func unregister(_ name: Name) {
        if let token = tokens.removeValue(forKey: name) { registrar.unregister(token) }
        handlers[name] = nil
    }

    /// Changes `name` to `combo`: refused when the other shortcut uses it or the system will
    /// not register it, and then the previous combination keeps working.
    func rebind(_ name: Name, to combo: KeyCombo) -> Outcome {
        if let other = Name.allCases.first(where: { $0 != name && self.combo($0) == combo }) { return .usedBy(other) }
        let previous = self.combo(name)
        guard handlers[name] != nil else {
            // Not registered (tests, or before launch finished): just store the choice.
            combos[name] = combo
            Self.store(combo, for: name, defaults: defaults)
            return .changed
        }
        if install(name, combo) {
            combos[name] = combo
            Self.store(combo, for: name, defaults: defaults)
            return .changed
        }
        _ = install(name, previous)
        return .refused
    }

    func reset(_ name: Name) -> Outcome { rebind(name, to: name.defaultCombo) }

    fileprivate func fire(_ id: UInt32) {
        guard let name = Name.allCases.first(where: { $0.id == id }) else { return }
        handlers[name]?()
    }

    private func install(_ name: Name, _ combo: KeyCombo) -> Bool {
        if let token = tokens.removeValue(forKey: name) { registrar.unregister(token) }
        guard let token = registrar.register(combo, id: name.id) else {
            refused.insert(name)
            return false
        }
        tokens[name] = token
        refused.remove(name)
        return true
    }
}
