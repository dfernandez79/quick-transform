import AppKit
import Observation
import QuickTransformCore
import SwiftUI

enum PillState: Equatable {
    case hidden
    case running(name: String, startedAt: Date)
    case success(String)
    case notice(String)
    case error(String, recordID: UUID?)
    /// A script that this Mac hasn't approved.
    case needsApproval(String)
    /// An app that macOS doesn't let us use yet.
    case needsAccess(String)
}

@MainActor
@Observable
final class PillModel {
    var state: PillState = .hidden
    var busyPulse = 0
    var hovering = false
    var hasLastResult = false
    var thumbnail: NSImage?
    /// How bright the red light of an error is, from 0 to 1.
    var errorGlow = 0.0
    /// Where the pill is in its panel, from the top left. Zero except while the
    /// pill changes size, when the panel has room for both sizes.
    var origin = CGSize.zero

    var onCancel: () -> Void = {}
    var onRetry: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onLog: (UUID?) -> Void = { _ in }
    var onReview: () -> Void = {}
    var onAllow: () -> Void = {}
    var onCopyLast: () -> Void = {}
    var onResize: () -> Void = {}
}

enum PillThumbnail {
    static let height: CGFloat = 40

    /// SVG and PDF have no pixels, so they are drawn at the size they are shown.
    private static func drawing(from data: Data) -> NSImage? {
        guard let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let size = NSSize(width: min(image.size.width * height / image.size.height, 160), height: height)
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        return image
    }

    /// Decodes the image at the size it is shown, not at full size: a 2048 × 2048
    /// image takes 16 MB.
    static func make(from data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? CGFloat,
              let pixelHeight = info[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, pixelHeight > 0 else { return drawing(from: data) }
        let scale: CGFloat = 2
        // The limit applies to the longer side.
        let maxPixels = height * scale * max(1, width / pixelHeight)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale))
    }
}

/// The floating feedback capsule (design §3.3).
@MainActor
final class PillController {
    let model = PillModel()
    private let panel = NonActivatingPanel()
    private let host: FirstMouseHostingView<PillView>
    private var fadeTask: Task<Void, Never>?
    private var glowTask: Task<Void, Never>?
    private var morphTask: Task<Void, Never>?
    /// Draws nothing. It tells the size of a state before the pill shows it.
    private let measuringModel = PillModel()
    private lazy var measuringHost = NSHostingView(rootView: PillView(model: measuringModel))
    var position: () -> PillPosition = { .topCenter }
    var caretRect: () -> CGRect? = { nil }

