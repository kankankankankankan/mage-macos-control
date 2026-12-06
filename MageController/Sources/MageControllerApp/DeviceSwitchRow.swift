// [INPUT]: Confirmed state availability, pending target, and operation permission.
// [OUTPUT]: A switch row; unavailable values show a dash instead of a false off state.
// [POS]: Shared by the menu panel and main window; dispatches actions only.
import SwiftUI

struct DeviceSwitchRow: View {
    let title: String
    let icon: String
    let isOn: Bool
    let enabled: Bool
    var stateKnown = true
    var pending = false
    var showsBackground = true
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 12))
                    .frame(width: 16)
                    .foregroundStyle(stateKnown && isOn ? iconColor : .secondary)
                    .shadow(color: stateKnown && isOn ? iconColor.opacity(0.45) : .clear, radius: 5)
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
                Group {
                    if stateKnown || pending {
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isOn ? Color(hex: 0x34C759) : Color.primary.opacity(0.15))
                            Circle()
                                .fill(.white)
                                .frame(width: 13, height: 13)
                                .offset(x: isOn ? 15 : 2)
                        }
                    } else {
                        Text("—")
                            .foregroundStyle(.secondary)
                    }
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
                    .fill(Color.primary.opacity(showsBackground ? 0.04 : (hovered && enabled ? 0.06 : 0)))
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .disabled(!enabled || !stateKnown || pending)
        .accessibilityLabel(title)
        .accessibilityValue(pending ? "正在\(isOn ? "开启" : "关闭")" : (stateKnown ? (isOn ? "开" : "关") : "状态未确认"))
    }

    private var iconColor: Color {
        icon.hasPrefix("lightbulb") ? Color(hex: 0xE9BB55) : Color.accentColor
    }
}
