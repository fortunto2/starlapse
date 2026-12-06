import SkyKit
import SwiftUI

/// The readouts that sit above the shutter: what the sky is doing before a capture, and
/// what the capture is doing during one.
///
/// Split out of `CaptureView` when that file crossed the size limit — the panels are pure
/// presentation of `plan` and `progress`, with no bearing on the camera controls around them.
struct StatusPanels: View {

    let model: CaptureViewModel

    var body: some View {
        if model.state.isCapturing {
            if model.mode.isDetector {
                detectorPanel
            } else {
                stackProgressPanel
            }
        } else {
            conditionsPanel
        }
    }

    // MARK: - Panels

    var conditionsPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            if model.cameraSilent {
                Text("THE CAMERA IS SENDING EMPTY FRAMES · RESTART THE iPHONE")
                    .font(NightTheme.mono(11, weight: .bold))
                    .foregroundStyle(NightTheme.accent)
            }
            if let plan = model.plan {
                Text(plan.conditions.summary.uppercased())
                    .font(NightTheme.mono(11, weight: .bold))
                    .foregroundStyle(NightTheme.primary)
                Text(SkyEventText.summary(plan))
                    .font(NightTheme.mono(9, weight: .semibold))
                    .foregroundStyle(NightTheme.secondary)

                if let shower = plan.headlineShower {
                    showerRow(shower)
                }

                if let next = model.nextEvent {
                    eventsRow(next)
                }

                if model.showsAim, let aim = model.aimPoint {
                    ReadoutRow(label: "Aim", value: "\(aim.compass) · \(aim.subject)")
                    Text(aim.reason)
                        .font(NightTheme.mono(9))
                        .foregroundStyle(NightTheme.dim)
                }

                let planets = plan.visiblePlanets
                if !planets.isEmpty {
                    ReadoutRow(
                        label: "Planets up",
                        value: planets.map(\.name).joined(separator: " · ")
                    )
                }
            } else {
                Text(model.attitude.authorizationDenied
                     ? "LOCATION DENIED — SKY GUIDANCE OFF"
                     : "ACQUIRING LOCATION…")
                    .font(NightTheme.mono(11))
                    .foregroundStyle(NightTheme.dim)
            }

            if let focus = model.focusResult {
                Text(focus.message)
                    .font(NightTheme.mono(10, weight: .semibold))
                    .foregroundStyle(NightTheme.accent)
            }

