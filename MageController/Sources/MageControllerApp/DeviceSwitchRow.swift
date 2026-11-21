// 已确认状态、等待中的目标与操作门禁。
// 带灯光过渡、开关位移与等待反馈的开关行。
// 菜单面板与主窗口共用，只派发点击。
import SwiftUI

struct DeviceSwitchRow: View {
    let title: String
    let icon: String
    let isOn: Bool
    let enabled: Bool
    var pending = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 12))
                    .frame(width: 16)
                    .foregroundStyle(isOn ? iconColor : .secondary)
                    .shadow(color: isOn ? iconColor.opacity(0.45) : .clear, radius: 5)
                    .scaleEffect(isOn && !reduceMotion ? 1.07 : 1)
                    .animation(.easeOut(duration: 0.22), value: isOn)
                Text(title)
                    .font(.system(size: 12))
                Spacer()
                ZStack {
                    if pending { ProgressView().controlSize(.mini) }
                }
                    .frame(width: 14, height: 14)
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(isOn ? Color(hex: 0x34C759) : Color.primary.opacity(0.15))
                    Circle()
                        .fill(.white)
                        .frame(width: 13, height: 13)
                        .offset(x: isOn ? 15 : 2)
                }
                .frame(width: 30, height: 17)
                .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: isOn)
            }
            .foregroundStyle(.primary)
            .opacity(enabled || pending ? 1 : 0.4)
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            }
        }
        .buttonStyle(.plain)
        .disabled(!enabled || pending)
        .accessibilityLabel(title)
        .accessibilityValue(pending ? "正在\(isOn ? "开启" : "关闭")" : (isOn ? "开" : "关"))
    }

    private var iconColor: Color {
        icon.hasPrefix("lightbulb") ? Color(hex: 0xE9BB55) : Color.accentColor
    }
}
