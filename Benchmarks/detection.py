"""Build private regression fixtures for speech boundaries during playback.
Audio is synthesized on this Mac and written to .build only. No API is called.
"""
import argparse
from pathlib import Path
import numpy as np
import soundfile as sf
import soxr

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("step",choices=("prepare","reference","parity"))
args=parser.parse_args()
root=Path(".build/detection")
root.mkdir(parents=True,exist_ok=True)
sr=48000


def rms(x):
    return np.sqrt(np.mean(np.square(x)))


def mono(path,level):
    data,rate=sf.read(path,dtype='float32',always_2d=True)
    data=data.mean(1)
    if rate!=sr:
        data=soxr.resample(data,rate,sr)
    return data*(level/rms(data))


def fixtures():
    music=mono(".build/evidence/Night Drive.wav",0.05)
    lead=sr
    x=np.zeros(sr,dtype='f')
    times=[]
    for i in range(16):
        speech=mono(f".build/speech/{i}.aiff",.055)
        active=np.flatnonzero(abs(speech)>.002)
        speech=speech[active[0]:active[-1]+1]
        times.append([len(x)/sr,(len(x)+len(speech))/sr])
        x=np.concatenate([x,speech,np.zeros(int(1.25*sr),dtype='f')])
    np.savetxt(root/"boundaries.tsv",np.array(times),delimiter="\t")
    for level in [None,15,6,0]:
        loop=np.resize(music,len(x))
        y=x if level is None else x+loop*(.055/(10**(level/20)*rms(loop)))
        y.astype('<f4').tofile(root/(("quiet" if level is None else f"music{level}")+".f32"))
    music.tofile(root/"instrumental.f32")
    mono(".build/evidence/After Hours.wav",.05).tofile(root/"vowels.f32")


def reference(x):
    import onnxruntime as rt
    options=rt.SessionOptions()
    options.inter_op_num_threads=1
    options.intra_op_num_threads=1
    options.add_session_config_entry("session.disable_cpu_ep_spinning","1")
    net=rt.InferenceSession(".build/research/silero-vad16.onnx",sess_options=options,providers=["CPUExecutionProvider"])
    x=np.concatenate((np.zeros(64,'f'),x))
    state=np.zeros((2,1,128),'f')
    result=[]
    for i in range(0,len(x)-575,512):
        p,state=net.run(None,{"input":x[None,i:i+576],"state":state,"sr":np.array(16000,dtype=np.int64)})
        result.append(float(p.item()))
    return np.array(result)


def spans(scores,high=.55,low=.32,reset=17):
    start=-1
    count=hold=0
    segments=[]
    for i,probability in enumerate(scores):
        if start<0:
            count=count+1 if probability>=high else 0
            if count>=2:
                start=i-1
                hold=0
        else:
            hold=hold+1 if probability<low else 0
            if hold>=reset:
                segments.append((start*.032,(i+1-hold)*.032))
                start=-1
                count=0
    if start>=0:
        segments.append((start*.032,len(scores)*.032))
    return np.array(segments)


if args.step=="prepare":
    fixtures()
elif args.step=="reference":
    truth=np.loadtxt(root/"boundaries.tsv")
    for path in sorted(root.glob("*.f32")):
        x=soxr.resample(np.fromfile(path,dtype="<f4"),sr,16000)
        scores=reference(x)
        p=spans(scores)
        print(path.stem,len(p),round(float(scores.max()),3))
        if len(p)==len(truth):
            print("  onset / release relative to active range, ms",np.round(1000*np.percentile(p-truth,[0,50,100],axis=0),1).tolist())
else:
    a=np.fromfile(root/"native.pcm",dtype='<f4')
    b=np.fromfile(root/"native.dat",dtype='<f4')
    ref=reference(a)
    err=np.abs(b-ref)
    print("Silero v6.3 frames",len(b),"absolute p50/p99/max",np.percentile(err,[50,99,100]),"decision mismatch at 0.55",sum((b>.55)!=(ref>.55)))
    if np.max(err)>.0005:
        raise SystemExit("Check voice activity model and reset state.")
