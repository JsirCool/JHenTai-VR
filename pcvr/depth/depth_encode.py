import numpy as np


def encode(depth, SIDE):
    valid = np.isfinite(depth) & (depth > 0)
    if depth.shape != (SIDE, SIDE) or not valid.any():
        raise ValueError("Invalid depth map")
    d = np.zeros_like(depth, dtype=np.float32)
    np.divide(1., depth, where=valid, out=d)
    lo, hi = np.percentile(d[valid], [2, 98])
    if hi - lo < 1e-6:
        return bytes([128]) * SIDE**2
    z = np.clip((d - lo) / (hi - lo), 0, 1)
    # Expand midtones gently. Limit the slope of horizontal displacement
    # so depth edges do not fold fine strokes back over themselves.
    z = z + .55 * z * (1 - z) * (2 * z - 1)
    ramp = np.arange(SIDE) * (.095 * 518 / SIDE)
    def envelope(a):
        left = np.minimum.accumulate(a - ramp, axis=1) + ramp
        return np.minimum.accumulate((left + ramp)[:, ::-1], axis=1)[:, ::-1] - ramp
    z = .5 * (envelope(z) - envelope(-z))
    return np.rint(z * 255).astype(np.uint8).tobytes()
