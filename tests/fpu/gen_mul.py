# Random FMUL.S / FMUL.D vectors incl. subnormal operands; keep normal results only.
import struct, random, os, numpy as np
OUT=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','..','build','fpu','mul_vec.txt')
random.seed(7); out=[]
def f32(u): return np.frombuffer(struct.pack('<I',u),dtype=np.float32)[0]
def u32(f): return struct.unpack('<I',struct.pack('<f',float(f)))[0]
def u64(f): return struct.unpack('<Q',struct.pack('<d',f))[0]
def f64(u): return struct.unpack('<d',struct.pack('<Q',u))[0]
def normal32(u): e=(u>>23)&0xFF; return 0<e<255
def normal64(u): e=(u>>52)&0x7FF; return 0<e<2047
np.seterr(all='ignore')
n=0
while n<600:
    a=random.getrandbits(32)&0x7FFFFFFF; b=random.getrandbits(32)&0x7FFFFFFF
    if random.random()<0.6: b=random.getrandbits(23) or 1          # subnormal b
    if (a>>23)&0xFF in (0,255) and random.random()<0.7: continue
    if ((a>>23)&0xFF)==255 or ((b>>23)&0xFF)==255: continue
    p=np.float32(f32(a))*np.float32(f32(b)); up=u32(p)
    if not normal32(up): continue
    exact = (float(f32(a))*float(f32(b))==float(p))
    out.append('S %08x %08x %08x %d'%(a,b,up,0 if exact else 1)); n+=1
n=0
while n<600:
    a=random.getrandbits(63); b=random.getrandbits(63)
    if random.random()<0.6: b=random.getrandbits(52) or 1
    if ((a>>52)&0x7FF) in (0,2047) or ((b>>52)&0x7FF)==2047: continue
    p=f64(a)*f64(b); up=u64(p)
    if not normal64(up): continue
    from fractions import Fraction as F
    exact = F(f64(a))*F(f64(b))==F(p)
    out.append('D %016x %016x %016x %d'%(a,b,up,0 if exact else 1)); n+=1
def _write_atomic(path,text):
    tmp=path+'.tmp%d'%os.getpid(); open(tmp,'w').write(text); os.replace(tmp,path)
_write_atomic(OUT,'\n'.join(out)+'\n'); print(len(out))
