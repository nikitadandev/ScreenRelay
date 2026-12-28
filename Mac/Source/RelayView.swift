import SwiftUI

struct RelayView: View {
    @ObservedObject var model: RelayModel
    @State private var installer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "rectangle.on.rectangle").font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Theme.accent).accessibilityHidden(true)
                Text("ScreenRelay").font(.system(size: 18, weight: .semibold))
                Spacer()
                if model.phase == .idle {
                    Button { installer = true } label: {
                        Label("Установить на ТВ", systemImage: "arrow.down.to.line")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent)
                            .padding(.vertical, 7).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    Label("Локальная сеть", systemImage: "network")
                        .foregroundStyle(Theme.secondary).font(.system(size: 13))
                }
            }.frame(height: 32)
            Spacer(minLength: 8)
            switch model.phase {
            case .idle: settings
            case .opening: busy("Открываем подключение…")
            case .waiting: waiting
            case .pairing: pairing
            case .starting: busy(model.extended ? "Создаём второй монитор…" : "Запускаем трансляцию…")
            case .live: streaming
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 26).padding(.top, 9)
        .frame(width: 534, height: 595)
        .background(Theme.base.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .tint(Theme.accent)
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $installer) { InstallerView() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            model.updateDisplays()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.addresses = LocalNetwork.addresses
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
            if model.phase != .idle { model.stop("Mac перешёл в режим сна. Подключите ТВ заново.") }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in
            if model.phase != .idle { model.stop("Сеанс пользователя завершён.") }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 30, weight: .bold)).kerning(-0.55)
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: 14)).foregroundStyle(Theme.secondary)
            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }

    private var line: some View { Rectangle().fill(Theme.divider).frame(height: 1) }

    private func row<V: View>(_ symbol: String, _ name: String, @ViewBuilder _ item: () -> V) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(Theme.secondary)
                .font(.system(size: 16)).accessibilityHidden(true)
            Text(name).font(.system(size: 14, weight: .medium)).fixedSize()
            Spacer(minLength: 8)
            item()
        }.frame(height: model.extended ? 48 : 42)
    }

    private var displayPicker: some View {
        row("display", "Экран") {
                    Picker("Экран", selection: $model.screenID) {
                        ForEach(model.displays) { screen in Text(screen.name).tag(screen.id) }
                    }.labelsHidden().frame(width: 251).help(model.sourceLabel)
        }
    }

    private var scalingPicker: some View {
        row("aspectratio", "Масштаб") {
                    Picker("Масштаб", selection: $model.sizing) {
                        Text("Вписать").tag(Sizing.fit)
                        Text("Растянуть").tag(Sizing.stretch)
                        Text("Обрезать").tag(Sizing.crop)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                     .help("Вписать — весь экран с полями. Растянуть — весь экран без полей. Обрезать — заполнить ТВ с сохранением пропорций.")
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 0) {
                VStack(alignment: .leading, spacing: 9) {
                    title(model.extended ? "Телевизор как\nвторой монитор" : "Экран Mac\nна Android TV")
                    hint(model.extended ? "Отдельный рабочий стол\n1920 × 1080 справа от Mac." : "Подключите оба устройства\nк одной локальной сети.")
                }
                Spacer()
                Devices().frame(width: 190)
            }.frame(height: model.extended ? 167 : 130)
            Spacer(minLength: 6)
            VStack(spacing: 0) {
                row("rectangle.on.rectangle", "Режим") {
                    Picker("Режим", selection: $model.extended) {
                        Text("Второй монитор").tag(true)
                        Text("Повтор экрана").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                line
                if !model.extended {
                    displayPicker
                    line
                }
                row("rectangle.expand.vertical", "Качество видео") {
                    Picker("Разрешение", selection: $model.width) {
                        Text("540p").tag(960)
                        Text("720p").tag(1280)
                        Text("1080p").tag(1920)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 249, alignment: .trailing)
                }
                line
                row("speedometer", "Частота кадров") {
                    Picker("Частота кадров", selection: $model.fps) {
                        Text("30 кадр/с").tag(30)
                        Text("60 кадр/с").tag(60)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 249, alignment: .trailing)
                }
                line
                if !model.extended {
                    scalingPicker
                    line
                }
                row("speaker.wave.2", "Системный звук") {
                    Toggle("Системный звук", isOn: $model.sound).labelsHidden().toggleStyle(.switch)
                }
            }.padding(.horizontal, 16).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 8)
            if let message = model.notice {
                HStack(spacing: 8) {
                    Image(systemName: model.isProblem ? "exclamationmark.triangle" : "info.circle")
                    Text(message).font(.system(size: 13)).lineLimit(3).help(message)
                    if model.needsPermission {
                        Button("Настройки") { model.openPrivacy() }.buttonStyle(.bordered)
                    }
                }.foregroundStyle(model.isProblem ? Theme.warning : Theme.secondary).frame(minHeight: 34)
            } else {
                Label(model.extended ? "Экран появится после сверки кода и исчезнет при отключении." : "Показ начнётся после сверки кода на телевизоре.", systemImage: "lock")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary).frame(height: 32)
            }
            Spacer(minLength: 8)
            Button(action: model.prepare) {
                Label("Подготовить трансляцию", systemImage: "tv")
            }.buttonStyle(ActionButton()).keyboardShortcut(.defaultAction)
                .disabled(model.displays.isEmpty)
        }
    }

    private var waiting: some View {
        VStack(spacing: 13) {
            Devices().frame(width: 210)
            title("Подключите телевизор")
            hint("Откройте ScreenRelay на Android TV и выберите этот Mac. Если его нет в списке, введите IP-адрес.").multilineTextAlignment(.center)
            Spacer(minLength: 4)
            VStack(spacing: 0) {
                row("laptopcomputer", "Имя Mac") {
                    Text(model.computerName).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                line
                row("network", "IP-адрес") {
                    if model.addresses.isEmpty {
                        Text("Проверьте сеть").foregroundStyle(Theme.warning)
                    } else if model.addresses.count == 1 {
                        Text(model.addresses[0]).font(.system(size: 16, weight: .medium, design: .monospaced))
                            .textSelection(.enabled).foregroundStyle(Theme.accent)
                    } else {
                        Menu(model.addresses[0]) {
                            ForEach(model.addresses, id: \.self) { ip in
                                Button(ip) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ip, forType: .string) }
                            }
                        }.fixedSize().help("Нажмите на адрес, чтобы скопировать его")
                    }
                    Button { model.addresses = LocalNetwork.addresses } label: {
                        Image(systemName: "arrow.clockwise").padding(5)
                    }.accessibilityLabel("Обновить адреса").buttonStyle(.plain)
                }
            }.padding(.horizontal, 16).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 4)
            cancel
        }
    }

    private var pairing: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield").font(.system(size: 45)).foregroundStyle(Theme.accent)
            title("Сверьте код на ТВ")
            hint("Подтверждайте показ, только если все шесть цифр на вашем телевизоре совпадают.").multilineTextAlignment(.center)
            Text(String(model.code.prefix(3)) + " " + String(model.code.suffix(3)))
                .font(.system(size: 58, weight: .bold, design: .monospaced)).foregroundStyle(Theme.accent)
                .accessibilityLabel(model.code.map(String.init).joined(separator: " "))
                .frame(maxWidth: .infinity, minHeight: 100).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            Text("Android TV  •  " + model.peer).lineLimit(1).truncationMode(.middle).foregroundStyle(Theme.secondary)
            Spacer(minLength: 4)
            hint((model.extended ? "Телевизор станет отдельным монитором справа." : "На ТВ будут видны весь экран и уведомления.") +
                 (model.sound ? " Будет слышен весь системный звук Mac." : " Звук выключен.")).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Отклонить") { model.stop() }
                    .buttonStyle(ActionButton(fill: Theme.panel, ink: Theme.ink)).frame(width: 134)
                Button("Код совпадает, начать показ", action: model.confirm).buttonStyle(ActionButton())
            }
        }
    }

    private var streaming: some View {
        VStack(spacing: 14) {
            if model.extended {
                Image(systemName: "arrow.right.to.line").font(.system(size: 36)).foregroundStyle(Theme.accent)
                hint("Перетащите окно за правый край рабочего стола, чтобы показать его на телевизоре.").multilineTextAlignment(.center)
            } else { Devices().frame(width: 203) }
            title(model.extended ? "Второй монитор активен" : "Идёт трансляция")
            Text(model.since, style: .timer).monospacedDigit().font(.system(size: 22, weight: .medium))
                .foregroundStyle(Theme.accent)
            Spacer(minLength: 6)
            VStack(spacing: 0) {
                row("display", "Экран") {
                    Text(model.sourceLabel).lineLimit(1)
                    Text(verbatim: "·  \(model.width * 9 / 16)p").fixedSize()
                }
                line
                row("waveform", "Звук") { Text(model.sound ? "Стерео · 48 кГц" : "Выключен") }
                line
                row("network", "Поток") {
                    Text(String(format: "%.1f Мбит/с  ·  %d кадр/с", model.rate, model.frameRate)).monospacedDigit()
                }
            }.padding(.horizontal, 16).background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 6)
            Button { model.stop() } label: { Label("Остановить трансляцию", systemImage: "stop.fill") }
                .buttonStyle(ActionButton(fill: Theme.danger))
        }
    }

    private func busy(_ label: String) -> some View {
        VStack(spacing: 20) {
            Spacer()
            ProgressView().controlSize(.large)
            title(label)
            Spacer()
            cancel
        }
    }

    private var cancel: some View {
        Button("Отмена") { model.stop() }.buttonStyle(ActionButton(fill: Theme.panel, ink: Theme.ink))
    }
}
