import AVKit
import SkyKit
import SwiftUI

/// What you get after the shutter closes: the result, the controls that still matter, and
/// a decision.
///
/// Nothing has been written to Photos yet. For a stack the curve is still live — the
/// accumulator holds the summed frames in float32, so dragging the stretch slider
/// re-develops from the original light instead of pushing an already-developed JPEG around.
/// That is the same latitude a RAW file gives you, and it is worth more here than anywhere
/// else: nobody can judge a night sky exposure on a phone screen in the dark.
struct ReviewView: View {

    @Bindable var model: CaptureViewModel
    @State private var player: AVPlayer?
    /// The curve is closed until asked for: open, it covered half of the picture being judged.
    @State private var showsDevelop = false

    var body: some View {
        VStack(spacing: 0) {
            header

            if model.mode.isDetector {
                eventList
            } else if let url = model.reviewVideoURL {
                videoPlayer(url: url)
            } else if showsDevelop {
                curveControls
            }

            actions
        }
        .background(NightTheme.background)
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(NightTheme.mono(12, weight: .bold))
                    .foregroundStyle(NightTheme.primary)
                Text(summary)
                    .font(NightTheme.mono(10))
                    .foregroundStyle(NightTheme.dim)
                if let skyLine {
                    Text(skyLine)
                        .font(NightTheme.mono(10, weight: .bold))
                        .foregroundStyle(NightTheme.accent)
                }
            }
            Spacer()
            if !model.mode.isDetector, model.reviewVideoURL == nil, model.canSaveResult {
                developToggle
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var summary: String {
        if model.mode.isDetector {
            let clips = model.events.count
            if clips == 0 { return String(localized: "Nothing crossed the frame") }
            let clipsText = clips == 1
                ? String(localized: "1 clip")
                : String(format: String(localized: "%d clips"), clips)
            return clipsText + String(format: String(localized: " · %d detected"), model.progress.eventsDetected)
        }
        if model.reviewVideoURL != nil {
            return String(format: String(localized: "%d frames"), model.progress.segmentsCompleted) + " · "
                + String(format: "%.1fs", model.timelapse.videoDuration)
        }
        var parts = [String(format: String(localized: "%d frames"), model.progress.framesStacked)]
        if model.progress.noiseReductionStops > 0 {
            parts.append(String(format: String(localized: "−%.1f stops noise"), model.progress.noiseReductionStops))
        }
        if model.progress.framesRejected > 0 {
            parts.append(String(format: String(localized: "%d dropped"), model.progress.framesRejected))
        }
        return parts.joined(separator: " · ")
    }

    /// The sky the stack was taken under, from its own stars.
    private var skyLine: String? {
        if let reading = model.sky.reading {
            return String(
                format: String(localized: "SKY %.1f MAG/ARCSEC² · BORTLE %d · NAKED EYE %.1f"),
                reading.skyBrightness, reading.bortle, reading.nakedEyeLimit
            )
        }
        return model.sky.isMeasuring ? String(localized: "MEASURING THE SKY…") : nil
    }

    private var headline: String {
        if model.session.stoppedForHeat { return String(localized: "STOPPED: THE PHONE GOT TOO HOT") }
        if model.mode.isDetector { return String(localized: "WATCH ENDED") }
        if model.isMoonMode, model.progress.framesStacked == 0 { return String(localized: "NO MOON FOUND") }
        if !model.canSaveResult { return String(localized: "NOTHING STACKED") }
        return model.reviewVideoURL == nil
            ? String(localized: "STACK COMPLETE")
            : String(localized: "TIME-LAPSE COMPLETE")
    }

    // MARK: - Events

    private var eventList: some View {
        Group {
            if model.events.isEmpty {
                VStack(spacing: 6) {
                    Text("No events")
                        .font(NightTheme.mono(13, weight: .semibold))
                        .foregroundStyle(NightTheme.dim)
                    Text("A quiet sky, or the threshold is too strict.")
                        .font(NightTheme.mono(10))
                        .foregroundStyle(NightTheme.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(model.events) { event in
                            eventRow(event)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    /// On the sky when the pointing solved: length and the shower it points back to.
    private func eventDetail(_ event: CaptureViewModel.RecordedEvent) -> String {
        guard let meteor = event.meteor else {
            return String(format: String(localized: " · %.0f° across frame"), event.angle)
        }
        let shower = meteor.shower.flatMap { code in MeteorShower.catalog.first { $0.code == code }?.name }
            ?? String(localized: "sporadic")
        return String(format: String(localized: " · %.0f° long · %@"), meteor.length, shower)
    }

    private func eventRow(_ event: CaptureViewModel.RecordedEvent) -> some View {
        HStack(spacing: 12) {
            Image(systemName: event.isStreak ? "line.diagonal" : "circle")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(event.isStreak ? NightTheme.accent : NightTheme.dim)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.isStreak ? "Streak" : "Flash")
                    .font(NightTheme.mono(12, weight: .semibold))
                    .foregroundStyle(NightTheme.primary)
                Text(event.date.formatted(date: .omitted, time: .standard) + eventDetail(event))
                    .font(NightTheme.mono(9))
                    .foregroundStyle(NightTheme.dim)
            }

            Spacer()

            ShareLink(item: event.url) {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 14))
                    .foregroundStyle(NightTheme.secondary)
            }
        }
        .padding(10)
        .background(NightTheme.background.opacity(0.6))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(NightTheme.dim.opacity(0.4), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Video

    private func videoPlayer(url: URL) -> some View {
        VideoPlayer(player: player)
            .aspectRatio(contentMode: .fit)
            .onAppear {
                let player = AVPlayer(url: url)
                // Night time-lapses are seconds long; looping makes them watchable without
                // reaching for a control every two seconds.
                player.actionAtItemEnd = .none
                self.player = player
                player.play()
            }
            // Tied to the view, so it goes when the review does. A block observer added in
            // `onAppear` was never removed and kept every reviewed clip's player alive.
            .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
                guard let player, (note.object as? AVPlayerItem) === player.currentItem else { return }
                player.seek(to: .zero)
                player.play()
            }
            .onDisappear {
                player?.pause()
                player = nil
            }
    }

    // MARK: - Curve

    private var developToggle: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showsDevelop.toggle() }
        } label: {
            Label("DEVELOP", systemImage: showsDevelop ? "chevron.down" : "slider.horizontal.3")
                .font(NightTheme.mono(11, weight: .bold))
                .foregroundStyle(showsDevelop ? NightTheme.primary : NightTheme.secondary)
                .padding(.horizontal, 10)
                .frame(minHeight: 36)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(NightTheme.dim.opacity(0.5), lineWidth: 1)
                )
        }
        .accessibilityLabel(showsDevelop ? "Hide develop controls" : "Show develop controls")
    }

