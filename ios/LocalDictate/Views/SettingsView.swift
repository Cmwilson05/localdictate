import SwiftUI

/// Settings (the gear, top left): Clean or Verbatim, then About, which holds the privacy facts,
/// the consent line, the credits and the license. The privacy wording matches the README.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TranscriptStyle.defaultsKey) private var style: TranscriptStyle = .clean

    private static let repo = URL(string: "https://github.com/Cmwilson05/localdictate")!

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Transcripts", selection: $style) {
                        ForEach(TranscriptStyle.allCases, id: \.self) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.title)
                                Text(s.summary).font(.footnote).foregroundStyle(.secondary)
                            }
                            .tag(s)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Transcripts")
                } footer: {
                    Text("A change applies to what's transcribed after it. Recordings you already have keep their text.")
                }

                Section("About") {
                    Text("LocalDictate turns speech into text on this iPhone, with Cohere Transcribe 2.0 Nano. No account, no server, no analytics.")
                    LabeledContent("Version", value: version)
                }

                Section("Privacy") {
                    Text("Speech becomes text on this iPhone. The only time the app uses the network is the one-time model download (about 530 MB) from Hugging Face, which sees that request like any download.")
                    Text("No account, no analytics, no tracking.")
                    Text("Audio is deleted as soon as its transcript is written. A recording that fails or finds no speech keeps its audio for one hour so you can retry it, then that is deleted too.")
                    Text("Transcripts stay until you delete them.")
                    Text("Transcripts are kept out of your iPhone's backups, iCloud Backup included. An iPhone restored from a backup comes back without them.")
                }

                Section("Recording other people") {
                    Text("In many places, recording a conversation needs everyone's consent, and deleting the audio afterward doesn't change that. Dictate your own thoughts, or ask first.")
                }

                Section {
                    credit("Cohere Transcribe 2.0 Nano", "The speech model, by Cohere Labs. Apache 2.0.",
                           "https://huggingface.co/CohereLabs/cohere-transcribe-2.0-nano")
                    credit("The Core ML model", "Cohere's model converted to run on Apple devices, by FluidInference. Apache 2.0.",
                           "https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml")
                    credit("FluidAudio", "The library that runs it, by FluidInference. Apache 2.0, with the licenses of the code it includes in its ThirdPartyLicenses folder.",
                           "https://github.com/FluidInference/FluidAudio")
                    credit("cohere-transcribe-ui", "Simon Willison's project, the starting point. None of its code is included. Apache 2.0.",
                           "https://github.com/simonw/cohere-transcribe-ui")
                } header: {
                    Text("Credits")
                } footer: {
                    Text("LocalDictate isn't made or endorsed by Cohere, FluidInference or Simon Willison.")
                }

                Section("License") {
                    Text("Copyright 2026 Chrys Wilson. Licensed under the Apache License 2.0.")
                    Link("Source code, license and notices", destination: Self.repo)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func credit(_ name: String, _ detail: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
