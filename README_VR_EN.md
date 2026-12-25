# JHenTai VR deployment guide

This is an unofficial Windows x64 PCVR fork of JHenTai. The Flutter client keeps the original account, search, gallery, download, and reading flows. A native C++ OpenXR process handles headset presentation and controller input.

## Run a release

Download a Windows x64 archive from [GitHub Releases](https://github.com/JsirCool/JHenTai-VR/releases) and extract the entire archive to a writable folder. Keep `JHVR.exe`, `jhentai.exe`, the `data`, `ai`, and `depth` directories, and every adjacent DLL together. Start `JHVR.exe`. With the desktop client already running, F9 toggles PCVR.

The `master` branch contains the latest source. The existing v0.6.0 release archive can be older than the current source. GitHub's generated source archive contains the tracked repository files, not the optional large model weights.

## Build on Windows

Install Flutter 3.44.8 stable, Visual Studio 2022 with the C++ desktop workload, the Windows SDK, CMake, and Git. In the repository root:

```powershell
flutter doctor -v
flutter pub get
flutter analyze
flutter build windows --release -t lib/src/main.dart
```

The complete output is `build/windows/x64/runner/Release`. Package that entire directory for a local deployment. The default build uses the tracked Real-CUGAN CLI. DA3 weights are required only to enable DA3 stereo depth.

Install DA3 with the download and checksum script, then rebuild:

```powershell
powershell -ExecutionPolicy Bypass -File pcvr/install_da3_model.ps1
flutter build windows --release -t lib/src/main.dart
```

The script writes `pcvr/depth/da3.onnx` and verifies its SHA-256. The file is intentionally excluded from Git. See the [DA3 model card](https://huggingface.co/dathouzz/da3mono-large-onnx) for provenance.

## Available models

| Model | Role | Extra requirements |
| --- | --- | --- |
| DA3 Mono Large FP16 | Base monocular depth map for stereo manga | Download the 671 MB ONNX file. DirectML runtime is bundled. |
| MoGe-3 ViT-L | Optional high-quality depth | Local CUDA Python, MoGe source/dependencies, 1.48 GB weights. |
| MoGe-3 ViT-G | Optional larger depth model | Local CUDA Python, MoGe source/dependencies, 5.00 GB weights. |
| Apple SHARP | Opt-in reference depth and experimental 3DGS route | Install Apple source and weights locally. Research-only license applies. |
| Real-CUGAN models-se 2× | Manga image upscaling | Vulkan GPU. CLI and model are tracked. |
| JhSr persistent worker | Faster repeated Real-CUGAN pages | Optional source build with Real-CUGAN source and shared ncnn SDK. |

MoGe-3 ViT-L and ViT-G weights use CC BY-NC-SA 4.0. Apple limits SHARP model use to non-commercial scientific research and academic development. Its model weights and source tree are not redistributed in the Git repository. Review the upstream model agreements before using any optional model. See the detailed [Chinese model and build guide](README_VR.md).

## Optional persistent Real-CUGAN worker

The normal build has a command-line fallback. To compile the persistent worker, provide Real-CUGAN source and a matching x64 shared ncnn SDK using these environment variables:

```powershell
$env:JHVR_CUGAN_SOURCE = 'D:\src\realcugan-ncnn-vulkan\src'
$env:JHVR_NCNN_ROOT = 'D:\sdk\ncnn\x64'
flutter build windows --release -t lib/src/main.dart
```

The ncnn root must include `include/ncnn`, `lib/ncnn.lib`, and `bin/ncnn.dll`. Keep upstream licence notices beside redistributed binaries.

## Cache and source layout

The depth cache expires after seven days. The default is `%LOCALAPPDATA%\JHenTai-VR\Cache`; set `JHVR_CACHE_DIR` to choose another drive or folder. The repository's source licence is Apache-2.0; component and model terms are separate.

- `lib/` Flutter UI and reader integration
- `pcvr/` OpenXR renderer, model workers, and build notes
- `test/` client, search, preload, and PCVR tests

For XR controls, stereo settings, and troubleshooting, see [pcvr/README.md](pcvr/README.md).
