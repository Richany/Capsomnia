import AppKit

// MARK: - Branded view factories

func brandLabel(
    size: CGFloat,
    weight: NSFont.Weight = .regular,
    color: NSColor,
    wraps: Bool = false
) -> NSTextField {
    let label = NSTextField(labelWithString: "")
    label.font = .systemFont(ofSize: size, weight: weight)
    label.textColor = color
    label.translatesAutoresizingMaskIntoConstraints = false
    if wraps {
        label.lineBreakMode = .byWordWrapping
        label.maximumNumberOfLines = 0
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }
    return label
}

func brandCard() -> NSView {
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = Brand.surface.cgColor
    view.layer?.cornerRadius = 14
    view.layer?.borderWidth = 1
    view.layer?.borderColor = Brand.border.cgColor
    view.translatesAutoresizingMaskIntoConstraints = false
    return view
}

func brandDivider() -> NSView {
    let view = NSView()
    view.wantsLayer = true
    view.layer?.backgroundColor = Brand.border.cgColor
    view.translatesAutoresizingMaskIntoConstraints = false
    view.heightAnchor.constraint(equalToConstant: 1).isActive = true
    return view
}

func brandStatusDot(on: Bool) -> NSView {
    let dot = NSView()
    dot.wantsLayer = true
    dot.translatesAutoresizingMaskIntoConstraints = false
    dot.widthAnchor.constraint(equalToConstant: 12).isActive = true
    dot.heightAnchor.constraint(equalToConstant: 12).isActive = true
    dot.layer?.cornerRadius = 6
    if on {
        dot.layer?.backgroundColor = Brand.led.cgColor
        dot.layer?.shadowColor = Brand.led.cgColor
        dot.layer?.shadowOpacity = 0.85
        dot.layer?.shadowRadius = 5
        dot.layer?.shadowOffset = .zero
        dot.layer?.masksToBounds = false
    } else {
        dot.layer?.backgroundColor = Brand.offDot.cgColor
        dot.layer?.borderWidth = 1
        dot.layer?.borderColor = Brand.offDotBorder.cgColor
    }
    return dot
}

enum BrandIcon {
    static func make(diameter: CGFloat, color: NSColor? = nil, glow: Bool = true) -> NSImage {
        let image = NSImage(size: NSSize(width: diameter, height: diameter))
        image.lockFocus()
        let center = NSPoint(x: diameter / 2, y: diameter / 2)
        let fillColor = color ?? Brand.led
        if glow, let glow = NSGradient(colors: [
            (color ?? Brand.ledBright).withAlphaComponent(0.95),
            fillColor.withAlphaComponent(0.45),
            fillColor.withAlphaComponent(0.0)
        ]) {
            glow.draw(fromCenter: center, radius: 0, toCenter: center, radius: diameter / 2, options: [])
        }
        fillColor.setFill()
        let radius = diameter * 0.20
        NSBezierPath(ovalIn: NSRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}

enum DotImage {
    static func make(color: NSColor) -> NSImage {
        let size = NSSize(width: 14, height: 14)
        let image = NSImage(size: size)
        image.lockFocus()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 10, height: 10)).fill()
        image.unlockFocus()
        image.isTemplate = false
        return image
    }
}

enum MenuBarIcon {
    enum State {
        case on
        case off
        case error
    }

    private static let canvasSize = NSSize(width: 18, height: 18)

