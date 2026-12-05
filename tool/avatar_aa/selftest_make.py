import json, sys, numpy as np
from PIL import Image
sys.path.insert(0, sys.argv[1])
import rse
W=400; bg=np.array([250,248,255.]); fill=np.array([60,110,180.])
cells={}
img=np.tile(bg,(W,W,1))
yy,xx=np.mgrid[0:W,0:W]
o16=(np.arange(16)+0.5)/16; g16=np.meshgrid(o16,o16); g16=(g16[0].ravel(),g16[1].ravel())
rg=(np.array([0.375,0.875,0.125,0.625]),np.array([0.125,0.375,0.625,0.875]))
def disc(cx,cy,r,offs,shape=None):
    cov=np.zeros((W,W))
    for a,b in zip(*offs):
        dx,dy=xx+a-cx,yy+b-cy
        lim = r if shape is None else shape.boundary(np.arctan2(dy,dx))
        cov+=(np.hypot(dx,dy)<=lim)
    return cov/len(offs[0])
w=126; sh=rse.RseShape(63,63,flatten=True)
for name,(x,y),offs,shape,dx in [("ideal",(20,20),g16,None,0),("msaa4",(200,20),rg,None,0),
    ("ideal-off",(20,200),g16,None,0.4),("rse-ideal",(200,200),g16,sh,0)]:
    c=disc(x+w/2+dx,y+w/2,w/2,offs,shape)
    img=img*(1-c[...,None])+fill*c[...,None]; cells[name]=[x,y,w]
img2=np.tile(bg,(W,W,1))
c=disc(20+w/2,20+w/2,w/2,rg,sh); img2=img2*(1-c[...,None])+fill*c[...,None]
Image.fromarray(np.round(img).astype(np.uint8)).save('selftest/shot.png')
Image.fromarray(np.round(img2).astype(np.uint8)).save('selftest/shot2.png')
json.dump({"cells":cells},open('selftest/cells.json','w'))
json.dump({"cells":{"rse-msaa4":[20,20,w]}},open('selftest/cells2.json','w'))
