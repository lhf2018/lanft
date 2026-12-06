import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var node: LanFTNode
    @AppStorage("lanft.theme.light") private var lightMode = false
    @State private var manualHost = ""
    @State private var manualPort = "53317"
    @State private var selectedPeer: Peer?
    @State private var selectedTransfer: TransferSnapshot?
    @State private var showFileImporter = false
    @State private var showPeerPicker = false
    @State private var showSettings = false

    private var palette: LanFTPalette { LanFTPalette(light: lightMode) }

    var body: some View {
        ZStack {
            LanFTBackground()
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 18) {
                    mobileHeader
                    peersPanel
                    transfersPanel
                    statusFooter
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .environment(\.lanftPalette, palette)
        .preferredColorScheme(lightMode ? .light : .dark)
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.data], allowsMultipleSelection: true) { result in
            guard let peer = selectedPeer else { return }
            switch result {
            case .success(let urls): node.send(fileURLs: urls, to: peer)
            case .failure(let error): node.errorMessage = error.localizedDescription
            }
            selectedPeer = nil
        }
        .confirmationDialog("选择接收设备", isPresented: $showPeerPicker, titleVisibility: .visible) {
            ForEach(node.peers) { peer in Button(peer.name) { choose(peer) } }
            Button("取消", role: .cancel) {}
        } message: { Text("选择文件要发送到的设备") }
        .sheet(isPresented: $showSettings) { SettingsView(node: node, lightMode: $lightMode).environment(\.lanftPalette, palette) }
        .sheet(item: $selectedTransfer) { transfer in TransferDetailView(transfer: transfer).environment(\.lanftPalette, palette).presentationDetents([.medium]) }
        .sheet(isPresented: incomingBinding) { IncomingOfferView(node: node).environment(\.lanftPalette, palette).presentationDetents([.height(330)]) }
        .alert("LanFT", isPresented: errorBinding) { Button("好") { node.errorMessage = nil } } message: { Text(node.errorMessage ?? "") }
    }

    private var mobileHeader: some View {
        VStack(spacing: 13) {
            ViewThatFits(in: .horizontal) {
                headerRow(showWordmark: true, deviceWidth: 150)
                headerRow(showWordmark: false, deviceWidth: 118)
            }
            HStack(spacing: 11) {
                HStack(spacing: 8) {
                    Circle().fill(node.running ? palette.success : palette.muted).frame(width: 7, height: 7)
                    Text(node.running ? "局域网共享中" : "服务已停止").font(.caption).foregroundStyle(palette.text2)
                }
                Spacer()
                Button { startTopSend() } label: { Label("选择文件", systemImage: "arrow.up.doc").padding(.horizontal, 5) }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(.vertical, 8)
    }

    private func headerRow(showWordmark: Bool, deviceWidth: CGFloat) -> some View {
        HStack(spacing: showWordmark ? 10 : 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(palette.accentGradient)
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            .shadow(color: palette.accent.opacity(0.35), radius: 12, y: 6)

            if showWordmark {
                Text("LAN FT").font(.system(size: 13, weight: .bold)).tracking(3).foregroundStyle(palette.text)
            }

            HStack(spacing: 7) {
                Text(String(node.deviceName.prefix(1)).uppercased()).font(.caption.weight(.bold)).frame(width: 24, height: 24)
                    .background(palette.accent.opacity(0.18), in: Circle())
                Text(node.deviceName).font(.caption.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(palette.text2)
            .padding(.leading, 5)
            .padding(.trailing, 10)
            .frame(maxWidth: deviceWidth)
            .frame(height: 36)
            .background(palette.surface, in: Capsule())
            .overlay(Capsule().stroke(palette.line))

            Spacer(minLength: 0)
            toolButton(lightMode ? "moon.fill" : "sun.max.fill") { withAnimation(.easeInOut(duration: 0.25)) { lightMode.toggle() } }
            toolButton("gearshape") { showSettings = true }
        }
    }

    private func toolButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 15)).frame(width: 34, height: 34).background(palette.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.line)) }
            .foregroundStyle(palette.muted)
    }

    private var peersPanel: some View {
        LanFTPanel {
            VStack(spacing: 4) {
                IndexedSectionHeader(index: "01", title: "附近设备", count: node.peers.count, actionTitle: "刷新", action: { Task { @MainActor in node.refresh() } })
                if node.peers.isEmpty {
                    VStack(spacing: 8) {
                        RadarView(peers: node.peers).frame(height: 190)
                        Text("附近还没有设备").font(.headline).foregroundStyle(palette.text)
                        Text("检查防火墙、关闭 AP 隔离，或手动添加 IP").font(.caption).foregroundStyle(palette.muted).multilineTextAlignment(.center)
                    }.padding(.vertical, 8)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(node.peers.enumerated()), id: \.element.id) { index, peer in
                            PeerCard(peer: peer) { choose(peer) }
                            if index < node.peers.count - 1 { Divider().overlay(palette.line) }
                        }
                    }
                    RadarView(peers: node.peers).frame(height: 180).padding(.vertical, 8)
                }
                manualPeerForm.padding(.top, 8)
            }
        }
    }

    private var manualPeerForm: some View {
        VStack(spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "network").foregroundStyle(palette.muted)
                TextField("手动 IP，如 192.168.1.8", text: $manualHost).lanftIPKeyboard().foregroundStyle(palette.text)
            }.padding(.horizontal, 13).frame(height: 44).background(palette.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line))
            HStack(spacing: 9) {
                TextField("端口", text: $manualPort).lanftNumberKeyboard().foregroundStyle(palette.text).padding(.horizontal, 13).frame(height: 44)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line))
                Button("添加") { node.addManual(host: manualHost, portText: manualPort) }.buttonStyle(SoftButtonStyle())
                    .disabled(manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var transfersPanel: some View {
        LanFTPanel {
            VStack(spacing: 5) {
                IndexedSectionHeader(index: "02", title: "传输", count: node.transfers.count)
                if node.transfers.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 25, weight: .light)).foregroundStyle(palette.muted)
                        Text("暂无传输").font(.subheadline).foregroundStyle(palette.muted)
                    }.frame(maxWidth: .infinity).padding(.vertical, 40)
                } else {
                    ForEach(Array(node.transfers.enumerated()), id: \.element.id) { index, transfer in
                        TransferRow(transfer: transfer) { selectedTransfer = transfer }
                        if index < node.transfers.count - 1 { Divider().overlay(palette.line) }
                    }
                }
            }
        }
    }

    private var statusFooter: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Label(node.localAddress, systemImage: "iphone")
                Spacer()
                Text("TCP 53317"); Text("UDP 53319")
            }
            VStack(spacing: 7) {
                Label(node.localAddress, systemImage: "iphone")
                Text("TCP 53317  ·  UDP 53319")
            }
            .frame(maxWidth: .infinity)
        }
        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(palette.muted).padding(.horizontal, 7)
    }

    private func startTopSend() {
        guard !node.peers.isEmpty else { node.errorMessage = "暂未发现接收设备，请先手动添加 IP。"; return }
        if node.peers.count == 1, let peer = node.peers.first { choose(peer) } else { showPeerPicker = true }
    }
    private func choose(_ peer: Peer) { selectedPeer = peer; showFileImporter = true }
    private var incomingBinding: Binding<Bool> { Binding(get: { node.pendingOffer != nil }, set: { _ in }) }
    private var errorBinding: Binding<Bool> { Binding(get: { node.errorMessage != nil }, set: { if !$0 { node.errorMessage = nil } }) }
}

