import SwiftUI

enum Theme {
    static let base = Color(rgb: 0x0C1726)
    static let panel = Color(rgb: 0x152539)
    static let divider = Color(rgb: 0x2B4057)
    static let ink = Color(rgb: 0xF5FAFF)
    static let secondary = Color(rgb: 0xB1C2D5)
    static let accent = Color(rgb: 0x64E7C4)
    static let danger = Color(rgb: 0xFFA8A3)
    static let warning = Color(rgb: 0xFFCE9C)
}

extension Color {
    init(rgb: Int) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct ActionButton: ButtonStyle {
    var fill: Color = Theme.accent
    var ink: Color = Theme.base
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 15, weight: .semibold))
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .opacity(!enabled ? 0.5 : configuration.isPressed ? 0.75 : 1)
    }
}

/// The same two screens and landscape used by the TV's native Canvas view.
struct Devices: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 400, y: size.height / 290)
            context.translateBy(x: 6, y: -35)
            func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: Int) {
                context.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r),
                             with: .color(Color(rgb: color)))
            }
            func scene(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
                var ctx = context
                ctx.translateBy(x: x, y: y)
                ctx.scaleBy(x: width / 256, y: width / 256)
                let rect = Path(roundedRect: CGRect(x: 0, y: 0, width: 256, height: 144), cornerRadius: 5)
                ctx.clip(to: rect)
                ctx.fill(rect, with: .linearGradient(Gradient(colors: [Color(rgb: 0x314C9B), Color(rgb: 0x478CAC),
                                                                    Color(rgb: 0x83E6CB)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 232, y: 150)))
                ctx.fill(Path(ellipseIn: CGRect(x: 146, y: 19, width: 70, height: 70)), with: .color(.white.opacity(0.25)))
                ctx.fill(Path(ellipseIn: CGRect(x: 156, y: 29, width: 50, height: 50)), with: .color(Color(rgb: 0xDAFFF3)))
                for i in 0..<13 {
                    let x = 11 + i * 43 % 133, y = 11 + i * 27 % 41
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 2, height: 2)), with: .color(.white))
                }
                func hill(_ y: CGFloat, _ c1: CGPoint, _ c2: CGPoint, _ end: CGFloat, _ rgb: Int) {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y))
                    path.addCurve(to: CGPoint(x: 256, y: end), control1: c1, control2: c2)
                    path.addLine(to: CGPoint(x: 256, y: 144))
                    path.addLine(to: CGPoint(x: 0, y: 144))
                    path.closeSubpath()
                    ctx.fill(path, with: .color(Color(rgb: rgb)))
                }
                hill(109, .init(x: 107, y: 14), .init(x: 105, y: 139), 63, 0x297995)
                hill(122, .init(x: 93, y: 151), .init(x: 110, y: 67), 86, 0x14436D)
                hill(85, .init(x: 103, y: 70), .init(x: 140, y: 180), 111, 0x182D51)
            }
            context.fill(Path(CGRect(x: -10, y: 35, width: 420, height: 290)),
                         with: .radialGradient(Gradient(colors: [Theme.accent.opacity(0.24), .clear]),
                                               center: CGPoint(x: 198, y: 174), startRadius: 0, endRadius: 144))
            for r: CGFloat in [122, 141] {
                context.stroke(Path(ellipseIn: CGRect(x: 191-r, y: 180-r, width: 2*r, height: 2*r)),
                               with: .color(Theme.accent.opacity(0.15)), lineWidth: 1.4)
            }
            panel(204,230,46,22,3,0x447881)
            panel(173,250,108,6,3,0x90B8BA)
            panel(91,73,272,160,12,0x64E7C4)
            panel(95,77,264,152,8,0x11243A)
            scene(99,81,256)
            panel(36,174,178,107,9,0xE6F4F6)
            panel(40,178,170,101,6,0x142237)
            scene(45,183,160)
            panel(18,277,214,9,5,0xD5ECF1)
            panel(105,277,40,4,2,0x88A2B3)
        }.aspectRatio(400/290, contentMode: .fit).accessibilityHidden(true)
    }
}
