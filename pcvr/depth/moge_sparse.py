"""Inference-only torch operators for the MoGe-3 ViT-L sparse U-Net."""
import torch
from torch import nn
from torch.nn import functional as F


def keys(coords, shape):
    b, i, j, z = coords.long().unbind(1)
    # Leave a gap around each axis so out-of-bounds offsets never wrap.
    return ((b * (shape[1]+2) + i) * (shape[2]+2) + j) * (shape[3]+2) + z


def neighbors(coords, shape):
    k = keys(coords, shape)
    sorted_k, order = k.sort()
    r = torch.arange(-1, 2, device=k.device)
    i, j, z = torch.meshgrid(r, r, r, indexing='ij')
    delta = ((i * (shape[2]+2) + j) * (shape[3]+2) + z).reshape(1, -1)
    # Limit int64 lookup temporaries at resolution 9.
    index = torch.empty((len(k),27), device=k.device, dtype=torch.int32)
    for start in range(0,len(k),65536):
        query = k[start:start+65536,None] + delta
        slot = torch.searchsorted(sorted_k, query).clamp_max_(len(k)-1)
        index[start:start+len(query)] = torch.where(sorted_k[slot] == query, order[slot], len(k))
    return index


class SubmanifoldConv3d(nn.Module):
    def __init__(self, cin, cout, kernel_size, algorithm):
        super().__init__()
        assert kernel_size == 3
        self.weight = nn.Parameter(torch.empty(cout, 3, 3, 3, cin))
        self.bias = nn.Parameter(torch.empty(cout))

    def forward(self, x, coords, shape, neighbor_cache=None):
        if neighbor_cache is None:
            neighbor_cache = neighbors(coords, shape)
        padded = F.pad(x, (0, 0, 0, 1))
        weight = self.weight.flatten(1)
        # Bound temporary gather storage regardless of level/channel count.
        blocks = neighbor_cache.split(max(512, 16000000 // weight.shape[1]))
        y = torch.cat([F.linear(padded[idx].flatten(1), weight, self.bias) for idx in blocks])
        return y, neighbor_cache


class ParentMap:
    def __init__(self, index):
        self.T = index


class SparsePool3d(nn.Module):
    def __init__(self, kernel_size, stride, reduce):
        super().__init__()
        assert kernel_size == stride == 2 and reduce == 'mean'

    def forward(self, x, coords, shape, output_shape):
        parent = coords.clone()
        parent[:, 1:] //= 2
        key = keys(parent, output_shape)
        unique, inverse, counts = torch.unique(key, return_inverse=True, return_counts=True)
        rows = torch.empty_like(unique)
        rows.scatter_(0, inverse, torch.arange(len(x), device=x.device))
        summed = x.new_zeros((len(unique), x.shape[1]), dtype=torch.float32)
        summed.index_add_(0, inverse, x.float())
        return (summed / counts[:, None]).to(x.dtype), parent[rows], output_shape, ParentMap(inverse)


class SparseUpsample3d(nn.Module):
    def __init__(self, scale_factor, mode):
        super().__init__()
        assert scale_factor == 2 and mode == 'nearest'

    def forward(self, x, coords, shape, output_coords, output_shape, neighbor_cache):
        return x[neighbor_cache], output_coords, output_shape, None
