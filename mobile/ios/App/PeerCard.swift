import SwiftUI

struct PeerCard: View {
    @Environment(\.lanftPalette) private var palette
    let peer: Peer
    let send: () -> Void
    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.surfaceStrong)
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.line)
                Image(systemName: platformIcon).font(.system(size: 19, weight: .light)).foregroundStyle(palette.text2)
            }.frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(peer.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(palette.text).lineLimit(1)
                    Text(peer.manual ? "手动" : "在线").font(.system(size: 9, weight: .semibold)).foregroundStyle(peer.manual ? palette.muted : palette.success)
                        .padding(.horizontal, 6).padding(.vertical, 3).background((peer.manual ? palette.surfaceStrong : palette.success.opacity(0.12)), in: RoundedRectangle(cornerRadius: 6))
                }
                Text("\(peer.host) · \(platformName)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .minimumScaleFactor(0.78)
            }
            .layoutPriority(1)
            Spacer(minLength: 4)
            Button(action: send) {
                HStack(spacing: 5) { Text("发送"); Image(systemName: "arrow.right").font(.caption2) }
                    .font(.caption.weight(.medium)).padding(.horizontal, 10).frame(height: 36)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(palette.line))
                    .fixedSize(horizontal: true, vertical: false)
            }.foregroundStyle(palette.text2)
        }.padding(.vertical, 10).contentShape(Rectangle())
    }
    private var platformIcon: String {
        let value = peer.platform.lowercased()
        if value.contains("ios") || value.contains("iphone") { return "iphone" }
        if value.contains("mac") || value.contains("darwin") { return "laptopcomputer" }
        return "desktopcomputer"
    }
    private var platformName: String {
        let value = peer.platform.lowercased()
        if value.contains("darwin") || value.contains("mac") { return "macOS" }
        if value.contains("ios") { return "iOS" }
        if value.contains("win") { return "Windows" }
        return peer.platform
    }
}