    static func make(style: MenuBarIconStyle, state: State) -> NSImage {
        let size = canvasSize
        let image = NSImage(size: size, flipped: false) { _ in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fgColor: NSColor = isDark ? .white : .black

            cg.saveGState()
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            drawSolidIcon(style: style, color: fgColor, canvasSize: size, cg: cg)

            if state == .on || state == .error {
                let badgeCenter = CGPoint(x: 14.3, y: 3.7)
                let cutoutRadius: CGFloat = 3.3
                let dotRadius: CGFloat = 2.35

                cg.setBlendMode(.clear)
                cg.fillEllipse(in: CGRect(
                    x: badgeCenter.x - cutoutRadius,
                    y: badgeCenter.y - cutoutRadius,
                    width: cutoutRadius * 2,
                    height: cutoutRadius * 2
                ))

                cg.setBlendMode(.normal)
                let badgeColor = (state == .on)
                    ? NSColor(srgbRed: 0.18, green: 0.88, blue: 0.32, alpha: 1.0)
                    : NSColor.systemRed
                badgeColor.setFill()
                cg.fillEllipse(in: CGRect(
                    x: badgeCenter.x - dotRadius,
                    y: badgeCenter.y - dotRadius,
                    width: dotRadius * 2,
                    height: dotRadius * 2
                ))
            }

            cg.endTransparencyLayer()
            cg.restoreGState()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func drawSolidIcon(
        style: MenuBarIconStyle,
        color: NSColor,
        canvasSize: NSSize,
        cg: CGContext
    ) {
        color.setFill()
        color.setStroke()

        switch style {
        case .toggleSwitch:
            let pill = NSBezierPath(
                roundedRect: NSRect(x: 2.0, y: 4.5, width: 14.0, height: 9.0),
                xRadius: 4.5,
                yRadius: 4.5
            )
            pill.fill()
            cg.setBlendMode(.clear)
            let r: CGFloat = 2.8
            cg.fillEllipse(in: CGRect(x: 11.4 - r, y: 9.0 - r, width: r * 2, height: r * 2))
            cg.setBlendMode(.normal)

        case .steamingMug:
            let mug = NSBezierPath()
            mug.move(to: NSPoint(x: 3.5, y: 11.3))
            mug.line(to: NSPoint(x: 12.2, y: 11.3))
            mug.line(to: NSPoint(x: 12.2, y: 6.0))
            mug.curve(
                to: NSPoint(x: 9.2, y: 3.0),
                controlPoint1: NSPoint(x: 12.2, y: 4.2),
                controlPoint2: NSPoint(x: 10.9, y: 3.0)
            )
            mug.line(to: NSPoint(x: 6.5, y: 3.0))
            mug.curve(
                to: NSPoint(x: 3.5, y: 6.0),
                controlPoint1: NSPoint(x: 4.8, y: 3.0),
                controlPoint2: NSPoint(x: 3.5, y: 4.2)
            )
            mug.close()
            mug.fill()

            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 12.0, y: 10.1))
            handle.line(to: NSPoint(x: 13.3, y: 10.1))
            handle.curve(
                to: NSPoint(x: 13.3, y: 6.5),
                controlPoint1: NSPoint(x: 15.4, y: 10.1),
                controlPoint2: NSPoint(x: 15.4, y: 6.5)
            )
            handle.line(to: NSPoint(x: 12.0, y: 6.5))
            handle.lineWidth = 1.5
            handle.lineCapStyle = .round
            handle.stroke()

            for offsetX in [6.3, 9.4] as [CGFloat] {
                let steam = NSBezierPath()
                steam.move(to: NSPoint(x: offsetX, y: 12.6))
                steam.curve(
                    to: NSPoint(x: offsetX + 0.8, y: 15.3),
                    controlPoint1: NSPoint(x: offsetX - 0.4, y: 13.5),
                    controlPoint2: NSPoint(x: offsetX + 1.2, y: 14.4)
                )
                steam.lineWidth = 1.35
                steam.lineCapStyle = .round
                steam.stroke()
            }

        case .nightOwl:
            let owl = NSBezierPath()
            owl.move(to: NSPoint(x: 3.2, y: 14.3))
            owl.line(to: NSPoint(x: 5.9, y: 12.8))
            owl.curve(
                to: NSPoint(x: 12.1, y: 12.8),
                controlPoint1: NSPoint(x: 7.7, y: 13.5),
                controlPoint2: NSPoint(x: 10.3, y: 13.5)
            )
            owl.line(to: NSPoint(x: 14.8, y: 14.3))
            owl.line(to: NSPoint(x: 14.4, y: 9.2))
            owl.curve(
                to: NSPoint(x: 9.0, y: 2.8),
                controlPoint1: NSPoint(x: 14.8, y: 5.8),
                controlPoint2: NSPoint(x: 12.6, y: 2.8)
            )
            owl.curve(
                to: NSPoint(x: 3.6, y: 9.2),
                controlPoint1: NSPoint(x: 5.4, y: 2.8),
                controlPoint2: NSPoint(x: 3.2, y: 5.8)
            )
            owl.close()
            owl.fill()

            cg.setBlendMode(.clear)
            let eyeOuterR: CGFloat = 2.35
            cg.fillEllipse(in: CGRect(x: 6.5 - eyeOuterR, y: 9.0 - eyeOuterR, width: eyeOuterR * 2, height: eyeOuterR * 2))
            cg.fillEllipse(in: CGRect(x: 11.5 - eyeOuterR, y: 9.0 - eyeOuterR, width: eyeOuterR * 2, height: eyeOuterR * 2))
            let beak = NSBezierPath()
            beak.move(to: NSPoint(x: 9.0, y: 5.5))
            beak.line(to: NSPoint(x: 8.0, y: 7.2))
            beak.line(to: NSPoint(x: 10.0, y: 7.2))
            beak.close()
            beak.fill()

            cg.setBlendMode(.normal)
            color.setFill()
            let pupilR: CGFloat = 1.25
            cg.fillEllipse(in: CGRect(x: 6.5 - pupilR, y: 9.0 - pupilR, width: pupilR * 2, height: pupilR * 2))
            cg.fillEllipse(in: CGRect(x: 11.5 - pupilR, y: 9.0 - pupilR, width: pupilR * 2, height: pupilR * 2))

        case .energyLaptop:
            let screen = NSBezierPath(
                roundedRect: NSRect(x: 3.0, y: 5.4, width: 12.0, height: 8.6),
                xRadius: 1.5,
                yRadius: 1.5
            )
            screen.fill()
            let baseBar = NSBezierPath(
                roundedRect: NSRect(x: 1.5, y: 3.0, width: 15.0, height: 1.6),
                xRadius: 0.8,
                yRadius: 0.8
            )
            baseBar.fill()

            cg.setBlendMode(.clear)
            let bolt = NSBezierPath()
            bolt.move(to: NSPoint(x: 9.6, y: 12.6))
            bolt.line(to: NSPoint(x: 7.1, y: 9.4))
            bolt.line(to: NSPoint(x: 9.0, y: 9.4))
            bolt.line(to: NSPoint(x: 8.4, y: 6.8))
            bolt.line(to: NSPoint(x: 10.9, y: 10.0))
            bolt.line(to: NSPoint(x: 9.0, y: 10.0))
            bolt.close()
            bolt.fill()
            cg.setBlendMode(.normal)

        case .capsulePill:
            cg.saveGState()
            cg.translateBy(x: 9.0, y: 9.0)
            cg.rotate(by: 38.0 * .pi / 180.0)
            let pillRect = NSRect(x: -6.2, y: -3.1, width: 12.4, height: 6.2)
            let pillOutline = NSBezierPath(roundedRect: pillRect, xRadius: 3.1, yRadius: 3.1)
            pillOutline.lineWidth = 1.5
            pillOutline.stroke()

            let rightHalf = NSBezierPath()
            rightHalf.move(to: NSPoint(x: 0, y: -3.1))
            rightHalf.line(to: NSPoint(x: 3.1, y: -3.1))
            rightHalf.appendArc(
                withCenter: NSPoint(x: 3.1, y: 0),
                radius: 3.1,
                startAngle: -90,
                endAngle: 90
            )
            rightHalf.line(to: NSPoint(x: 0, y: 3.1))
            rightHalf.close()
            rightHalf.fill()
            cg.restoreGState()

        case .pulseWave:
            let wave = NSBezierPath()
            wave.move(to: NSPoint(x: 2.0, y: 9.0))
            wave.line(to: NSPoint(x: 5.0, y: 9.0))
            wave.line(to: NSPoint(x: 7.2, y: 14.2))
            wave.line(to: NSPoint(x: 10.0, y: 3.8))
            wave.line(to: NSPoint(x: 12.2, y: 11.0))
            wave.line(to: NSPoint(x: 13.6, y: 9.0))
            wave.line(to: NSPoint(x: 16.0, y: 9.0))
            wave.lineWidth = 1.95
            wave.lineCapStyle = .round
            wave.lineJoinStyle = .round
            wave.stroke()

        case .hourglass:
            let bars = NSBezierPath()
            bars.move(to: NSPoint(x: 4.5, y: 14.8))
            bars.line(to: NSPoint(x: 13.5, y: 14.8))
            bars.move(to: NSPoint(x: 4.5, y: 3.2))
            bars.line(to: NSPoint(x: 13.5, y: 3.2))
            bars.lineWidth = 1.65
            bars.lineCapStyle = .round
            bars.stroke()

            let topBulb = NSBezierPath()
            topBulb.move(to: NSPoint(x: 5.3, y: 14.8))
            topBulb.line(to: NSPoint(x: 5.3, y: 12.2))
            topBulb.curve(
                to: NSPoint(x: 9.0, y: 9.0),
                controlPoint1: NSPoint(x: 5.3, y: 10.4),
                controlPoint2: NSPoint(x: 9.0, y: 9.0)
            )
            topBulb.curve(
                to: NSPoint(x: 12.7, y: 12.2),
                controlPoint1: NSPoint(x: 9.0, y: 9.0),
                controlPoint2: NSPoint(x: 12.7, y: 10.4)
            )
            topBulb.line(to: NSPoint(x: 12.7, y: 14.8))
            topBulb.close()
            topBulb.fill()

            let bottomBulb = NSBezierPath()
            bottomBulb.move(to: NSPoint(x: 5.3, y: 3.2))
            bottomBulb.line(to: NSPoint(x: 5.3, y: 5.8))
            bottomBulb.curve(
                to: NSPoint(x: 9.0, y: 9.0),
                controlPoint1: NSPoint(x: 5.3, y: 7.6),
                controlPoint2: NSPoint(x: 9.0, y: 9.0)
            )
            bottomBulb.curve(
                to: NSPoint(x: 12.7, y: 5.8),
                controlPoint1: NSPoint(x: 9.0, y: 9.0),
                controlPoint2: NSPoint(x: 12.7, y: 7.6)
            )
            bottomBulb.line(to: NSPoint(x: 12.7, y: 3.2))
            bottomBulb.close()
            bottomBulb.fill()

        case .flame:
            drawSFSymbol("flame.fill", color: color, canvasSize: canvasSize)
        case .powerShield:
            drawSFSymbol("bolt.shield.fill", color: color, canvasSize: canvasSize)
        case .infinityLoop:
            drawSFSymbol("infinity.circle.fill", color: color, canvasSize: canvasSize)
        case .terminal:
            drawSFSymbol("terminal.fill", color: color, canvasSize: canvasSize)
        case .powerRing:
            drawSFSymbol("power.circle.fill", color: color, canvasSize: canvasSize)
        case .bolt:
            drawSFSymbol("bolt.fill", color: color, canvasSize: canvasSize)
        case .cup:
            drawSFSymbol("cup.and.saucer.fill", color: color, canvasSize: canvasSize, pointSize: 12.0)
        }
    }

    private static func drawSFSymbol(
        _ symbolName: String,
        color: NSColor,
        canvasSize: NSSize,
        pointSize: CGFloat = 12.8
    ) {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(hierarchicalColor: color))
        guard let base = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else {
            return
        }
        let align = base.alignmentRect
        let originX = (canvasSize.width - base.size.width) / 2.0
        let originY = (canvasSize.height / 2.0) - align.midY
        let targetRect = NSRect(origin: NSPoint(x: originX, y: originY), size: base.size)
        base.draw(in: targetRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
}
