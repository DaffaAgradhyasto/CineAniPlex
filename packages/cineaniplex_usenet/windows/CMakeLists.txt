# The Usenet engine for Windows: cineaniplex-usenet.exe, unpacked from ../binaries and shipped next to
# the app's own program (Flutter installs an FFI plugin's "bundled libraries" there). The app
# starts it (lib/data/usenet/usenet_engine.dart).
cmake_minimum_required(VERSION 3.19)
project(cineaniplex_usenet LANGUAGES NONE)

include("${CMAKE_CURRENT_SOURCE_DIR}/../tool/unpack.cmake")
cineaniplex_usenet_unpack("windows-amd64" "cineaniplex-usenet.exe" CINEANIPLEX_USENET_EXE)

set(cineaniplex_usenet_bundled_libraries
  "${CINEANIPLEX_USENET_EXE}"
  PARENT_SCOPE
)
