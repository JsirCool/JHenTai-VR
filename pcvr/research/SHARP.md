# Apple SHARP experimental setup

Apple SHARP is an opt-in research path. The ordinary clone and default build do not fetch Apple source code or model weights. The application checks for a local runtime, model, and Python interpreter before enabling the selection.

## Licence boundary

Read Apple's [software licence](https://github.com/apple/ml-sharp/blob/main/LICENSE) and [model licence](https://github.com/apple/ml-sharp/blob/main/LICENSE_MODEL) before downloading or using SHARP. Apple limits model use and derivatives to non-commercial scientific research and academic development and excludes product development and commercial products or services. The person installing the model is responsible for complying with the current licence. Do not add Apple's weights to a Git commit or a redistributed client archive.

## Local files required

The Windows build output must contain:

```text
Release/depth/
├── sharp_worker.py
├── sharp/
│   ├── model.pt
│   ├── LICENSE
│   ├── LICENSE_MODEL
│   └── src/sharp/...
└── moge3/
    └── python.txt
```

Use a CUDA-enabled Python environment supported by the pinned Apple SHARP release and PyTorch. `python.txt` is UTF-8 without a BOM and contains the full path to that environment's `python.exe`. Place the official `sharp_2572gikvuh.pt` checkpoint at `sharp/model.pt`. Put the corresponding pinned Apple repository `src` tree and both licence files under `sharp/`. Copy this repository's `pcvr/research/sharp_worker.py` into `depth/sharp_worker.py`.

The app reads the Python executable from `moge3/python.txt`; SHARP does not require MoGe weights or MoGe source. Install the Python packages required by the pinned Apple SHARP revision into that interpreter. The SHARP checkpoint and source tree are detected independently.

Build with the research switch:

```powershell
flutter build windows --release --no-pub --dart-define=JHVR_RESEARCH=true -t lib/src/main.dart
```

## Scope and limits

The reference mode converts the predicted scene into an 840 × 840 depth map. The experimental 3DGS path projects a limited Gaussian set into a small stereo displacement layer. It is intended for small head movements near the source view. It cannot reveal content hidden behind foreground objects or support unrestricted 6-DoF movement. Check the headset compositor's actual frame rate and compare the 2D fallback before use.

For integration tests, set `JHVR_TEST_MOGE` to the prepared `depth` directory and `JHVR_TEST_SHARP=1`, then run one GPU test at a time:

```powershell
flutter test --dart-define=JHVR_RESEARCH=true test/vr_depth_test.dart
flutter test --dart-define=JHVR_RESEARCH=true test/vr_preload_test.dart
```

Set `JHVR_TEST_GS=1` to test the Gaussian path. These tests need the model files and CUDA environment above and are not part of the default CI/build path.
