import AVFoundation
import Combine
import SwiftUI

@main
struct VaultMemoApp: App {
    var body: some Scene {
        WindowGroup { CaptureView() }
    }
}

struct CaptureView: View {
    private enum Sheet: String, Identifiable {
        case folder, pro
        var id: Self { self }
    }
    @StateObject private var capture = VoiceCapture()
    @StateObject private var access = ProAccess()
    @State private var vault = VaultFolder()
    @AppStorage("exportAsTasks") private var tasks = false
    @State private var folderName: String?
    @State private var sheet: Sheet?
    @State private var saving = false
    @State private var saveAfterSelection = false
    @State private var launched = false
    @State private var toast: String?
    @State private var saveCount = 0
    @FocusState private var editing: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    private var busy: Bool { capture.phase != .idle || saving }
    private var recordLabel: String {
        switch capture.phase {
        case .idle: "Record"
        case .preparing: "Preparing…"
        case .recording: "Stop"
        case .finishing: "Finishing…"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(capture.phase == .recording ? "Live transcript" : "Transcript",
                              systemImage: "waveform").font(.headline)
                        TextEditor(text: $capture.text)
                            .focused($editing)
                            .frame(minHeight: 160)
                            .scrollContentBackground(.hidden)
                            .padding(8)
                            .background(.background, in: RoundedRectangle(cornerRadius: 14))
                            .disabled(busy)
                            .accessibilityLabel("Memo transcript")
                    }
                    Button {
                        editing = false
                        if capture.phase == .recording { capture.stop() }
                        else { Task { await capture.start() } }
                    } label: {
                        Label(recordLabel, systemImage: capture.phase == .recording ? "stop.fill" : "mic.fill")
                            .font(.title3.bold()).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(capture.phase == .recording ? .red : .accentColor)
                    .disabled(saving || capture.phase == .preparing || capture.phase == .finishing)

                    if let message = capture.message {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(message).font(.callout).foregroundStyle(.secondary)
                            if capture.needsSettings {
                                Button("Open Settings") {
                                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                                }
                            }
                        }
                    }

                    VStack(spacing: 14) {
                        Toggle("Task checkboxes", isOn: $tasks)
                        Divider()
                        Button {
                            saveAfterSelection = false
                            sheet = .folder
                        } label: {
                            HStack {
                                Label(folderName ?? "Choose vault folder", systemImage: "folder")
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote)
                            }
                        }
                        .accessibilityHint("Choose a folder in Files")
                    }
                    .padding().background(.background, in: RoundedRectangle(cornerRadius: 14))
                    .disabled(busy)

                    VStack(spacing: 8) {
                        Button {
                            Task { await save() }
                        } label: {
                            Label(saving ? "Saving…" : "Save to vault", systemImage: "square.and.arrow.down")
                                .font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.bordered)
                        .disabled(busy || capture.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Text(access.isPro ? "VaultMemo Pro" : "\(access.remaining) of \(ProAccess.allowance) free saves left")
                            .foregroundStyle(.secondary).font(.footnote)
                    }
                }
                .padding().frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("VaultMemo")
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                if editing {
                    ToolbarItem(placement: .keyboard) {
                        Button("Done") { editing = false }
                    }
                }
            }
            .sheet(item: $sheet) { item in
                switch item {
                case .folder:
                    FolderPicker { url in
                        sheet = nil
                        let resume = saveAfterSelection
                        saveAfterSelection = false
                        guard let url else { return }
                        Task {
                            do {
                                try await vault.select(url)
                                folderName = url.lastPathComponent
                                if resume { await save() }
                            } catch { capture.message = error.localizedDescription }
                        }
                    }
                case .pro: Paywall(access: access)
                }
            }
            .overlay(alignment: .top) {
                if let toast {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(.callout.bold()).padding(.horizontal).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.horizontal).allowsHitTesting(false)
                }
            }
            .sensoryFeedback(.success, trigger: saveCount)
            .sensoryFeedback(.start, trigger: capture.phase) { _, phase in phase == .recording }
            .task(id: saveCount) {
                guard saveCount > 0 else { return }
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { toast = nil }
            }
            .task {
                guard !launched else { return }
                launched = true
                do { folderName = try await vault.name() }
                catch { capture.message = error.localizedDescription }
                if capture.text.isEmpty && scenePhase != .background { await capture.start() }
            }
            .task { await access.refresh() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { capture.interrupt() }
                if phase == .active { Task { await access.refresh() } }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
                if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                    == AVAudioSession.InterruptionType.began.rawValue { capture.interrupt() }
            }
            .onChange(of: access.isPro) { _, pro in
                if pro && sheet == .pro { sheet = nil }
            }
        }
    }

    @MainActor
    private func save() async {
        guard !busy else { return }
        editing = false
        saving = true
        defer { saving = false }
        await access.refresh()
        guard access.canSave else { sheet = .pro; return }
        guard folderName != nil else {
            saveAfterSelection = true
            sheet = .folder
            return
        }
        do {
            let free = !access.isPro
            _ = try await vault.save(capture.text, tasks: tasks)
            if free { access.recordFreeSave() }
            capture.text = ""
            capture.message = nil
            toast = "Saved to \(folderName ?? "vault")"
            UIAccessibility.post(notification: .announcement, argument: toast)
            saveCount += 1
        } catch {
            capture.message = "\(error.localizedDescription) Your transcript is still here."
        }
    }
}