    init() {
        host = FirstMouseHostingView(rootView: PillView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        // The seconds, "Copy result" and "Busy" change the size while it is shown.
        model.onResize = { [weak self] in
            guard let self, self.panel.isVisible, self.morphTask == nil else { return }
            self.layout()
        }
        host.onHover = { [weak self] in self?.model.hovering = $0 }
    }

    func showRunning(_ name: String) {
        model.thumbnail = nil
        set(.running(name: name, startedAt: Date()))
    }

    func showSuccess(_ message: String, thumbnail: NSImage? = nil) {
        model.thumbnail = thumbnail
        set(.success(message))
        scheduleFade(after: thumbnail == nil ? .milliseconds(1200) : .seconds(2.5))
    }

    func showNotice(_ message: String) {
        set(.notice(message))
        scheduleFade(after: .seconds(4), staysUnderPointer: true)
    }

    func showError(_ message: String, recordID: UUID?) {
        model.thumbnail = nil
        set(.error(message, recordID: recordID))
        animateErrorGlow()
    }

    func showNeedsApproval(_ message: String) {
        model.thumbnail = nil
        set(.needsApproval(message))
    }

    func showNeedsAccess(_ message: String) {
        model.thumbnail = nil
        set(.needsAccess(message))
    }

    /// The light fades in, then settles a bit dimmer while the error stays.
    private func animateErrorGlow() {
        let settled = 0.6
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            model.errorGlow = settled
            return
        }
        glowTask = Task { [model] in
            // Lets the pill draw once without the light, so there is something to fade from.
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.7)) { model.errorGlow = 1 }
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 1.6)) { model.errorGlow = settled }
        }
    }

    func pulseBusy() {
        model.busyPulse += 1
        NSAccessibility.post(element: host, notification: .announcementRequested,
                             userInfo: [.announcement: "Busy. Cancel the current run first.", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func hide() {
        fadeTask?.cancel()
        glowTask?.cancel()
        endMorph()
        model.state = .hidden
        model.thumbnail = nil
        measuringModel.thumbnail = nil
        model.hovering = false // a hidden panel gets no mouseExited
        panel.orderOut(nil)
    }

    private func set(_ state: PillState) {
        fadeTask?.cancel()
        glowTask?.cancel()
        if panel.isVisible, model.state != .hidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            morph(to: state)
        } else {
            endMorph()
            model.errorGlow = 0
            model.state = state
            layout()
        }
        panel.orderFrontRegardless()
    }

    /// Animates from one state to the next. Resizing the panel along with the pill
    /// would stutter, so the panel first takes the room of both sizes, the pill
    /// moves inside it, and the panel shrinks to fit at the end.
    private func morph(to state: PillState) {
        let old = pillFrame
        let new = frame(for: size(of: state))
        let room = panel.frame.union(old).union(new)
        func origin(of pill: NSRect) -> CGSize {
            CGSize(width: pill.minX - room.minX, height: room.maxY - pill.maxY)
        }
        model.origin = origin(of: old)
        panel.setFrame(room, display: false)
        host.layoutSubtreeIfNeeded() // draws the old state in place, to animate from there
        pillFrame = new
        withAnimation(.smooth(duration: 0.4)) {
            model.errorGlow = 0
            model.state = state
            model.origin = origin(of: new)
        }
        morphTask?.cancel()
        morphTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            guard let self, !Task.isCancelled else { return }
            self.endMorph()
            self.layout()
        }
    }

    private func endMorph() {
        morphTask?.cancel()
        morphTask = nil
        model.origin = .zero
    }

    private func size(of state: PillState) -> CGSize {
        measuringModel.thumbnail = model.thumbnail
        measuringModel.hasLastResult = model.hasLastResult
        measuringModel.hovering = model.hovering
        measuringModel.state = state
        measuringHost.layoutSubtreeIfNeeded()
        return measuringHost.fittingSize
    }

    /// Asks where the pointer is instead of relying on enter and exit events:
    /// a missed exit would leave the pill on screen for good.
    private func scheduleFade(after delay: Duration, staysUnderPointer: Bool = false) {
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while staysUnderPointer, !Task.isCancelled, let self, self.panel.frame.contains(NSEvent.mouseLocation) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let self, !Task.isCancelled else { return }
            self.hide()
        }
    }

    func layout() {
        host.layoutSubtreeIfNeeded()
        pillFrame = frame(for: host.fittingSize)
        panel.setFrame(pillFrame, display: true)
    }

    /// The frame of the pill on screen. The panel is larger while it changes size.
    private var pillFrame = NSRect.zero

    private func frame(for size: CGSize) -> NSRect {
        let caret = caretRect()
        let screen = ScreenPlacement.screen(containing: caret.map { CGPoint(x: $0.midX, y: $0.midY) })
        let v = screen.visibleFrame
        var origin: CGPoint
        switch position() {
        case .topCenter:
            origin = CGPoint(x: v.midX - size.width / 2, y: v.maxY - size.height - 12)
        case .bottomCenter:
            origin = CGPoint(x: v.midX - size.width / 2, y: v.minY + 24)
        case .nearCaret:
            if let caret {
                origin = CGPoint(x: caret.minX, y: caret.minY - size.height - 8)
            } else {
                origin = CGPoint(x: v.midX - size.width / 2, y: v.maxY - size.height - 12)
            }
        }
        return ScreenPlacement.clamp(NSRect(origin: origin, size: size), to: screen)
    }
}

struct PillView: View {
    @Bindable var model: PillModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulse = false

