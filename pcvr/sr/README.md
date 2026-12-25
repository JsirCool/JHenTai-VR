# Windows Real-CUGAN worker

Build with the Windows Flutter client. The parent CMake file automatically includes this worker if both dependencies are present. Otherwise the client uses the CLI.

* Extract [Real-CUGAN](https://github.com/nihui/realcugan-ncnn-vulkan/tree/395302c5c70f1bff604c974e92e0a87e45c9f9ee) to `build/realcugan-ncnn-vulkan-master` at the repository root. CUGAN points to its src directory.
* Extract [ncnn Windows VS2022 shared](https://github.com/Tencent/ncnn/releases/tag/20261020) to `build/ncnn-20261020-windows-vs2022-shared`. NC points to the x64 directory. The ZIP SHA256 is `7F39107AF5EE4C1E657B8FD01E8B3CAD6C0AB7FDBB0713532F01937134285B3D`. Include the ncnn and Real-CUGAN license notices with the binaries.
* Run the Flutter release build. Check for JhSr.exe, ncnn.dll, and NCNN-LICENSE.txt next to the CLI in ai. Point JHVR_TEST_MOGE to the absolute depth directory and run flutter test test/vr_sharp_first_test.dart.

The worker receives little-endian uint32 width and height over stdin. The session directory contains page.rgba (straight alpha). A single byte 1 acknowledges the completed page.bgra (premultiplied alpha, twice the width and height). VrWork serializes access. The caller verifies output length and renames the file before sending another request. EOF ends the process.
