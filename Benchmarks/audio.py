"""Offline audio checks, with no microphone or output device. See docs for data scope."""
import soundfile as sf
from scipy import signal
import pyloudnorm as pyln
import numpy as np
from pathlib import Path
import sys, json

def inspect(p):
    data,sr=sf.read(p,always_2d=True)
    mid=data.mean(axis=1)
    peak=np.max(np.abs(signal.resample_poly(data,4,1,axis=0)))
    def db(x):return round(float(20*np.log10(x+1e-10)),2)
    meter=pyln.Meter(sr)
    loudness=meter.integrated_loudness(data)
    corr=float(np.corrcoef(data.T)[0,1]) if data.shape[1]==2 else 1
    f,power=signal.welch(mid,sr,nperseg=8192)
    bands=[0,80,200,600,2000,6000,12000,24000]
    share=[round(float(100*power[(f>=a)&(f<b)].sum()/power.sum()),1) for a,b in zip(bands,bands[1:])]
    return dict(name=p.stem, seconds=round(len(data)/sr,3), rate=sr, type=sf.info(p).subtype, lufs=round(float(loudness),2), peak=db(peak), rms=db(np.sqrt((data**2).mean())), correlation=round(corr,3), bands=share, boundary=db(np.abs(data[0]-data[-1]).max()))

if __name__=='__main__':
    root=Path(sys.argv[1] if len(sys.argv)>1 else '.build/evidence')
    result=[]
    for p in sorted(root.glob('*.wav')):
        row=inspect(p)
        print(row['name'],row['lufs'],row['peak'],row['correlation'],row['bands'],row['boundary'],flush=True)
        result.append(row)
    (root/'audio.json').write_text(json.dumps(result,indent=2))
