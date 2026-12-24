import Music
import SwiftUI

struct PanelRoot: View {
    @Bindable var studio: Studio
    let panel: Panel
    var body: some View {
        Group {
            switch panel {
            case .guide: StudioGuide(studio: studio)
            case .instruments(let id): InstrumentPanel(studio: studio, target: id)
            case .library: LibraryPanel(studio: studio)
            case .harmony(let index): HarmonyPanel(studio: studio, bar: index)
            case .name: NamePanel(studio: studio)
            case .settings: Preferences(studio: studio)
            case .export: ExportPanel(studio: studio, dismiss: { studio.layout.panel = nil })
            case .record: RecordPanel(studio: studio, dismiss: { studio.layout.panel = nil })
            }
        }
        .background(Color.desk).foregroundStyle(Color.bright)
        .onExitCommand { studio.layout.panel = nil }
    }
}
struct PanelTitle: View {
    let title: String
    let layout: Layout
    init(_ title: String, _ layout: Layout) {
        self.title = title
        self.layout = layout
    }
    var body: some View {
        HStack(spacing: 10) {
            Text(title).font(.ui(19, .semibold)).tracking(-0.3)
            Spacer()
            Glyph("xmark", Command.escape.hint("Close"), size: 13, box: 26) { layout.panel = nil }
        }
    }
}
private struct Search: View {
    @Binding var query: String
    var tip: String
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.quiet)
            TextField(tip, text: $query).textFieldStyle(.plain)
            if !query.isEmpty { Glyph("xmark.circle.fill", "Clear search", size: 12, box: 18) { query = "" } }
        }
        .padding(.horizontal, 12).frame(height: 38).plate(Color.well, radius: 9)
    }
}
private struct Category: View {
    let title: String
    let current: Bool
    let choose: () -> Void
    var body: some View {
        Button(action: choose) {
            HStack {
                Text(title).font(.ui(12.5, .medium)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11).frame(height: 31)
            .background(current ? Color.lime.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(ControlStyle(active: current, base: .quiet))
    }
}
private enum InstrumentFilter: Hashable {
    case all, sampled
    case family(Instrument.Family)
    var title: String {
        switch self {
        case .all: "All sounds"
        case .sampled: "Sampled"
        case .family(let family): family.rawValue
        }
    }
    func accepts(_ i: Instrument) -> Bool {
        switch self {
        case .all: true
        case .sampled: i.hasSamples
        case .family(let family): i.family == family
        }
    }
}
struct InstrumentPanel: View {
    let studio: Studio
    let target: String?
    @State private var filter = InstrumentFilter.all
    @State private var query = ""
    @State private var choice: Instrument?
    @State private var hover: String?
    private var result: [Instrument] {
        Catalog.instruments.filter { i in
            filter.accepts(i)
                && (query.isEmpty
                    || [i.id, i.name, i.family.rawValue]
                        .contains(where: { $0.localizedCaseInsensitiveContains(query) }))
        }
    }
    var body: some View {
        VStack(spacing: 17) {
            PanelTitle(target == nil ? "Add an instrument" : "Change instrument", studio.layout)
            Search(query: $query, tip: "Search \(Catalog.instruments.count) instruments").onSubmit { add() }
            HStack(alignment: .top, spacing: 15) {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach([.all, .sampled] + Catalog.families.map(InstrumentFilter.family), id: \.self) { n in
                            Category(title: n.title, current: filter == n) {
                                filter = n
                                choice = nil
                            }
                        }
                    }
                }
                .frame(width: 161)
                Rectangle().fill(Color.hair).frame(width: 1)
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(result) { i in
                                let chosen = choice?.id == i.id
                                HStack(spacing: 11) {
                                    PartIcon(patch: i, size: 18)
                                        .foregroundStyle(Color.part(Catalog.families.firstIndex(of: i.family) ?? 0))
                                        .frame(width: 25, height: 25)
                                    Text(i.name).font(.ui(13, .medium)).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if i.hasSamples {
                                        Text("SAMPLED").font(.ui(8.5, .semibold)).tracking(0.65)
                                            .foregroundStyle(Color.quiet)
                                    }
                                    if chosen {
                                        Image(systemName: "checkmark").font(.ui(11, .semibold))
                                            .foregroundStyle(Color.lime)
                                    }
                                    Glyph("play.fill", "Audition \(i.name)", size: 10, box: 24, base: .bright) {
                                        preview(i)
                                    }
                                }
                                .padding(.horizontal, 10).frame(height: 39)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(Color.white.opacity(chosen ? 0.095 : hover == i.id ? 0.044 : 0))
                                )
                                .contentShape(Rectangle()).id(i.id)
                                .onHover { over in if over { hover = i.id } else if hover == i.id { hover = nil } }
                                .onTapGesture(count: 2) { studio.addTrack(i, replace: target) }
                                .onTapGesture {
                                    choice = i
                                    preview(i)
                                }
                            }
                            if result.isEmpty {
                                Text("No matching instruments").foregroundStyle(Color.quiet).padding(25)
                            }
                        }
                    }
                    .onChange(of: filter) { _, _ in
                        if let first = result.first { reader.scrollTo(first.id, anchor: .top) }
                    }
                }
            }
            .frame(height: 378)
            Line()
            HStack {
                if let p = choice?.range, p.count == 2 {
                    Text("\(Pitch.name(p[0])) – \(Pitch.name(p[1]))").font(.digits(12)).foregroundStyle(Color.quiet)
                }
                Spacer()
                Button("Cancel") { studio.layout.panel = nil }.buttonStyle(MainAction(primary: false))
                Button(target == nil ? "Add track" : "Apply") { add() }.buttonStyle(MainAction())
                    .disabled(result.isEmpty)
            }
        }
        .panelStyle(width: 640)
        .onAppear { if let i = studio.song.index(target) { choice = studio.song.tracks[i].instrument } }
    }
    func add() {
        if let i = result.first(where: { $0.id == choice?.id }) ?? result.first {
            studio.addTrack(i, replace: target)
        }
    }
    func preview(_ patch: Instrument) {
        studio.audition(patch)
        if patch.family == .keyboards || patch.family == .strings {
            studio.audition(patch, pitch: 64, velocity: 68)
            studio.audition(patch, pitch: 67, velocity: 74)
        }
    }
}

