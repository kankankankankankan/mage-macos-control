// [INPUT]: ServiceManagement login item status and explicit user requests.
// [OUTPUT]: Login startup control with approval, failure, and external-change feedback.
// [POS]: Host preference independent of HID; preview never registers a login item.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import SwiftUI
import ServiceManagement

@MainActor
final class LoginItemModel: ObservableObject {
    @Published private(set) var status: SMAppService.Status = .notRegistered
    @Published private(set) var changing = false
    @Published private(set) var errorMessage: String?
    private let readStatus: () -> SMAppService.Status
    private let register: () throws -> Void
    private let unregister: () async throws -> Void

    init(readStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
         register: @escaping () throws -> Void = { try SMAppService.mainApp.register() },
         unregister: @escaping () async throws -> Void = { try await SMAppService.mainApp.unregister() }) {
        self.readStatus = readStatus
        self.register = register
        self.unregister = unregister
    }

    var requested: Bool { status == .enabled || status == .requiresApproval }

    func refresh() { status = readStatus() }

    func setEnabled(_ enabled: Bool) async {
        guard !changing else { return }
        changing = true
        errorMessage = nil
        defer { refresh(); changing = false }
        do {
            if enabled { try register() } else { try await unregister() }
        } catch {
            errorMessage = "登录启动设置失败：\(error.localizedDescription)"
        }
    }
}

struct LoginItemControl: View {
    let preview: Bool
    @ObservedObject var model: LoginItemModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DeviceSwitchRow(title: "登录时启动", icon: "person.crop.circle",
                            isOn: model.requested, enabled: !preview,
                            pending: model.changing,
                            showsBackground: false) {
                let enabled = !model.requested
                Task { await model.setEnabled(enabled) }
            }
            .help(model.status == .notFound
                  ? "请将应用放入“应用程序”后重试"
                  : "登录当前账户后自动打开 MAGE Controller")

            if !preview && (model.status == .requiresApproval || model.errorMessage != nil) {
                VStack(alignment: .leading, spacing: 4) {
                    if let error = model.errorMessage {
                        Text(error).foregroundStyle(.secondary)
                    }
                    if model.status == .requiresApproval {
                        Button("待批准 · 打开系统设置") { SMAppService.openSystemSettingsLoginItems() }
                            .buttonStyle(.link)
                            .disabled(model.changing)
                    }
                }
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 32)
                .padding(.trailing, 8)
                .padding(.bottom, 6)
            }
        }
        .onAppear { if !preview { model.refresh() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if !preview { model.refresh() }
        }
    }
}
