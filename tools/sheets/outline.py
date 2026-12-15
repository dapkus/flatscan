"""Outline straightness: how far a flattened page's outline strays from a rectangle, in mm.

usage: outline.py px_per_mm out.jpg page.jpg [...]
Evaluation only: nothing here is linked into the app or FlattenKit.
"""
import cv2, numpy as np, sys, json
PX=float(sys.argv[1]); paths=sys.argv[3:]
rows=[]; tiles=[]
for i,path in enumerate(paths):
    im=cv2.imread(path); g=cv2.cvtColor(im,cv2.COLOR_BGR2GRAY)
    g=cv2.copyMakeBorder(g,20,20,20,20,cv2.BORDER_CONSTANT,value=255)
    m=(cv2.GaussianBlur(g,(0,0),3)<250).astype(np.uint8)
    m=cv2.morphologyEx(m,cv2.MORPH_CLOSE,np.ones((25,25),np.uint8))
    cs,_=cv2.findContours(m,cv2.RETR_EXTERNAL,cv2.CHAIN_APPROX_NONE)
    c=max(cs,key=cv2.contourArea).reshape(-1,2).astype(np.float64)
    rect=cv2.minAreaRect(c.astype(np.float32)); box=cv2.boxPoints(rect)
    # distance of each outline point to the nearest side of the best rectangle
    d=np.full(len(c),1e9)
    for k in range(4):
        a,b=box[k],box[(k+1)%4]; ab=b-a; t=np.clip(((c-a)@ab)/(ab@ab),0,1)
        d=np.minimum(d,np.hypot(*(c-(a+t[:,None]*ab)).T))
    area_ratio=cv2.contourArea(c.astype(np.float32))/(rect[1][0]*rect[1][1])
    wmm,hmm=sorted(rect[1]); 
    rows.append(dict(page=i+1,rms=float(np.sqrt((d**2).mean())/PX),p95=float(np.percentile(d,95)/PX),max=float(d.max()/PX),fill=float(area_ratio),w=wmm/PX,h=hmm/PX,touch=float((m[20,:].mean()+m[-21,:].mean()+m[:,20].mean()+m[:,-21].mean())/4)))
    vis=cv2.cvtColor(g,cv2.COLOR_GRAY2BGR); cv2.polylines(vis,[c.astype(np.int32)],True,(0,0,255),8); cv2.polylines(vis,[box.astype(np.int32)],True,(0,160,0),5)
    tiles.append(cv2.resize(vis,(330,430)))
for r in rows: print("p{page}: outline off-rectangle RMS {rms:.1f} mm, p95 {p95:.1f}, max {max:.1f} | fills {fill:.0%} of box | box {w:.0f}x{h:.0f} mm | on image border {touch:.0%}".format(**r))
cv2.imwrite(sys.argv[2],np.hstack(tiles))
