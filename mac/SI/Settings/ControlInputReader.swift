import ApplicationServices
import Carbon
import Foundation

struct ControlInputSnapshot: Sendable {
    let instance: UUID
    let key: String?
}

private func controlInputAXChanged(_ observer: AXObserver, _ element: AXUIElement,
                                   _ notification: CFString, _ context: UnsafeMutableRawPointer?) {
    // AX callbacks carry no UI state across executors. Re-read on the reader's actor.
    var pid: pid_t = 0
    guard AXUIElementGetPid(element, &pid) == .success else { return }
    Task { @MainActor [pid] in ControlInputFocus.shared.focusMayHaveChanged(process: pid) }
}

/// All AX references and blocking cross-process reads stay on this actor, off the key-event path.
actor ControlInputReader {
    private var observer: AXObserver?
    private var application: AXUIElement?
    private var process: Int32?
    private var launch: Date?
    private var focused: AXUIElement?
    private var window: AXUIElement?
    private var instance = UUID()
    private var cachedKey: String?
    private var deadline = ContinuousClock.now
    private enum Failure: Error { case unavailable }

    func stop() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        application = nil
        process = nil
        focused = nil
        window = nil
        cachedKey = nil
    }

    func read(pid: Int32, launch: Date?, bundle: String, refreshIdentity: Bool) -> ControlInputSnapshot? {
        guard AXIsProcessTrusted(), !IsSecureEventInputEnabled() else { stop(); return nil }
        deadline = .now.advanced(by: .milliseconds(250))
        do {
            if process != pid || self.launch != launch {
                stop()
                process = pid
                self.launch = launch
                let app = AXUIElementCreateApplication(pid)
                application = app
                _ = AXUIElementSetMessagingTimeout(app, 0.05)
                var created: AXObserver?
                if AXObserverCreate(pid, controlInputAXChanged, &created) == .success, let created {
                    observer = created
                    for name in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification] {
                        // Unsupported notifications fall back to the focus service's bounded polling.
                        _ = AXObserverAddNotification(created, app, name as CFString, nil)
                    }
                    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
                }
            }
            guard let app = application,
                  let control = element(try attribute(app, kAXFocusedUIElementAttribute)),
                  let currentWindow = element(try attribute(app, kAXFocusedWindowAttribute)) else { return nil }
            guard ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(try string(control, kAXRoleAttribute)) else { return nil }
            var owner: pid_t = 0
            guard AXUIElementGetPid(control, &owner) == .success, owner == pid else { return nil }
            if focused.map({ !CFEqual($0, control) }) ?? true || window.map({ !CFEqual($0, currentWindow) }) ?? true {
                instance = UUID()
                cachedKey = nil
            }
            focused = control
            window = currentWindow
            guard try string(control, kAXSubroleAttribute) != kAXSecureTextFieldSubrole as String,
                  try attribute(control, "AXProtectedContent") as? Bool != true else { return nil }
            if refreshIdentity || cachedKey == nil {
                cachedKey = try identity(control: control, bundle: bundle)?.persistentKey
            }
            guard let after = element(try attribute(app, kAXFocusedUIElementAttribute)), CFEqual(after, control),
                  let afterWindow = element(try attribute(app, kAXFocusedWindowAttribute)), CFEqual(afterWindow, currentWindow),
                  !IsSecureEventInputEnabled(), AXIsProcessTrusted() else { return nil }
            return ControlInputSnapshot(instance: instance, key: cachedKey)
        } catch { return nil }
    }

    private func identity(control: AXUIElement, bundle: String) throws -> ControlInputIdentity? {
        var path: [ControlInputIdentity.Node] = []
        var node = control
        var visited: [AXUIElement] = []
        var origin: String?
        for _ in 0..<12 {
            guard !visited.contains(where: { CFEqual($0, node) }) else { return nil }
            visited.append(node)
            let role = try string(node, kAXRoleAttribute)
            let subrole = try string(node, kAXSubroleAttribute)
            guard subrole != kAXSecureTextFieldSubrole as String,
                  try attribute(node, "AXProtectedContent") as? Bool != true else { throw Failure.unavailable }
            if role == "AXWindow" {
                path.append(.init(role: role, subrole: subrole, identifier: try string(node, kAXIdentifierAttribute)))
                return ControlInputIdentity(application: bundle, websiteOrigin: origin, path: path)
            }
            if role == "AXApplication" { return nil }
            if role == "AXWebArea" {
                let value = try attribute(node, kAXURLAttribute)
                let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
                // Never reuse a DOM identity across unknown websites.
                guard let url, let website = ControlInputIdentity.origin(of: url) else { return nil }
                origin = website
            }
            var descriptor = ControlInputIdentity.Node(role: role, subrole: subrole,
                identifier: try string(node, kAXIdentifierAttribute),
                domIdentifier: try string(node, "AXDOMIdentifier"))
            if let classes = try attribute(node, "AXDOMClassList") as? [String] {
                guard classes.count <= 32, classes.allSatisfy({ $0.utf8.count <= 256 }) else { return nil }
                descriptor.classes = classes
            }
            guard let parent = element(try attribute(node, kAXParentAttribute)) else { return nil }
            _ = AXUIElementSetMessagingTimeout(parent, 0.05)
            if descriptor.identifier.isEmpty && descriptor.domIdentifier.isEmpty {
                var count = 0
                guard AXUIElementGetAttributeValueCount(parent, kAXChildrenAttribute as CFString, &count) == .success,
                      count > 0, count <= 128 else { return nil }
                var values: CFArray?
                guard AXUIElementCopyAttributeValues(parent, kAXChildrenAttribute as CFString, 0, count, &values) == .success,
                      let siblings = values as? [AXUIElement], siblings.count == count,
                      let index = siblings.firstIndex(where: { CFEqual($0, node) }) else { return nil }
                descriptor.siblingIndex = index
            }
            path.append(descriptor)
            node = parent
        }
        return nil
    }

    private func attribute(_ element: AXUIElement, _ name: String) throws -> CFTypeRef? {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline, !IsSecureEventInputEnabled() else { throw Failure.unavailable }
        _ = AXUIElementSetMessagingTimeout(element, 0.05)
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        if error == .attributeUnsupported || error == .noValue { return nil }
        guard error == .success else { throw Failure.unavailable }
        return value
    }

    private func string(_ node: AXUIElement, _ name: String) throws -> String {
        let value = try attribute(node, name) as? String ?? ""
        guard value.utf8.count <= 1_024 else { throw Failure.unavailable }
        return value
    }

    private func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
