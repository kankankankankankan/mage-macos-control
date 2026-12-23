// [INPUT]: Confirmed state availability, pending target, and operation permission.
// [OUTPUT]: A switch row; unavailable values show a dash instead of a false off state.
// [POS]: Shared by the menu panel and main window; dispatches actions only.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import SwiftUI

struct DeviceSwitchRow: View {
    let title: String
    let icon: String
    let isOn: Bool
    let enabled: Bool
    var stateKnown = true
    var pending = false
    var showsBackground = true
    var activeTint: Color? = nil
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Image(systemName: icon)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Image(systemName: icon)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(iconColor)
                        .shadow(color: iconColor.opacity(0.35), radius: 3)
                        .opacity(stateKnown && isOn ? 1 : 0)
                }
                .font(.system(size: 12))
                .frame(width: 16)
                // Cross-fade the icon only. Avoid animating scale or shadow
                // radius here; those changes forced the whole row to redraw.
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16),
                           value: stateKnown && isOn)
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
                                .fill(isOn ? (activeTint ?? Color(hex: 0x34C759)) : Color.primary.opacity(0.15))
                            Circle()
                                .fill(isOn && activeTint != nil ? Color(hex: 0x29221B) : .white)
                                .frame(width: 13, height: 13)
                                .offset(x: isOn ? 15 : 2)
                        }
                        // Animate the switch track only. The old combination of
                        // row-level disabled transitions and geometry animations
                        // made the whole panel flash at 120 Hz.
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isOn)
                    } else {
                        Text("—")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 30, height: 17)
            }
            .foregroundStyle(.primary)
            // Unknown and persistently unavailable values dim; transient request
            // state never changes the row opacity.
            .opacity(stateKnown || pending ? 1 : 0.4)
            .padding(.vertical, 7)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(
                        showsBackground ? 0.04 : (hovered && (enabled || pending) ? 0.06 : 0)
                    ))
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        // A pending request is represented by the spinner and accessibility value.
        // Keeping the row enabled avoids a system-wide disabled fade when one
        // setting is being confirmed; the model still rejects duplicate writes.
        .disabled(!enabled || !stateKnown)
        .allowsHitTesting(!pending)
        .accessibilityLabel(title)
        .accessibilityValue(pending ? "正在\(isOn ? "开启" : "关闭")" : (stateKnown ? (isOn ? "开" : "关") : "状态未确认"))
    }

    private var iconColor: Color {
        icon.hasPrefix("lightbulb") ? Color(hex: 0xE9BB55) : Color.accentColor
    }
}
