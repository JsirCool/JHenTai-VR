from pathlib import Path
import sys
root = Path(sys.argv[1]) / 'repo/moge/model/modules'
for name, old, new in [
    ('flex_sparse_blocks.py', 'from flex_gemm.nn import (', 'from moge_sparse import ('),
    ('sparse_unet.py', 'from flex_gemm.ops import NeighborCache', 'NeighborCache = Any'),
]:
    file = root / name
    text = file.read_text(encoding='utf8')
    if new not in text:
        if old not in text:
            raise ValueError(f'Unsupported MoGe version: {name}')
        file.write_text(text.replace(old, new), encoding='utf8')
