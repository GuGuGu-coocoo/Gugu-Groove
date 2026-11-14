#!/bin/zsh
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$TASK_ROOT"
mkdir -p build/native bin build/module-cache
touch build/.gdignore
./scripts/build_denoiser.sh
export CLANG_MODULE_CACHE_PATH="$TASK_ROOT/build/module-cache"
export SWIFT_MODULECACHE_PATH="$TASK_ROOT/build/module-cache"
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/Sources/Capture.c -o build/native/Capture.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/Sources/NativeMonitor.c -o build/native/NativeMonitor.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/Sources/DSP.c -o build/native/DSP.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/technique_detector.c -o build/native/TechniqueDetector.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/causal_pitch_model.c -o build/native/CausalPitchModel.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/causal_pitch_tracker.c -o build/native/CausalPitchTracker.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/acoustic_voicing.c -o build/native/AcousticVoicing.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/joint_dyad.c -o build/native/JointDyad.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/fresh_dyad.c -o build/native/FreshDyad.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/treble_score.c -o build/native/TrebleScore.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/score_target_verifier.c -o build/native/ScoreTargetVerifier.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/onset_detector.c -o build/native/PortableOnset.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/score_point_tracker.c -o build/native/ScorePointTracker.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/guitar_attack_bank.c -o build/native/GuitarAttackBank.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/monitor_effects.c -o build/native/MonitorEffects.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/portable/monitor_runtime.c -o build/native/MonitorRuntime.o
xcrun clang -O3 -std=c11 -Wall -Wextra -mmacosx-version-min=13.0 -c native/third_party/cjson/cJSON.c -o build/native/cJSON.o
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  -import-objc-header native/Sources/ProbeCore.h native/Sources/*.swift \
  build/native/Capture.o build/native/NativeMonitor.o build/native/DSP.o build/native/TechniqueDetector.o build/native/CausalPitchModel.o build/native/CausalPitchTracker.o build/native/GuitarAttackBank.o build/native/ScorePointTracker.o build/native/AcousticVoicing.o build/native/JointDyad.o build/native/FreshDyad.o build/native/TrebleScore.o build/native/ScoreTargetVerifier.o build/native/PortableOnset.o build/native/MonitorEffects.o build/native/MonitorRuntime.o build/native/cJSON.o \
  -framework Foundation -framework CoreAudio -framework AudioUnit -framework Accelerate -framework AVFoundation \
  -L "$TASK_ROOT/bin" -lspecbleach -Xlinker -rpath -Xlinker @executable_path \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker native/Info.plist \
  -o bin/guitar-audio-engine
codesign --force --sign - --identifier com.gugugroove.audio-engine bin/guitar-audio-engine
echo "Audio engine built: $TASK_ROOT/bin/guitar-audio-engine"
