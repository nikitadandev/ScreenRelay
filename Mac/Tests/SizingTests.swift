import ScreenCaptureKit
@main struct SizingTests {
    static func main() {
        for w in [960, 1280, 1920] {
            let h = w * 9 / 16
            let full = CGRect(x: 0, y: 0, width: w, height: h)
            for mode in [Sizing.fit, .stretch, .crop] {
                let c = SCStreamConfiguration()
                c.width = w
                c.height = h
                mode.configure(c, source: CGSize(width: 1440, height: 900))
                switch mode {
                case .fit:
                    precondition(c.preservesAspectRatio && Int(c.destinationRect.width) == w * 9 / 10)
                case .stretch:
                    precondition(!c.preservesAspectRatio && c.destinationRect == full && c.sourceRect == .zero)
                case .crop:
                    precondition(c.destinationRect == full && c.sourceRect == CGRect(x: 0,y: 45,width: 1440,height: 810))
                }
                print(w, mode, c.destinationRect, c.sourceRect)
            }
        }
    }
}
