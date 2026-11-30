import Foundation
import ApplicationServices

@main struct TextDeliveryCheck {
    static func main() {
        func kind(_ role: String, _ subrole: String = "", enabled: Bool? = nil, editable: Bool? = nil, direct: Bool = false, selection: Bool = false, valueWritable: Bool = false, window: Bool = true) -> TextDelivery.FieldKind {
            TextDelivery.classify(role: role, subrole: subrole, enabled: enabled, explicitlyEditable: editable, direct: direct, hasSelection: selection, valueWritable: valueWritable, hasWindow: window)
        }
        assert(kind(kAXTextFieldRole, direct: true) == .editable)
        assert(kind(kAXTextAreaRole, selection: true) == .editable)
        assert(kind(kAXTextAreaRole) == .opaque)
        assert(kind("") == .opaque)
        assert(kind("AXWebArea") == .opaque)
        assert(kind("AXGroup", editable: false) == .opaque)
        assert(kind("AXScrollArea") == .opaque)
        assert(kind("AXWebArea", window: false) == .rejected)
        assert(kind(kAXButtonRole) == .rejected)
        assert(kind(kAXButtonRole, direct: true) == .rejected)
        assert(kind(kAXTextFieldRole, kAXSecureTextFieldSubrole, direct: true) == .rejected)
        assert(kind(kAXTextAreaRole, enabled: false, direct: true) == .rejected)
        assert(kind(kAXTextAreaRole, editable: false, direct: true) == .rejected)
        assert(TextDelivery.maximumClipboardHold == 7)
        assert(!TextDelivery.submissionReady(confirmed:false,elapsed:0.25))
        assert(TextDelivery.submissionReady(confirmed:true,elapsed:0.25))
        assert(TextDelivery.submissionReady(confirmed:false,elapsed:0.75))
        print("PASS framework-independent editable and opaque fields, secure/disabled/read-only/non-text rejection, window guard, clipboard timeout")
    }
}
