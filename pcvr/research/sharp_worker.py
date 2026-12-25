"""SHARP reference-view experiment. Research only, see Apple LICENSE_MODEL."""
import math
import struct
import sys
import time
from pathlib import Path

wire = sys.stdout.buffer
sys.stdout = sys.stderr
root = Path(__file__).resolve().parent
sys.path[:0] = [str(root / "sharp/src"), str(root)]
import torch
import torch.nn.functional as F
from sharp.models import PredictorParams, create_predictor


SIDE = 840


def reference_depth(scene):
    # Project predicted Gaussian centres to the original camera. Approximate
    # footprints with bilinear taps; opacity and proximity favour foreground.
    x, y, z = scene.mean_vectors[0].float().unbind(-1)
    alpha = scene.opacities.flatten().float().clamp(0, 1)
    inv = z.clamp_min(1e-5).reciprocal()
    u = (x * inv + 1) * (SIDE / 2) - .5
    v = (y * inv + 1) * (SIDE / 2) - .5
    weights = torch.zeros(SIDE**2, device=z.device)
    sums = torch.zeros_like(weights)
    for i in (0, 1):
        for j in (0, 1):
            a, b = u.floor() + i, v.floor() + j
            valid = (a >= 0) & (b >= 0) & (a < SIDE) & (b < SIDE) & (z > 0)
            idx = (b * SIDE + a).long().clamp_(0, SIDE**2 - 1)
            w = alpha * inv * (1 - (u-a).abs()) * (1 - (v-b).abs()) * valid
            weights.scatter_add_(0, idx, w)
            sums.scatter_add_(0, idx, w * inv)
    # Normalized interpolation only at uncovered pixels.
    s, w = (t.view(1, 1, SIDE, SIDE) for t in (sums, weights))
    for size in (3, 7, 15):
        missing = w < 1e-8
        s, w = (torch.where(missing, F.avg_pool2d(t, size, 1, size//2), t) for t in (s, w))
    if not torch.isfinite(s).all() or not (w > 0).any():
        raise ValueError("Invalid SHARP geometry")
    return torch.where(w > 0, w / s.clamp_min(1e-12), w.sum()/s.sum())[0, 0]


def encode_sharp(depth):
    # Do normalization on the GPU. The native pass already limits slopes on both axes.
    d = depth.reciprocal().contiguous()
    n = d.numel()
    lo = torch.kthvalue(d.flatten(), int(.02*n)).values
    hi = torch.kthvalue(d.flatten(), int(.98*n)).values
    z = ((d-lo)/(hi-lo).clamp_min(1e-6)).clamp_(0,1)
    z = z + .55*z*(1-z)*(2*z-1)
    z = torch.where(hi-lo<1e-6, .5, z)
    # Preserve the original symmetric disparity envelope on GPU. Reject single
    # pixel spikes first so they cannot propagate down the scanline.
    low = -F.max_pool2d(-z[None,None],3,1,1)
    high = F.max_pool2d(z[None,None],3,1,1)
    opened = F.max_pool2d(low,3,1,1)[0,0]
    closed = -F.max_pool2d(-high,3,1,1)[0,0]
    z = .65*z + .175*(opened+closed)
    ramp = torch.arange(SIDE,device=z.device)*(.095*518/SIDE)
    pair = torch.stack((z,-z))
    left = torch.cummin(pair-ramp,dim=-1).values+ramp
    both = torch.cummin((left+ramp).flip(-1),dim=-1).values.flip(-1)-ramp
    z = (both[0]-both[1])*.5
    return (z.clamp_(0,1)*255).round_().byte().cpu().numpy().tobytes()


def splats(scene):
    # Keep both layers. Select the most opaque sample in each 2x2 footprint.
    from sharp.utils.linalg import rotation_matrices_from_quaternions
    opacity = scene.opacities.float().reshape(2, 768, 768)
    _, ids = F.max_pool2d(opacity, 2, return_indices=True)
    ids[1] += 768**2
    ids = ids.flatten()
    ids = ids[scene.mean_vectors[0, ids, 2].argsort(descending=True)]
    def take(t):
        return t[0, ids].float()
    xyz = take(scene.mean_vectors)
    z = xyz[:, 2:3].clamp_min(1e-5)
    uv = xyz[:, :2] / z
    inv = 1 / z
    low, high = torch.quantile(inv, inv.new_tensor([.02, .98]))
    scale = (high-low).clamp_min(.01)
    d = ((inv-low)/scale).clamp(0,1)-.5
    # Differential of (x/z, y/z, normalized inverse depth) times R diag(sigma).
    basis = rotation_matrices_from_quaternions(take(scene.quaternions)) * take(scene.singular_values)[:,None,:]
    xy = (basis[:,:2] - uv[:,:,None]*basis[:,2:]) / z[:,:,None]
    dz = -basis[:,2:] / (scale*z.square()[:,:,None])
    axes = torch.cat((xy.clamp(-.025,.025), dz.clamp(-.08,.08)),1)
    rgba = torch.cat((take(scene.colors), opacity.flatten()[ids,None]),1).clamp(0,1)
    data = torch.cat((uv,d,axes.flatten(1),rgba),1)
    if not torch.isfinite(data).all():
        raise ValueError("Invalid Gaussian parameters")
    return data.half().cpu().numpy().tobytes()


@torch.inference_mode()
def main():
    torch.cuda.set_per_process_memory_fraction(.32)
    fast = "--fast" in sys.argv
    # Prepare the mmap-backed CPU model while the reader opens. Delay GPU
    # allocations until a cache miss and a successful memory check.
    ckpt = torch.load(root / "sharp/model.pt", map_location="cpu",
                      weights_only=True, mmap=True)
    # Strict assign replaces every parameter. Skip costly throwaway random weights.
    from contextlib import ExitStack
    from unittest.mock import patch
    with ExitStack() as stack:
        for name in ("trunc_normal_", "normal_", "kaiming_uniform_", "uniform_", "xavier_uniform_"):
            stack.enter_context(patch.object(torch.nn.init, name, lambda tensor,*a,**k: tensor))
        model = create_predictor(PredictorParams())
    model.load_state_dict(ckpt, strict=True, assign=True)
    del ckpt
    if fast:
        # SHARP's non-overlapping pyramid uses 21 instead of 35 patches.
        model.monodepth_model.monodepth_predictor.encoder.use_patch_overlap = False
    resident = False
    last_key = last_scene = last_depth = None
    while header := sys.stdin.buffer.read(8):
        width, height = struct.unpack("<II", header)
        # Extended header allows a loaded SHARP instance to serve both renderers.
        # Old clients continue to use the CLI defaults.
        mode = width >> 16
        width &= 0xffff
        foreground = bool(mode & 8)
        mode &= ~8
        if mode not in (0,4,5,6,7):
            raise ValueError("Invalid SHARP mode")
        fast = bool(mode & 1) if mode else "--fast" in sys.argv
        gs = bool(mode & 2) if mode else "--gs" in sys.argv
        model.monodepth_model.monodepth_predictor.encoder.use_patch_overlap = not fast
        if not (0 < width <= 1600 and 0 < height <= 1600):
            raise ValueError("Invalid page size")
        frame = bytearray(sys.stdin.buffer.read(width*height*4))
        start = time.perf_counter()
        torch.cuda.reset_peak_memory_stats()
        # Leave room for the OpenXR compositor and desktop capture. Count
        # reusable PyTorch blocks, but never count live model allocations.
        free = torch.cuda.mem_get_info()[0]
        reusable = torch.cuda.memory_reserved() - torch.cuda.memory_allocated()
        if free + reusable < (5500 if not resident else 4096) * 1048576:
            wire.write(struct.pack("<4sBBHII", b"LOWM", 0, 0, SIDE, 0, 0))
            wire.flush()
            return
        if not resident:
            model.eval().cuda().half()
            resident = True
        # Only retain the visible page, never the prefetch window. Exact
        # pixel comparison also covers reloaded URLs and different crops.
        key = (width, height, fast, frame) if foreground else None
        reuse = foreground and last_key == key
        if reuse:
            scene, data = last_scene, last_depth
        else:
            rgb = torch.frombuffer(frame, dtype=torch.uint8).view(height, width, 4)[:, :, :3]
            image = rgb.permute(2, 0, 1)[None].cuda().float()/255
            image = F.interpolate(image, (1536, 1536), mode="bilinear", align_corners=True)
            focal = 30 * math.hypot(width, height) / math.hypot(36, 24)
            with torch.autocast("cuda", dtype=torch.float16):
                scene = model(image.half(), image.new_tensor([focal / width]))
            data = encode_sharp(reference_depth(scene))
            if foreground:
                last_key, last_scene, last_depth = key, scene, data
            del image
        if gs:
            data += splats(scene)
        del scene
        elapsed = round((time.perf_counter()-start)*1000)
        wire.write(struct.pack("<4sBBHII", b"GS3D" if gs else b"SHRP", int(fast), int(reuse), SIDE, elapsed,
                               torch.cuda.max_memory_allocated()//1048576))
        wire.write(data)
        wire.flush()


if __name__ == "__main__":
    main()
