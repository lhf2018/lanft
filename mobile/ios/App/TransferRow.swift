import SwiftUI

struct TransferRow: View {
    @Environment(\.lanftPalette) private var palette
    let transfer: TransferSnapshot
    var action: (() -> Void)?
    var body: some View {
        Button(action: { action?() }) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13).fill(iconGradient)
                        Text(fileExtension).font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    }.frame(width: 42, height: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayName).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text).lineLimit(2)
                        Text("\(transfer.direction == "in" ? "接收" : "发送") · \(transfer.kind == "text" ? "文字消息" : formattedTotal)").font(.caption).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(statusText).font(.caption.weight(.semibold)).foregroundStyle(statusColor)
                        if transfer.bytesPerSecond > 0 { Text("\(formattedSpeed)/s").font(.caption2).foregroundStyle(palette.muted) }
                    }
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(palette.line).frame(height: 3)
                        Capsule().fill(LinearGradient(colors: [palette.accent, palette.accent2], startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * transfer.fractionCompleted, height: 3)
                    }
                }.frame(height: 3)
                HStack { Text("\(Int(transfer.fractionCompleted * 100))%"); Spacer(); Text("\(formattedCompleted) / \(formattedTotal)") }
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(palette.muted)
                if let error = transfer.error { Text(error).font(.caption).foregroundStyle(palette.danger).lineLimit(2) }
            }.padding(.vertical, 12)
        }.buttonStyle(.plain)
    }
    private var iconGradient: LinearGradient { LinearGradient(colors: transfer.status == .failed ? [palette.danger, palette.warning] : [palette.accent, palette.accent2], startPoint: .topLeading, endPoint: .bottomTrailing) }
    private var fileExtension: String {
        if transfer.kind == "text" { return "TXT" }
        let ext = URL(fileURLWithPath: transfer.name).pathExtension.uppercased()
        return String((ext.isEmpty ? "FILE" : ext).prefix(4))
    }
    private var displayName: String {
        if transfer.kind == "text" {
            if let text = transfer.text, !text.isEmpty {
                return text.replacingOccurrences(of: "\n", with: " ")
            }
            return transfer.name.isEmpty ? "文字消息" : transfer.name
        }
        return transfer.name
    }
    private var formattedTotal: String { ByteCountFormatter.string(fromByteCount: transfer.total, countStyle: .file) }
    private var formattedCompleted: String { ByteCountFormatter.string(fromByteCount: transfer.completed, countStyle: .file) }
    private var formattedSpeed: String { ByteCountFormatter.string(fromByteCount: transfer.bytesPerSecond, countStyle: .file) }
    private var statusText: String {
        switch transfer.status {
        case .pending: return "等待确认"
        case .accepted, .sending: return "发送中"
        case .receiving: return "接收中"
        case .done: return "完成"
        case .failed: return "失败"
        case .rejected: return "已拒绝"
        case .expired: return "已过期"
        case .cancelled: return "已停止"
        }
    }
    private var statusColor: Color {
        switch transfer.status {
        case .done: return palette.success
        case .failed, .rejected: return palette.danger
        case .pending: return palette.warning
        case .cancelled, .expired: return palette.muted
        default: return palette.accent2
        }
    }
}