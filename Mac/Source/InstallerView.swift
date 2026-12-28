import SwiftUI

@MainActor
private final class Sharing: ObservableObject {
    @Published var text: String?
    @Published var active = false
    @Published var error: String?
    private var server: APKServer?
    private var current = UUID()
    private var installer: URL? { Bundle.main.url(forResource: "ScreenRelay-TV", withExtension: "apk") }

    func save() {
        error = nil
        guard let installer else { error = "Установщик отсутствует в этой сборке."; return }
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = "ScreenRelay-TV.apk"
        dialog.title = "Сохранить приложение для Android TV"
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do { try Data(contentsOf: installer).write(to: url, options: .atomic) }
        catch { self.error = "Не удалось сохранить APK. Проверьте доступ к папке." }
    }

    func start() {
        stop()
        error = nil
        guard let installer, let bytes = try? Data(contentsOf: installer) else {
            error = "В этой сборке нет APK. Используйте отдельный файл для ТВ."
            return
        }
        let addresses = LocalNetwork.addresses
        guard !addresses.isEmpty else { error = "Подключите Mac к локальной сети."; return }
        let id = current
        let host = APKServer(apk: bytes) { [weak self] result in
            DispatchQueue.main.async {
                guard let self, self.current == id else { return }
                switch result {
                case .success:
                    self.text = addresses.map { "http://" + $0 + ":8787/tv.apk" }.joined(separator: "\n")
                case .failure:
                    self.stop()
                    self.error = "Не удалось открыть порт 8787. Проверьте доступ к локальной сети."
                }
            }
        }
        active = true
        server = host
        host.start()
    }

    func stop() {
        current = UUID()
        server?.stop()
        server = nil
        text = nil
        active = false
    }
}

struct InstallerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var sharing = Sharing()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Установка на Android TV").font(.system(size: 22, weight: .bold))
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("С флешки").font(.headline)
            Text("Сохраните APK на USB-накопитель. Подключите его к телевизору и откройте файл через файловый менеджер.")
            Button { sharing.save() } label: {
                Label("Сохранить APK…", systemImage: "externaldrive")
            }.controlSize(.large)
            Divider()
            Text("По локальной сети").font(.headline)
            Text("В домашней сети откройте временную ссылку в загрузчике или браузере на ТВ. Она работает, пока открыто это окно. По ссылке доступен только APK.")
            if let text = sharing.text {
                ScrollView {
                    Text(text).font(.system(size: 16, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.accent).textSelection(.enabled).lineSpacing(6)
                }.frame(height: min(74, CGFloat(text.components(separatedBy: "\n").count * 25)))
            }
            if sharing.active {
                Button("Закрыть доступ к APK") { sharing.stop() }.controlSize(.large)
            } else {
                Button("Создать временную ссылку") { sharing.start() }.controlSize(.large)
            }
            if let error = sharing.error { Text(error).foregroundStyle(Theme.warning) }
            Text("Если телевизор запросит разрешение на установку, дайте его выбранному приложению на время установки.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
        }
        .lineSpacing(3).font(.system(size: 14)).padding(24).frame(width: 472)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.base).foregroundStyle(Theme.ink).environment(\.colorScheme, .dark)
        .onDisappear { sharing.stop() }
    }
}
