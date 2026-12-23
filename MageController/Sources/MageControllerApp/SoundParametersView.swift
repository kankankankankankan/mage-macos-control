// [INPUT]: ControllerVM sound snapshots and explicit parameter operations.
// [OUTPUT]: Music/game preset selection and a readback-driven parameter editor.
// [POS]: Main window editor; local drafts write only on Apply.
// [PROTOCOL]: Update this header on change, then check AGENTS.md
import SwiftUI
import MageKit

struct SoundParametersView: View {
    @ObservedObject var vm: ControllerVM
    var graphHeight: CGFloat = 310
    @Binding var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var confirmingRestore = false
    @State private var confirmingBackup = false

    private var current: SoundPreset? { SoundPreset.all.first { $0.id == vm.soundSnapshot.preset } }
    // A single pending device write stays guarded by ControllerVM. Keeping the
    // visual enabled state independent avoids the whole parameter page flashing
    // grey when a switch is being confirmed.
    private var canEdit: Bool { vm.deviceControlsReady && current != nil }

    private var backup: SoundBackup? { vm.soundBackup?.preset == current?.id ? vm.soundBackup : nil }
    private var backupMatch: Bool? {
        guard let backup, let live = try? SoundBackup(snapshot: vm.soundSnapshot) else { return nil }
        return backup == live
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    EqualizerView(bands: vm.soundSnapshot.bands, globalGain: vm.soundSnapshot.scalars[.globalGain],
                                  preset: current, enabled: canEdit,
                                  apply: { vm.editSound(.band($0)) },
                                  selectPreset: { vm.editSound(.preset($0)) },
                                  refresh: { vm.editSound(.refresh) },
                                  refreshEnabled: vm.deviceControlsReady, busy: vm.soundBusy,
                                  graphHeight: graphHeight, focused: $focused)
                    if !focused {
                    VStack(spacing: 6) {
                        presetStrip(game: false)
                        presetStrip(game: true)
                    }
                    Divider()
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 178), spacing: 8)], spacing: 8) {
                        ForEach([SoundScalar.globalGain, .microphone, .spatial, .reverb], content: scalarDial)
                    }
                    }
                    if !vm.soundSnapshot.issues.isEmpty {
                        DisclosureGroup("参数诊断") {
                            Text(vm.soundSnapshot.issues.joined(separator: "\n"))
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                    }
                }
                .padding(.trailing, 8)
                .padding(.bottom, 3)
            }
            if !focused {
            Divider()
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(vm.soundMessage).font(.callout)
                    if current?.custom == true, let error = vm.soundBackupError {
                        Text(error).font(.caption)
                    } else if let backupMatch {
                        Text(backupMatch ? "设备当前值与本机备份一致" : "设备当前值与本机备份不同").font(.caption)
                    } else if backup != nil {
                        Text("请重新读取完整参数后比对备份").font(.caption)
                    }
                }
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if current?.custom == true {
                    Button("备份到本机") {
                        if backup != nil { confirmingBackup = true }
                        else { vm.editSound(.backup) }
                    }
                    .disabled(!canEdit || vm.panelPreview || (try? SoundBackup(snapshot: vm.soundSnapshot)) == nil)
                    Button("恢复到设备…") { confirmingRestore = true }
                        .disabled(!canEdit || vm.panelPreview || backupMatch != false)
                }
            }
            }
        }
        .confirmationDialog("替换当前 USER 槽的本机备份？", isPresented: $confirmingBackup, titleVisibility: .visible) {
            Button("替换备份") { vm.editSound(.backup) }
        } message: {
            Text("保存设备当前的 10 段均衡器、全局增益、3D、混响和麦克风音量。")
        }
        .confirmationDialog("恢复 \(current?.name ?? "USER")？", isPresented: $confirmingRestore, titleVisibility: .visible) {
            Button("恢复到设备") {
                if let backup { vm.editSound(.restore(backup)) }
            }
        } message: {
            Text("恢复当前 USER 槽的均衡器与全局增益，以及设备共用的 3D、混响和麦克风音量。")
        }
        .task(id: vm.deviceStateAvailable) {
            if vm.deviceStateAvailable && vm.soundSnapshot.preset == nil { vm.editSound(.refresh) }
        }
    }

    private func scalarDial(_ field: SoundScalar) -> some View {
        SoundScalarDial(field: field, actual: vm.soundSnapshot.scalars[field],
                        enabled: canEdit,
                        requiresSurround: !vm.surround71 && (field == .spatial || field == .reverb)) {
            vm.editSound(.scalar(field, $0))
        }
        .id("\(current?.id ?? 65535)-\(field.rawValue)")
    }

    private func presetStrip(game: Bool) -> some View {
        let presets = SoundPreset.all.filter { $0.game == game }
        let builtIns = presets.filter { !$0.custom }
        let custom = presets.filter(\.custom)
        return HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: game ? "gamecontroller" : "music.note").frame(width: 20)
                Text(game ? "游戏" : "音乐").lineLimit(1).fixedSize()
            }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(current?.game == game ? KeyHoverStyle.tint(for: scheme) : Color.secondary)
                .frame(width: 60, alignment: .leading)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 3) {
                    ForEach(builtIns) { preset in
                        presetButton(preset).frame(minWidth: game ? 58 : 33)
                    }
                    Divider().frame(height: 22)
                    ForEach(custom) { preset in
                        presetButton(preset).frame(minWidth: 53)
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: game ? 4 : 6), spacing: 4) {
                    ForEach(builtIns + custom, content: presetButton)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func presetButton(_ preset: SoundPreset) -> some View {
        let selected = preset.id == current?.id
        let title = preset.game && preset.custom ? preset.name.replacingOccurrences(of: "GAME ", with: "") : preset.name
        let tint = KeyHoverStyle.tint(for: scheme)
        return Button {
            if !selected { vm.editSound(.preset(preset.id)) }
        } label: {
            Text(title).font(.system(size: 11, weight: selected ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 27)
                .padding(.horizontal, 3)
                .foregroundStyle(selected ? tint : Color.primary)
                .background((selected ? tint : Color.primary).opacity(selected ? 0.15 : 0.02), in: RoundedRectangle(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder((selected ? tint : Color.primary).opacity(selected ? 0.42 : 0.0)) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEdit)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// A rotary control edits a local draft. Device operations still use the
// existing explicit Apply/readback path; a drag never sends a device command.
private struct SoundScalarDial: View {
    let field: SoundScalar
    let actual: Double?
    let enabled: Bool
    let requiresSurround: Bool
    let apply: (Double) -> Void
    @State private var draft = 0.0
    @State private var dragOrigin: Double?
    @Environment(\.colorScheme) private var scheme

    private var editable: Bool { enabled && actual != nil && !requiresSurround }
    private var modified: Bool { actual.map { abs(draft - $0) >= 0.049 } ?? false }
    private var accent: Color { KeyHoverStyle.tint(for: scheme) }
    private var fraction: Double { min(1, max(0, (draft - field.range.lowerBound) / (field.range.upperBound - field.range.lowerBound))) }
    private var display: String {
        guard actual != nil else { return "—" }
        switch field {
        case .globalGain: return String(format: "%.1f dB", draft)
        case .microphone: return "\(Int(draft))%"
        default: return "\(Int(draft))"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            dial
                .frame(width: 57, height: 57)
                .accessibilityLabel(field.title)
                .accessibilityValue(display)
                .accessibilityAdjustableAction { direction in
                    guard editable else { return }
                    switch direction {
                    case .increment: adjust(draft + field.step)
                    case .decrement: adjust(draft - field.step)
                    @unknown default: break
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(field.title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                Text(display).font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(actual == nil || requiresSurround ? Color.secondary : Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if requiresSurround {
                    Label("需开启 7.1", systemImage: "lock").font(.system(size: 10)).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 6) {
                        Button { adjust(draft - field.step) } label: { Image(systemName: "minus") }.help("降低\(field.title)")
                        Button { adjust(draft + field.step) } label: { Image(systemName: "plus") }.help("提高\(field.title)")
                        Button("应用") { apply(draft) }.disabled(!modified)
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10))
                    .disabled(!editable)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 10))
        .onAppear { draft = actual ?? field.range.lowerBound }
        .onChange(of: actual) { _, value in draft = value ?? field.range.lowerBound; dragOrigin = nil }
        .onChange(of: editable) { _, value in if !value { dragOrigin = nil } }
    }

    private var dial: some View {
        ZStack {
            ForEach(0..<29, id: \.self) { tick in
                Capsule()
                    .fill(Color.primary.opacity(tick % 7 == 0 ? 0.40 : 0.19))
                    .frame(width: tick % 7 == 0 ? 1.4 : 1, height: tick % 7 == 0 ? 5 : 3)
                    .offset(y: -25)
                    .rotationEffect(.degrees(Double(tick) * 10 - 140))
            }
            Circle().trim(from: 0, to: 0.75)
                .stroke(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * fraction)
                .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(135))
                .opacity(actual == nil || requiresSurround ? 0.18 : 1)
            Circle()
                .fill(LinearGradient(colors: scheme == .dark ? [Color(hex: 0x41464F), Color(hex: 0x25282E)] : [Color.white, Color(hex: 0xD8DBDF)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.13)) }
            .padding(6)
                .shadow(color: .black.opacity(0.19), radius: 3, y: 2)
            Capsule().fill(editable ? accent : Color.secondary)
                .frame(width: 2, height: 11)
                .offset(y: -15)
                .rotationEffect(.degrees(-135 + fraction * 270))
        }
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { event in
                guard editable else { return }
                if dragOrigin == nil { dragOrigin = draft }
                guard let origin = dragOrigin else { return }
                adjust(origin - Double(event.translation.height) / 150 * (field.range.upperBound - field.range.lowerBound))
            }
            .onEnded { _ in dragOrigin = nil })
        .help(editable ? "上下拖动调整，点击应用确认" : "当前不可调整")
        .opacity(requiresSurround ? 0.55 : 1)
    }

    private func adjust(_ value: Double) {
        guard editable else { return }
        draft = min(field.range.upperBound, max(field.range.lowerBound, (value / field.step).rounded() * field.step))
    }
}
