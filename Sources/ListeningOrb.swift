import AppKit

@MainActor
final class ListeningOrb {
    private let panel: NSPanel

    init() {
        let size = NSSize(width: 151, height: 54)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let surface = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        surface.appearance = NSAppearance(named: .darkAqua)
        surface.material = .hudWindow
        surface.blendingMode = .behindWindow
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 19
        surface.layer?.masksToBounds = true
        surface.layer?.borderWidth = 1
        surface.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        surface.addSubview(OrbGlyph(frame: NSRect(x: 8, y: 5, width: 44, height: 44)))

        let label = NSTextField(labelWithString: "Listening…")
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.frame = NSRect(x: 58, y: 18, width: 80, height: 18)
        surface.addSubview(label)
        panel.contentView = surface
        self.panel = panel
    }

    func show() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let bounds = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: bounds.maxX - panel.frame.width - 22, y: bounds.minY + 22))
        panel.orderFrontRegardless()
    }

    func hide() { panel.orderOut(nil) }
}

private final class OrbGlyph: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let center = NSPoint(x: bounds.midX, y: bounds.midY)
        let blue = NSColor(srgbRed: 0.29, green: 0.53, blue: 1, alpha: 0.39)
        NSGradient(starting: blue, ending: blue.withAlphaComponent(0))?
            .draw(fromCenter: center, radius: 3, toCenter: center, radius: 21, options: [.drawsBeforeStartingLocation])
        let sphere = NSBezierPath(ovalIn: bounds.insetBy(dx: 9, dy: 9))
        let colors = [
            NSColor(srgbRed: 0.93, green: 0.97, blue: 1, alpha: 1),
            NSColor(srgbRed: 0.43, green: 0.67, blue: 1, alpha: 1),
            NSColor(srgbRed: 0.94, green: 0.47, blue: 0.25, alpha: 1)
        ]
        NSGradient(colors: colors)?.draw(in: sphere, angle: -52)
    }
}
