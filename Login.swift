import Combine
import Foundation
import ServiceManagement

final class LoginControl: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var notice: String?

    private let service = SMAppService.mainApp

    init() {
        refresh()
    }

    func refresh() {
        let status = service.status
        enabled = status == .enabled
        switch status {
        case .enabled, .notRegistered:
            notice = nil
        case .requiresApproval:
            notice = "Разрешите запуск MacDisplay в системных настройках в разделе «Основные» → «Объекты входа и расширения»."
        case .notFound:
            notice = "macOS не нашла MacDisplay для автозапуска."
        @unknown default:
            notice = "Не удалось определить состояние автозапуска."
        }
    }

    func setEnabled(_ on: Bool) {
        guard !CommandLine.arguments.contains(where: { $0 == "--check" || $0.hasPrefix("--test") }),
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        do {
            let status = service.status
            if on && (status == .notRegistered || status == .notFound) {
                try service.register()
            } else if !on && (status == .enabled || status == .requiresApproval) {
                try service.unregister()
            }
            refresh()
            if enabled != on && notice == nil {
                notice = "macOS не подтвердила изменение автозапуска."
            }
        } catch {
            refresh()
            if notice == nil && enabled != on {
                notice = "Не удалось изменить автозапуск. \(error.localizedDescription)"
            }
        }
    }

    func installIfRequested() {
        guard CommandLine.arguments.contains("--enable-login") else { return }
        setEnabled(true)
    }
}
