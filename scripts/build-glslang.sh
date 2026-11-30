#!/bin/sh
# scripts/build-glslang.sh -- builds glslang, the reference compiler of the
# Khronos Group for GLSL. make shaders uses it when the machine has no
# glslangValidator. The build needs cmake and a C++ compiler. The library
# and its programs do not need glslang: the repository holds the SPIR-V
# file of each shader.
#
#   scripts/build-glslang.sh <url> <sha256> <source-dir> <build-dir>
#
# The build directory gets the program glslang.
set -eu

usage='usage: build-glslang.sh <url> <sha256> <source-dir> <build-dir>'
url=${1:?$usage}
sha256=${2:?$usage}
src=${3:?$usage}
out=${4:?$usage}
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

die() { echo "build-glslang: $*" >&2; exit 1; }

command -v cmake >/dev/null 2>&1 || die "cmake is not on this machine; install glslang, or pass GLSLANG=<program> to make"

[ -f "$src/CMakeLists.txt" ] || "$here/fetch-dep.sh" tarball "$url" "$sha256" "$src"

work="${out%/}.incoming"
mkdir -p "$work"
echo "build-glslang: cmake"
cmake -S "$src" -B "$work" -DCMAKE_BUILD_TYPE=Release -DENABLE_OPT=OFF -DENABLE_HLSL=OFF \
    -DGLSLANG_TESTS=OFF -DBUILD_EXTERNAL=OFF -DGLSLANG_ENABLE_INSTALL=OFF > "$work/cmake.log" 2>&1 \
    || die "cmake failed; refer to $work/cmake.log"
echo "build-glslang: the compiler; this step uses some minutes"
cmake --build "$work" --target glslang-standalone -j "${GLSLANG_JOBS:-4}" > "$work/build.log" 2>&1 \
    || die "the build failed; refer to $work/build.log"
[ -x "$work/StandAlone/glslang" ] || die "the build made no program"
mkdir -p "${out%/}"
cp "$work/StandAlone/glslang" "${out%/}/glslang"
echo "build-glslang: ${out%/}/glslang"
