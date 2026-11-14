#!/bin/zsh
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$TASK_ROOT"
vendor_dir="$TASK_ROOT/native/third_party/libspecbleach"
output_dir="$TASK_ROOT/build/native-denoiser"
mkdir -p "$output_dir" "$TASK_ROOT/bin"
touch "$TASK_ROOT/build/.gdignore"

includes=(
  -I"$vendor_dir/include" -I"$vendor_dir/src"
  -I"$vendor_dir/thirdparty/pffft/include" -I"$vendor_dir/thirdparty/pffft/src"
)
flags=(-O3 -std=c17 -mmacosx-version-min=13.0 -fPIC -fvisibility=hidden
  "-ffile-prefix-map=$TASK_ROOT=."
  -DSPECBLEACH_EXPORTS -DPFFFT_STATIC_DEFINE)
sources=()
for source in "$vendor_dir"/src/**/*.c; do
  [[ "${source:t}" == "nlm_filter_avx.c" ]] || sources+=("$source")
done
sources+=("$vendor_dir/thirdparty/pffft/src/pffft.c"
  "$vendor_dir/thirdparty/pffft/src/pffft_common.c")
objects=()
if [[ "$(uname -m)" == "x86_64" ]]; then
  xcrun clang "${flags[@]}" "${includes[@]}" -mavx -c \
    "$vendor_dir/src/shared/denoiser_logic/processing/nlm_filter_avx.c" \
    -o "$output_dir/nlm_filter_avx.o"
  objects+=("$output_dir/nlm_filter_avx.o")
fi
xcrun clang "${flags[@]}" "${includes[@]}" -dynamiclib \
  "${sources[@]}" "${objects[@]}" -pthread -lm \
  -Wl,-install_name,@rpath/libspecbleach.0.dylib \
  -Wl,-compatibility_version,0.0.0 -Wl,-current_version,0.4.1 \
  -o "$output_dir/libspecbleach.0.dylib"
codesign --force --sign - "$output_dir/libspecbleach.0.dylib"
cp "$output_dir/libspecbleach.0.dylib" "$TASK_ROOT/bin/libspecbleach.0.dylib"
ln -sf libspecbleach.0.dylib "$TASK_ROOT/bin/libspecbleach.dylib"
echo "Denoiser library built: $TASK_ROOT/bin/libspecbleach.0.dylib"
