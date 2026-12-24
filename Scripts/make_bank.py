"""Build the studio's keyed multisamples. Python 3, numpy, scipy and soundfile."""
import concurrent.futures
import json
import math
import sys
from pathlib import Path
import numpy as np
import soundfile as sf
from scipy import signal

cache = Path(".build/instruments")
files = json.loads((cache / 'regions.json').read_text())
out = Path('Resources/Studio')
rate = 44100
percussion = {'live', 'tamb', 'shaker'}
sustain = {'strings','violin','viola','cello','flute','oboe','clarinet','tenor','horn','trumpet'}

def measure(item):
    a, sr = sf.read(cache/item['file'],frames=100000,always_2d=True)
    x = a.mean(axis=1)
    n = item['key']
    if item['sound'] in percussion:return n,0,0
    start = int(sr*.14)
    b = x[start:start+int(sr*.70)]
    size = 1 << (len(b)*5).bit_length()
    fft = abs(np.fft.rfft(b*np.hanning(len(b)),n=size))
    hz = np.arange(len(fft))*sr/size
    peak = np.max(fft)
    def energy(note):
        f = 440*2**((note-69)/12)
        scale = np.linspace(.947,1.055,156)
        harmonics = np.arange(1,11,dtype=float)
        part = np.interp((f*scale[:,None])*harmonics[None,:],hz,fft, right=0)/(peak+1e-10)
        value = (part / (harmonics**.85)).sum(axis=1)
        i = value.argmax()
        return value[i], note+12*math.log2(scale[i])
    score,f0 = max(energy(p) for p in (n-24,n-12,n,n+12,n+24))
    return f0,score,69+12*math.log2(max(1,hz[fft.argmax()])/440)

def analyze():
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        pitch=list(pool.map(measure,files))
    (cache/'pitches.json').write_text(json.dumps(pitch,indent=2))
    for k in sorted({i['sound'] for i in files}-percussion):
        a = [(k2['key'],f0-k2['key'],sc,b-k2['key']) for k2,(f0,sc,b) in zip(files,pitch) if k2['sound']==k]
        print(k,len(a),'median %.2f'%np.median([i[1] for i in a]),'outliers',' '.join('%d:%+.1f/%+.1f'%(n,d,e) for n,d,c,e in a if abs(d)>.58)[:220])
if __name__ == '__main__' and '--analyze' in sys.argv:analyze()

def prepare(pair):
    item, (f0, confidence, _) = pair
    kind = item['sound']
    # The harp and solo violin use C4 for middle C, the other VSCO sets C3.
    key = item['key'] - (12 if kind in {'violin','harp'} else 0)
    if kind=='clarinet' and key==90: key=89
    # Retain acoustic drift without tuning the recording to a loud overtone.
    deviation = (f0-key+6)%12-6
    cents = 0 if kind in percussion or abs(deviation)>.28 or confidence<.32 else round(deviation*100*.78,2)
    a,sr=sf.read(cache/item['file'],always_2d=True,dtype='float32')
    stereo=kind in sustain or kind in {'vibraphone','harp'}
    if not stereo: a=a.mean(axis=1,keepdims=True)
    a=signal.sosfilt(signal.butter(2, 22, 'highpass',fs=sr,output='sos'),a,axis=0)
    if sr!=rate:
        d=math.gcd(sr,rate)
        a=signal.resample_poly(a,rate//d,sr//d,axis=0)
    # Trim silence but retain the transient. Leave more air before a bowed attack.
    env=np.abs(a).max(axis=1)
    peak=env.max()
    threshold=peak*(.04 if kind in sustain else .012)
    near=np.nonzero(env>threshold)[0]
    start=max(0,near[0]-round(rate*(.012 if kind in sustain else .002)))
    end=min(len(a),np.nonzero(env>peak*.002)[0][-1]+int(rate*.08))
    limit=3.85 if kind in sustain else (5.6 if kind in {'piano','vibraphone','harp'} else 3.6)
    if kind=='live':limit={42:.50,44:.48,46:1.55,36:1.05,38:1.08,37:.7}.get(key,3.8)
    a=a[start:min(end,start+round(limit*rate))]
    # Equal power across microphones / layers is adjusted for playing velocity in the sampler.
    chunk=int(.035*rate)
    blocks=a[:len(a)//chunk*chunk].reshape(-1,chunk*a.shape[1])
    maxrms=np.sqrt(np.max(np.mean(blocks*blocks,axis=1)))
    gain=min(.9/peak, .205/maxrms)
    a*=gain
    fade=min(round(rate*.001),len(a)//8)
    a[:fade]*=np.linspace(0,1,fade)[:,None]
    fade=min(round(rate*(.035 if kind in percussion else .24)),len(a)//4)
    a[-fade:]*=np.cos(np.linspace(0,np.pi/2,fade))[:,None]**2
    looping=kind in sustain
    # Store a zero-cost equal-power seam between two sufficiently different sustain cycles.
    length=len(a)
    seam=0
    if looping and length>rate:
        overlap=min(round(.275*rate),length//6)
        begin=max(round(.36*rate),length//3)
        dest=length-round(.34*rate)
        a=a[:dest]
        shape=np.linspace(0,np.pi/2,overlap)[:,None]
        a[-overlap:]=a[-overlap:]*np.cos(shape)+a[begin:begin+overlap]*np.sin(shape)
        seam=begin+overlap
    assert np.isfinite(a).all() and len(a)>150 and np.max(np.abs(a))<1.01, item
    return {'key':key,'cents':cents,'velocity':item['velocity'],'rr':item['rr'],
            'length':len(a),'loop':seam},a.astype(np.float32)

def pack():
    pitches=json.loads((cache/'pitches.json').read_text())
    out.mkdir(parents=True,exist_ok=True)
    groups={}
    for i,region in enumerate(files):
        groups.setdefault(region['sound'],[]).append((region,pitches[i]))
    sets=[]
    for kind, entries in groups.items():
        buffers=[]
        regions=[]
        cursor=0
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            for region,data in pool.map(prepare,entries):
                region['offset']=cursor
                regions.append(region)
                cursor+=len(data)
                buffers.append(data)
        pcm=np.concatenate(buffers)
        sf.write(out/(kind+'.flac'),pcm,rate,subtype='PCM_16')
        sets.append({'sound':kind,'regions':regions})
        print(kind,len(regions),cursor,round((out/(kind+'.flac')).stat().st_size/1e6,1),'MB',flush=True)
    (out/'Bank.json').write_text(json.dumps(sets,separators=(',',':'))+'\n')

if __name__ == '__main__' and '--pack' in sys.argv:pack()
