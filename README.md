# JHenTai VR · Windows PCVR

Unofficial Windows PCVR fork of [JHenTai](https://github.com/jiangtian616/JHenTai). It opens the JHenTai client itself in OpenXR, so search, gallery browsing, accounts, downloads, and reading stay in the existing Flutter app.

[Full setup, models, and build guide](README_VR.md) · [VR controls and settings](pcvr/README.md) · [Contributing](CONTRIBUTING.md) · [User manual (Chinese)](pcvr/使用说明书.txt) · [Upstream project](README-upstream.md)

## Features

- Windows x64 and OpenXR, including Virtual Desktop VDXR
- Quest Touch controllers, Xbox controller, and keyboard controls
- Adjustable flat or curved reading display and headset refresh-rate reporting
- Real-CUGAN 2× manga upscaling, with an optional persistent Vulkan worker
- Optional DA3 Mono Large depth, and separately installable MoGe-3 ViT-L / ViT-G
- Experimental Apple SHARP depth and 3D Gaussian Splatting path, opt-in only
- Rolling or whole-book depth and upscale preloading with cache management
- Search filters for tenth-step ratings and result sorting by rating, favourites, or page count

## Get started

Download the current Windows package from [Releases](https://github.com/JsirCool/JHenTai-VR/releases), extract the complete archive, then run `JHVR.exe`. A source clone needs the DA3 model file for depth mode. The [setup guide](README_VR.md) gives the exact download path and checksum.

## Build from source

Install Flutter 3.44.8, Visual Studio 2022 with the C++ desktop workload, the Windows SDK, and CMake. From the repository root run:

```powershell
flutter pub get
flutter build windows --release -t lib/src/main.dart
```

The output is `build/windows/x64/runner/Release`. Optional model weights and optional native upscaler dependencies are documented in [README_VR.md](README_VR.md). The default CMake build uses the bundled Real-CUGAN command-line program and does not need the optional ncnn development SDK.

## Model availability

| Model | What it does | Included in Git | Runtime requirements |
| --- | --- | --- | --- |
| DA3 Mono Large | Default depth map for stereo manga | Model weights excluded; download script and checksum provided | Bundled ONNX Runtime DirectML |
| MoGe-3 ViT-L | Optional higher-quality depth | No | Local CUDA-enabled Python, MoGe source and 1.48 GB weights |
| MoGe-3 ViT-G | Optional larger depth model | No | Local CUDA-enabled Python, MoGe source and 5.00 GB weights |
| Apple SHARP | Experimental depth and 3DGS path | No weights or Apple source tree included | User-installed Apple code and weights, CUDA Python, explicit research build |
| Real-CUGAN NCNN Vulkan | 2× manga image upscaling | CLI and model files are tracked | Vulkan-capable GPU; optional persistent worker is built separately |

See [model installation and licensing](README_VR.md#模型与功能) before enabling an optional model. Model licences are separate from this repository's Apache-2.0 source licence.

## Repository layout

- `lib/` Flutter client and VR controls
- `pcvr/` native OpenXR renderer, DA3 worker, optional model workers, and build notes
- `test/` client, search, and PCVR regression tests

## Licence

This fork's source is under the upstream [Apache License 2.0](LICENSE). Third-party software and model terms remain separate. Review the included [OpenXR](pcvr/sdk/LICENSE), [Real-CUGAN](pcvr/ai/LICENSE), [ncnn](pcvr/sr/NCNN-LICENSE.txt), [DA3](pcvr/depth/NOTICE), and [ONNX Runtime](pcvr/depth/ORT-LICENSE.txt) notices before redistributing a binary package.
