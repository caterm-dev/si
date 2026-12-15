#if DEBUG
import Testing
@testable import SIAppLearning

struct AXExportFocusStateTests {
    @Test func menuDismissalSettlesBeforeCapture() {
        var state = AXExportFocusState<String>(equal: ==)
        #expect(state.observe(window: "window", control: "menu") == .waiting)
        #expect(state.observe(window: "window", control: nil) == .waiting)
        #expect(state.observe(window: "window", control: "field") == .waiting)
        #expect(state.observe(window: "window", control: "field") == .waiting)
        #expect(state.observe(window: "window", control: "field") == .ready)
        #expect(state.observe(window: "window", control: "field") == .ready)
    }

    @Test func focusChangesDuringCaptureAreRejected() {
        for (window, control) in [("otherWindow", "field"), ("window", "otherField"), ("window", nil)] {
            var state = AXExportFocusState<String>(equal: ==)
            for _ in 0..<3 { _ = state.observe(window: "window", control: "field") }
            #expect(state.observe(window: window, control: control) == .changed)
            #expect(state.observe(window: window, control: control) == .changed)
        }
    }

    @Test func unstableFocusHasABoundedWait() {
        var state = AXExportFocusState<String>(equal: ==)
        for index in 0..<9 {
            #expect(state.observe(window: "window", control: "field\(index)") == .waiting)
        }
        #expect(state.observe(window: "window", control: "anotherField") == .unstable)
    }

    @Test func appsWithoutFocusAttributesCanStillExport() {
        var state = AXExportFocusState<String>(equal: ==)
        #expect(state.observe(window: nil, control: nil) == .waiting)
        #expect(state.observe(window: nil, control: nil) == .waiting)
        #expect(state.observe(window: nil, control: nil) == .ready)
        #expect(state.observe(window: "window", control: nil) == .changed)
    }
}
#endif
