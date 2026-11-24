#!/bin/zsh
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if (( $# == 0 )); then
  target_arch="$(uname -m)"
  output_dir="$TASK_ROOT/bin"
elif (( $# == 2 )) && [[ "$1" == arm64 || "$1" == x86_64 ]]; then
  # The engine builder assembles and signs these slices after linking.
  target_arch="$1"
  output_dir="${2:a}"
else
  echo 'Usage: build_denoiser.sh [arm64|x86_64 OUTPUT_DIRECTORY]' >&2
  exit 2
fi
cd "$TASK_ROOT"
vendor_dir="$TASK_ROOT/native/third_party/libspecbleach"
mkdir -p "$output_dir" build
touch "$TASK_ROOT/build/.gdignore"
staging_dir="$(mktemp -d "$output_dir/.denoiser-build.XXXXXX")"
trap 'rm -rf "$staging_dir"' EXIT

includes=(
  -I"$vendor_dir/include" -I"$vendor_dir/src"
  -I"$vendor_dir/thirdparty/pffft/include" -I"$vendor_dir/thirdparty/pffft/src"
)
flags=(-arch "$target_arch" -O3 -std=c17 -mmacosx-version-min=13.0 -fPIC -fvisibility=hidden
  "-ffile-prefix-map=$TASK_ROOT=."
  -DSPECBLEACH_EXPORTS -DPFFFT_STATIC_DEFINE)
sources=()
for source in "$vendor_dir"/src/**/*.c; do
  [[ "${source:t}" == "nlm_filter_avx.c" ]] || sources+=("$source")
done
sources+=("$vendor_dir/thirdparty/pffft/src/pffft.c"
  "$vendor_dir/thirdparty/pffft/src/pffft_common.c")
objects=()
if [[ "$target_arch" == x86_64 ]]; then
  xcrun clang "${flags[@]}" "${includes[@]}" -mavx -c \
    "$vendor_dir/src/shared/denoiser_logic/processing/nlm_filter_avx.c" \
    -o "$staging_dir/nlm_filter_avx.o"
  objects+=("$staging_dir/nlm_filter_avx.o")
fi
xcrun clang "${flags[@]}" "${includes[@]}" -dynamiclib \
  "${sources[@]}" "${objects[@]}" -pthread -lm \
  -Wl,-install_name,@rpath/libspecbleach.0.dylib \
  -Wl,-compatibility_version,0.0.0 -Wl,-current_version,0.4.1 \
  -o "$staging_dir/libspecbleach.0.dylib"
if (( $# == 0 )); then
  codesign --force --sign - "$staging_dir/libspecbleach.0.dylib"
fi
mv -f "$staging_dir/libspecbleach.0.dylib" "$output_dir/libspecbleach.0.dylib"
ln -sf libspecbleach.0.dylib "$output_dir/libspecbleach.dylib"
echo "Denoiser library built ($target_arch): $output_dir/libspecbleach.0.dylib"
