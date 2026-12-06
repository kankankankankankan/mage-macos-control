// [INPUT]: Shared update state and the controller's operation interlock
// [OUTPUT]: Footer entry and standalone update window sharing release notes and installation state
// [POS]: Update UI stays outside the key list; its sheet explicitly permits app termination.
import SwiftUI
import MageKit

struct AppUpdateFooter: View {
    @ObservedObject private var updater = AppUpdateModel.shared
    @EnvironmentObject private var vm: ControllerVM
    @State private var showingDetails = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button { showingDetails = true } label: {
            HStack(spacing: 4) {
                Image(systemName: updater.state == .available ? "arrow.down.circle.fill" : "arrow.triangle.2.circlepath")
                Text(footerTitle)
            }
            .font(.system(size: 9))
            .foregroundStyle(updater.state == .available ? KeyHoverStyle.tint(for: colorScheme) : .secondary)
        }
        .buttonStyle(.plain)
        .help(updater.statusText)
        .sheet(isPresented: $showingDetails) {
            AppUpdateDetails(updater: updater,
                             installAllowed: !vm.deviceTransitioning && !vm.helperTransitioning && vm.settings.pending == nil && !vm.soundBusy)
        }
    }

    private var footerTitle: String {
        switch updater.state {
        case .available: return "更新 \(updater.release?.version?.description ?? "")"
        case .downloading: return "下载 \(Int(updater.progress * 100))%"
        case .preparing: return "正在校验"
        case .installing: return "正在安装"
        default: return "在线更新"
        }
    }
}

struct AppUpdateDetails: View {
    @ObservedObject var updater: AppUpdateModel
    var installAllowed: Bool
    var checksOnAppear = true
    var closeWindow: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("软件更新").font(.system(size: 18, weight: .semibold))
                    Text("MAGE Controller · 当前 \(updater.currentVersionText)")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    if let closeWindow { closeWindow() } else { dismiss() }
                } label: {
                    Image(systemName: "xmark").frame(width: 24, height: 24)
                }
                .buttonStyle(.plain).disabled(updater.state == .installing)
                .accessibilityLabel("关闭更新窗口")
            }
            Text(updater.statusText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(statusColor)
                .fixedSize(horizontal: false, vertical: true)

            if updater.state == .downloading {
                ProgressView(value: updater.progress).tint(.primary)
            } else if updater.busy {
                ProgressView().controlSize(.small)
            }

            if let release = updater.release {
                Divider()
                HStack {
                    Text("\(release.tagName) 更新日志").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    if let date = release.publishedAt {
                        Text(date, style: .date).font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                ScrollView {
                    Text(.init(release.body.isEmpty ? "此版本没有附加更新说明。" : release.body))
                        .font(.system(size: 12)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 180)
            }

            Text("安装会退出并重新打开应用，保留按键配置及更新前的 App。")
                .font(.system(size: 10)).foregroundStyle(.secondary)
            if !installAllowed {
                Text("请等待设备操作结束后再安装。")
                    .font(.system(size: 10)).foregroundStyle(.orange)
            }
            HStack {
                if let release = updater.release {
                    Link("在 GitHub 查看", destination: release.htmlURL).font(.system(size: 11))
                }
                Spacer()
                Button("检查更新") { Task { await updater.check() } }
                    .disabled(updater.busy)
                if updater.canInstall {
                    Button("安装并重启") { Task { await updater.install() } }
                        .buttonStyle(.borderedProminent).tint(Color(hex: 0x8E7150))
                        .disabled(!installAllowed)
                }
            }
        }
        .padding(24)
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(UpdateSheetExitPolicy())
        .task { if checksOnAppear { await updater.check(automatic: true) } }
    }

    private var statusColor: Color {
        if case .failed = updater.state { return .orange }
        return .primary
    }
}

// Update progress contains no unsaved document, so its sheet must not veto app exit.
struct UpdateSheetExitPolicy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ExitPolicyView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.preventsApplicationTerminationWhenModal = false
    }

    final class ExitPolicyView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.preventsApplicationTerminationWhenModal = false
        }
    }
}

// The standalone window observes the same device interlock as the main-panel sheet.
struct StandaloneUpdateView: View {
    @EnvironmentObject private var vm: ControllerVM
    var closeWindow: () -> Void

    var body: some View {
        AppUpdateDetails(updater: AppUpdateModel.shared,
                         installAllowed: !vm.deviceTransitioning && !vm.helperTransitioning && vm.settings.pending == nil && !vm.soundBusy,
                         checksOnAppear: false,
                         closeWindow: closeWindow)
    }
}
