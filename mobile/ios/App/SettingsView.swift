import SwiftUI

struct SettingsView: View {
    @Environment(\.lanftPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var node: LanFTNode
    @Binding var lightMode: Bool
    @State private var name: String
    @FocusState private var nameIsFocused: Bool

    init(node: LanFTNode, lightMode: Binding<Bool>) {
        self.node = node
        _lightMode = lightMode
        _name = State(initialValue: node.deviceName)
    }

    private var cleanName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        ZStack {
            LanFTBackground()
            GeometryReader { proxy in
                let horizontalInset: CGFloat = proxy.size.width >= 390 ? 24 : 18
                let contentWidth = min(max(0, proxy.size.width - horizontalInset * 2), 350)

                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 18) {
                        settingsHeader
                        devicePanel
                        appearancePanel
                        networkPanel
                        actionPanel
                    }
                    .frame(width: contentWidth)
                    .padding(.top, 12)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .preferredColorScheme(lightMode ? .light : .dark)
    }

    private var settingsHeader: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(palette.accentGradient)
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 36, height: 36)
            .shadow(color: palette.accent.opacity(0.30), radius: 10, y: 5)

            VStack(alignment: .leading, spacing: 2) {
                Text("设置")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(palette.text)
                Text("LAN FT · iOS")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(palette.muted)
            }

            Spacer()

            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(palette.line))
            }
            .foregroundStyle(palette.muted)
            .accessibilityLabel("关闭设置")
        }
        .padding(.top, 5)
        .padding(.bottom, 6)
    }

    private var devicePanel: some View {
        LanFTPanel {
            VStack(alignment: .leading, spacing: 16) {
                IndexedSectionHeader(index: "01", title: "本机", count: 1)

                HStack(spacing: 11) {
                    Text(String((cleanName.isEmpty ? node.deviceName : cleanName).prefix(1)).uppercased())
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.accent)
                        .frame(width: 42, height: 42)
                        .background(palette.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cleanName.isEmpty ? "为设备命名" : cleanName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(node.running ? palette.success : palette.muted)
                                .frame(width: 6, height: 6)
                            Text(node.running ? "局域网共享中" : "服务已停止")
                                .font(.caption2)
                        }
                        .foregroundStyle(palette.muted)
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    Text("显示名称")
                        .font(.caption)
                        .foregroundStyle(palette.muted)
                    HStack(spacing: 10) {
                        Image(systemName: "iphone")
                            .foregroundStyle(palette.muted)
                        TextField("iPhone", text: $name)
                            .focused($nameIsFocused)
                            .foregroundStyle(palette.text)
                            .submitLabel(.done)
                            .onSubmit { nameIsFocused = false }
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 46)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(nameIsFocused ? palette.accent.opacity(0.70) : palette.line)
                    )
                }

                infoRow(icon: "folder", label: "接收位置", value: "文件 App / LanFT")
            }
        }
    }

    private var appearancePanel: some View {
        LanFTPanel {
            VStack(alignment: .leading, spacing: 16) {
                IndexedSectionHeader(index: "02", title: "外观", count: 2)
                HStack(spacing: 10) {
                    themeOption(title: "深色", subtitle: "黑曜石", icon: "moon.stars.fill", isLight: false)
                    themeOption(title: "浅色", subtitle: "暖灰白", icon: "sun.max.fill", isLight: true)
                }
            }
        }
    }

    private var networkPanel: some View {
        LanFTPanel {
            VStack(alignment: .leading, spacing: 0) {
                IndexedSectionHeader(index: "03", title: "网络", count: 3)
                    .padding(.bottom, 8)
                infoRow(icon: "network", label: "局域网地址", value: node.localAddress)
                Divider().overlay(palette.line)
                infoRow(icon: "arrow.left.arrow.right", label: "传输端口", value: "53317 / TCP")
                Divider().overlay(palette.line)
                infoRow(icon: "dot.radiowaves.left.and.right", label: "发现端口", value: "53319 / UDP")

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle")
                        .font(.caption)
                        .foregroundStyle(palette.accent2)
                        .padding(.top, 2)
                    Text("请允许“本地网络”权限。为了可靠接收大文件，传输时请让 LanFT 保持在前台。")
                        .font(.footnote)
                        .foregroundStyle(palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(palette.accent2.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.accent2.opacity(0.12)))
                .padding(.top, 10)
            }
        }
    }

    private var actionPanel: some View {
        HStack(spacing: 10) {
            Button("取消") { dismiss() }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.text2)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(palette.line))

            Button {
                node.updateName(cleanName)
                dismiss()
            } label: {
                Label("保存", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(cleanName.isEmpty)
            .opacity(cleanName.isEmpty ? 0.48 : 1)
        }
    }

    private func themeOption(title: String, subtitle: String, icon: String, isLight: Bool) -> some View {
        let selected = lightMode == isLight
        return Button {
            withAnimation(.easeInOut(duration: 0.22)) { lightMode = isLight }
        } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? palette.accent : palette.muted.opacity(0.7))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.caption2).foregroundStyle(palette.muted)
                }
            }
            .foregroundStyle(selected ? palette.accent : palette.text2)
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
            .background(selected ? palette.accent.opacity(0.12) : palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? palette.accent.opacity(0.40) : palette.line)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)主题")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func infoRow(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(palette.muted)
                .frame(width: 20)
            Text(label)
                .foregroundStyle(palette.text2)
            Spacer(minLength: 10)
            Text(value)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .font(.subheadline)
        .padding(.vertical, 12)
    }
}
