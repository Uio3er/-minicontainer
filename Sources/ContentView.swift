import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

struct ContentView: View {
    @State private var installedApps: [URL] = []
    @State private var statusMessage: String = "Готов к работе (включите JIT через StikDebug)"
    @State private var showImporter: Bool = false
    
    private var docsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var appsDir: URL { docsDir.appendingPathComponent("Apps") }
    
    var body: some View {
        NavigationView {
            List {
                Section("Установленные приложения") {
                    if installedApps.isEmpty {
                        Text("Список пуст. Нажмите + чтобы добавить .ipa")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(installedApps, id: \.self) { appURL in
                            HStack {
                                Text(appURL.deletingPathExtension().lastPathComponent)
                                    .font(.headline)
                                Spacer()
                                Button("Запустить") {
                                    launchGuest(appURL: appURL)
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                        .onDelete(perform: deleteApp)
                    }
                }
                
                Section("Статус") {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("MiniContainer")
            .toolbar {
                Button(action: { showImporter = true }) {
                    Image(systemName: "plus")
                }
            }
            .onAppear(perform: reloadApps)
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.item],
                allowsMultipleSelection: false
            ) { result in
                handleFileImport(result)
            }
        }
    }
    
    private func reloadApps() {
        try? FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        let contents = (try? FileManager.default.contentsOfDirectory(at: appsDir, includingPropertiesForKeys: nil)) ?? []
        installedApps = contents.filter { $0.pathExtension == "app" }
    }
    
    private func handleFileImport(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let selectedURL = urls.first else { return }
        guard selectedURL.startAccessingSecurityScopedResource() else { return }
        defer { selectedURL.stopAccessingSecurityScopedResource() }
        
        do {
            try installIPA(from: selectedURL)
        } catch {
            statusMessage = "Ошибка: \(error.localizedDescription)"
        }
    }
    
    private func installIPA(from ipaURL: URL) throws {
        statusMessage = "Распаковка .ipa..."
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        
        try FileManager.default.unzipItem(at: ipaURL, to: tempDir)
        let payloadDir = tempDir.appendingPathComponent("Payload")
        let items = try FileManager.default.contentsOfDirectory(at: payloadDir, includingPropertiesForKeys: nil)
        guard let appBundle = items.first(where: { $0.pathExtension == "app" }) else {
            statusMessage = "Внутри архива не найден .app"
            return
        }
        
        let pluginsDir = appBundle.appendingPathComponent("PlugIns")
        try? FileManager.default.removeItem(at: pluginsDir)
        
        if let execName = Bundle(url: appBundle)?.infoDictionary?["CFBundleExecutable"] as? String {
            let binaryPath = appBundle.appendingPathComponent(execName).path
            guard ContainerEngine.patchBinary(toDylib: binaryPath) else {
                statusMessage = "Не удалось пропатчить Mach-O заголовок"
                return
            }
        }
        
        let destURL = appsDir.appendingPathComponent(appBundle.lastPathComponent)
        try? FileManager.default.removeItem(at: destURL)
        try FileManager.default.moveItem(at: appBundle, to: destURL)
        
        reloadApps()
        statusMessage = "Установлено: \(destURL.lastPathComponent)"
    }
    
    private func launchGuest(appURL: URL) {
        statusMessage = "Запуск \(appURL.lastPathComponent)..."
        do {
            try ContainerEngine.launchApp(atPath: appURL.path)
        } catch {
            statusMessage = "Ошибка запуска: \(error.localizedDescription)"
        }
    }
    
    private func deleteApp(at offsets: IndexSet) {
        for index in offsets {
            try? FileManager.default.removeItem(at: installedApps[index])
        }
        reloadApps()
    }
}
