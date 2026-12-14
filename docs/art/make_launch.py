import math, random
random.seed(7)
S=16; CX=180; CY=236
c30=math.cos(math.radians(30)); s30=math.sin(math.radians(30))
def P(x,y,z=0): return (CX+(x-y)*c30*S, CY+(x+y)*s30*S - z*S)
def pt(p): return f"{p[0]:.1f},{p[1]:.1f}"
BG="#0C1220"; INK="#E8ECF4"; DIM="#5D6B8A"; ACC="#F2B441"; FAINT="#27324C"
o=[f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 360" width="360" height="360">',
 '<defs><filter id="g" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="2.2"/></filter>',
 '<radialGradient id="mg" cx="0.5" cy="0.56" r="0.5"><stop offset="0.55" stop-color="#fff"/><stop offset="1" stop-color="#000"/></radialGradient><mask id="m"><rect width="360" height="360" fill="url(#mg)"/></mask>',
 f'<linearGradient id="fade" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="{ACC}" stop-opacity="0.0"/><stop offset="1" stop-color="{ACC}" stop-opacity="0.16"/></linearGradient></defs>']
# the plane: a grid fading at the rim
o.append('<g mask="url(#m)">')
R=9
for i in range(-R,R+1):
    for (a,b) in ((P(i,-R),P(i,R)),(P(-R,i),P(R,i))):
        op=0.55*(1-abs(i)/(R+1))**1.3
        o.append(f'<line x1="{a[0]:.1f}" y1="{a[1]:.1f}" x2="{b[0]:.1f}" y2="{b[1]:.1f}" stroke="{FAINT}" stroke-width="0.8" opacity="{op+0.25:.2f}"/>')
# sheet: W x H in plane units, centred
W,H=5.0,6.6; nx,ny=8,10
def flat(u,v): return (-W/2+u*W, -H/2+v*H)
def height(u,v):
    # a letter folded in thirds and opened, with a few puckers
    z=6.2+0.95*abs(((v*3)%2)-1)-0.45
    z+=0.16*math.sin(u*7+v*3)+0.10*math.sin(u*13-v*9)
    return z
nodes=[[None]*(nx+1) for _ in range(ny+1)]
for j in range(ny+1):
    for i in range(nx+1):
        u,v=i/nx,j/ny; x,y=flat(u,v); nodes[j][i]=(x,y,height(u,v))
# flat page on the plane
fp=[P(*flat(0,0)),P(*flat(1,0)),P(*flat(1,1)),P(*flat(0,1))]
o.append(f'<polygon points="{" ".join(pt(p) for p in fp)}" fill="{INK}" opacity="0.07"/>')
o.append(f'<polygon points="{" ".join(pt(p) for p in fp)}" fill="none" stroke="{INK}" stroke-width="1.6" stroke-linejoin="round"/>')
for k in range(1,9):  # lines of print, flat
    v=0.1+k*0.09; a=P(*flat(0.12,v)); b=P(*flat(0.88 if k%4 else 0.55,v))
    o.append(f'<line x1="{a[0]:.1f}" y1="{a[1]:.1f}" x2="{b[0]:.1f}" y2="{b[1]:.1f}" stroke="{INK}" stroke-width="1" opacity="0.38"/>')
# Flatland's citizens on the plane
def poly(cx,cy,n,r,rot=0):
    return " ".join(pt(P(cx+r*math.cos(rot+2*math.pi*k/n), cy+r*math.sin(rot+2*math.pi*k/n))) for k in range(n))
for (cx,cy,n,r,rot) in ((-5.6,2.2,4,0.62,0.5),(4.9,-4.6,3,0.6,0.2),(5.4,3.6,6,0.6,0),(-3.0,6.2,5,0.52,0.3),(-1.5,-6.6,24,0.5,0)):
    o.append(f'<polygon points="{poly(cx,cy,n,r,rot)}" fill="{BG}" stroke="{DIM}" stroke-width="1.3" stroke-linejoin="round"/>')
