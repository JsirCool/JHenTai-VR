# Contributing

Issues and pull requests for the Windows PCVR fork are welcome. Describe the change, supported runtime, and any model or hardware assumptions. Keep model outputs and large checkpoints out of source commits.

## Local setup

Follow [README_VR.md](README_VR.md) to install Flutter, Windows C++ tools, model files, and build the complete client. The minimum useful desktop build does not require a headset or the optional MoGe/SHARP models.

## Where code lives

- `lib/src/pages/read/` coordinates reading pages and the JHenTai gallery reader.
- `lib/src/widget/pcvr.dart` bridges Flutter events and frames with the native process.
- `lib/src/widget/vr_depth.dart`, `vr_upscale.dart`, and `vr_preload.dart` handle model selection, image processing, caches, and page prefetch.
- `pcvr/reader.cpp` owns OpenXR sessions and stereo composition. Smaller headers hold input, capture, colour, and scene passes.
- `pcvr/research/` contains the opt-in Apple SHARP adapter and research documentation.
- `pcvr/sr/` contains the optional persistent Real-CUGAN worker source.

Keep GPU-heavy model requests serialized through `VrWork`, check that an async result still belongs to the selected book/page/model, and leave the 2D page available as the immediate fallback. Runtime model files belong beside the built `JHVR.exe` under `depth/` or `ai/`, according to the setup guide.

## Before opening a pull request

Format changed Dart files and run the relevant tests. A baseline set is:

```powershell
flutter analyze
flutter test test/search_results_test.dart
flutter test test/vr_page_turn_test.dart test/vr_preload_test.dart test/vr_rapid_turn_test.dart
flutter test test/vr_surface_test.dart
```

Depth integration tests need a matching downloaded model and local interpreter. OpenXR/VDXR tests need a working runtime and connected headset. Report those as manual checks when unavailable. Avoid including account databases, downloaded galleries, cache files, `.env` files, model checkpoints, or machine-specific interpreter paths in commits.
