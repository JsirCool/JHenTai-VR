---
license: apache-2.0
base_model: depth-anything/DA3MONO-LARGE
pipeline_tag: depth-estimation
library_name: onnx
tags:
  - depth-estimation
  - onnx
  - depth-anything-3
  - fp16
---

# DA3MONO-LARGE — ONNX fp16 (monocular depth, dynamic size, sky branch removed)

This repository contains an **ONNX export** of [depth-anything/DA3MONO-LARGE](https://huggingface.co/depth-anything/DA3MONO-LARGE)
(Depth Anything 3, ByteDance Seed). It is a format conversion only. The weights are the original weights cast to fp16, with no retraining or fine-tuning.

It runs with ONNX Runtime (DirectML / CUDA / CPU) without PyTorch.

## What was changed compared with the original model

The original `model.safetensors` (revision `f465978`) was loaded with the official code
[ByteDance-Seed/Depth-Anything-3](https://github.com/ByteDance-Seed/Depth-Anything-3) at commit `3d835ec`, then exported with
`torch.onnx.export` (opset 17). These graph-level changes were needed so the exported graph keeps a dynamic input size:

1. **fp16 inside the graph.** The weights and internal computation are fp16; the input and outputs are float32.
2. **Dynamic positional embedding.** The DINOv2 position embedding is resized bicubically to the actual patch grid, `size = (w/14, h/14)`. The original `interpolate_offset` is dropped, because a float scale factor would freeze the export at one size.
3. **Traceable output size.** `int(...)` of the output height / width in the DPT head is kept as a traced value (`floor`), and the ×2 upsampling uses `Resize` by scale.
4. **Sky post-processing removed.** The original mono model's step that pushes "sky" pixels to the farthest depth (random sampling + quantile) is **not** in the graph. The raw sky probability is returned as a second output, and callers may apply their own rule.

With the same preprocessing and the sky step disabled on the PyTorch side, the ONNX output matches the PyTorch fp16 model with Pearson r ≥ 0.9998 on full depth maps. Typical maximum relative error is under 2.5 %.

## Inputs / outputs

| Name | Type | Shape | Meaning |
|---|---|---|---|
| `image` (input) | float32 | `(1, 3, H, W)` | RGB, scaled to 0..1, then normalised with ImageNet mean `(0.485, 0.456, 0.406)` and std `(0.229, 0.224, 0.225)`. **H and W must be multiples of 14.** |
| `depth` (output) | float32 | `(1, H, W)` | Relative depth, positive, **far = larger**. Use `1 / depth` for "near = larger". |
| `sky` (output) | float32 | `(1, H, W)` | Sky probability (0..1). Not applied to `depth`. |

The size is dynamic. A long side of **1008 px** (for example 742 × 1008 for a 1248 × 1680 image) is a good trade-off:

| Long side | Time | Peak VRAM |
|---|---|---|
| 1008 | about 1.3 s | about 3 GB |
| 1680 | about 4.6 s | about 11.9 GB |

These numbers are for an RTX 3090 with ONNX Runtime + DirectML.

Preprocessing used for the numbers above: resize with area interpolation so the long side is 1008 and both sides are rounded to the nearest multiple of 14, then apply ImageNet normalisation, NCHW layout, batch 1.

## Files

| File | Bytes | SHA-256 |
|---|---|---|
| `da3mono_large_fp16_v3.onnx` | 671 628 147 | `0c1f9844c98e659bb11fb0f845e0324cb403fcf87ada177abb3073a5dc45e670` |

The checksums of all files are in `SHA256SUMS`.

## License and attribution

- **Licence:** Apache License 2.0, the same as the original model and code. See `LICENSE` and `NOTICE`.
- **Original work:** *Depth Anything 3: Recovering the visual space from any views*, by Haotong Lin, Sili Chen, Jun Hao Liew, Donny Y. Chen, Zhenyu Li, Guang Shi, Jiashi Feng and Bingyi Kang (ByteDance Seed), arXiv:2511.10647. Copyright (c) 2025 ByteDance Ltd. and/or its affiliates.
- **DINOv2 backbone:** the backbone code is Copyright (c) Meta Platforms, Inc. and affiliates, also under Apache-2.0.

```bibtex
@article{depthanything3,
  title={Depth Anything 3: Recovering the visual space from any views},
  author={Haotong Lin and Sili Chen and Jun Hao Liew and Donny Y. Chen and Zhenyu Li and Guang Shi and Jiashi Feng and Bingyi Kang},
  journal={arXiv preprint arXiv:2511.10647},
  year={2025}
}
```

This is an unofficial conversion. It is not affiliated with or endorsed by ByteDance.
