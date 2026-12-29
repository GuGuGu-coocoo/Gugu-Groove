#!/bin/zsh
set -euo pipefail

usage() {
  echo 'Usage: build_native.sh [--arch arm64|x86_64 | --universal] [--output-dir DIRECTORY] [--with-roll-bass-replay]'
}

requested_arch=""
output_dir=""
roll_bass_replay=0
while (( $# > 0 )); do
  case "$1" in
    --arch)
      if [[ -n "$requested_arch" || ( "${2:-}" != arm64 && "${2:-}" != x86_64 ) ]]; then
        usage >&2
        exit 2
      fi
      requested_arch="$2"
      shift 2
      ;;
    --universal)
      if [[ -n "$requested_arch" ]]; then
        usage >&2
        exit 2
      fi
      requested_arch=universal
      shift
      ;;
    --output-dir)
      if [[ -n "$output_dir" || -z "${2:-}" || "$2" == --* ]]; then
        usage >&2
        exit 2
      fi
      output_dir="$2"
      if [[ "$output_dir" != /* ]]; then output_dir="$PWD/$output_dir"; fi
      shift 2
      ;;
    --with-roll-bass-replay)
      roll_bass_replay=1
      shift
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
done

TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$TASK_ROOT"
output_dir="${output_dir:-$TASK_ROOT/bin}"
architectures=("${requested_arch:-$(uname -m)}")
if [[ "$requested_arch" == universal ]]; then
  architectures=(arm64 x86_64)
fi

mkdir -p "$output_dir" build/module-cache
touch build/.gdignore
export CLANG_MODULE_CACHE_PATH="$TASK_ROOT/build/module-cache"
export SWIFT_MODULECACHE_PATH="$TASK_ROOT/build/module-cache"
staging_dir="$(mktemp -d "$output_dir/.native-build.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT

sources=(
  native/Sources/Capture.c
  native/Sources/NativeMonitor.c
  native/Sources/DSP.c
  native/portable/technique_detector.c
  native/portable/causal_pitch_model.c
  native/portable/causal_pitch_tracker.c
  native/portable/acoustic_voicing.c
  native/portable/joint_dyad.c
  native/portable/fresh_dyad.c
  native/portable/treble_score.c
  native/portable/score_target_verifier.c
  native/portable/onset_detector.c
  native/portable/score_point_tracker.c
  native/portable/guitar_attack_bank.c
  native/portable/low_legato_witness.c
  native/portable/phase_harmonic.c
  native/portable/bend_pair.c
  native/portable/polyphonic_witness.c
  native/portable/monitor_effects.c
  native/portable/monitor_runtime.c
  native/third_party/cjson/cJSON.c
)
swift_flags=()
if (( roll_bass_replay )); then
  sources+=(native/portable/roll_bass_projection.c native/portable/roll_bass_witness.c)
  swift_flags+=(-D ROLL_BASS_REPLAY -Xcc -DROLL_BASS_REPLAY)
fi

for target_arch in "${architectures[@]}"; do
  slice_dir="$staging_dir/$target_arch"
  ./scripts/build_denoiser.sh "$target_arch" "$slice_dir"
  objects=()
  for source in "${sources[@]}"; do
    object="${source##*/}"
    object="$slice_dir/${object%.c}.o"
    xcrun clang -arch "$target_arch" -mmacosx-version-min=13.0 \
      -O3 -std=c11 -Wall -Wextra -c "$source" -o "$object"
    objects+=("$object")
  done
  xcrun swiftc -O -swift-version 5 -target "$target_arch-apple-macosx13.0" "${swift_flags[@]}" \
    -import-objc-header native/Sources/ProbeCore.h native/Sources/*.swift \
    "${objects[@]}" \
    -framework Foundation -framework CoreAudio -framework AudioUnit -framework Accelerate -framework AVFoundation \
    -L "$slice_dir" -lspecbleach -Xlinker -rpath -Xlinker @executable_path \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker native/Info.plist \
    -o "$slice_dir/guitar-audio-engine"
done

artifacts=(libspecbleach.0.dylib guitar-audio-engine)
for artifact in "${artifacts[@]}"; do
  if [[ "$requested_arch" == universal ]]; then
    xcrun lipo -create "$staging_dir/arm64/$artifact" "$staging_dir/x86_64/$artifact" \
      -output "$staging_dir/$artifact"
  else
    mv -f "$slice_dir/$artifact" "$staging_dir/$artifact"
  fi
done
codesign --force --sign - "$staging_dir/libspecbleach.0.dylib"
codesign --force --sign - --identifier com.gugugroove.audio-engine "$staging_dir/guitar-audio-engine"

# Keep the current build in place until every requested slice has linked.
for artifact in "${artifacts[@]}"; do
  mv -f "$staging_dir/$artifact" "$output_dir/$artifact"
done
ln -sf libspecbleach.0.dylib "$output_dir/libspecbleach.dylib"
printf 'Audio engine built (%s): %s\n' "${architectures[*]}" "$output_dir/guitar-audio-engine"
