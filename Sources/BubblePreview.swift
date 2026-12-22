import Cocoa

@MainActor
func floatingPanel(_ size: NSSize) -> NSPanel {
    let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    return panel
}

/// The message card beside a collapsed chat bubble. It fits its text and is reused for newer messages.
@MainActor
final class BubblePreview {
    let panel = floatingPanel(NSSize(width: 60, height: 36))
    private(set) var size = NSSize(width: 60, height: 36)
    private let content = NSView()
    private let button: NSButton
    private var labels = [NSTextField]()
    private static let radius: CGFloat = 18
    private static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(target: AnyObject, action: Selector) {
        button = NSButton(title: "", target: target, action: action)
        button.isBordered = false
        let bounds = NSRect(origin: .zero, size: size)
        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        let blur = NSVisualEffectView(frame: bounds)
        blur.material = .popover
        blur.state = .active
        blur.blendingMode = .behindWindow
        // A mask, unlike a layer corner radius, also shapes the window shadow.
        let r = Self.radius
        let mask = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) {
            NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        blur.maskImage = mask
        // Keeps text readable when the desktop behind is the opposite of the system appearance.
        let backing = NSBox(frame: bounds)
        backing.boxType = .custom
        backing.borderWidth = 0
        backing.cornerRadius = r
        // withAlphaComponent on a system color would freeze the current light or dark variant.
        backing.fillColor = NSColor(name: nil) {
            $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(white: 0.12, alpha: 0.6) : NSColor(white: 1, alpha: 0.6)
        }
        backing.autoresizingMask = [.width, .height]
        blur.addSubview(backing)
        blur.addSubview(content)
        panel.contentView = blur
        panel.hasShadow = true
        button.frame = content.bounds
        button.autoresizingMask = [.width, .height]
        content.addSubview(button)
    }

    func setLines(_ lines: [String], maxWidth: CGFloat) {
        labels.forEach { $0.removeFromSuperview() }
        let insetX: CGFloat = 14, insetY: CGFloat = 10
        // Text fields pad their text by 2 points per side, outside the intrinsic width.
        let padding: CGFloat = 2
        labels = lines.enumerated().map { i, value in
            let title = lines.count > 1 && i == 0
            let label = NSTextField(labelWithString: value)
            label.font = title ? .boldSystemFont(ofSize: 13) : .systemFont(ofSize: 13)
            label.textColor = .labelColor
            label.maximumNumberOfLines = title ? 1 : 2
            label.lineBreakMode = title ? .byTruncatingTail : .byWordWrapping
            label.cell?.truncatesLastVisibleLine = true
            label.preferredMaxLayoutWidth = maxWidth - insetX * 2
            var fit = label.intrinsicContentSize
            fit.width = min(ceil(fit.width), maxWidth - insetX * 2) + padding * 2
            fit.height = ceil(fit.height)
            label.setFrameSize(fit)
            return label
        }
        let gap: CGFloat = 1
        let text = labels.reduce(CGFloat(0)) { $0 + $1.frame.height } + gap * CGFloat(max(0, labels.count - 1))
        size = NSSize(width: max(44, (labels.map(\.frame.width).max() ?? 0) + (insetX - padding) * 2),
                      height: max(Self.radius * 2, text + insetY * 2))
        var y = (size.height + text) / 2
        for label in labels {
            y -= label.frame.height
            let x = labels.count == 1 ? (size.width - label.frame.width) / 2 : insetX - padding
            label.setFrameOrigin(NSPoint(x: x, y: y))
            y -= gap
            content.addSubview(label, positioned: .below, relativeTo: button)
        }
        button.setAccessibilityLabel(lines.joined(separator: " "))
    }

    /// Slides in from the bubble, or resizes in place when already showing.
    func present(at frame: NSRect, fromLeft: Bool, settled: @escaping @MainActor () -> Void) {
        if !panel.isVisible {
            panel.alphaValue = 0
            let slide: CGFloat = Self.reduceMotion ? 0 : (fromLeft ? -12 : 12)
            panel.setFrame(frame.offsetBy(dx: slide, dy: 0), display: true)
            panel.orderFrontRegardless()
        } else if Self.reduceMotion {
            panel.setFrame(frame, display: true)
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        } completionHandler: { [panel] in
            MainActor.assumeIsolated {
                panel.invalidateShadow()
                settled()
            }
        }
    }

    func dismiss() {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        } completionHandler: { [panel] in
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }
}
