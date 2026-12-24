#if DEBUG || ORBITA_VALIDATION
    import AppKit
    import Music

    /// Finds controls by their accessibility label, so that the tests still send real clicks but do not repeat the layout.
    extension NSWindow {
        /// The centre of a control, from the top left corner of the window. Of several with the same label,
        /// the one in the row of the control called `row`.
        func control(_ label: String, inRowOf row: String? = nil) async throws -> CGPoint {
            // SwiftUI builds its accessibility tree only for an assistive client.
            NSApp.perform(
                NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true),
                with: "AXEnhancedUserInterface")
            for _ in 0..<40 {
                if let frame = place(label, inRowOf: row) {
                    return CGPoint(x: frame.midX - self.frame.minX, y: self.frame.maxY - frame.midY)
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw StudioError.message("Control not found: \(label)")
        }
        private func place(_ label: String, inRowOf row: String?) -> NSRect? {
            let found = frames(label)
            guard let row else { return found.first }
            guard let line = frames(row).first?.midY else { return nil }
            return found.min { abs($0.midY - line) < abs($1.midY - line) }
        }
        private func frames(_ label: String) -> [NSRect] {
            var found = [NSRect]()
            // SwiftUI's nodes answer these messages without declaring NSAccessibilityProtocol, and some labels are attributed.
            func visit(_ node: AnyObject) {
                let selector = #selector(NSAccessibilityProtocol.accessibilityLabel)
                if node.responds(to: selector), let value = node.perform(selector)?.takeUnretainedValue(),
                    (value as? NSAttributedString)?.string ?? (value as? String) == label,
                    let frame = node.accessibilityFrame?(), !frame.isEmpty
                {
                    found.append(frame)
                }
                for child in (node.accessibilityChildren?() ?? nil) ?? [] { visit(child as AnyObject) }
            }
            if let contentView { visit(contentView) }
            return found
        }
    }
#endif
