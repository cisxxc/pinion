import SwiftUI
import UniformTypeIdentifiers

/// Asks iOS for a copy of the chosen file. SwiftUI's `fileImporter` asks for the original instead, which
/// iOS refuses without saying so when an app was signed with a profile made for another app's identifier.
private struct FilePicker: UIViewControllerRepresentable {
    var isForFolder = false
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // Any file, as iOS can grey out kinds it doesn't know. What's chosen is checked afterwards.
        // A folder can't be a copy, as things are to go into it.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: isForFolder ? [.folder] : [.item], asCopy: !isForFolder)
        picker.delegate = context.coordinator
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { onPick(url) }
        }
    }
}

extension View {
    /// - Parameter onPick: Runs once the picker has gone, so that it can show something else.
    func filePicker(isPresented: Binding<Bool>, forFolder: Bool = false, onPick: @escaping (URL) -> Void) -> some View {
        modifier(FilePickerModifier(isPresented: isPresented, isForFolder: forFolder, onPick: onPick))
    }
}

private struct FilePickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let isForFolder: Bool
    let onPick: (URL) -> Void
    @State private var picked: URL?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            if let url = picked {
                picked = nil
                onPick(url)
            }
        } content: {
            FilePicker(isForFolder: isForFolder) {
                picked = $0
                isPresented = false
            }
            .ignoresSafeArea()
        }
    }
}
