import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation
import ZSign

struct ContentView: View {
    @State private var installedApps: [URL] = []
    @State private var statusMessage: String = "Готов к работе"
    @State private var p12Password: String = ""
    @State private var showP12Importer: Bool = false
    @State private var showIPAImporter: Bool = false
    
    private var docsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var appsDir: URL { docsDir.appendingPathComponent("Apps") }
    private var p12URL: URL { docsDir.appendingPathComponent("cert.p12") }
    
    var body: some View {
        NavigationView {
            List {
                Section("1. Сертификат AltStore (для запуска без JIT)") {
                    Button(FileManager.default.fileExists(atPath: p12URL.path) ? "✅ Сертификат .p12 загружен" : "Загрузить AltStoreSigningCertificate.p12") {
                        showP12Importer = true
                    }
                    SecureField("Пароль от .p12 (оставьте пустым)", text: $p12Password)
                }
                
                Section("2. Установленные приложения") {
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
                Button(action: { showIPAImporter = true }) {
                    Image(systemName: "plus")
                }
            }
            .onAppear(perform: reloadApps)
            .fileImporter(isPresented: $showP12Importer, allowedContentTypes: [.item]) { result in
                if case .success(let urls) = result, let url = urls.first, url.startAccessingSecurityScopedResource() {
                    defer { url.stopAccessingSecurityScopedResource() }
                    try? FileManager.default.removeItem(at: p12URL)
                    try? FileManager.default.copyItem(at: url, to: p12URL)
                    statusMessage = "Сертификат .p12 сохранён"
                }
            }
            .fileImporter(isPresented: $showIPAImporter, allowedContentTypes: [.item]) { result in
                if case .success(let urls) = result, let url = urls.first, url.startAccessingSecurityScopedResource() {
                    defer { url.stopAccessingSecurityScopedResource() }
                    do {
                        try installIPA(from: url)
                    } catch {
                        statusMessage = "Ошибка: \(error.localizedDescription)"
                    }
                }
            }
        }
    }
    
    private func reloadApps() {
        try? FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        let contents = (try? FileManager.default.contentsOfDirectory(at: appsDir, includingPropertiesForKeys: nil)) ?? []
        installedApps = contents.filter { $0.pathExtension == "app" }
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
        
        if FileManager.default.fileExists(atPath: p12URL.path),
           let embeddedProvision = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") {
            statusMessage = "Подпись через ZSign..."
            let code = zsign(payloadDir.path, p12URL.path, p12URL.path, embeddedProvision.path, p12Password)
            if code != 0 {
                statusMessage = "Ошибка подписи ZSign (код \(code))"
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
