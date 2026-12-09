import SwiftUI

/// How long to shoot, on the main screen: Auto plus four presets.
///
/// The fine slider still lives in the settings sheet. Moving it there turns Auto off, and no
/// chip lights up for a value that is not one of them, so the row never claims a choice the
/// user did not make.
struct LightPicker: View {

    @Bindable var model: CaptureViewModel
    @AppStorage("lightPreset") private var stored = LightPreset.auto.rawValue

    private var preset: LightPreset? { LightPreset(rawValue: stored) }
    private var mode: StackMode { model.settings.stackMode }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                ForEach(LightPreset.allCases) { option in
                    chip(option)
                }
            }
            // By day the length does not apply: one photo is taken whatever is picked, so the
            // row steps back instead of promising five minutes it will not shoot.
            .opacity(model.isDayPhoto ? 0.35 : 1)
            Text(caption)
                .font(NightTheme.mono(9))
                .foregroundStyle(NightTheme.dim)
            HoldAdviceLine(model: model)
        }
        .onAppear(perform: apply)
        .onChange(of: model.settings.stackMode) { apply() }
        .onChange(of: model.settings.totalLightSeconds) { _, seconds in
            // Moved by the slider in the sheet: whatever the row said no longer holds.
            if let preset, preset.seconds(for: mode) != seconds {
                stored = ""
                model.autoLight = false
            }
        }
    }

    private var caption: String {
        if model.isDayPhoto {
            return model.autoLight
                ? String(localized: "Auto: daylight, so one photo")
                : String(localized: "Daylight, so one photo")
        }
        let total = LightPreset.spoken(model.settings.totalLightSeconds)
        return preset == .auto
            ? String(format: String(localized: "Auto: %@ for %@"), total, mode.title.lowercased())
            : String(format: String(localized: "Collecting light for %@"), total)
    }

    private func apply() {
        model.autoLight = preset == .auto
        guard let preset else { return }
        model.settings.totalLightSeconds = preset.seconds(for: mode)
    }

    private func chip(_ option: LightPreset) -> some View {
        let isOn = preset == option
        return Button {
            stored = option.rawValue
            apply()
        } label: {
            Text(option.label)
                .nightChip(isOn: isOn, minHeight: 30)
        }
        .accessibilityIdentifier("light-\(option.rawValue)")
    }
}

/// How the press would shoot with the phone held as it is now. Under the light picker for a
/// still, alone for a time-lapse, which has no picker.
struct HoldAdviceLine: View {
    let model: CaptureViewModel

    var body: some View {
        if let advice = model.holdAdvice {
            Text(advice)
                .font(NightTheme.mono(9, weight: .bold))
                .foregroundStyle(model.attitude.hold == .steady ? NightTheme.secondary : NightTheme.accent)
        }
    }
}
