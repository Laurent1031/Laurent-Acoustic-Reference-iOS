# LAURENT · Acoustic Reference — iOS (Native)

Native iOS rewrite of **LAURENT · Acoustic Reference** (tuner + metronome).
The web version lives in `Laurent1031/Laurent-Studio` and is untouched by this
project; this repository is the separate native app.

- **Spec**: see [SPEC.md](SPEC.md) — the single source of truth for scope,
  values, and acceptance criteria.
- **Platform**: iPhone only, iOS 27.0+, Swift 6 + SwiftUI, zero third-party
  dependencies.
- **Bundle ID**: `com.laurent.acousticreference`

## Studio update · 0.2.0

The tuner combines a calibrated needle or phase strobe, transposing instrument
library, reference drone and pitch trace. The transport stays accessible while
the instrument controls scroll. The metronome supports subdivisions, presets,
tempo ramps and count-in. Preferences and imported instruments retain the
existing data format. The default reference is A4 = 442 Hz, tolerance ±3 cents.

## Build and verify

Open `AcousticReference.xcodeproj` in Xcode with the iOS 27 SDK. Select the
AcousticReference scheme. Run `bash tools/check-audio.sh` on macOS to compile
the shipping Accelerate detector and strobe tracker against synthetic input.
The checks cover 44.1, 48 and 96 kHz, silence, 1/2/5/10 missed windows, and
frequency offsets of −10, 0 and +10 cents. The Python study is supplementary.

Pushes to main run the checks before packaging an unsigned Release IPA.
Download `AcousticReference-unsigned-ipa` from Actions. Signing and device
provisioning remain external. No signing identity is bundled here.

## Device acceptance

- Verify microphone denial, Settings recovery, manual stop and re-entry.
- Confirm positive and negative detuning with an independent tone source.
  Watch for jumps on short dropouts and after reconnecting an audio interface.
- At 20, 120 and 240 BPM, exercise tap tempo, drag, keyboard input, accent
  grouping, interruption recovery and rapid stop/start.
- Check a small iPhone, large text, VoiceOver, light, dark and pit themes.
  Check the floating metronome control alongside the drone and microphone.