struct LibraryPanel: View {
    let studio: Studio
    @State private var family = Example.featured
    @State private var query = ""
    @State private var selected: String?
    private var items: [Example] {
        Example.all.filter {
            query.isEmpty
                ? $0.group == family
                : ($0.name + " " + $0.group + " " + $0.song.tracks.map(\.name).joined(separator: " "))
                    .localizedCaseInsensitiveContains(query)
        }
    }
    var body: some View {
        VStack(spacing: 17) {
            PanelTitle("Projects & starting points", studio.layout)
            Search(query: $query, tip: "Find a style, a project or an instrument")
            HStack(alignment: .top, spacing: 17) {
                VStack(spacing: 2) {
                    ForEach(
                        Example.all.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } },
                        id: \.self
                    ) { name in
                        Category(title: name, current: family == name && query.isEmpty) {
                            family = name
                            query = ""
                            selected = nil
                        }
                    }
                    Spacer()
                    Button {
                        studio.choose(Session())
                    } label: {
                        Label("Empty project", systemImage: "plus")
                    }
                    .buttonStyle(MainAction(primary: false))
                }
                .frame(width: 177)
                Rectangle().fill(Color.hair).frame(width: 1)
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { item in
                            let s = item.song
                            HStack(spacing: 13) {
                                Canvas { ctx, size in
                                    let h = size.height / CGFloat(max(1, s.tracks.count))
                                    for (i, t) in s.tracks.enumerated() {
                                        var path = Path()
                                        for n in t.notes.prefix(128) {
                                            path.addRoundedRect(
                                                in: CGRect(
                                                    x: n.at / s.beats * size.width, y: CGFloat(i) * h,
                                                    width: max(1, n.length / s.beats * size.width),
                                                    height: max(1, h - 1)), cornerSize: CGSize(width: 1, height: 1))
                                        }
                                        ctx.fill(path, with: .color(t.tint.opacity(0.88)))
                                    }
                                }
                                .frame(width: 78, height: 32).padding(6).plate(.well, radius: 6)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.name).font(.ui(13.5, .semibold)).lineLimit(1)
                                    Text(
                                        "\(s.bpm.short) BPM · \(s.meter.label) · \(s.bars) bars · \(s.tracks.count) tracks"
                                    )
                                    .font(.ui(11.5)).foregroundStyle(Color.quiet)
                                }
                                Spacer()
                                if selected == item.id {
                                    Image(systemName: "checkmark").foregroundStyle(Color.lime)
                                }
                            }
                            .padding(9)
                            .plate(
                                selected == item.id ? Color.lime.opacity(0.065) : Color.raised.opacity(0.72),
                                radius: 10, outline: selected == item.id ? Color.lime.opacity(0.48) : .clear
                            )
                            .contentShape(Rectangle()).onTapGesture(count: 2) { studio.choose(item.song) }
                            .onTapGesture { selected = item.id }
                        }
                    }
                    if items.isEmpty { Text("No matching projects").foregroundStyle(Color.quiet).padding(20) }
                }
            }
            .frame(height: 342)
            Line()
            HStack {
                Button("Open file…") {
                    studio.layout.panel = nil
                    studio.openProject()
                }
                .buttonStyle(MainAction(primary: false))
                Spacer()
                Button("Open project") {
                    if let item = items.first(where: { $0.id == selected }) ?? items.first {
                        studio.choose(item.song)
                    }
                }
                .buttonStyle(MainAction()).disabled(items.isEmpty)
            }
        }
        .panelStyle(width: 687)
    }
}
struct HarmonyPanel: View {
    let studio: Studio
    let bar: Int
    @State private var line = ""
    @State private var follow = true
    @State private var repeatNotes = true
    @State private var index = 0
    @State private var error = ""
    private var tokens: [String] {
        line.split(whereSeparator: { $0.isWhitespace || $0 == "|" || $0 == "," }).map(String.init)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            PanelTitle("Harmony & loop", studio.layout)
            HStack {
                Text("One chord per bar").foregroundStyle(Color.quiet)
                Spacer()
                Stepper(
                    value: Binding(get: { max(1, tokens.count) }, set: { resized($0) }), in: 1...Session.maxBars
                ) { Text("\(tokens.count) bars").monospacedDigit() }
                .fixedSize()
            }
            TextField("Dm7 Dm7 Fmaj7 G", text: $line, axis: .vertical).font(.digits(15)).lineLimit(2...5)
                .textFieldStyle(.plain).padding(11).plate(.well)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                    ForEach(tokens.indices, id: \.self) { i in
                        Button {
                            index = i
                        } label: {
                            VStack(spacing: 3) {
                                Text("\(i+1)").font(.digits(10)).foregroundStyle(Color.ghost)
                                Text(tokens[i]).font(.ui(13, .semibold)).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .plate(i == index ? Color.lime.opacity(0.13) : .raised, radius: 7)
                        }
                        .buttonStyle(
                            ControlStyle(
                                active: index == i, base: (try? Chord(tokens[i])) == nil ? .alert : .bright))
                    }
                }
            }
            .frame(maxHeight: 150)
            HStack {
                Menu("Root") {
                    ForEach(Pitch.names, id: \.self) { root in
                        Button(root) { setChord(root: root) }
                    }
                }
                Menu("Quality") {
                    ForEach(Chord.common, id: \.self) { q in Button(q.isEmpty ? "Major" : q) { setChord(suffix: q) }
                    }
                }
                Spacer()
                Button("−1") { shift(-1) }.help("Transpose down one semitone")
                Button("+1") { shift(1) }.help("Transpose up one semitone")
            }
            Toggle("Move pitched notes with chords", isOn: $follow)
            Toggle("Repeat existing parts when extending the loop", isOn: $repeatNotes)
            if !error.isEmpty { Text(error).foregroundStyle(Color.alert).font(.ui(12)) }
            if tokens.count < studio.song.bars {
                Text("Notes beyond bar \(tokens.count) will be removed. You can undo this.").font(.ui(12))
                    .foregroundStyle(Color.quiet)
            }
            HStack {
                Spacer()
                Button("Cancel") { studio.layout.panel = nil }.buttonStyle(MainAction(primary: false))
                Button("Apply") { apply() }.buttonStyle(MainAction()).keyboardShortcut(.defaultAction)
            }
        }
        .panelStyle(width: 530)
        .onAppear {
            line = studio.song.chords.joined(separator: " ")
            index = bar
        }
    }
    func resized(_ count: Int) {
        let base = tokens.isEmpty ? ["C"] : tokens
        line = (0..<count).map { base[$0 % base.count] }.joined(separator: " ")
        index = min(index, count - 1)
    }
    func setChord(root: String? = nil, suffix: String? = nil) {
        guard tokens.indices.contains(index) else { return }
        let current = try? Chord(tokens[index])
        var next = tokens
        next[index] = (root ?? Pitch.names[current?.root ?? 0]) + (suffix ?? current?.quality ?? "")
        line = next.joined(separator: " ")
    }
    func shift(_ delta: Int) { line = tokens.map { (try? Chord($0).offset(delta)) ?? $0 }.joined(separator: " ") }
    func apply() {
        do {
            var next = studio.song
            guard (1...Session.maxBars).contains(tokens.count) else {
                throw StudioError.message("Use 1 to \(Session.maxBars) bars.")
            }
            try next.setChords(tokens, follow: follow, repeatMusic: repeatNotes)
            try studio.apply(next, name: "harmony")
            studio.layout.panel = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct NamePanel: View {
    let studio: Studio
    @State private var text = ""
    var body: some View {
        VStack(spacing: 16) {
            PanelTitle("Rename project", studio.layout)
            TextField("Project title", text: $text).textFieldStyle(.plain).font(.ui(15)).padding(11).plate(.well)
                .onSubmit { save() }
            HStack {
                Spacer()
                Button("Rename") { save() }.buttonStyle(MainAction())
            }
        }
        .panelStyle(width: 375).onAppear { text = studio.song.title }
    }
    func save() {
        let name = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Session.maxTitle))
        if !name.isEmpty {
            studio.edit("rename") { $0.title = name }
            studio.layout.panel = nil
        }
    }
}
