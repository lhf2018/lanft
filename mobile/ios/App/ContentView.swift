import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var node: LanFTNode
    @AppStorage("lanft.theme.light") private var lightMode = false
    @State private var manualHost = ""
    @State private var manualPort = "53317"
    @State private var selectedPeer: Peer?
    @State private var selectedTransfer: TransferSnapshot?
    @State private var showFileImporter = false
    @State private var showPhotoPicker = false
    @State private var selectedMediaItems: [PhotosPickerItem] = []
    @State private var showPeerPicker = false
    @State private var showSourcePicker = false
    @State private var showSettings = false
    @State private var showManualPeer = false
    @State private var showTextComposer = false
    @State private var textDraft = ""

    private var palette: LanFTPalette { LanFTPalette(light: lightMode) }

    var body: some View {
        ZStack {
            LanFTBackground()
            GeometryReader { proxy in
                let horizontalInset: CGFloat = proxy.size.width >= 390 ? 24 : 18
                let contentWidth = min(max(0, proxy.size.width - horizontalInset * 2), 350)
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 18) {
                        mobileHeader
                        peersPanel
                        transfersPanel
                        statusFooter
                    }
                    .frame(width: contentWidth)
                    .padding(.top, 12)
                    .padding(.bottom, 36)
                    .frame(maxWidth: .infinity)
                }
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
        .photosPicker(
            isPresented: $showPhotoPicker,
            selection: $selectedMediaItems,
            maxSelectionCount: 30,
            matching: .any(of: [.images, .videos])
        )
        .onChange(of: selectedMediaItems) { items in
            guard !items.isEmpty else { return }
            Task { await sendSelectedMedia(items) }
        }
        .confirmationDialog("选择接收设备", isPresented: $showPeerPicker, titleVisibility: .visible) {
            ForEach(node.peers) { peer in Button(peer.name) { choose(peer) } }
            Button("取消", role: .cancel) {}
        } message: { Text("选择要发送到的设备") }
        .confirmationDialog("选择发送内容", isPresented: $showSourcePicker, titleVisibility: .visible) {
            Button("照片或视频") { showPhotoPicker = true }
            Button("文件") { showFileImporter = true }
            Button("文字") { openTextComposer() }
            Button("取消", role: .cancel) { selectedPeer = nil }
        } message: { Text("可以发送相册中的照片或视频、文件 App 中的内容，或一段文字") }
        .sheet(isPresented: $showSettings) { SettingsView(node: node, lightMode: $lightMode).environment(\.lanftPalette, palette) }
        .sheet(isPresented: $showTextComposer) { textComposer.environment(\.lanftPalette, palette).presentationDetents([.medium, .large]) }
        .sheet(item: $selectedTransfer) { transfer in TransferDetailView(transfer: transfer).environment(\.lanftPalette, palette).presentationDetents([.medium]) }
        .sheet(isPresented: incomingBinding) { IncomingOfferView(node: node).environment(\.lanftPalette, palette).presentationDetents([.medium]) }
        .alert("LanFT", isPresented: errorBinding) { Button("好") { node.errorMessage = nil } } message: { Text(node.errorMessage ?? "") }
    }

    private var mobileHeader: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                brandMark
                Text("LAN FT")
                    .font(.system(size: 13, weight: .bold))
                    .tracking(3)
                    .foregroundStyle(palette.text)
                Spacer(minLength: 8)
                toolButton(lightMode ? "moon.fill" : "sun.max.fill") { withAnimation(.easeInOut(duration: 0.25)) { lightMode.toggle() } }
                toolButton("gearshape") { showSettings = true }
            }

            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text(String(node.deviceName.prefix(1)).uppercased())
                        .font(.caption.weight(.bold))
                        .frame(width: 26, height: 26)
                        .background(palette.accent.opacity(0.18), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.deviceName).font(.caption.weight(.semibold)).lineLimit(1)
                        HStack(spacing: 5) {
                            Circle().fill(node.running ? palette.success : palette.muted).frame(width: 6, height: 6)
                            Text(node.running ? "局域网共享中" : "服务已停止").font(.caption2)
                        }.foregroundStyle(palette.muted)
                    }
                }
                .foregroundStyle(palette.text2)
                .padding(.horizontal, 11)
                .frame(height: 48)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.line))

                Button { startTopSend() } label: {
                    Image(systemName: "arrow.up.doc")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 50, height: 48)
                }
                .foregroundStyle(.white)
                .background(palette.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("选择文件")
            }
        }
        .padding(.top, 5)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
    }

    private var brandMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.accentGradient)
            Image(systemName: "arrow.left.arrow.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
        }
        .frame(width: 36, height: 36)
        .shadow(color: palette.accent.opacity(0.30), radius: 10, y: 5)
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
                    VStack(spacing: 7) {
                        RadarView(peers: node.peers).frame(height: 132)
                        Text("正在寻找附近设备").font(.subheadline.weight(.semibold)).foregroundStyle(palette.text)
                        Text("请确保设备位于同一局域网").font(.caption).foregroundStyle(palette.muted)
                    }.padding(.top, 2).padding(.bottom, 8)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(node.peers.enumerated()), id: \.element.id) { index, peer in
                            PeerCard(peer: peer) { choose(peer) }
                            if index < node.peers.count - 1 { Divider().overlay(palette.line) }
                        }
                    }
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.22)) { showManualPeer.toggle() }
                } label: {
                    HStack {
                        Label("手动添加设备", systemImage: "network")
                        Spacer()
                        Image(systemName: "chevron.down").rotationEffect(.degrees(showManualPeer ? 180 : 0))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.text2)
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 11))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(palette.line))
                }
                .padding(.top, 8)
                if showManualPeer { manualPeerForm.padding(.top, 5).transition(.opacity.combined(with: .move(edge: .top))) }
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
                    VStack(spacing: 9) {
                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 25, weight: .light)).foregroundStyle(palette.muted)
                        Text("暂无传输").font(.subheadline).foregroundStyle(palette.muted)
                    }.frame(maxWidth: .infinity).padding(.vertical, 28)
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
        VStack(spacing: 7) {
            Label(node.localAddress, systemImage: "iphone")
            Text("TCP 53317  ·  UDP 53319")
        }
        .frame(maxWidth: .infinity)
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(palette.muted)
        .padding(.top, 2)
    }

    private func startTopSend() {
        guard !node.peers.isEmpty else { node.errorMessage = "暂未发现接收设备，请先手动添加 IP。"; return }
        if node.peers.count == 1, let peer = node.peers.first { choose(peer) } else { showPeerPicker = true }
    }
    private func choose(_ peer: Peer) {
        selectedPeer = peer
        showSourcePicker = true
    }
    private func openTextComposer() {
        textDraft = ""
        // Let the source-picker dialog finish dismissing before presenting the sheet.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            showTextComposer = true
        }
    }

    private func sendTextNow() {
        guard let peer = selectedPeer else { return }
        let text = textDraft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        node.send(text: text, to: peer)
        showTextComposer = false
        textDraft = ""
        selectedPeer = nil
    }

    private var textComposer: some View {
        ZStack {
            palette.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("发送文字").font(.title2.bold()).foregroundStyle(palette.text)
                        Text(selectedPeer.map { "发送到 " + $0.name } ?? "选择设备")
                            .font(.caption).foregroundStyle(palette.muted)
                    }
                    Spacer()
                    Button { showTextComposer = false } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .semibold))
                            .frame(width: 34, height: 34)
                            .background(palette.surface, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.line))
                    }.foregroundStyle(palette.muted)
                }
                TextEditor(text: $textDraft)
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(palette.text)
                    .frame(minHeight: 190)
                    .padding(8)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(palette.line))
                HStack {
                    Text("\(textDraft.count) 字 · \(textDraft.utf8.count) / \(LanFTConstants.maxTextBytes) 字节")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(textDraft.utf8.count > LanFTConstants.maxTextBytes ? palette.danger : palette.muted)
                    Spacer()
                    Text("对方确认后保存为 txt").font(.caption2).foregroundStyle(palette.muted)
                }
                HStack(spacing: 10) {
                    Button("取消") { showTextComposer = false }.frame(maxWidth: .infinity)
                    Button("发送") { sendTextNow() }
                        .buttonStyle(PrimaryButtonStyle())
                        .frame(maxWidth: .infinity)
                        .disabled(
                            textDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || textDraft.utf8.count > LanFTConstants.maxTextBytes
                                || selectedPeer == nil
                        )
                }
            }.padding(24)
        }
    }

    @MainActor
    private func sendSelectedMedia(_ items: [PhotosPickerItem]) async {
        guard let peer = selectedPeer else {
            selectedMediaItems = []
            return
        }

        do {
            var urls: [URL] = []
            for item in items {
                let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
                if isVideo, let media = try await item.loadTransferable(type: ImportedMovie.self) {
                    urls.append(media.url)
                } else if let media = try await item.loadTransferable(type: ImportedImage.self) {
                    urls.append(media.url)
                }
            }

            guard !urls.isEmpty else { throw MediaImportError.noReadableItems }
            node.send(fileURLs: urls, to: peer)
        } catch {
            node.errorMessage = "读取照片或视频失败：\(error.localizedDescription)"
        }

        selectedMediaItems = []
        selectedPeer = nil
    }
    private var incomingBinding: Binding<Bool> { Binding(get: { node.pendingOffer != nil }, set: { _ in }) }
    private var errorBinding: Binding<Bool> { Binding(get: { node.errorMessage != nil }, set: { if !$0 { node.errorMessage = nil } }) }
}

