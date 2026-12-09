#!/bin/bash
# 音声の推論の実行環境を、固定した版（commit）で、静的ライブラリにビルドする（2 つ）。
#   ① transcribe.cpp（ggml。MIT）：文字起こし。出力：build/native/include（C のヘッダ）と build/native/lib（静的ライブラリ）。
#   ② sherpa-onnx（Apache-2.0。onnxruntime〔MIT〕を含む）：読み上げ（SPEC F86）。出力：build/native/sherpa/include と build/native/sherpa/lib。
# SwiftPM が、これを使う（Package.swift）。すでに同じ版をビルド済みなら、何もしない。必要なもの：git・Command Line Tools。cmake が無ければ、build/native/venv に pip で入れる（PyPI）。
# ネットワーク：ソースの取得（GitHub）・onnxruntime の取得（GitHub。sherpa-onnx の cmake が、SHA-256 を固定している）・cmake の取得（無いときだけ）。
set -euo pipefail
cd "$(dirname "$0")/.."

COMMIT="5700f127e38dd53c4735ea23ef743b4b538eacd4"
SHERPA_COMMIT="38016c6e0622e90bf417c35e8b47e0eb805af417"   # sherpa-onnx v2.0.3
OUT="$PWD/build/native"
STAMP="$OUT/.built-$COMMIT"
SHERPA_STAMP="$OUT/.built-sherpa-$SHERPA_COMMIT"
need_transcribe=1; need_sherpa=1
[ -f "$STAMP" ] && [ -f "$OUT/lib/libtranscribe.a" ] && need_transcribe=0
[ -f "$SHERPA_STAMP" ] && [ -f "$OUT/sherpa/lib/libsherpa-onnx-c-api.a" ] && need_sherpa=0
if [ "$need_transcribe" = 0 ] && [ "$need_sherpa" = 0 ]; then exit 0; fi

mkdir -p "$OUT"
CMAKE="$(command -v cmake || true)"
NINJA="$(command -v ninja || true)"
if [ -z "$CMAKE" ]; then
    python3 -m venv "$OUT/venv"
    "$OUT/venv/bin/pip" install -q cmake ninja
    CMAKE="$OUT/venv/bin/cmake"
    NINJA="$OUT/venv/bin/ninja"
fi
GENERATOR=(); [ -n "$NINJA" ] && GENERATOR=(-G Ninja -DCMAKE_MAKE_PROGRAM="$NINJA")

