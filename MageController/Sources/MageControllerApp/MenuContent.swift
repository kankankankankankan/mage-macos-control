// [INPUT]: ControllerVM device state, login item state, and the current application version.
// [OUTPUT]: The status item panel and its shared preview surface.
// [POS]: Presents device controls and app commands without owning their behavior.
import SwiftUI
import MageKit

struct MenuContent: View {
    static let width: CGFloat = 272
    static let cornerRadius: CGFloat = 16

    @ObservedObject var vm: ControllerVM
    let loginItem: LoginItemModel

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 12)

            Divider().padding(.horizontal, 8)

            VStack(spacing: 1) {
                DeviceSwitchRow(title: "指示灯", icon: "lightbulb.max.fill",
                                isOn: vm.displayedLED, enabled: vm.deviceControlsEnabled,
                                stateKnown: vm.deviceStateAvailable,
                                pending: vm.settings.pending?.setting == .indicator,
                                showsBackground: false) { vm.toggleLED() }
                DeviceSwitchRow(title: "麦克风", icon: "mic.fill",
                                isOn: vm.displayedMic, enabled: vm.deviceControlsEnabled,
                                stateKnown: vm.deviceStateAvailable,
                                pending: vm.settings.pending?.setting == .microphone,
                                showsBackground: false) { vm.toggleMic() }
                DeviceSwitchRow(title: "游戏模式", icon: "gamecontroller.fill",
                                isOn: vm.displayedGameMode, enabled: vm.deviceControlsEnabled && vm.gameModeKnown,
                                stateKnown: vm.modeStateAvailable,
                                pending: vm.settings.pending?.setting == .gameMode,
                                showsBackground: false) { vm.toggleGameMode() }
                DeviceSwitchRow(title: "7.1 环绕", icon: "speaker.wave.3.fill",
                                isOn: vm.surround71, enabled: vm.deviceControlsEnabled,
                                stateKnown: vm.deviceStateAvailable,
                                pending: vm.deviceTransitioning,
                                showsBackground: false) { vm.toggle71() }
            }
            .padding(.vertical, 6)

            if let feedback, !feedback.isEmpty {
                Text(feedback)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
            }

            Divider().padding(.horizontal, 8)

            LoginItemControl(preview: vm.panelPreview, model: loginItem)
                .padding(.vertical, 4)

            Divider().padding(.horizontal, 8)

            VStack(spacing: 1) {
                MenuActionRow(title: "打开主界面", icon: "macwindow", emphasized: true) {
                    NotificationCenter.default.post(name: .openKeysWindow, object: nil)
                }
                MenuActionRow(title: "重新连接", icon: "arrow.clockwise") { vm.reconnectDevice() }
                    .disabled(!vm.reconnectEnabled)
                MenuActionRow(title: "检查更新…", icon: "arrow.down.circle",
                              detail: AppUpdateModel.shared.currentVersionText) {
                    NotificationCenter.default.post(name: .openUpdateWindow, object: nil)
                }
                MenuActionRow(title: "退出 MAGE Controller", icon: "power", detail: "⌘Q") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.top, 6)
        }
        .onAppear { vm.poll(force: true) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.primary)
                .frame(width: 34, height: 34)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("MAGE Controller")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 5) {
                    Circle().fill(connectionColor).frame(width: 5, height: 5)
                        .accessibilityHidden(true)
                    Text(connectionTitle).foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var connectionTitle: String {
        if vm.deviceTransitioning { return "重新连接中" }
        if vm.panelPreview { return "本机预览" }
        if !vm.connected { return "未连接" }
        return vm.deviceStateAvailable ? "已连接" : "音频恢复中"
    }

    private var connectionColor: Color {
        if vm.connectionNeedsAttention { return .orange }
        return vm.deviceStateAvailable && !vm.panelPreview ? .green : .secondary
    }

    private var feedback: String? {
        if vm.deviceTransitioning { return vm.statusMessage }
        return vm.settingMessage ?? (vm.connectionNeedsAttention ? vm.statusMessage : nil)
    }
}

extension View {
    func menuPanelSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: MenuContent.cornerRadius)
        return padding(10)
            .frame(width: MenuContent.width)
            .fixedSize(horizontal: false, vertical: true)
            .background(.regularMaterial, in: shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.12)).allowsHitTesting(false) }
    }
}

private struct MenuActionRow: View {
    let title: String
    let icon: String
    var detail: String? = nil
    var emphasized = false
    let action: () -> Void

    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text(title)
                    .fontWeight(emphasized ? .semibold : .regular)
                Spacer(minLength: 6)
                if let detail {
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(enabled ? Color.primary : Color.secondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
            .background(Color.primary.opacity(hovered && enabled ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(detail ?? "")
    }
}
