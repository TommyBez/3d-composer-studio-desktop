import SwiftUI

enum WorkspaceTab: String, CaseIterable {
    case arrangement = "Arrangement"
    case piano = "Piano Roll"
    case mixer = "Mixer"
    var icon: String {
        switch self {
        case .arrangement: "rectangle.split.3x1"
        case .piano: "pianokeys"
        case .mixer: "slider.vertical.3"
        }
    }
}
enum Inspection { case track, master }
enum Panel: Identifiable, Equatable {
    case instruments(String?)
    case library
    case harmony(Int)
    case settings, export, name, record, guide
    var id: String { String(describing: self) }
}
/// Which parts of the window are open.
@MainActor @Observable
final class Layout {
    static let standardEditorHeight: CGFloat = 254
    /// The least that leaves room for editing notes.
    static let notesEditorHeight: CGFloat = 334
    static func editorHeights(in window: CGFloat) -> ClosedRange<CGFloat> { 195...max(205, window * 0.62) }

    var tab: WorkspaceTab = .arrangement
    var panel: Panel?
    var inspection: Inspection?
    var immersive = false
    var stageHidden = false
    var tracksHidden = true
    var editorVisible = false
    var editorHeight = standardEditorHeight
    /// The composer's text field takes the focus and clears this, as soon as it is on screen.
    var composerWantsFocus = false

    var isEditingNotes: Bool { editorVisible && tab == .piano }
    func toggleEditor() {
        editorVisible.toggle()
        if !editorVisible { stageHidden = false }
    }
    func reveal(_ mode: WorkspaceTab) {
        tab = mode
        editorVisible = true
        immersive = false
    }
    func collapse() {
        tracksHidden = true
        editorVisible = false
        inspection = nil
        stageHidden = false
        panel = nil
    }
    /// Every project starts on the bare stage.
    func reset() {
        tab = .arrangement
        collapse()
        immersive = false
    }
}