a,b=P(1.6,6.6),P(2.9,6.2); o.append(f'<line x1="{a[0]:.1f}" y1="{a[1]:.1f}" x2="{b[0]:.1f}" y2="{b[1]:.1f}" stroke="{DIM}" stroke-width="1.5" stroke-linecap="round"/>')
o.append('</g>')
# projection: corners of the sheet down to the page
for (u,v) in ((0,0),(1,0),(1,1),(0,1)):
    x,y=flat(u,v); a=P(x,y,height(u,v)); b=P(x,y)
    o.append(f'<line x1="{a[0]:.1f}" y1="{a[1]:.1f}" x2="{b[0]:.1f}" y2="{b[1]:.1f}" stroke="{ACC}" stroke-width="0.9" stroke-dasharray="1.5 4" opacity="0.7"/>')
# the folded sheet, facets back to front
facets=[]
for j in range(ny):
    for i in range(nx):
        q=[nodes[j][i],nodes[j][i+1],nodes[j+1][i+1],nodes[j+1][i]]
        ax=[q[1][k]-q[0][k] for k in range(3)]; ay=[q[3][k]-q[0][k] for k in range(3)]
        n=(ax[1]*ay[2]-ax[2]*ay[1], ax[2]*ay[0]-ax[0]*ay[2], ax[0]*ay[1]-ax[1]*ay[0])
        l=math.sqrt(sum(c*c for c in n)); n=[c/l for c in n]
        lit=max(0,min(1,0.55+0.9*(n[0]*-0.35+n[1]*0.75+n[2]*0.15)))
        facets.append((q[0][0]+q[0][1],q,lit,j))
SCAN=6  # rows behind this have been read
for _,q,lit,j in sorted(facets,key=lambda f:f[0]):
    g=int(70+150*lit); col=f"rgb({g},{g+6},{min(255,g+22)})"
    o.append(f'<polygon points="{" ".join(pt(P(*p)) for p in q)}" fill="{col}" stroke="{BG}" stroke-width="0.6" stroke-linejoin="round" opacity="{0.97 if j<SCAN else 0.55}"/>')
# print on the sheet, following the folds
for k in range(1,9):
    v=0.1+k*0.09; e=0.88 if k%4 else 0.55
    pts=[P(*flat(u/20,v),height(u/20,v)+0.02) for u in range(int(0.12*20),int(e*20)+1)]
    o.append(f'<polyline points="{" ".join(pt(p) for p in pts)}" fill="none" stroke="{BG}" stroke-width="1" opacity="{0.55 if v*ny<SCAN else 0.3}"/>')
# the scan line, and the light falling from it
v=SCAN/ny
line=[P(*flat(u/40,v),height(u/40,v)+0.03) for u in range(41)]
base=[P(*flat(u/40,v)) for u in range(40,-1,-1)]
o.append(f'<polygon points="{" ".join(pt(p) for p in line+base)}" fill="url(#fade)"/>')
# the laser: a fan from the robot's emitter to the line it draws
EM=(line[20][0]-6, 66)
o.append(f'<polygon points="{pt(EM)} {" ".join(pt(p) for p in line)}" fill="{ACC}" opacity="0.13"/>')
for k in (0,10,20,30,40):
    o.append(f'<line x1="{EM[0]:.1f}" y1="{EM[1]:.1f}" x2="{line[k][0]:.1f}" y2="{line[k][1]:.1f}" stroke="{ACC}" stroke-width="{1.3 if k in (0,40) else 0.7}" opacity="{0.9 if k in (0,40) else 0.45}"/>')
o.append(f'<polyline points="{" ".join(pt(p) for p in line)}" fill="none" stroke="{ACC}" stroke-width="5" filter="url(#g)" opacity="0.9"/>')
o.append(f'<polyline points="{" ".join(pt(p) for p in line)}" fill="none" stroke="#FFE9B8" stroke-width="1.6" stroke-linecap="round"/>')
a,b=base[0],base[-1]; o.append(f'<line x1="{a[0]:.1f}" y1="{a[1]:.1f}" x2="{b[0]:.1f}" y2="{b[1]:.1f}" stroke="{ACC}" stroke-width="1.4"/>')
# depth dots on the rows already read
for j in range(0,SCAN):
    for i in range(nx+1):
        p=P(*nodes[j][i][:2],nodes[j][i][2]+0.03); o.append(f'<circle cx="{p[0]:.1f}" cy="{p[1]:.1f}" r="0.9" fill="{ACC}" opacity="0.85"/>')
