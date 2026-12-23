#!/usr/bin/env python3
"""Build the public, procedural 3D hand and its 19 animation tracks offline.
Uses Python's standard library. No downloaded meshes or extracted app data.
"""
from pathlib import Path
from math import sin, cos, pi, sqrt, radians, exp
import base64
import struct

ROOT = Path(__file__).resolve().parents[1]
RINGS, SIDES = 26, 32
CHANNELS = 24
CLIPS = ['move','click','doubleClick','scroll','secondaryClick','smartZoom','zoom',
         'rotate','page','notifications','drag','lookup','mission','appExpose',
         'spaces','desktop','apps','keyboard','ok']
FINGERS = [1,1,1,2,2,2,2,2,2,2,3,3,4,4,4,4,4,5,5]
X = [-.315,-.102,.114,.317,-.39]
LENGTH = [.82,.91,.84,.68,.61]
RADIUS = [.111,.115,.108,.099,.138]
def smooth(x):
    x=max(0,min(1,x))
    return x*x*(3-2*x)
def blend(a,b,t):
    return a+(b-a)*t

# The wrist and palm are one loft. Each finger overlaps the palm at a rounded base.
def palm(t,angle):
    y=-1.38+1.96*t
    end=sqrt(max(0,1-max(0,1-t/.085,(t-.78)/.22)**2))
    width=(.36+.125*smooth((t-.31)/.39)-.018*t)*end
    depth=(.217+.028*cos((t-.58)*5))*end
    return (width*cos(angle),y,depth*sin(angle)+.04*cos(t*pi))

def finger(i,t,angle,channel):
    r=RADIUS[i]
    u=max(0,min(1,(t-.13)/.74))
    end=sqrt(max(0,1-max(0,1-t/.13,(t-.87)/.13)**2))
    arc=r*(1-.09*u)*end
    length=LENGTH[i]
    x=X[i]+(.10*X[i] if i<4 else -.36)*u
    y=(.34 if i<4 else -.055)+length*u
    z=.04+.078*sin(pi*u)
    if i==4: z+=.07
    # Close, fan, depress or bend into the final thumb/index loop.
    if channel==i:
        x+=.16*u if i==4 else -.023*u
        y-=length*.82*u*u
        z+=.295*sin(2.1*u)
    elif channel==5+i:
        x+=(X[i] if i<4 else -.22)*u
    elif channel==10+i:
        y+=.075*u
        z-=.092*u
    elif channel==15+i:
        if i==0:
            x-=.41*(1-cos(pi*u))*.5
            y=.34+.50*sin(2.43*u)
        elif i==4:
            x=-.39-.34*sin(1.89*u)
            y=-.055+.72*u
        else:
            x+=.39*X[i]*u
    elif channel==20 and i<4:
        x-=.36*X[i]*u
    if t<.13: y-=r*(1-t/.13)
    if t>.87: y+=r*(t-.87)/.13
    return x+arc*cos(angle),y,z+.92*arc*sin(angle)

def geometry():
    triangles=[]
    coords=[]
    tint=[]
    for part in range(-1,5):
        start=len(coords)
        for k in range(RINGS+2):
            t=k/(RINGS+1)
            for j in range(1 if k in [0,RINGS+1] else SIDES):
                coords.append((part,t,2*pi*j/SIDES))
                tint.append(0 if part<0 else .62*smooth((t-.67)/.33))
        for j in range(SIDES):
            a,b=start+1+j,start+1+(j+1)%SIDES
            triangles.append((start,a,b))
            for k in range(RINGS-1):
                triangles.extend([(a,a+SIDES,b),(a+SIDES,b+SIDES,b)])
                a+=SIDES; b+=SIDES
            triangles.append((len(coords)-1,b,a))
    return coords,tint,triangles

def surface(coords,triangles,channel):
    pts=[palm(t,a) if p<0 else finger(p,t,a,channel) for p,t,a in coords]
    normals=[[0.,0.,0.] for _ in pts]
    for a,b,c in triangles:
        x,y,z=pts[a]
        u,v,w=pts[b][0]-x,pts[b][1]-y,pts[b][2]-z
        l,m,n=pts[c][0]-x,pts[c][1]-y,pts[c][2]-z
        cross=(v*n-w*m,w*l-u*n,u*m-v*l)
        for i in (a,b,c):
            for k in range(3): normals[i][k]+=cross[k]
    for n in normals:
        norm=sqrt(sum(x*x for x in n)) or 1
        for i in range(3): n[i]/=norm
    return pts+[tuple(n) for n in normals]

