// [INPUT]: ControllerVM sound snapshots and explicit parameter operations.
// [OUTPUT]: Music/game preset selection and a readback-driven parameter editor.
// [POS]: Main window editor; local drafts write only on Apply.
import SwiftUI
import MageKit

struct SoundParametersView: View {
    @ObservedObject var vm: ControllerVM
    @Environment(\.colorScheme) private var scheme
    @State private var confirmingRestore = false
    @State private var confirmingBackup = false

    private var current: SoundPreset? { SoundPreset.all.first { $0.id == vm.soundSnapshot.preset } }
    private var canEdit: Bool { vm.deviceControlsEnabled && current != nil }

    private var backup: SoundBackup? { vm.soundBackup?.preset == current?.id ? vm.soundBackup : nil }
    private var backupMatch: Bool? {
        guard let backup, let live = try? SoundBackup(snapshot: vm.soundSnapshot) else { return nil }
        return backup == live
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("音乐与游戏参数").font(.system(size: 20, weight: .semibold))
                Spacer()
                if vm.soundBusy { ProgressView().controlSize(.small) }
                Button { vm.editSound(.refresh) } label: { Label("重新读取", systemImage: "arrow.clockwise") }
                    .disabled(!vm.deviceControlsEnabled)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 14) {
                        presetGroup(game: false)
                        Divider()
                        presetGroup(game: true)
                    }
                    Divider()
                    HStack {
                        Text("增益与效果").font(.system(size: 14, weight: .semibold))
                        Spacer()
                        Text("当前 · \(current?.name ?? "未读取")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(SoundScalar.allCases) { field in
                            SoundScalarRow(field: field, actual: vm.soundSnapshot.scalars[field],
                                           enabled: canEdit,
                                           requiresSurround: !vm.surround71 && (field == .spatial || field == .reverb)) {
                                vm.editSound(.scalar(field, $0))
                            }
                            .id("\(current?.id ?? 65535)-\(field.rawValue)")
                        }
                    }
                    Divider()
                    EqualizerView(bands: vm.soundSnapshot.bands, globalGain: vm.soundSnapshot.scalars[.globalGain],
                                  preset: current, enabled: canEdit,
                                  apply: { vm.editSound(.band($0)) },
                                  selectPreset: { vm.editSound(.preset($0)) })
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

    private func presetGroup(game: Bool) -> some View {
        let presets = SoundPreset.all.filter { $0.game == game }
        let builtIns = presets.filter { !$0.custom }
        let custom = presets.filter(\.custom)
        return VStack(alignment: .leading, spacing: 5) {
            Label(game ? "游戏预设" : "音乐预设", systemImage: game ? "gamecontroller" : "music.note")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(current?.game == game ? KeyHoverStyle.tint(for: scheme) : Color.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: game ? 2 : 4), spacing: 4) {
                ForEach(builtIns, content: presetButton)
            }
            HStack(spacing: 4) { ForEach(custom, content: presetButton) }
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
            Text(title).font(.system(size: 10, weight: selected ? .semibold : .medium))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 20)
                .padding(.horizontal, 3)
                .foregroundStyle(selected ? tint : Color.primary)
                .background((selected ? tint : Color.primary).opacity(selected ? 0.15 : 0.045), in: RoundedRectangle(cornerRadius: 4))
                .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder((selected ? tint : Color.primary).opacity(selected ? 0.42 : 0.08)) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canEdit)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SoundScalarRow: View {
    let field: SoundScalar
    let actual: Double?
    let enabled: Bool
    let requiresSurround: Bool
    let apply: (Double) -> Void
    @State private var draft = 0.0
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 6) {
            Text(field.title).font(.system(size: 11)).frame(width: 62, alignment: .leading)
            if requiresSurround {
                Spacer(minLength: 0)
                if let actual {
                    Text("\(Int(actual))").monospacedDigit().font(.system(size: 10))
                }
                Label("开启 7.1 后可调", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Slider(value: Binding(get: { draft }, set: { draft = ($0 / field.step).rounded() * field.step }), in: field.range)
                    .tint(KeyHoverStyle.tint(for: scheme))
                    .disabled(!enabled || actual == nil)
                    .accessibilityLabel(field.title)
                Text(actual == nil ? "未读取" : (field == .globalGain ? String(format: "%.1f dB", draft) : "\(Int(draft))"))
                    .font(.system(size: 10, design: .monospaced)).frame(width: 49, alignment: .trailing)
                Button("应用") { apply(draft) }
                    .disabled(!enabled || actual == nil || abs(draft - (actual ?? draft)) < 0.049)
            }
        }
        .frame(minHeight: 22)
        .controlSize(.small)
        .onAppear { draft = actual ?? field.range.lowerBound }
        .onChange(of: actual) { _, value in draft = value ?? field.range.lowerBound }
    }
}
