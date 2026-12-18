import SwiftUI

enum Sky {
    static let blue = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.38, green: 0.70, blue: 1, alpha: 1)
            : UIColor(red: 0.06, green: 0.38, blue: 0.92, alpha: 1)
    })
    static let paper = Color(uiColor: .systemBackground)
    static let soft = Color(uiColor: .secondarySystemBackground)
    static let wash = LinearGradient(colors: [blue.opacity(0.11), blue.opacity(0.045), .clear],
                                     startPoint: .top, endPoint: .bottom)
}

struct SkyAction: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(primary ? Color.white : Sky.blue)
            .background(primary ? Color(red: 0.06, green: 0.38, blue: 0.92) : Sky.blue.opacity(0.10), in: Capsule())
            .shadow(color: Sky.blue.opacity(primary ? 0.2 : 0), radius: 9, y: 5)
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.42)
    }
}

struct SkySymbol: View {
    var icon: String
    var prominent = false
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .frame(width: 38, height: 38)
            .background(prominent ? Color.blue : Sky.soft, in: Circle())
    }
}

struct SkyDial: View {
    var fraction: Double
    var tracking = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Circle().fill(Sky.paper).shadow(color: Sky.blue.opacity(0.12), radius: 19, y: 11)
            Circle().fill(Sky.blue.opacity(0.025)).padding(9)
            Circle().stroke(Sky.blue.opacity(0.13), lineWidth: 7).padding(11)
            Circle().trim(from: 0, to: max(0, min(1, fraction)))
                .stroke(LinearGradient(colors: [.cyan, Sky.blue], startPoint: .trailing, endPoint: .leading),
                        style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90)).padding(11)
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(center.x, center.y)
                guard radius >= 90 else { return }
                for n in 0..<MinuteDial.tickCount {
                    let major = n.isMultiple(of: 10)
                    let angle = CGFloat(n) * 2 * .pi / CGFloat(MinuteDial.tickCount)
                    let length = radius - 25
                    var path = Path()
                    path.move(to: CGPoint(x: center.x + sin(angle) * length, y: center.y - cos(angle) * length))
                    let end = length - (major ? 11 : 5)
                    path.addLine(to: CGPoint(x: center.x + sin(angle) * end, y: center.y - cos(angle) * end))
                    context.stroke(path, with: .color(Sky.blue.opacity(major ? 0.64 : 0.24)), lineWidth: major ? 1.65 : 1)
                }
            }
            GeometryReader { geo in
                Circle().fill(Sky.paper).overlay(Circle().stroke(Sky.blue, lineWidth: 4))
                    .frame(width: 16, height: 16)
                    .position(x: geo.size.width / 2, y: 11)
            }.rotationEffect(.degrees(360 * fraction))
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(reduceMotion || tracking ? nil : .easeInOut(duration: 0.28), value: fraction)
        .accessibilityHidden(true)
    }
}

struct VaultCounts: View {
    let items: [VaultItem]
    var body: some View {
        let photos = items.lazy.filter { $0.mediaKind == .photo }.count
        let photoLabel = Label(localizedCount(photos, one: "1 张照片", other: "%@ 张照片"), systemImage: "photo")
        let videoLabel = Label(localizedCount(items.count - photos, one: "1 个视频", other: "%@ 个视频"), systemImage: "video")
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { photoLabel; videoLabel }
            VStack(alignment: .leading, spacing: 4) { photoLabel; videoLabel }
        }
        .font(.subheadline.monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("vault-media-counts")
    }
}