def sample(index,t):
    name=CLIPS[index]
    use=[0,1,2,4] if name in ('desktop','apps') else list(range(FINGERS[index]))
    # A smooth contact phase flanked by lift and reset phases.
    pressure=smooth((t-.06)/.12)*smooth((.94-t)/.12)
    if name in ('click','secondaryClick','lookup','doubleClick','smartZoom'):
        beats=(.29,.61) if name in ('doubleClick','smartZoom') else (.45,)
        pressure=sum(exp(-((t-b)/.076)**2) for b in beats)
    phase=smooth((t-.18)/.60)
    travel=phase-.5 if t<=.8 else .5-smooth((t-.8)/.20)
    weights=[0.]*CHANNELS
    for j in range(5):
        if j not in use: weights[j]=.91
        else: weights[10+j]=pressure
    dx=dy=rot=0.
    scale=1.
    if name in ('move','drag'):
        dx=.74*travel
        dy=.11*sin(2*pi*t)
    if name in ('scroll','mission','appExpose'): dy=(.70 if name=='mission' else -.70)*travel
    if name in ('page','spaces','notifications'): dx=-.92*travel
    if name=='rotate': rot=.83*travel
    if name in ('zoom','desktop','apps'):
        fan=.90*(.5+travel*(1 if name!='apps' else -1))
        for j in use: weights[5+j]=fan*(2.1 if name=='zoom' else 1)
    if name=='ok':
        pressure=0.
        for j in use: weights[15+j]=smooth(t/.48)
        scale=1.29+.06*sin(pi*t)
        rot=.03*sin(2*pi*t)
    # Anchor the active fingertips, not the wrist, at each lesson's target.
    tips=[]
    for j in use:
        tip=finger(j,.99,0,-1)
        px,py=tip[:2]
        for q in (5+j,10+j,15+j):
            m=finger(j,.99,0,q)
            px+=weights[q]*(m[0]-tip[0])
            py+=weights[q]*(m[1]-tip[1])
        tips.append((px-.04,py))
    cx=sum(x for x,y in tips)/len(use)
    cy=sum(y for x,y in tips)/len(use)
    left,top=CENTERS[index]
    tx,ty=(left-.5)*4.6+dx,(.5-top)*4.6+dy
    sx=tx-scale*(cx*cos(rot)-cy*sin(rot))
    sy=ty-scale*(cx*sin(rot)+cy*cos(rot))
    if name=='ok': sx,sy=.08,.08
    result=[cos(rot/2),0.,0.,sin(rot/2),sx,sy,.1,scale]
    for x,y in tips:
        result.extend([sx+scale*(x*cos(rot)-y*sin(rot)),sy+scale*(x*sin(rot)+y*cos(rot)),pressure,.225])
    result.extend([0.]*(28-len(result)))
    return result+weights

# Identical screen anchors to Mobile/shared/gestures.js and PhoneApp.swift.
CENTERS=[(.4146,.1648),(.3966,.1514),(.3947,.1527),(.4268,.1418),(.4300,.1309),
         (.4284,.1320),(.3989,.2003),(.3969,.1859),(.4515,.1615),(.5000,.1650),
         (.4725,.1518),(.4577,.1297),(.4944,.1394),(.4944,.1518),(.4990,.1634),
         (.4403,.1822),(.4371,.1855),(.4825,.1913),(.5,.5)]

def pack(fmt,values):
    return struct.pack('<'+str(len(values))+fmt,*values)
def build():
    coords,tint,faces=geometry()
    base=surface(coords,faces,-1)
    tracks=[]; chunks=[]; offset=0
    for i in range(len(CLIPS)):
        samples=87 if i<18 else 85
        chunks.extend((224 if i!=18 else 182,offset,samples))
        for n in range(samples): tracks.extend(sample(i,n/(samples-1)))
        offset+=samples
    header=[len(coords),len(faces)*3,CHANNELS,offset,len(CLIPS),6]
    buf=bytearray(pack('I',header+chunks)+pack('f',tracks+tint))
    buf.extend(pack('H',[k for f in faces for k in f]))
    for i in range(-1,CHANNELS):
        data=base if i<0 else surface(coords,faces,i)
        if i>=0: data=[tuple(x-y for x,y in zip(v,u)) for v,u in zip(data,base)]
        bits,extent=('h',32760) if i<5 else ('b',126)
        scales=[]; quantized=[]
        for half in (data[:len(coords)],data[len(coords):]):
            factors=[max(1e-8,max(abs(p[k]) for p in half)/extent) for k in range(3)]
            scales+=factors
            quantized.extend(round(p[k]/factors[k]) for p in half for k in range(3))
        buf.extend(pack('f',scales)+pack(bits,quantized))
    return "window.PadPoseData='"+base64.b64encode(buf).decode('ascii')+"';\n"
if __name__=='__main__':
    from build_icons import ensure_icons
    ensure_icons(ROOT)
    body=build()
    for folder in ('Apple/Artwork/GestureHand','Mobile/shared'):
        (ROOT/folder/'hand-data.js').write_text(body)
    print('Generated 19 procedural 3D gestures for Apple and Mobile.')
