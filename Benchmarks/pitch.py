"""Compare frame-level estimates on the development singers only.
The optional Python runtime is used for lab work, never by the native app.
"""
import ctypes
from pathlib import Path
import time
from zipfile import ZipFile

import numpy as np
import soundfile
import soxr
from swift_f0 import SwiftF0

root = Path(".build/vocadito")
network = SwiftF0(threads=1,spin=False)
archive = ZipFile(".build/research/vocadito.zip")
world = ctypes.CDLL(str(root / "world.dylib")).orb_pitch
world.argtypes = [ctypes.c_void_p,ctypes.c_int,ctypes.c_int,ctypes.c_void_p,ctypes.c_int]
world.restype = ctypes.c_int


def tracker_score(t, pred, annotations):
    indexes = np.clip(np.round(annotations[:,0] / t[1]).astype(int),0,len(t)-1)
    actual=pred[indexes]
    ref=annotations[:,1]
    voiced=ref>0
    correct=voiced & (actual>0) & (np.abs(12*np.log2(np.maximum(actual,1)/np.maximum(ref,1)))<.5)
    accuracy=(correct|((~voiced)&(actual==0))).mean()
    return [correct.sum()/voiced.sum(), accuracy, (actual[voiced]>0).mean(),(actual[~voiced]>0).mean()]


out=[]
for k in (root/"development.txt").read_text().split():
    f="vocadito_"+k
    annotations=np.loadtxt(archive.open("Annotations/F0/"+f+"_f0.csv"),delimiter=",")
    x,rate=soundfile.read(root/"Audio"/(f+".wav"),dtype="float32")
    a=time.perf_counter()
    x48=soxr.resample(x,rate,48000)
    hz=np.zeros(len(x48)//240+2)
    n=world(x48.ctypes.data,len(x48),48000,hz.ctypes.data,len(hz))
    assert n>0
    t=np.arange(n)*.005
    b=time.perf_counter()
    nn=network.detect(x,rate,62,1200)
    c=time.perf_counter()
    result=[*tracker_score(t,hz[:n],annotations),*tracker_score(nn.timestamps,nn.pitch_hz*(nn.confidence>=.5),annotations),b-a,c-b]
    print(k,*np.round(result,3))
    out.append(result)
    np.savez(root/(f+".npz"),world=hz[:n],pitch=nn.pitch_hz,conf=nn.confidence,x=x48)
print("Averages RPA OA VR VFA, first WORLD then SwiftF0, then compute times",*np.round(np.mean(out,axis=0),4))