private struct ImportedImage: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            ImportedImage(url: try MediaImportStorage.stage(received.file, fallbackExtension: "jpg"))
        }
    }
}

private struct ImportedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            ImportedMovie(url: try MediaImportStorage.stage(received.file, fallbackExtension: "mov"))
        }
    }
}

private enum MediaImportStorage {
    static func stage(_ source: URL, fallbackExtension: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LanFT-Media", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileExtension = source.pathExtension.isEmpty ? fallbackExtension : source.pathExtension
        let sourceName = source.deletingPathExtension().lastPathComponent
        let baseName = sourceName.isEmpty ? "LanFT-Media" : sourceName
        var destination = directory.appendingPathComponent(baseName).appendingPathExtension(fileExtension)
        if FileManager.default.fileExists(atPath: destination.path) {
            destination = directory
                .appendingPathComponent("\(baseName)-\(UUID().uuidString.prefix(8))")
                .appendingPathExtension(fileExtension)
        }
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}

private enum MediaImportError: LocalizedError {
    case noReadableItems

    var errorDescription: String? { "没有可读取的照片或视频" }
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
    @State private var showFolderPicker = false

    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()
            if let offer = node.pendingOffer {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(offer.kind == "text" ? "收到文字消息" : "收到文件请求")
                            .font(.title2.bold()).foregroundStyle(palette.text)
                        HStack(spacing: 14) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 15).fill(palette.accentGradient)
                                Image(systemName: offer.kind == "text" ? "text.alignleft" : "doc.fill")
                                    .font(.system(size: 21, weight: .semibold))
                                    .foregroundStyle(.white)
                            }.frame(width: 54, height: 54)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(offer.kind == "text" ? "文字消息" : offer.name)
                                    .font(.headline).foregroundStyle(palette.text).lineLimit(2)
                                Text("\(ByteCountFormatter.string(fromByteCount: offer.size, countStyle: .file)) · 来自 \(offer.fromName)")
                                    .font(.caption).foregroundStyle(palette.muted)
                            }
                        }
                        if offer.kind == "text" && !offer.preview.isEmpty {
                            Text(offer.preview)
                                .font(.footnote)
                                .foregroundStyle(palette.text2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.line))
                        }
                        Text("默认保存到“文件”App → LanFT。点“另存到…”可以选择本次的文件夹；传输期间请保持应用在前台。")
                            .font(.footnote).foregroundStyle(palette.text2)
                        HStack(spacing: 8) {
                            Button("拒绝", role: .destructive) { node.rejectPending() }
                            Button("另存到…") { showFolderPicker = true }.buttonStyle(SoftButtonStyle())
                            Button(offer.kind == "text" ? "接收文字" : "接收文件") { node.acceptPending() }
                                .buttonStyle(PrimaryButtonStyle())
                        }
                    }.padding(24)
                }
            }
        }
        .fileImporter(isPresented: $showFolderPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                _ = url.startAccessingSecurityScopedResource()
                node.acceptPending(saveTo: url)
            case .failure(let error):
                node.errorMessage = error.localizedDescription
            }
        }
    }
}