    var body: some View {
        ZStack { content.id(kind).transition(.blurReplace) }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .clipShape(shape) // a longer message leaves while the pill shrinks
            // Always there, at zero outside errors, so it resizes along with the pill.
            .background { errorLight.opacity(model.errorGlow) }
            .panelGlass(in: shape, light: .white.opacity(isError ? (isDark ? 0.35 : 0) : 1)) // dimmer, so the red isn't washed out
            .overlay { errorRim.opacity(model.errorGlow).allowsHitTesting(false) }
            .overlay { if pulse { shape.strokeBorder(.orange, lineWidth: 2) } }
            .scaleEffect(pulse && !reduceMotion ? 1.06 : 1)
            .padding(6)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in model.onResize() }
            .onChange(of: model.busyPulse) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { pulse = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { pulse = false }
                }
            }
            .accessibilityElement(children: .contain)
            .offset(model.origin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Changes when the pill shows something else, so one fades into the other.
    private var kind: Int {
        switch model.state {
        case .hidden: 0
        case .running: 1
        case .success: 2
        case .notice: 3
        case .error: 4
        case .needsApproval: 5
        case .needsAccess: 6
        }
    }

    /// A capsule for one line, a rounded box for more.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16) }

    private var isDark: Bool { colorScheme == .dark }

    private var isError: Bool {
        if case .error = model.state { true } else { false }
    }

    /// Two soft red lights at the center, one from the top edge and a smaller one
    /// from the bottom edge. Each spreads along the border more than inwards.
    private var errorLight: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                // On light glass a faint red turns pale pink, so it takes a stronger
                // light, kept closer to the edge, to look like one.
                if isDark {
                    lights(in: size, top: 0.24, bottom: 0.09)
                    shape.stroke(.red, lineWidth: 8).blur(radius: 9)
                        .mask(lights(in: size, top: 0.55, bottom: 0.22, spread: 1.5))
                } else {
                    lights(in: size, top: 0.34, bottom: 0.12)
                    shape.stroke(Self.lightModeRed, lineWidth: 9).blur(radius: 5)
                        .mask(lights(in: size, top: 1, bottom: 0.45, spread: 1.3))
                }
            }
        }
        .clipShape(shape)
    }

    private func lights(in size: CGSize, top: Double, bottom: Double, spread: Double = 1) -> some View {
        ZStack {
            glow(top).frame(width: size.width * 0.8 * spread, height: size.height * 1.6)
                .position(x: size.width / 2, y: 0)
            glow(bottom).frame(width: size.width * 0.5 * spread, height: size.height)
                .position(x: size.width / 2, y: size.height)
        }
        .frame(width: size.width, height: size.height)
    }

    private static let lightModeRed = Color(red: 1, green: 0.08, blue: 0.05)

    /// A bell-shaped falloff, so the light has no visible edge.
    private func glow(_ strength: Double) -> some View {
        EllipticalGradient(stops: (0...8).map { step in
            let t = Double(step) / 8
            return .init(color: (isDark ? .red : Self.lightModeRed).opacity(strength * pow(cos(t * .pi / 2), 2)), location: t)
        }, center: .center, startRadiusFraction: 0, endRadiusFraction: 0.5)
    }

    /// The edge of the glass catching both lights.
    private var errorRim: some View {
        ZStack {
            rim(spread: 0.45, strength: isDark ? 0.4 : 0.9).mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .center))
            rim(spread: 0.3, strength: isDark ? 0.18 : 0.45).mask(LinearGradient(colors: [.clear, .black], startPoint: .center, endPoint: .bottom))
        }
    }

    private func rim(spread: Double, strength: Double) -> some View {
        let red = isDark ? Color(red: 1, green: 0.35, blue: 0.3) : Self.lightModeRed
        return shape.strokeBorder(LinearGradient(stops: [
            .init(color: red.opacity(0), location: 0.5 - spread),
            .init(color: red.opacity(strength), location: 0.5),
            .init(color: red.opacity(0), location: 0.5 + spread),
        ], startPoint: .leading, endPoint: .trailing), lineWidth: 1)
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .hidden:
            EmptyView()
        case .running(let name, let startedAt):
            HStack(spacing: 8) {
                // Not a ProgressView: it turns black while the pill blurs in.
                Image(systemName: "progress.indicator")
                    .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeat(.continuous))
                    .foregroundStyle(.secondary)
                    .font(.system(size: 15))
                    .frame(width: 16, height: 16)
                    .accessibilityHidden(true)
                // Not on the stack: it would replace the label of the button too.
                MessageText("\(name)…", lines: 1).accessibilityLabel("Running \(name)")
                TimelineView(.periodic(from: startedAt, by: 1)) { ctx in
                    Text("\(Int(ctx.date.timeIntervalSince(startedAt)))s")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if model.busyPulse > 0, pulse {
                    Text("Busy").foregroundStyle(.orange)
                }
                Button(action: model.onCancel) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Cancel")
                    .accessibilityLabel("Cancel \(name)")
            }
        case .success(let message):
            HStack(spacing: 8) {
                if let thumb = model.thumbnail {
                    Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit).frame(height: PillThumbnail.height).clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                MessageText(message)
            }
            .accessibilityElement(children: .combine)
        case .notice(let message):
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundStyle(.blue)
                MessageText(message)
                if model.hovering, model.hasLastResult {
                    Button("Copy result", action: model.onCopyLast).buttonStyle(PillButtonStyle())
                }
            }
            .accessibilityElement(children: .combine)
        case .error(let message, let recordID):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(isDark ? .yellow : .red) // yellow is lost on light red
                    .accessibilityHidden(true)
                MessageText(message).accessibilityLabel("Error: \(message)")
                Group {
                    Button("Log") { model.onLog(recordID) }
                    Button("Retry", action: model.onRetry)
                    Button("Dismiss", action: model.onDismiss)
                }
                .buttonStyle(PillButtonStyle())
                .fixedSize()
            }
        case .needsApproval(let message):
            blocked(message, button: "Review", action: model.onReview)
        case .needsAccess(let message):
            blocked(message, button: "Allow…", action: model.onAllow)
        }
    }

    /// The user has to allow something before the command can run.
    private func blocked(_ message: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange).accessibilityHidden(true)
            MessageText(message)
            Group {
                Button(button, action: action)
                Button("Dismiss", action: model.onDismiss)
            }
            .buttonStyle(PillButtonStyle())
            .fixedSize()
        }
    }
}

/// Wraps instead of making the pill wider. The tooltip has the whole message.
private struct MessageText: View {
    let message: String
    let lines: Int

    init(_ message: String, lines: Int = 4) {
        self.message = message
        self.lines = lines
    }

    var body: some View {
        MaxWidthLayout(maxWidth: 360) {
            Text(message).lineLimit(lines).multilineTextAlignment(.leading).help(message)
        }
    }
}

/// `.frame(maxWidth:)` inside `.fixedSize()` measures the text as one line but
/// draws it wrapped, which cut off the pill. This measures it wrapped.
private struct MaxWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = min(proposal.width ?? maxWidth, maxWidth)
        return subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Link blue disappears on glass over some backgrounds. The text color doesn't.
private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(.primary.opacity(configuration.isPressed ? 0.28 : 0.14), in: Capsule())
            .contentShape(Capsule())
    }
}
