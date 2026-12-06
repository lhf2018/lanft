import SwiftUI

struct LanFTPalette: Equatable {
    let light: Bool

    var background: Color { light ? Color(red: 0.914, green: 0.894, blue: 0.855) : Color(red: 0.027, green: 0.031, blue: 0.047) }
    var background2: Color { light ? Color(red: 0.871, green: 0.847, blue: 0.800) : Color(red: 0.039, green: 0.047, blue: 0.071) }
    var surface: Color { light ? .white.opacity(0.90) : .white.opacity(0.052) }
    var surfaceStrong: Color { light ? .white : .white.opacity(0.085) }
    var line: Color { light ? .black.opacity(0.11) : .white.opacity(0.09) }
    var lineStrong: Color { light ? .black.opacity(0.20) : .white.opacity(0.17) }
    var text: Color { light ? Color(red: 0.071, green: 0.078, blue: 0.102) : Color(red: 0.961, green: 0.969, blue: 0.988) }
    var text2: Color { light ? Color(red: 0.271, green: 0.294, blue: 0.345) : Color(red: 0.725, green: 0.753, blue: 0.816) }
    var muted: Color { light ? Color(red: 0.486, green: 0.510, blue: 0.569) : Color(red: 0.494, green: 0.529, blue: 0.596) }
    var accent: Color { light ? Color(red: 0.294, green: 0.361, blue: 1) : Color(red: 0.427, green: 0.490, blue: 1) }
    var accent2: Color { light ? Color(red: 0.039, green: 0.678, blue: 0.604) : Color(red: 0.208, green: 0.878, blue: 0.773) }
    var success: Color { light ? Color(red: 0.047, green: 0.616, blue: 0.420) : Color(red: 0.290, green: 0.871, blue: 0.502) }
    var warning: Color { light ? Color(red: 0.718, green: 0.475, blue: 0.122) : Color(red: 0.984, green: 0.749, blue: 0.141) }
    var danger: Color { light ? Color(red: 0.851, green: 0.227, blue: 0.227) : Color(red: 1, green: 0.439, blue: 0.439) }
    var accentGradient: LinearGradient {
        LinearGradient(colors: [Color(red: 0.482, green: 0.545, blue: 1), accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

private struct LanFTPaletteKey: EnvironmentKey { static let defaultValue = LanFTPalette(light: false) }

extension EnvironmentValues {
    var lanftPalette: LanFTPalette {
        get { self[LanFTPaletteKey.self] }
        set { self[LanFTPaletteKey.self] = newValue }
    }
}

struct LanFTBackground: View {
    @Environment(\.lanftPalette) private var palette
    var body: some View {
        ZStack {
            LinearGradient(colors: [palette.background, palette.background2], startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(palette.accent.opacity(palette.light ? 0.12 : 0.30)).frame(width: 440, height: 440).blur(radius: 80).offset(x: -190, y: -330)
            Circle().fill(palette.accent2.opacity(palette.light ? 0.09 : 0.18)).frame(width: 390, height: 390).blur(radius: 85).offset(x: 210, y: -250)
            GridTexture(color: palette.line.opacity(0.42))
        }.ignoresSafeArea()
    }
}

private struct GridTexture: View {
    let color: Color
    var body: some View {
        Canvas { context, size in
            var path = Path()
            stride(from: 0.0, through: size.width, by: 72).forEach { x in path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)) }
            stride(from: 0.0, through: size.height, by: 72).forEach { y in path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)) }
            context.stroke(path, with: .color(color), lineWidth: 0.5)
        }
        .mask(LinearGradient(colors: [.white.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
    }
}

struct LanFTPanel<Content: View>: View {
    @Environment(\.lanftPalette) private var palette
    @ViewBuilder let content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(LinearGradient(colors: [palette.surfaceStrong, palette.surface], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(palette.line))
            .shadow(color: .black.opacity(palette.light ? 0.07 : 0.22), radius: 16, y: 8)
    }
}

struct IndexedSectionHeader: View {
    @Environment(\.lanftPalette) private var palette
    let index: String
    let title: String
    let count: Int
    var actionTitle: String?
    var action: (() -> Void)?
    var body: some View {
        HStack(spacing: 9) {
            Text(index).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(palette.muted.opacity(0.65))
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(2.2).foregroundStyle(palette.muted)
            Text(String(format: "%02d", count)).font(.system(size: 10, design: .monospaced)).foregroundStyle(palette.muted.opacity(0.65))
            Spacer()
            if let actionTitle, let action {
                Button(action: action) {
                    Label(actionTitle, systemImage: "arrow.clockwise").font(.caption.weight(.medium)).padding(.horizontal, 11).padding(.vertical, 8)
                        .background(palette.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.line))
                }.foregroundStyle(palette.text2)
            }
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.lanftPalette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 16).frame(minHeight: 42)
            .background(palette.accentGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .shadow(color: palette.accent.opacity(0.35), radius: 16, y: 8).opacity(configuration.isPressed ? 0.78 : 1).scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct SoftButtonStyle: ButtonStyle {
    @Environment(\.lanftPalette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium)).foregroundStyle(palette.accent).padding(.horizontal, 14).frame(minHeight: 40)
            .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.accent.opacity(0.18))).opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    @ViewBuilder func lanftInlineNavigationTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
    @ViewBuilder func lanftIPKeyboard() -> some View {
        #if os(iOS)
        self.textInputAutocapitalization(.never).keyboardType(.numbersAndPunctuation)
        #else
        self
        #endif
    }
    @ViewBuilder func lanftNumberKeyboard() -> some View {
        #if os(iOS)
        self.keyboardType(.numberPad)
        #else
        self
        #endif
    }
}
