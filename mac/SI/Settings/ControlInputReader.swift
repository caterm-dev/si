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
    private var cachedIdentity: ControlInputIdentity?
    private var identityElements: [AXUIElement] = []
    private var lastKey: String?
    private var deadline = ContinuousClock.now
    private enum Failure: Error { case unavailable }

    func stop() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil
        application = nil
        process = nil
        focused = nil
        window = nil
        cachedIdentity = nil
        identityElements.removeAll()
        lastKey = nil
    }

    func read(pid: Int32, launch: Date?, bundle: String, refreshIdentity: Bool) -> ControlInputSnapshot? {
        // SI's Settings controls must never register AX observers or issue AX requests to this process.
        guard pid != ProcessInfo.processInfo.processIdentifier else { stop(); return nil }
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
                cachedIdentity = nil
                lastKey = nil
            }
            focused = control
            window = currentWindow
            guard try string(control, kAXSubroleAttribute) != kAXSecureTextFieldSubrole as String,
                  try attribute(control, "AXProtectedContent") as? Bool != true else { return nil }
            let browser = BrowserControlInputIdentity.applies(to: bundle)
            // Browsers can reuse AX objects across tabs, navigation and DOM replacements. Their
            // origins and control structure are never reused from the previous background read.
            let rebuild = browser || refreshIdentity || cachedIdentity == nil
            if rebuild {
                cachedIdentity = try identity(control: control, bundle: bundle)
            }
            if cachedIdentity != nil {
                guard let pathWindow = identityElements.last, CFEqual(pathWindow, currentWindow) else {
                    throw Failure.unavailable
                }
            }
            // Generic hosts refresh titles independently of their structural cache. Browser
            // captures contain empty titles and use the separate origin/metadata validation below.
            let titles = rebuild ? cachedIdentity?.path.map(\.title) ?? [] : try pathTitles()
            var currentPath = cachedIdentity?.path ?? []
            guard currentPath.count == titles.count else { return nil }
            for index in currentPath.indices { currentPath[index].title = titles[index] }
            let currentIdentity = cachedIdentity.map {
                ControlInputIdentity(application: $0.application, path: currentPath, webAreaOrigins: $0.webAreaOrigins)
            }
            let key = currentIdentity?.persistentKey
            if browser {
                // Re-capture within the same deadline: this validates origins, parent links, IDs
                // and positional fallbacks, including when the focused AX object is unchanged.
                guard let key, let validated = try identity(control: control, bundle: bundle),
                      validated.persistentKey == key,
                      let pathWindow = identityElements.last, CFEqual(pathWindow, currentWindow) else {
                    throw Failure.unavailable
                }
            } else {
                let afterTitles = try pathTitles()
                guard titles.elementsEqual(afterTitles, by: { $0.utf8.elementsEqual($1.utf8) }) else { return nil }
            }
            guard let after = element(try attribute(app, kAXFocusedUIElementAttribute)), CFEqual(after, control),
                  let afterWindow = element(try attribute(app, kAXFocusedWindowAttribute)), CFEqual(afterWindow, currentWindow),
                  !IsSecureEventInputEnabled(), AXIsProcessTrusted() else { return nil }
            if let lastKey, lastKey != key { instance = UUID() }
            lastKey = key
            return ControlInputSnapshot(instance: instance, key: key)
        } catch {
            cachedIdentity = nil
            return nil
        }
    }

    private func pathTitles() throws -> [String] {
        guard let cachedIdentity, identityElements.count == cachedIdentity.path.count else { return [] }
        var titles: [String] = []
        for (index, node) in identityElements.enumerated() {
            let values = try attributes(node, [kAXRoleAttribute, kAXSubroleAttribute, "AXProtectedContent", kAXParentAttribute, kAXTitleAttribute])
            guard try text(values[kAXRoleAttribute]) == cachedIdentity.path[index].role,
                  try text(values[kAXSubroleAttribute]) != kAXSecureTextFieldSubrole as String,
                  values["AXProtectedContent"] as? Bool != true else { throw Failure.unavailable }
            if index + 1 < identityElements.count {
                guard let parent = element(values[kAXParentAttribute]),
                      CFEqual(parent, identityElements[index + 1]) else { throw Failure.unavailable }
            }
            titles.append(try text(values[kAXTitleAttribute]))
        }
        return titles
    }

    private func watchTitles(of elements: [AXUIElement], enabled: Bool) {
        guard !identityElements.elementsEqual(elements, by: { CFEqual($0, $1) }) else { return }
        if let observer {
            for node in identityElements { _ = AXObserverRemoveNotification(observer, node, kAXTitleChangedNotification as CFString) }
            if enabled {
                for node in elements { _ = AXObserverAddNotification(observer, node, kAXTitleChangedNotification as CFString, nil) }
            }
        }
        identityElements = elements
    }

    private func identity(control: AXUIElement, bundle: String) throws -> ControlInputIdentity? {
        let browser = BrowserControlInputIdentity.applies(to: bundle)
        var path: [ControlInputIdentity.Node] = []
        var origins: [String?] = []
        var needsBrowserPosition = true
        var node = control
        var visited: [AXUIElement] = []
        for _ in 0..<ControlInputIdentity.maximumPathNodes {
            guard !visited.contains(where: { CFEqual($0, node) }) else { return nil }
            visited.append(node)
            var names = [kAXRoleAttribute, kAXSubroleAttribute, "AXProtectedContent", kAXParentAttribute,
                         kAXIdentifierAttribute, "AXDOMIdentifier", "AXDOMClassList"]
            if !browser { names.append(kAXTitleAttribute) }
            let values = try attributes(node, names)
            let role = try text(values[kAXRoleAttribute])
            let subrole = try text(values[kAXSubroleAttribute])
            guard subrole != kAXSecureTextFieldSubrole as String,
                  values["AXProtectedContent"] as? Bool != true else { throw Failure.unavailable }
            var descriptor = ControlInputIdentity.Node(role: role, subrole: subrole,
                identifier: try text(values[kAXIdentifierAttribute]), domIdentifier: try text(values["AXDOMIdentifier"]),
                title: try text(values[kAXTitleAttribute]))
            if role == "AXWindow" {
                path.append(descriptor)
                watchTitles(of: visited, enabled: !browser)
                return ControlInputIdentity(application: bundle, path: path, webAreaOrigins: origins)
            }
            if role == "AXApplication" { return nil }
            if browser && role == "AXWebArea" {
                let raw = try attribute(node, kAXURLAttribute)
                let value = (raw as? URL)?.absoluteString ?? (raw as? String)
                origins.append(value.flatMap(BrowserControlInputIdentity.origin))
                needsBrowserPosition = false // Browser chrome above the web boundary is not a field identity.
            }
            if path.isEmpty, let classes = values["AXDOMClassList"] as? [String] {
                guard classes.count <= 32, classes.allSatisfy({ $0.utf8.count <= 256 }) else { return nil }
                descriptor.classes = classes
            }
            guard let parent = element(values[kAXParentAttribute]) else { return nil }
            _ = AXUIElementSetMessagingTimeout(parent, 0.05)
            if BrowserControlInputIdentity.hasIdentifier(descriptor) { needsBrowserPosition = false }
            // Generic apps retain their focused-only fallback. Anonymous browser fields need
            // positions through their nearest named anchor, so equal classes do not merge fields.
            let genericPosition = !browser && path.isEmpty && descriptor.identifier.isEmpty
                && descriptor.domIdentifier.isEmpty && descriptor.classes.isEmpty
            if genericPosition {
                // Preserve the generic policy's transient identity when sibling lookup is unsupported.
                guard let index = try? siblingIndex(of: node, parent: parent) else { return nil }
                descriptor.siblingIndex = index
            } else if browser && needsBrowserPosition {
                descriptor.siblingIndex = try siblingIndex(of: node, parent: parent)
            }
            path.append(descriptor)
            node = parent
        }
        return nil
    }

    private func siblingIndex(of node: AXUIElement, parent: AXUIElement) throws -> Int {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline, !IsSecureEventInputEnabled() else { throw Failure.unavailable }
        var count = 0
        guard AXUIElementGetAttributeValueCount(parent, kAXChildrenAttribute as CFString, &count) == .success,
              count > 0, count <= 128, ContinuousClock.now < deadline else { throw Failure.unavailable }
        var values: CFArray?
        guard AXUIElementCopyAttributeValues(parent, kAXChildrenAttribute as CFString, 0, count, &values) == .success,
              let siblings = values as? [AXUIElement], siblings.count == count,
              let index = siblings.firstIndex(where: { CFEqual($0, node) }) else { throw Failure.unavailable }
        return index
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
        try text(attribute(node, name))
    }

    private func text(_ raw: CFTypeRef?) throws -> String {
        let value = raw as? String ?? ""
        guard value.utf8.count <= 1_024 else { throw Failure.unavailable }
        return value
    }

    private func attributes(_ node: AXUIElement, _ names: [String]) throws -> [String: CFTypeRef] {
        try Task.checkCancellation()
        guard ContinuousClock.now < deadline, !IsSecureEventInputEnabled() else { throw Failure.unavailable }
        _ = AXUIElementSetMessagingTimeout(node, 0.05)
        var raw: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(node, names as CFArray, [], &raw)
        if error == .notImplemented || error == .attributeUnsupported {
            var result: [String: CFTypeRef] = [:]
            for name in names { result[name] = try attribute(node, name) }
            return result
        }
        guard error == .success, let values = raw as? [Any], values.count == names.count else { throw Failure.unavailable }
        var result: [String: CFTypeRef] = [:]
        for (name, value) in zip(names, values) {
            if value is NSNull { continue }
            let cfValue = value as CFTypeRef
            if CFGetTypeID(cfValue) == AXValueGetTypeID(), AXValueGetType(cfValue as! AXValue) == .axError {
                var failure = AXError.failure
                guard AXValueGetValue(cfValue as! AXValue, .axError, &failure),
                      failure == .attributeUnsupported || failure == .noValue else { throw Failure.unavailable }
                continue
            }
            result[name] = cfValue
        }
        return result
    }

    private func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
