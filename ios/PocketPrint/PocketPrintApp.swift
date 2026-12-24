import SwiftUI
import PhotosUI
import UIKit
import AppIntents

private enum SharedPhoto {
    static let notification = Notification.Name("PocketPrintSharedPhoto")
    static func url() throws -> URL {
        let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                    appropriateFor: nil, create: true)
        return directory.appendingPathComponent("pending-photo")
    }
}

struct OpenPhotoIntent: AppIntent {
    static var title: LocalizedStringResource = "Open photo in Pocket Print"
    static var description = IntentDescription("Send a shared image to Pocket Print for preview, then print when ready.")
    static var openAppWhenRun = true

    @Parameter(title: "Image") var image: IntentFile

    func perform() async throws -> some IntentResult {
        let url = image.fileURL
        let accessed = url?.startAccessingSecurityScopedResource() ?? false
        defer { if accessed { url?.stopAccessingSecurityScopedResource() } }
        let data = image.data
        guard UIImage(data: data) != nil else { throw CocoaError(.fileReadCorruptFile) }
        try data.write(to: SharedPhoto.url(), options: .atomic)
        await MainActor.run { NotificationCenter.default.post(name: SharedPhoto.notification, object: nil) }
        return .result()
    }
}

@main
struct PocketPrintApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @StateObject private var printer = Printer()
    @Environment(\.scenePhase) private var scenePhase
    @State private var selected: PhotosPickerItem?
    @State private var source: UIImage?
    @State private var rendered: RenderedPhoto?
    @State private var brightness: Double = 0
    @State private var contrast: Double = 0
    @State private var dither = true
    @State private var errorMessage: String?
    @State private var loading = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Printer") {
                    Label(printer.status, systemImage: printer.ready ? "printer.fill" : "printer")
                        .foregroundStyle(printer.ready ? Color.primary : Color.secondary)
                    Button(printer.ready ? "Disconnect" : "Connect printer") {
                        if printer.ready { printer.disconnect() } else { printer.connect() }
                    }
                    .disabled(printer.connecting || printer.printing)
                }
                Section("Photo") {
                    PhotosPicker(selection: $selected, matching: .images) {
                        Label(source == nil ? "Choose photo" : "Change photo", systemImage: "photo.on.rectangle")
                    }
                    .disabled(printer.printing || loading)
                    if loading { ProgressView("Opening photo…") }
                    if let rendered {
                        Image(uiImage: rendered.preview)
                            .resizable().interpolation(.none).scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 480)
                            .padding(12).background(Color(white: 0.91), in: RoundedRectangle(cornerRadius: 10))
                        Text("48 × \(Double(rendered.rows)/8, specifier: "%.1f") mm")
                            .font(.caption).foregroundStyle(.secondary)
                        Toggle("Photo dithering", isOn: $dither)
                        VStack(alignment: .leading) {
                            Text("Brightness: \(Int(brightness))")
                            Slider(value: $brightness, in: -80...80, step: 1)
                        }
                        VStack(alignment: .leading) {
                            Text("Contrast: \(Int(contrast))")
                            Slider(value: $contrast, in: -60...100, step: 1)
                        }
                        Button("Reset adjustments") { brightness = 0; contrast = 0; dither = true; updatePreview() }
                    }
                    if let errorMessage { Text(errorMessage).foregroundStyle(.red).font(.caption) }
                }
                .disabled(printer.printing)
                Section {
                    Button {
                        if let rendered { printer.printRaster(rendered.raster) }
                    } label: {
                        Label("Print photo", systemImage: "printer.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                    }
                    .disabled(!printer.ready || rendered == nil || printer.printing || loading)
                    if printer.printing {
                        ProgressView(value: printer.progress)
                        Text("Keep Pocket Print open while sending.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    DisclosureGroup("Diagnostics") {
                        Button("Print test strip") { if let raster = Rasterizer.test() { printer.printRaster(raster) } }
                            .disabled(!printer.ready || printer.printing)
                        Text(printer.diagnostics.joined(separator: "\n"))
                            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Pocket Print")
            .onChange(of: selected) { _, item in
                guard let item else { return }
                loading = true
                Task {
                    defer { loading = false }
                    do {
                        guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                        setPhoto(data)
                    } catch { errorMessage = error.localizedDescription }
                }
            }
            .onChange(of: brightness) { _, _ in updatePreview() }
            .onChange(of: contrast) { _, _ in updatePreview() }
            .onChange(of: dither) { _, _ in updatePreview() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { importSharedPhoto() } }
            .onChange(of: printer.printing) { _, active in if !active { importSharedPhoto() } }
            .onReceive(NotificationCenter.default.publisher(for: SharedPhoto.notification)) { _ in importSharedPhoto() }
            .onAppear { importSharedPhoto() }
        }
    }
    private func setPhoto(_ data: Data) {
        guard let image = UIImage(data: data) else { errorMessage = "Unable to open image"; return }
        errorMessage = nil; source = image; updatePreview()
    }
    private func updatePreview() {
        guard let source else { return }
        rendered = Rasterizer.render(source, brightness: brightness, contrast: contrast, dither: dither)
        if rendered == nil { errorMessage = "Unable to prepare image" }
    }
    private func importSharedPhoto() {
        guard !printer.printing, let url = try? SharedPhoto.url(),
              let data = try? Data(contentsOf: url) else { return }
        try? FileManager.default.removeItem(at: url)
        setPhoto(data)
    }
}
