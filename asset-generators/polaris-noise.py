"""Periodic numeric LUT for the Astra Summit shader. Axes are Z,Y,X.
This is scalar noise for a 3D sampler, not a photograph or Minecraft asset.
Python 3.11+, numpy. The PNG container uses filter 0, RGBA8.
"""
import numpy as np, struct, zlib
from pathlib import Path
N=64
rng=np.random.default_rng(63317)
def lattice(m):
    # Periodic quintic value noise. Interpolate one axis at a time.
    a=rng.random((m,m,m),dtype=np.float32)
    x=(np.arange(N,dtype=np.float32)+.5)*m/N
    i=np.floor(x).astype(int)
    f=x-i
    w=(f*f*f*(f*(f*6-15)+10)).astype(np.float32)
    for axis in [0,1,2]:
        lo,hi=np.take(a,i,axis=axis),np.take(a,(i+1)%m,axis=axis)
        a=lo+(hi-lo)*w.reshape([N if j==axis else 1 for j in range(3)])
    return a
def billows(n):
    # Inverse Worley F1. Rounded lobes; tile across all six faces.
    points=.13+.74*rng.random((n,n,n,3),dtype=np.float32)
    t=(np.arange(N,dtype=np.float32)+.5)*n/N
    i=t.astype(int)
    f=t.astype(np.float32)-i.astype(np.float32)
    b=np.ones((N,N,N),dtype=np.float32)
    for k in range(-1,2):
        for j in range(-1,2):
            for h in range(-1,2):
                p=points[(i[:,None,None]+k)%n,(i[None,:,None]+j)%n,(i[None,None,:]+h)%n]
                r=(p[...,0]+k-f[:,None,None])**2+(p[...,1]+j-f[None,:,None])**2+(p[...,2]+h-f[None,None,:])**2
                np.minimum(b,r,out=b)
    return 1.-np.sqrt(b)
def scale(a,s=.175):
    return np.clip((a-a.mean())*(s/a.std())+.5,0.,1.)
def chunk(name,data):
    return struct.pack('>I',len(data))+name+data+struct.pack('>I',zlib.crc32(name+data))
def build(dest):
    macro=scale(lattice(4)*.57+lattice(8)*.27+lattice(16)*.12+lattice(32)*.04)
    plumes=scale(.56*billows(7)+.28*billows(14)+.16*billows(24),.155)
    eddies=scale(.65*lattice(11)+.24*lattice(22)+.11*lattice(30))
    breakup=scale(.74*billows(16)+.26*lattice(36))
    table=np.rint(np.stack([macro,plumes,eddies,breakup],axis=-1)*255).astype('uint8').reshape(N*N,N*4)
    pixels=b''.join(b'\0'+bytes(row) for row in table)
    out=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',N,N*N,8,6,0,0,0))+chunk(b'IDAT',zlib.compress(pixels,8))+chunk(b'IEND',b'')
    Path(dest).write_bytes(out)
if __name__=='__main__':build(Path(__file__).parent/'src'/'billows.png')
