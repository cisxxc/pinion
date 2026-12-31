import SwiftUI
import UniformTypeIdentifiers

/// What can be chosen in a file picker. Everything else is greyed out.
enum PickableFiles: CaseIterable {
    case apps, mods, certificate, profile, backup, picture, folder

    var extensions: [String] {
        switch self {
        case .apps: ["ipa", "tipa"]
        case .mods: ["dylib", "deb", "zip"]
        case .certificate: ["p12", "pfx"]
        case .profile: ["mobileprovision"]
        case .backup: ["pinion"]
        case .picture, .folder: []
        }
    }

    /// Other apps can have names of their own for the same kinds of file, and iOS goes by just one of them. So these are all of
    /// the names that this device knows, as a file that goes by another one couldn't be chosen.
    var types: [UTType] {
        switch self {
        case .picture: [.image]
        case .folder: [.folder]
        default:
            Array(Set(extensions.flatMap { name in
                UTType.types(tag: name, tagClass: .filenameExtension, conformingTo: nil) + [UTType(filenameExtension: name)].compactMap(\.self)
            }))
        }
    }
}

/// Asks iOS for a copy of the chosen file. SwiftUI's `fileImporter` asks for the original instead, which
/// iOS refuses without saying so when an app was signed with a profile made for another app's identifier.
private struct FilePicker: UIViewControllerRepresentable {
    let files: PickableFiles
    let onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        // A folder can't be a copy, as things are to go into it.
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: files.types, asCopy: files != .folder)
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
    func filePicker(isPresented: Binding<Bool>, for files: PickableFiles, onPick: @escaping (URL) -> Void) -> some View {
        modifier(FilePickerModifier(isPresented: isPresented, files: files, onPick: onPick))
    }
}

private struct FilePickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let files: PickableFiles
    let onPick: (URL) -> Void
    @State private var picked: URL?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            if let url = picked {
                picked = nil
                onPick(url)
            }
        } content: {
            FilePicker(files: files) {
                picked = $0
                isPresented = false
            }
            .ignoresSafeArea()
        }
    }
}
