import AVFoundation
import SwiftUI

/// How to allow the app in System Settings, on a silent loop. Clicking pauses it.
/// Hidden from VoiceOver: the steps next to it say the same.
struct OnboardingVideo: View {
    static let size = CGSize(width: 400, height: 250)
    /// Nil if the app was built without the video, such as with `swift run`.
    static var url: URL? { Bundle.main.url(forResource: "AllowAccess", withExtension: "mp4") }

    @State private var playing: Bool
    private let url: URL

    /// With Reduce Motion it waits for a click.
    init?(reduceMotion: Bool) {
        guard let url = Self.url else { return nil }
        self.url = url
        _playing = State(initialValue: !reduceMotion)
    }

    var body: some View {
        LoopingPlayer(url: url, playing: playing)
            .overlay {
                if !playing {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 44))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.55))
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
            .contentShape(Rectangle())
            .onTapGesture { playing.toggle() }
            .help(playing ? "Click to pause" : "Click to play")
            .accessibilityHidden(true)
    }
}

/// A bare player layer. AVKit's player view would add controls, and one more framework.
private struct LoopingPlayer: NSViewRepresentable {
    let url: URL
    let playing: Bool

    func makeNSView(context: Context) -> PlayerView { PlayerView(url: url) }

    func updateNSView(_ view: PlayerView, context: Context) {
        if playing { view.player.play() } else { view.player.pause() }
    }

    static func dismantleNSView(_ view: PlayerView, coordinator: ()) { view.stop() }
}

private final class PlayerView: NSView {
    let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(url: URL) {
        super.init(frame: .zero)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        let playerLayer = AVPlayerLayer(player: player)
        playerLayer.videoGravity = .resizeAspectFill
        layer = playerLayer
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
    }
}