    private var curveControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            ToneControls(tone: $model.reviewTone) {
                model.reviewToneChanged()
            }

            Text("Re-developed from the stacked frames, not from the preview — push it as far as you like.")
                .font(NightTheme.mono(9))
                .foregroundStyle(NightTheme.dim)
        }
        .padding(16)
    }

    // MARK: - Actions

    private var actions: some View {
        VStack(spacing: 8) {
            if let message = model.lastSavedMessage {
                Text(message)
                    .font(NightTheme.mono(10, weight: .semibold))
                    .foregroundStyle(NightTheme.accent)
            }

            HStack(spacing: 12) {
                Button {
                    Task {
                        if model.mode.isDetector { model.clearEvents() }
                        await model.dismissReview()
                    }
                } label: {
                    Text(model.canSaveResult ? LocalizedStringKey("Discard") : "Done")
                        .font(NightTheme.mono(13, weight: .semibold))
                        .foregroundStyle(NightTheme.dim)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(NightTheme.dim.opacity(0.5), lineWidth: 1)
                        )
                }

                if model.canSaveResult { saveButton }
            }
        }
        .padding(16)
    }

    private var saveButton: some View {
        Button {
            Task {
                if model.mode.isDetector {
                    await model.saveAllEvents()
                } else {
                    await model.saveResult()
                }
                await model.dismissReview()
            }
        } label: {
            Text(model.mode.isDetector
                 ? String(format: String(localized: "Save %d to Photos"), model.events.count)
                 : String(localized: "Save to Photos"))
                .font(NightTheme.mono(13, weight: .bold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(NightTheme.primary)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }
}
