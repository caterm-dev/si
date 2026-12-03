import Foundation
import Testing
@testable import SISettings

struct BrowserControlInputIdentityTests {
    private func web(application: String = "com.apple.Safari", origin: String? = "https://example.com",
                     identifier: String = "composer", title: String = "Article", parent: String = "form") -> ControlInputIdentity {
        ControlInputIdentity(application: application, path: [
            .init(role: "AXTextArea", domIdentifier: identifier, title: "Message"),
            .init(role: "AXGroup", domIdentifier: parent),
            .init(role: "AXWebArea", identifier: "document", title: title),
            .init(role: "AXWindow", title: title)
        ], webAreaOrigins: [origin])
    }

    @Test(arguments: ["com.apple.Safari", "com.google.Chrome", "org.chromium.Chromium", "com.microsoft.edgemac",
                      "com.brave.Browser", "org.mozilla.firefox", "company.thebrowser.Browser", "com.vivaldi.Vivaldi",
                      "com.operasoftware.Opera", "com.apple.SafariTechnologyPreview", "com.google.Chrome.canary"])
    func browsersShareOnePolicy(application: String) throws {
        #expect(BrowserControlInputIdentity.applies(to: application))
        #expect(try #require(web(application: application).persistentKey).hasPrefix("v5:"))
    }

    @Test func genericAppsKeepTheirExistingTitlePolicyEvenWithWebAreas() throws {
        #expect(!BrowserControlInputIdentity.applies(to: "org.example.electron"))
        let first = try #require(web(application: "org.example.electron").persistentKey)
        #expect(first.hasPrefix("v4:"))
        #expect(first != web(application: "org.example.electron", title: "Other Article").persistentKey)
    }

    @Test func websitesControlsAndBrowsersAreIndependent() throws {
        let first = try #require(web().persistentKey)
        #expect(ControlInputIdentity.isValidKey(first))
        #expect(first == web(title: "Other Article").persistentKey)
        #expect(first != web(origin: "https://other.example.com").persistentKey)
        #expect(first != web(origin: "http://example.com").persistentKey)
        #expect(first != web(origin: "https://example.com:8443").persistentKey)
        #expect(first != web(identifier: "search").persistentKey)
        #expect(first != web(parent: "other-form").persistentKey)
        #expect(first != web(application: "com.google.Chrome").persistentKey)
        #expect(!first.contains("example.com") && !first.contains("composer"))
    }

    @Test func originDropsDocumentDataAndNormalizesDefaultPorts() {
        let origin = BrowserControlInputIdentity.origin
        #expect(origin("HTTPS://Example.COM:443/private?q=secret#fragment") == "https://example.com")
        #expect(origin("http://Example.COM:80/a") == "http://example.com")
        #expect(origin("https://user:secret@example.com:8443/a") == "https://example.com:8443")
        #expect(origin("https://[::1]:443/a") == "https://[::1]")
        #expect(origin("https://example.com/one") == origin("https://example.com/two?different=yes"))
        for value in ["", "example.com", "file:///tmp/page.html", "about:blank", "chrome://settings", "https:///", "https://example.com/" + String(repeating: "a", count: 8_192)] {
            #expect(origin(value) == nil)
        }
    }

    @Test func unknownOrIncompleteWebsiteScopesNeverUseGenericKeys() {
        #expect(web(origin: nil).persistentKey == nil)
        #expect(web(origin: "file:///tmp/page.html").persistentKey == nil)
        var missing = web()
        missing.webAreaOrigins = []
        #expect(missing.persistentKey == nil)
        missing.webAreaOrigins = ["https://example.com", "https://extra.example"]
        #expect(missing.persistentKey == nil)
    }

    @Test func browserChromeIgnoresPageTitlesAndCannotMatchWebFields() throws {
        func chrome(_ title: String) -> ControlInputIdentity {
            ControlInputIdentity(application: "com.apple.Safari", path: [
                .init(role: "AXTextField", identifier: "address", title: title),
                .init(role: "AXToolbar", identifier: "toolbar"), .init(role: "AXWindow", title: title)
            ])
        }
        let first = try #require(chrome("Article A").persistentKey)
        #expect(first == chrome("Article B").persistentKey)
        #expect(first != web(identifier: "address").persistentKey)
        let ambiguous = ControlInputIdentity(application: "com.apple.Safari", path: [
            .init(role: "AXTextArea", identifier: "shared-input"), .init(role: "AXWindow")
        ])
        #expect(ambiguous.persistentKey == nil) // Missing web ancestry is not proof of native chrome.
    }

    @Test func framesRequireEveryOriginAndIncludeTheirEmbeddingSite() throws {
        let path: [ControlInputIdentity.Node] = [
            .init(role: "AXTextArea", domIdentifier: "composer"),
            .init(role: "AXWebArea", title: "Frame"),
            .init(role: "AXWebArea", title: "Top Page"), .init(role: "AXWindow")
        ]
        func identity(_ origins: [String?]) -> ControlInputIdentity {
            ControlInputIdentity(application: "com.google.Chrome", path: path, webAreaOrigins: origins)
        }
        let first = try #require(identity(["https://frame.example", "https://example.com"]).persistentKey)
        #expect(first != identity(["https://frame.example", "https://other.example"]).persistentKey)
        #expect(first != identity(["https://other-frame.example", "https://example.com"]).persistentKey)
        #expect(identity([nil, "https://example.com"]).persistentKey == nil)
        #expect(identity(["https://frame.example", nil]).persistentKey == nil)
    }

    @Test func namedControlsIgnoreLayoutWrappersAndBrowserWindowMetadata() throws {
        let original = web()
        let control = original.path[0]
        let scope = original.path[1]
        let first = try #require(original.persistentKey)
        let wrapped = ControlInputIdentity(application: original.application, path: [
            control, .init(role: "AXGroup", classes: ["new-style"], siblingIndex: 4, title: "Dynamic Label"), scope,
            .init(role: "AXWebArea", identifier: "new-document", title: "New Title"),
            .init(role: "AXGroup", identifier: "browser-layout"), .init(role: "AXWindow", identifier: "new-window")
        ], webAreaOrigins: original.webAreaOrigins)
        #expect(first == wrapped.persistentKey)
    }

    @Test func repeatedClassesNeedPositionsAndDistinctAnonymousContainers() throws {
        func identity(field: Int? = 0, container: Int? = 0, classes: [String] = ["editor"]) -> ControlInputIdentity {
            ControlInputIdentity(application: "com.google.Chrome", path: [
                .init(role: "AXTextArea", classes: classes, siblingIndex: field),
                .init(role: "AXGroup", siblingIndex: container),
                .init(role: "AXWebArea"), .init(role: "AXWindow")
            ], webAreaOrigins: ["https://example.com"])
        }
        let first = try #require(identity().persistentKey)
        #expect(first != identity(field: 1).persistentKey)
        #expect(first != identity(container: 1).persistentKey)
        #expect(first == identity(classes: ["editor", "editor"]).persistentKey)
        #expect(identity(field: nil).persistentKey == nil)
        #expect(identity(container: nil).persistentKey == nil)
    }
}
