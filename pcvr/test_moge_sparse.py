from pathlib import Path
import sys
sys.path.insert(0,str(Path(__file__).resolve().parent/'depth'))
import torch
from moge_sparse import SubmanifoldConv3d,SparsePool3d,SparseUpsample3d

torch.manual_seed(23)
coords=(torch.rand(2,5,6,7)>.61).nonzero()
x=torch.randn(len(coords),3)
shape=(2,5,6,7,3)
conv=SubmanifoldConv3d(3,4,3,None)
for param in conv.parameters():
    torch.nn.init.normal_(param)
dense=torch.zeros(shape)
dense[tuple(coords.T)]=x
y=torch.nn.functional.conv3d(dense.movedim(-1,1),conv.weight.movedim(-1,1),conv.bias,padding=1)
actual,_=conv(x,coords,shape)
torch.testing.assert_close(actual,y.movedim(1,-1)[tuple(coords.T)],atol=1e-5,rtol=1e-5)
pool=SparsePool3d(2,2,'mean')
pooled,c,s,cache=pool(x,coords,shape,(2,3,3,4,3))
up=SparseUpsample3d(2,'nearest')
restored=up(pooled,c,s,coords,shape,cache.T)[0]
parent=coords.clone()
parent[:,1:]//=2
expected=torch.stack([x[(parent==row).all(1)].mean(0) for row in parent])
torch.testing.assert_close(restored,expected)
print("Sparse convolution, occupied mean, inverse mapping OK")
