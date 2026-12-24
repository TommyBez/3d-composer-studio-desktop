import Music
import SwiftUI

struct Preferences: View {
    @Bindable var studio: Studio
    @State private var key = ""
    @State private var hasKey = false
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            PanelTitle("Settings", studio.layout)
            Text("RECORDING").subhead()
            Picker("Microphone", selection: $studio.microphoneID) {
                Text("System default").tag("")
                ForEach(Microphone.inputs, id: \.uniqueID) { m in Text(m.localizedName).tag(m.uniqueID) }
            }
            Toggle("Fit sung melodies to chord tones", isOn: $studio.followChords)
            HStack {
                Text("Recording offset")
                Spacer()
                Text(String(format: "%+.0f ms", studio.inputCorrection)).monospacedDigit()
                    .foregroundStyle(Color.quiet)
                Stepper("", value: $studio.inputCorrection, in: -250...250, step: 5).labelsHidden()
                Button("Reset") { studio.inputCorrection = 0 }
            }
            Line()
            Text("PRIVACY").subhead()
            Text(
                "Record keeps takes on this Mac. Voice commands are transcribed online, including background audio. Requests include the score, track names and mix."
            )
            .font(.ui(12)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            if Credentials.local == nil {
                if hasKey {
                    Button("Remove key from Keychain") {
                        do {
                            try Credentials.forget()
                            hasKey = false
                        } catch { self.error = error.localizedDescription }
                    }
                } else {
                    HStack {
                        SecureField("Vercel AI Gateway key", text: $key).textFieldStyle(.roundedBorder)
                        Button("Save to Keychain") {
                            do {
                                try Credentials.store(key)
                                key = ""
                                hasKey = true
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }
            }
            if !error.isEmpty { Text(error).font(.ui(12)).foregroundStyle(Color.alert) }
            HStack {
                Spacer()
                Button("Done") { studio.layout.panel = nil }.buttonStyle(MainAction())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .panelStyle(width: 505).onAppear { hasKey = (try? Credentials.resolve()) != nil }
    }
}