            if let message = model.lastSavedMessage {
                Text(message)
                    .font(NightTheme.mono(10, weight: .semibold))
                    .foregroundStyle(NightTheme.accent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightPanel()
    }

    /// The season in one line. Free users see which shower and when; the night, hour,
    /// rate and Moon for their latitude are behind the sheet, which is Pro.
    @ViewBuilder
    private func eventsRow(_ next: ShowerForecast) -> some View {
        if model.showsEvents {
            linkRow(icon: "calendar", text: eventsRowText(next), trailing: "›") {
                model.showsEventsSheet = true
            }
        } else {
            proRow(eventsRowText(next))
        }
    }

    /// Tonight's shower: its rate for Pro, its name and the way to the paywall otherwise.
    @ViewBuilder
    private func showerRow(_ shower: SkyDirector.ShowerActivity) -> some View {
        if model.showsEvents {
            if shower.isWorthShooting {
                ReadoutRow(
                    label: LocalizedStringKey(shower.shower.name),
                    value: String(format: String(localized: "~%.0f meteors/h"), shower.expectedHourlyRate),
                    highlighted: true
                )
            }
        } else {
            // The event is named for free; where to aim for it is Pro.
            proRow(String(format: String(localized: "%@ TONIGHT · WHERE TO AIM"), shower.shower.name.uppercased()))
        }
    }

    /// A locked line: what Pro would show here, and a tap away from the paywall.
    private func proRow(_ text: String) -> some View {
        linkRow(icon: "lock.fill", text: text, trailing: "PRO") {
            model.showsPaywall = true
        }
    }

    private func linkRow(
        icon: String, text: String, trailing: LocalizedStringKey, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(text)
                Spacer()
                Text(trailing)
            }
            .font(NightTheme.mono(10, weight: .bold))
            .foregroundStyle(NightTheme.accent)
        }
    }

    /// Under every running session: the heat notice, and the one rule of the night.
    @ViewBuilder
    private var sessionFooter: some View {
        if model.isHot {
            Text("PHONE IS HOT · SCREEN UPDATES SLOWED")
                .font(NightTheme.mono(10, weight: .bold))
                .foregroundStyle(NightTheme.accent)
        }
        Text("KEEP THE APP OPEN — iOS STOPS THE CAMERA IN THE BACKGROUND")
            .font(NightTheme.mono(9))
            .foregroundStyle(NightTheme.dim)
    }

    private func eventsRowText(_ next: ShowerForecast) -> String {
        let name = next.shower.name.uppercased()
        if next.isTonight(model.planDate, longitude: model.longitude) {
            return String(format: String(localized: "TONIGHT · %@ · ~%.0f/H"), name, next.bestRate)
        }
        let day = next.bestNight.formatted(.dateTime.day().month(.abbreviated).locale(.autoupdatingCurrent))
        return String(format: String(localized: "NEXT · %@ · %@"), name, day.uppercased())
    }

    var detectorPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle()
                    .fill(NightTheme.accent)
                    .frame(width: 8, height: 8)
                Text("WATCHING")
                    .font(NightTheme.mono(12, weight: .bold))
                    .foregroundStyle(NightTheme.primary)
                Spacer()
                Text(model.detectorSettings.summary)
                    .font(NightTheme.mono(9))
                    .foregroundStyle(NightTheme.dim)
            }

            ReadoutRow(
                label: "Clips recorded",
                value: "\(model.progress.eventsRecorded)",
                highlighted: model.progress.eventsRecorded > 0
            )
            if model.progress.eventsDetected != model.progress.eventsRecorded {
                ReadoutRow(
                    label: "Detected",
                    value: "\(model.progress.eventsDetected)"
                )
            }

            sessionFooter
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightPanel()
    }

    var stackProgressPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: model.progress.fraction)
                .tint(NightTheme.secondary)

            ReadoutRow(
                label: "Frames stacked",
                value: "\(model.progress.framesStacked) / \(model.progress.framesRequested)",
                highlighted: true
            )
            if model.settings.stackMode != .trails, model.progress.noiseReductionStops > 0 {
                ReadoutRow(
                    label: "Noise reduction",
                    value: String(format: String(localized: "−%.1f stops"), model.progress.noiseReductionStops)
                )
            }

            if model.settings.stackMode.alignsStars {
                let tracking = String(
                    format: String(localized: "%d stars · %.2f px"),
                    model.progress.starsTracked, model.progress.alignmentResidual
                )
                ReadoutRow(
                    label: model.progress.isTracking ? "Tracking" : "Searching for stars",
                    value: model.progress.isTracking
                        ? tracking
                        : String(format: String(localized: "%d stars"), model.progress.starsTracked),
                    highlighted: !model.progress.isTracking
                )
            }

            if model.progress.framesRejected > 0 {
                ReadoutRow(label: "Dropped", value: "\(model.progress.framesRejected)")
            }
            if model.isMoonMode, model.progress.framesWithoutMoon >= 15 {
                Text("NO MOON IN THE FRAME · AIM AT IT")
                    .font(NightTheme.mono(10, weight: .bold))
                    .foregroundStyle(NightTheme.accent)
            }

            if model.activeSettings.frameExposure < model.settings.frameExposure {
                ReadoutRow(
                    label: "Frames, in the hand",
                    value: CaptureViewModel.shutterText(model.activeSettings.frameExposure)
                )
            }
            if model.progress.framesMoved > 0 || model.attitude.hold == .handheld {
                Text(String(
                    format: String(localized: "HOLD STILL · %d FRAMES SHAKEN OFF"), model.progress.framesMoved
                ))
                .font(NightTheme.mono(10, weight: .bold))
                .foregroundStyle(NightTheme.accent)
            }

            if model.mode.isTimelapse {
                if let first = FirstVideoFrame(
                    progress: model.progress, frameExposure: model.activeSettings.frameExposure
                ) {
                    // Until it exists, "Video frames 0 / 180" read as nothing happening, and a
                    // third of time-lapses were stopped there (1.2.3).
                    ReadoutRow(
                        label: "Until the first video frame",
                        value: String(format: String(localized: "%d frames"), first.framesLeft)
                            + " · ~" + FirstVideoFrame.durationText(first.secondsLeft),
                        highlighted: true
                    )
                }
                ReadoutRow(
                    label: "Video frames",
                    value: "\(model.progress.segmentsCompleted) / \(model.progress.segmentsRequested)"
                )
            }

            sessionFooter
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .nightPanel()
    }

}
