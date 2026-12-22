import AppKit

final class MeterView: NSView {
    struct Bar: Equatable {
        var ratio: Double
        var measured: Bool
        var label: String

        init(ratio: Double, measured: Bool = true, label: String = "") {
            self.ratio = ratio.isFinite ? min(1, max(0, ratio)) : 0
            self.measured = measured
            self.label = label
        }
    }

    var bars: [Bar] = [] {
        didSet {
            updateAccessibility()
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 40, height: 18)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel("AI coding plan ROI meter")
        updateAccessibility()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel("AI coding plan ROI meter")
        updateAccessibility()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()

        let visible: [Bar]
        if bars.isEmpty {
            visible = [
                Bar(ratio: 0, measured: false, label: "No data"),
                Bar(ratio: 0, measured: false, label: "No data"),
            ]
        } else {
            visible = Array(bars.prefix(3))
        }

        let count = visible.count
        let gap: CGFloat = 2
        let availableHeight = max(3, bounds.height - gap * CGFloat(count + 1))
        let h = max(2.5, availableHeight / CGFloat(count))
        let trackWidth = max(4, bounds.width - 2)

        for (i, bar) in visible.enumerated() {
            let y = gap + CGFloat(i) * (h + gap)
            let track = NSRect(x: 1, y: y, width: trackWidth, height: h)
            let radius = min(1.5, h / 2)
            let trackPath = NSBezierPath(roundedRect: track, xRadius: radius, yRadius: radius)

            if bar.measured {
                NSColor.labelColor.withAlphaComponent(0.20).setFill()
                trackPath.fill()

                let clamped = bar.ratio.isFinite ? min(1, max(0, bar.ratio)) : 0
                if clamped > 0 {
                    let fillWidth = min(track.width, max(2, track.width * CGFloat(clamped)))
                    let fillRect = NSRect(x: track.minX, y: track.minY, width: fillWidth, height: track.height)
                    let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius)
                    NSColor.labelColor.setFill()
                    fillPath.fill()
                }
            } else {
                let inset = track.insetBy(dx: 0.5, dy: 0.5)
                let dashed = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)
                dashed.lineWidth = 0.8
                let pattern: [CGFloat] = [2, 2]
                dashed.setLineDash(pattern, count: pattern.count, phase: 0)
                NSColor.labelColor.withAlphaComponent(0.42).setStroke()
                dashed.stroke()
            }
        }
    }

    private func updateAccessibility() {
        if bars.isEmpty {
            setAccessibilityValue("Scanning subscriptions")
            toolTip = "Plan Analysis — scanning subscriptions"
            return
        }
        let summary = bars.prefix(3).map { bar in
            if bar.measured {
                return "\(bar.label) (\(Int((bar.ratio * 100).rounded()))%)"
            }
            return "\(bar.label) (unmeasured)"
        }.joined(separator: ", ")
        setAccessibilityValue(summary)
        toolTip = "Plan Analysis: \(summary)"
    }
}
