#!/usr/bin/env bash
# Linux, matching editor or prebuilt static libraries. No game assets needed.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ -n "${JASPER_EDITOR_DIR:-}" ]]; then
    JASPER_ENGINE="$JASPER_EDITOR_DIR/engine"
    libraries=(-L"$JASPER_EDITOR_DIR" "-Wl,-rpath,$JASPER_EDITOR_DIR" -ljasperengine)
else
    : "${JASPER_ENGINE:?JasperEngine sources}"
    : "${JASPER_LIBDIR:?Directory containing libjasperengine.a and liblua.a}"
    libraries=("$JASPER_LIBDIR"/lib*.a)
fi
dir="$PWD/tests/cpp/build"
python3 tools/export_cpp.py "$dir"
python3 tools/export_cpp.py "$dir" --check
includes=(-I"$dir")
link=()
if [[ -n "${JASPER_PROJECT_LIB:-}" ]]; then
    # A prebuilt JasperEngine splits project-specific engine objects into a
    # second library. These objects can use ThinLTO.
    link+=(-fuse-ld=lld "$JASPER_PROJECT_LIB")
fi
for subdir in core core/script core/math libs/luabridge3 libs/json libs/lua; do
    includes+=(-I"$JASPER_ENGINE/$subdir")
done
"${CXX:-c++}" -std=c++20 "${includes[@]}" -fsyntax-only examples/Controller.cpp
"${CXX:-c++}" -std=c++20 -ffunction-sections -fdata-sections "${includes[@]}" tests/cpp/controller.cpp \
    -Wl,--gc-sections -Wl,--start-group "${link[@]}" "${libraries[@]}" -Wl,--end-group \
    -lm -ldl -lpthread -lGL -lX11 -lXi -lXcursor -o "$dir/controller"
"$dir/controller"
