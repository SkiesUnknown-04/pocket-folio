import SwiftUI
import PhotosUI
import VisionKit

/// Paste a message, pick a photo or screenshot, or scan a receipt. The iPhone reads it and fills the form.
struct FillFromSource: View {
    let forSubscription: Bool
    let onRead: (ReadResult) -> Void

    @State private var photo: PhotosPickerItem?
    @State private var scanning = false
    @State private var reading = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                PasteButton(payloadType: String.self) { strings in
                    let text = strings.joined(separator: "\n")
                    Task { @MainActor in await read(text) }
                }
                .buttonBorderShape(.capsule)
                .labelStyle(.titleAndIcon)

                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Photo", systemImage: "photo")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)

                if VNDocumentCameraViewController.isSupported {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan", systemImage: "doc.viewfinder")
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                }
            }
            .font(.subheadline.weight(.semibold))

            if reading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Reading it on your iPhone…").font(.footnote).foregroundStyle(.secondary)
                }
            } else if let message {
                Text(message).font(.footnote).foregroundStyle(Color.pfWarn)
            }
        }
        .padding(.vertical, 4)
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task { @MainActor in
                reading = true
                message = nil
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    let text = await Reader.text(in: image)
                    await read(text)
                } else {
                    reading = false
                    message = "That photo couldn’t be opened."
                }
                photo = nil
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            DocumentScanner { image in
                scanning = false
                guard let image else { return }
                Task { @MainActor in
                    reading = true
                    let text = await Reader.text(in: image)
                    await read(text)
                }
            }
            .ignoresSafeArea()
        }
    }

    @MainActor
    private func read(_ text: String) async {
        reading = true
        message = nil
        let result = await Reader.read(text, forSubscription: forSubscription)
        reading = false
        if result.isEmpty {
            message = "Couldn’t find anything to fill in. Try a clearer photo, or type it in."
        } else {
            onRead(result)
            if !result.warning.isEmpty { message = result.warning }
        }
    }
}

/// The iPhone's document scanner: crops a receipt or invoice neatly.
struct DocumentScanner: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: (UIImage?) -> Void

        init(done: @escaping (UIImage?) -> Void) {
            self.done = done
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFinishWith scan: VNDocumentCameraScan) {
            done(scan.pageCount > 0 ? scan.imageOfPage(at: 0) : nil)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            done(nil)
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController,
                                          didFailWithError error: Error) {
            done(nil)
        }
    }
}

/// A light tint on fields the app filled in, so they're easy to check.
extension View {
    func filledHighlight(_ isFilled: Bool) -> some View {
        listRowBackground(isFilled ? Color.pfAccent.opacity(0.1) : nil)
    }
}
