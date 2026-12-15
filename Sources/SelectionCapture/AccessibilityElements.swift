import ApplicationServices
import Foundation

func isSecureField(_ e: AXUIElement) -> Bool {
    attribute(e, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole
}

/// Lists and tables can report no visible children even though they have content, so visible
/// children are used only to skip off-screen pages in long documents.
func children(_ e: AXUIElement) -> [AXUIElement] {
    let all = (attribute(e, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    if all.count > 20, let visible = attribute(e, kAXVisibleChildrenAttribute) as? [AXUIElement], !visible.isEmpty {
        return visible
    }
    return all
}

func attribute(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
}

func parameter(_ e: AXUIElement, _ name: String, _ argument: CFTypeRef) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyParameterizedAttributeValue(e, name as CFString, argument, &value) == .success ? value : nil
}

func element(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}

func rect(_ value: CFTypeRef?) -> CGRect? {
    guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var r = CGRect.zero
    guard AXValueGetValue(value as! AXValue, .cgRect, &r), r.width > 0, r.height > 0,
          r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite else { return nil }
    return r
}

func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attribute(e, kAXPositionAttribute), let s = attribute(e, kAXSizeAttribute),
          CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
    var origin = CGPoint.zero, size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &origin), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
    return CGRect(origin: origin, size: size)
}

func nonEmpty(_ s: String?) -> String? {
    guard let s, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return s
}

func markerRange(_ value: CFTypeRef?) -> AXTextMarkerRange? {
    guard let value, CFGetTypeID(value) == AXTextMarkerRangeGetTypeID() else { return nil }
    return (value as! AXTextMarkerRange)
}
