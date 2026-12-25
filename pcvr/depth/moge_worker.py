"""MoGe-3 worker: little-endian dimensions + RGBA to receipt and inverse depth."""
import sys
import struct
import time
from pathlib import Path

wire = sys.stdout.buffer
sys.stdout = sys.stderr
root = Path(__file__).resolve().parent / "moge3"
sys.path[:0] = [str(root.parent), str(root / "repo"), str(root / "utils")]
import torch
from torch.nn import functional as F
from moge.model.v3 import MoGeModel

SIDE = 840 if len(sys.argv)>1 and sys.argv[1]=="G" else 518


from depth_encode import encode


@torch.inference_mode()
def main():
    variant, count, level = sys.argv[1:]
    steps, resolution = int(count), int(level)
    assert variant in ("L", "G") and 0 <= steps <= 7 and 0 <= resolution <= 9
    path = root / ("vitg.pt" if variant == "G" else "model.pt")
    model = None
    completed = []
    while True:
        header = sys.stdin.buffer.read(8)
        if not header:
            return
        width, height = struct.unpack("<II", header)
        if not (0 < width <= 1600 and 0 < height <= 1600):
            raise ValueError("Invalid input dimensions")
        frame = sys.stdin.buffer.read(width*height*4)
        if len(frame) != width*height*4:
            raise EOFError("Truncated RGBA frame")
        start = time.perf_counter()
        if model is None:
            ckpt = torch.load(path, map_location="cpu", weights_only=True, mmap=True)
            cfg = ckpt["model_config"]
            expected = "dinov2_vitg14" if variant=="G" else "dinov2_vitl14"
            if cfg["encoder"]["backbone"] != expected:
                raise ValueError("Checkpoint backbone mismatch")
            model = MoGeModel(**cfg)
            model.load_state_dict(ckpt["model"], strict=True, assign=True)
            del ckpt
            # Linear projections already run in FP16 under autocast. Keep
            # these large matrices in FP16 instead of duplicating FP32 storage.
            # Leave norm, positional embeddings and geometry at native precision.
            if variant == "G":
                for layer in model.encoder.backbone.modules():
                    if isinstance(layer, torch.nn.Linear):
                        layer.half()
            model.eval().cuda()
            model.refiner.register_forward_hook(lambda *_: completed.append(1))
        completed.clear()
        torch.cuda.reset_peak_memory_stats()
        rgba = torch.frombuffer(bytearray(frame), dtype=torch.uint8).reshape(height, width, 4)
        image = rgba[:, :, :3].permute(2, 0, 1).cuda().float().div_(255)
        result = model.infer(image, resolution_level=resolution, refine_steps=steps,
                             return_per_step=False, apply_mask=False, use_fp16=True)
        if len(completed) != steps or not torch.isfinite(result["depth"]).all():
            raise ValueError("Invalid refinement result")
        final = F.interpolate(result["depth"][None,None].float(), (SIDE, SIDE), mode="bilinear", align_corners=False)
        data = encode(final[0,0].cpu().numpy(), SIDE)
        elapsed = round((time.perf_counter()-start)*1000)
        peak = torch.cuda.max_memory_allocated()//1048576
        wire.write(struct.pack("<4sBBHII", b"MG3"+variant.encode(),len(completed),resolution,SIDE,elapsed,peak))
        wire.write(data)
        wire.flush()
        del image, rgba, result, final


if __name__ == "__main__":
    main()
