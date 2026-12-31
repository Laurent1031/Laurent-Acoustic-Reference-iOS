#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun swiftc -O AcousticReference/Audio/{PitchInput,PitchDetector,StrobePhaseTracker}.swift \
    AcousticReference/Models/{PitchMath,TunerSettings}.swift tools/AudioChecks.swift -o "$work/check"
"$work/check"
