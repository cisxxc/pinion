import SwiftUI

struct AutomaticBackupsView: View {
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var repeated = ""
    @State private var isPicking = false
    @State private var problem: String?

    var body: some View {
        let backups = model.backups
        Form {
            if backups.isOn {
                Section {
                    LabeledContent("Last Backup") { if let last = backups.last { Text(last, format: .dateTime.day().month().hour().minute()) } else { Text("None yet") } }
                    if backups.isWorking {
                        Label { Text("Making the file") } icon: { ProgressView() }
                    } else {
                        Button("Back Up Now", systemImage: "arrow.clockwise") { Task { await backups.run(model) } }
                    }
                } footer: {
                    if let problem = backups.problem { Text(problem).foregroundStyle(.red) } else {
                        Text("Once a week, when you open Pinion or it checks for updates. It has everything but the apps themselves.")
                    }
                }
                Section {
                    LabeledContent("Also Save To") { Text(backups.folderName ?? String(localized: "Nowhere else")) }
                    Button(backups.folderName == nil ? "Choose a Folder" : "Choose Another Folder", systemImage: "folder") { isPicking = true }
                    if backups.folderName != nil { Button("Stop Saving There", role: .destructive) { backups.forgetFolder() } }
                } header: {
                    Text("Folder")
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) } else {
                        Text("Choose one in iCloud Drive, so that you still have your backup if you lose this device. The last four are kept.")
                    }
                }
                if !backups.all.isEmpty {
                    Section {
                        ForEach(backups.all, id: \.self) { url in
                            HStack {
                                Button(url.deletingPathExtension().lastPathComponent) { model.open(url) }.tint(.primary)
                                Spacer()
                                ShareLink(item: url) { Label("Save or Share", systemImage: "square.and.arrow.up") }.labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                            .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { backups.remove(url) } }
                        }
                    } header: {
                        Text("Kept in Pinion")
                    } footer: {
                        Text("These go away if you delete Pinion. Tap one to restore it.")
                    }
                }
                Section { Button("Turn Off", role: .destructive) { backups.turnOff() } }
            } else {
                Section {
                    SecureField("Password", text: $password).textContentType(.newPassword)
                    SecureField("Password Again", text: $repeated).textContentType(.newPassword)
                } footer: {
                    if !repeated.isEmpty, password != repeated {
                        Text("The passwords aren’t the same.").foregroundStyle(.red)
                    } else {
                        Text("At least 8 characters. Write it down somewhere else: you need it to restore a backup on another device, and nobody can recover it.")
                    }
                }
                Section {
                    Button("Turn On") {
                        do {
                            try backups.turnOn(password: password)
                            (password, repeated) = ("", "")
                            Task { await backups.run(model) }
                        } catch {
                            problem = error.said
                        }
                    }
                    .disabled(password.count < 8 || password != repeated)
                } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) } else { Text("Pinion then makes an encrypted backup every week, with your certificates, sources, mods and how your apps are set up.") }
                }
            }
        }
        .navigationTitle("Automatic Backups")
        .navigationBarTitleDisplayMode(.inline)
        .filePicker(isPresented: $isPicking, forFolder: true) { folder in
            do {
                try backups.use(folder)
                problem = nil
                Task { await backups.run(model) }
            } catch {
                problem = error.said
            }
        }
    }
}
