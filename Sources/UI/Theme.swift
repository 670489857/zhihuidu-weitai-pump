import SwiftUI
import UIKit

func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                    to: nil, from: nil, for: nil)
}

enum AppTheme {
    static let accent = Color(red: 0.16, green: 0.44, blue: 0.90)
    static let background = Color(uiColor: .systemGroupedBackground)
    static let card = Color(uiColor: .secondarySystemGroupedBackground)
    static let stroke = Color(uiColor: .separator).opacity(0.45)
    static let warning = Color.orange
    static let tile = Color(red: 0.91, green: 0.92, blue: 0.98)
    static let corner: CGFloat = 16
}

enum StatusTone: Equatable {
    case normal
    case success
    case warning
    case critical

    var foreground: Color {
        switch self {
        case .normal: return .primary
        case .success: return .green
        case .warning: return .orange
        case .critical: return .red
        }
    }

    var background: Color {
        switch self {
        case .normal: return AppTheme.accent.opacity(0.12)
        case .success: return Color.green.opacity(0.14)
        case .warning: return Color.orange.opacity(0.15)
        case .critical: return Color.red.opacity(0.14)
        }
    }

    var symbol: String {
        switch self {
        case .normal: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "exclamationmark.octagon.fill"
        }
    }
}

struct AapsCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(AppTheme.card)
            .clipShape(RoundedRectangle(cornerRadius: AppTheme.corner, style: .continuous))
    }
}

typealias Card = AapsCard

struct CardTitle: View {
    let title: String
    var caption: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            if let caption = caption {
                Text(caption)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var valueColor: Color = .primary

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(value)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(valueColor)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

struct ValuePill: View {
    let text: String
    var tint: Color = AppTheme.accent
    var showsChevron: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.system(size: 15, weight: .medium))
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(tint.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct FieldShell<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .font(.system(size: 17))
            .padding(.horizontal, 12)
            .frame(height: 46)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.card)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(AppTheme.stroke, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct TileAction: View {
    let title: String
    let systemImage: String
    let tint: Color
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 26, weight: .regular))
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(enabled ? tint : Color.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(enabled ? AppTheme.tile : Color(uiColor: .tertiarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// 概览页两列表格行：左右居中，中间竖线，底部横线。
struct OverviewTableRow: View {
    let label: String
    let value: String
    var valueColor: Color = .primary
    var labelWidth: CGFloat
    var showsBottomLine: Bool = true

    @Environment(\.displayScale) private var displayScale

    static let height: CGFloat = 42

    private var lineWidth: CGFloat { 1 / max(displayScale, 1) }

    var body: some View {
        HStack(spacing: 0) {
            Text(label)
                .font(.system(size: 16))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: labelWidth)

            Rectangle()
                .fill(AppTheme.stroke)
                .frame(width: lineWidth)

            Text(value)
                .font(.system(size: 16))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(height: Self.height)
        .overlay(alignment: .bottom) {
            if showsBottomLine {
                Rectangle()
                    .fill(AppTheme.stroke)
                    .frame(height: lineWidth)
            }
        }
    }
}

struct PumpIllustration: View {
    private let slotWidth: CGFloat = 86
    private let slotHeight: CGFloat = 104

    var body: some View {
        Image("EquilPump")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(maxWidth: slotWidth)
            .frame(height: slotHeight)
            .accessibilityHidden(true)
    }
}

struct Callout: View {
    let text: String
    var tone: StatusTone = .warning

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: tone.symbol)
                .font(.footnote)
                .foregroundStyle(tone.foreground)
            Text(text)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tone.background)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct BulletLine: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct StepProgressIndicator: View {
    let current: Int
    let total: Int

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                ForEach(1...max(total, 1), id: \.self) { index in
                    Capsule()
                        .fill(index <= current ? Color.accentColor : Color(uiColor: .tertiarySystemFill))
                        .frame(height: 4)
                }
            }
            Text("第 \(min(current, total)) / \(total) 步")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
}