# ② 読み上げ：sherpa-onnx（静的ライブラリ。C の API だけ使う）
if [ "$need_sherpa" = 1 ]; then
    SSRC="$OUT/sherpa-src"
    if [ ! -d "$SSRC/.git" ]; then
        git init -q "$SSRC"
        git -C "$SSRC" remote add origin https://github.com/k2-fsa/sherpa-onnx
    fi
    if [ "$(git -C "$SSRC" rev-parse HEAD 2>/dev/null || true)" != "$SHERPA_COMMIT" ] || [ ! -f "$SSRC/CMakeLists.txt" ]; then   # 作業ツリーが欠けていたら、取り直す
        git -C "$SSRC" fetch -q --depth 1 origin "$SHERPA_COMMIT"
        git -C "$SSRC" checkout -q --force FETCH_HEAD
    fi
    [ "$(git -C "$SSRC" rev-parse HEAD)" = "$SHERPA_COMMIT" ] || { echo "build-native.sh: sherpa-onnx の版が違います" >&2; exit 1; }
    rm -rf "$OUT/sherpa-cmake"
    "$CMAKE" -S "$SSRC" -B "$OUT/sherpa-cmake" "${GENERATOR[@]}" \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 -DBUILD_SHARED_LIBS=OFF \
        -DSHERPA_ONNX_ENABLE_C_API=ON -DSHERPA_ONNX_ENABLE_BINARY=OFF -DSHERPA_ONNX_ENABLE_PORTAUDIO=OFF -DSHERPA_ONNX_ENABLE_WEBSOCKET=OFF \
        -DSHERPA_ONNX_ENABLE_SPEAKER_DIARIZATION=OFF -DSHERPA_ONNX_ENABLE_TESTS=OFF > "$OUT/sherpa-configure.log" 2>&1 || { tail -20 "$OUT/sherpa-configure.log" >&2; exit 1; }
    "$CMAKE" --build "$OUT/sherpa-cmake" --target sherpa-onnx-c-api -j "$(sysctl -n hw.ncpu)" > "$OUT/sherpa-build.log" 2>&1 || { tail -20 "$OUT/sherpa-build.log" >&2; exit 1; }
    rm -rf "$OUT/sherpa"
    mkdir -p "$OUT/sherpa/include/sherpa-onnx/c-api" "$OUT/sherpa/lib"
    cp "$SSRC/sherpa-onnx/c-api/c-api.h" "$OUT/sherpa/include/sherpa-onnx/c-api/c-api.h"
    cp "$OUT"/sherpa-cmake/lib/*.a "$OUT/sherpa/lib/"
    cp "$OUT/sherpa-cmake/_deps/onnxruntime-src/lib/libonnxruntime.a" "$OUT/sherpa/lib/"
    cp "$SSRC/LICENSE" "$OUT/sherpa/LICENSE"
    rm -rf "$OUT/sherpa-cmake"   # ビルドの途中のファイルは、大きいので、残さない（CI のキャッシュの大きさのため）
    rm -f "$OUT"/.built-sherpa-*
    touch "$SHERPA_STAMP"
    echo "built: $OUT/sherpa (sherpa-onnx ${SHERPA_COMMIT:0:7})"
fi
if [ "$need_transcribe" = 0 ]; then exit 0; fi

# ① 文字起こし：transcribe.cpp
SRC="$OUT/src"
if [ ! -d "$SRC/.git" ]; then
    git init -q "$SRC"
    git -C "$SRC" remote add origin https://github.com/handy-computer/transcribe.cpp
fi
if [ "$(git -C "$SRC" rev-parse HEAD 2>/dev/null || true)" != "$COMMIT" ] || [ ! -f "$SRC/CMakeLists.txt" ]; then
    git -C "$SRC" fetch -q --depth 1 origin "$COMMIT"
    git -C "$SRC" checkout -q --force FETCH_HEAD
fi
[ "$(git -C "$SRC" rev-parse HEAD)" = "$COMMIT" ] || { echo "build-native.sh: transcribe.cpp の版が違います" >&2; exit 1; }

rm -rf "$OUT/cmake" "$OUT/install"
"$CMAKE" -S "$SRC" -B "$OUT/cmake" "${GENERATOR[@]}" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=26.0 \
    -DTRANSCRIBE_BUILD_TESTS=OFF -DTRANSCRIBE_BUILD_EXAMPLES=OFF -DTRANSCRIBE_BUILD_TOOLS=OFF \
    -DTRANSCRIBE_INSTALL=ON -DCMAKE_INSTALL_PREFIX="$OUT/install" > "$OUT/configure.log" 2>&1 || { tail -20 "$OUT/configure.log" >&2; exit 1; }
"$CMAKE" --build "$OUT/cmake" -j "$(sysctl -n hw.ncpu)" > "$OUT/build.log" 2>&1 || { tail -20 "$OUT/build.log" >&2; exit 1; }
"$CMAKE" --install "$OUT/cmake" > "$OUT/install.log" 2>&1 || { tail -20 "$OUT/install.log" >&2; exit 1; }

rm -rf "$OUT/include" "$OUT/lib"
cp -R "$OUT/install/include" "$OUT/include"
cp -R "$OUT/install/lib" "$OUT/lib"
rm -f "$OUT/.built-$COMMIT" "$OUT"/.built-[0-9a-f]*
touch "$STAMP"
echo "built: $OUT (transcribe.cpp ${COMMIT:0:7})"