private struct RadarView: View {
    @Environment(\.lanftPalette) private var palette
    let peers: [Peer]
    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach([0.38, 0.62, 0.88], id: \.self) { scale in
                    Ellipse().stroke(palette.line, style: StrokeStyle(lineWidth: 1, dash: scale > 0.8 ? [3, 5] : []))
                        .frame(width: proxy.size.width * scale, height: proxy.size.height * scale * 0.62)
                }
                Ellipse().fill(AngularGradient(colors: [palette.accent.opacity(0.16), .clear, .clear], center: .center)).frame(width: proxy.size.width * 0.82, height: proxy.size.height * 0.52)
                ZStack {
                    RoundedRectangle(cornerRadius: 15).fill(palette.accentGradient)
                    Image(systemName: "arrow.left.arrow.right").foregroundStyle(.white)
                }.frame(width: 54, height: 54).shadow(color: palette.accent.opacity(0.35), radius: 16)
                if let first = peers.first { radarPeer(first, x: -proxy.size.width * 0.25, y: -proxy.size.height * 0.10, color: palette.accent2) }
                if peers.count > 1 { radarPeer(peers[1], x: proxy.size.width * 0.26, y: proxy.size.height * 0.18, color: palette.accent) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    private func radarPeer(_ peer: Peer, x: CGFloat, y: CGFloat, color: Color) -> some View {
        HStack(spacing: 6) { Circle().fill(color).frame(width: 9, height: 9).shadow(color: color, radius: 5); Text(peer.name).font(.caption2).foregroundStyle(palette.muted).lineLimit(1) }.offset(x: x, y: y)
    }
}

private struct IncomingOfferView: View {
    @Environment(\.lanftPalette) private var palette
    @ObservedObject var node: LanFTNode
    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()
            if let offer = node.pendingOffer {
                VStack(alignment: .leading, spacing: 20) {
                    Text("收到文件请求").font(.title2.bold()).foregroundStyle(palette.text)
                    HStack(spacing: 14) {
                        ZStack { RoundedRectangle(cornerRadius: 15).fill(palette.accentGradient); Text(String(URL(fileURLWithPath: offer.name).pathExtension.uppercased().prefix(4))).font(.caption.bold()).foregroundStyle(.white) }.frame(width: 54, height: 54)
                        VStack(alignment: .leading, spacing: 4) { Text(offer.name).font(.headline).foregroundStyle(palette.text).lineLimit(2); Text("\(ByteCountFormatter.string(fromByteCount: offer.size, countStyle: .file)) · 来自 \(offer.fromName)").font(.caption).foregroundStyle(palette.muted) }
                    }
                    Text("文件会保存到“文件”App → LanFT。传输期间请保持应用在前台。\n").font(.footnote).foregroundStyle(palette.text2)
                    HStack { Button("拒绝", role: .destructive) { node.rejectPending() }.frame(maxWidth: .infinity); Button("接收文件") { node.acceptPending() }.buttonStyle(PrimaryButtonStyle()).frame(maxWidth: .infinity) }
                }.padding(24)
            }
        }
    }
}

private struct TransferDetailView: View {
    @Environment(\.lanftPalette) private var palette
    let transfer: TransferSnapshot
    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Text("传输详情").font(.title2.bold()).foregroundStyle(palette.text)
                TransferRow(transfer: transfer)
                HStack { stat("进度", "\(Int(transfer.fractionCompleted * 100))%"); stat("速度", transfer.bytesPerSecond > 0 ? "\(ByteCountFormatter.string(fromByteCount: transfer.bytesPerSecond, countStyle: .file))/s" : "—"); stat("方向", transfer.direction == "in" ? "接收" : "发送") }
                Spacer()
            }.padding(24)
        }
    }
    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 5) { Text(label).font(.caption).foregroundStyle(palette.muted); Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text) }.frame(maxWidth: .infinity).padding(.vertical, 14).background(palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}
