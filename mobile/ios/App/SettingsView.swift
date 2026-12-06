import SwiftUI

struct SettingsView: View {
    @Environment(\.lanftPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var node: LanFTNode
    @Binding var lightMode: Bool
    @State private var name: String

    init(node: LanFTNode, lightMode: Binding<Bool>) {
        self.node = node
        _lightMode = lightMode
        _name = State(initialValue: node.deviceName)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                LanFTBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        settingPanel("本机") {
                            fieldLabel("显示名称")
                            TextField("iPhone", text: $name).padding(.horizontal, 13).frame(height: 44).background(palette.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line))
                            infoRow("接收位置", "文件 App / LanFT")
                        }
                        settingPanel("外观") {
                            Toggle(isOn: $lightMode) { Label("浅色主题", systemImage: "sun.max") }.tint(palette.accent)
                        }
                        settingPanel("网络") {
                            infoRow("局域网地址", node.localAddress)
                            infoRow("传输端口", "53317 / TCP")
                            infoRow("发现端口", "53319 / UDP")
                            Text("请允许“本地网络”权限。为了可靠接收大文件，传输时请让 LanFT 保持在前台。")
                                .font(.footnote).foregroundStyle(palette.muted).padding(.top, 5)
                        }
                    }.padding(16)
                }
            }
            .navigationTitle("设置")
            .lanftInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.foregroundStyle(palette.text2) }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { node.updateName(name); dismiss() }.foregroundStyle(palette.accent) }
            }
        }.preferredColorScheme(lightMode ? .light : .dark)
    }

    private func settingPanel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        LanFTPanel { VStack(alignment: .leading, spacing: 14) { Text(title.uppercased()).font(.caption.weight(.semibold)).tracking(2).foregroundStyle(palette.muted); content() } }
    }
    private func fieldLabel(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(palette.muted) }
    private func infoRow(_ label: String, _ value: String) -> some View { HStack { Text(label).foregroundStyle(palette.text2); Spacer(); Text(value).foregroundStyle(palette.text).lineLimit(1) }.font(.subheadline) }
}