# the book's ladder of dimensions, rising in the sky: point, line, square, cube, and the step beyond
def rect(cx,cy,r): return f'<rect x="{cx-r:.1f}" y="{cy-r:.1f}" width="{2*r:.1f}" height="{2*r:.1f}" fill="none" stroke="{DIM}" stroke-width="0.9"/>'
def link(cx,cy,r,dx,dy,r2): return "".join(f'<line x1="{cx+sx*r:.1f}" y1="{cy+sy*r:.1f}" x2="{cx+dx+sx*r2:.1f}" y2="{cy+dy+sy*r2:.1f}" stroke="{DIM}" stroke-width="0.9"/>' for sx in (-1,1) for sy in (-1,1))
o.append(f'<circle cx="228" cy="92" r="1.6" fill="{DIM}"/>')
o.append(f'<line x1="243" y1="86" x2="254" y2="82" stroke="{DIM}" stroke-width="1.1" stroke-linecap="round"/>')
o.append(rect(273,73,5.5))
o.append(rect(301,59,6.5)+rect(305,55,6.5)+link(301,59,6.5,4,-4,6.5))
o.append(rect(333,39,11)+rect(337,36,5.5)+link(333,39,11,4,-3,5.5))
o.append('<g mask="url(#m)">')
for _ in range(26):
    x,y=random.uniform(8,352),random.uniform(8,150); o.append(f'<circle cx="{x:.0f}" cy="{y:.0f}" r="{random.choice([0.6,0.8,1.1])}" fill="{INK}" opacity="{random.uniform(0.25,0.7):.2f}"/>')
o.append('</g>')
# the robot: a small hovering scanner, one lens, looking down at its work
x,y=EM[0],EM[1]-24
o.append(f'<g transform="translate({x:.1f} {y:.1f}) rotate(-6)">')
o.append(f'<line x1="0" y1="-13" x2="0" y2="-24" stroke="{INK}" stroke-width="1.4"/><circle cx="0" cy="-25.5" r="2.2" fill="{ACC}"/>')
o.append(f'<path d="M-27 -3 l-9 -5 v12 l9 -3z M27 -3 l9 -5 v12 l-9 -3z" fill="#8792AD" stroke="{BG}" stroke-width="1"/>')
o.append(f'<rect x="-27" y="-13" width="54" height="27" rx="11" fill="{INK}" stroke="{BG}" stroke-width="1.2"/>')
o.append(f'<path d="M-27 3 a11 11 0 0 0 11 11 h32 a11 11 0 0 0 11 -11z" fill="#B9C2D8"/>')
o.append(f'<rect x="-20" y="-8" width="40" height="13" rx="6.5" fill="{BG}"/>')
o.append(f'<circle cx="0" cy="-1.5" r="4.4" fill="{ACC}"/><circle cx="0" cy="-1.5" r="8" fill="{ACC}" opacity="0.25" filter="url(#g)"/><circle cx="-1.4" cy="-2.9" r="1.3" fill="#FFF3D6"/>')
o.append(f'<circle cx="-13" cy="-1.5" r="1.1" fill="{DIM}"/><circle cx="13" cy="-1.5" r="1.1" fill="{DIM}"/>')
o.append(f'<path d="M-7 14 h14 l-3 8 h-8z" fill="#6E7A99" stroke="{BG}" stroke-width="1"/>')
o.append('</g>')
o.append(f'<circle cx="{EM[0]:.1f}" cy="{EM[1]:.1f}" r="7" fill="{ACC}" opacity="0.7" filter="url(#g)"/><circle cx="{EM[0]:.1f}" cy="{EM[1]:.1f}" r="2" fill="#FFF3D6"/>')
o.append('</svg>')
open('splash.svg','w').write("\n".join(o))