private struct TransferDetailView: View {
    @Environment(\.lanftPalette) private var palette
    @State private var copied = false
    let transfer: TransferSnapshot
    var body: some View {
        ZStack {
            palette.background.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Text("传输详情").font(.title2.bold()).foregroundStyle(palette.text)
                TransferRow(transfer: transfer)
                if transfer.kind == "text", let text = transfer.text, !text.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("文字内容").font(.caption).foregroundStyle(palette.muted)
                            Spacer()
                            Button {
                                UIPasteboard.general.string = text
                                withAnimation(.easeInOut(duration: 0.18)) { copied = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    withAnimation(.easeInOut(duration: 0.18)) { copied = false }
                                }
                            } label: {
                                Label(copied ? "已复制" : "一键复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(SoftButtonStyle())
                            .accessibilityLabel(copied ? "文字已复制" : "复制文字内容")
                        }
                        ScrollView {
                            Text(text).font(.callout).foregroundStyle(palette.text2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 170)
                        .padding(12)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette.line))
                    }
                }
                HStack { stat("进度", "\(Int(transfer.fractionCompleted * 100))%"); stat("速度", transfer.bytesPerSecond > 0 ? "\(ByteCountFormatter.string(fromByteCount: transfer.bytesPerSecond, countStyle: .file))/s" : "—"); stat("方向", transfer.direction == "in" ? "接收" : "发送") }
                Spacer()
            }.padding(24)
        }
    }
    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 5) { Text(label).font(.caption).foregroundStyle(palette.muted); Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(palette.text) }.frame(maxWidth: .infinity).padding(.vertical, 14).background(palette.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}
