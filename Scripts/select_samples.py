"""Create the pinned factory instrument source list. Run only when rebuilding the library."""
import collections
import concurrent.futures
import json
import re
import subprocess
import sys
import urllib.parse
from pathlib import Path

cache = Path(".build/instruments")
cache.mkdir(exist_ok=True, parents=True)
repos = {
    "meta": ("facebookincubator/Meta-open-sound", "a35af6ccc89efbb119778d41d12db03ecafb3889"),
    "drums": ("sfzinstruments/karoryfer.big-rusty-drums", "f07ce00df34a46b6b08375be56fe116cf15782bc"),
    "vsco": ("sgossner/VSCO-2-CE", "440300901dfe9275fd84e0b7763af1f8443ae62e"),
    "vcsl": ("sgossner/VCSL", "c1ea7bcc3c7309650ab0da9d15c9cd1fbc4a4c7e"),
}
sources = {}
manifest = []
for k,(repo,rev) in repos.items():
    path = Path(".build/research")/(k+".json")
    path.parent.mkdir(exist_ok=True)
    if not path.exists():
        subprocess.run(["curl","-fsSL","--retry","3","-o",str(path),
                        f"https://api.github.com/repos/{repo}/git/trees/{rev}?recursive=1"],check=True)
    data = json.loads(path.read_text())
    assert data["sha"] == rev and not data["truncated"]
    sources[k] = {n["path"]:n for n in data["tree"] if n["type"]=="blob"}

def select(k, path, instrument, root, velocity=88, rr=0, art=0):
    repo, rev = repos[k]
    item = sources[k][path]
    manifest.append(dict(sound=instrument, key=root, velocity=velocity, rr=rr, art=art,
        path=path, repo=k, size=item["size"], file=item["sha"]+Path(path).suffix))

def midi(name, octave=0):
    note = re.search(r"_([A-G])([#s]?)(-?\d)(?:_|\.)",name)
    if not note: raise ValueError(name)
    return 12*(1+octave+int(note[3])) + "C D EF G A B".index(note[1]) + int(bool(note[2]))

# Choose the fret closest to the nut when multiple strings have the same pitch.
for sound, inst, voices, stride in [
    ('piano','piano',{'Vel01':35,'Vel02':68,'Vel03':95,'Vel04':120},3),
    ('nylon','nylon-guitar',{'Vel01Finger':56,'Vel02Pick':104},3),
    ('steel','steel-guitar',{'Vel01':45,'Vel02':84,'Vel03':119},3),
    ('electric','electric-bass',{'Finger':78},1),
    ('pick','electric-bass',{'Pick':82},2),
]:
    g = collections.defaultdict(list)
    for p in sources['meta']:
        if '/meta-'+inst+'/ogg/' not in p: continue
        take = p.split('_')[-3]
        if take not in voices: continue
        g[midi(p),voices[take]].append(p)
    low, high = min(g)[0], max(g)[0]
    strings = ['LowE','E','A','D','G','B','HighE']
    for (n, v), choices in sorted(g.items()):
        if (n-low)%stride and n!=high: continue
        choices.sort(key=lambda x: next((i for i,f in enumerate(strings) if 'String'+f+'_' in x),0),reverse=True)
        for i,p in enumerate(choices[:2 if sound=='electric' else 1]):
            select('meta', p, sound, n, v, i)
for key,group,levels,rrs in [
    (36,'kick_24/kick/kick',[4,8,11,14],3),
    (37,'snare_14/sidestick/top',[2,4],2),
    (38,'snare_14/center/top',[2,4,7,10],3),
    (41,'tom_18/center/cl',[4,8],2),
    (42,'hihat_14/cl/cl',[2,4,6],4),
    (44,'hihat_14/chik/cl',[2,4],2),
    (45,'tom_15/center/cl',[3,6],2),
    (46,'hihat_14/open/cl',[2,4,6],3),
    (48,'tom_14/center/cl',[3,6],2),
    (49,'crash_17/cr/oh',[3,5],2),
    (51,'ride_22/rd/oh',[3,6,9],3),
    (53,'ride_22/bl/oh',[2,4],2),
]:
    paths = [p for p in sources['drums'] if p.startswith('Samples/'+group+'/')]
    for j,v in enumerate(levels):
        for r in range(rrs):
            sample = next((p for p in paths if p.endswith(f'_vl{v}_rr{r+1}.flac')),None)
            if sample:
                select('drums',sample,'live',key,round(46+j*70/(len(levels)-1)),r)
            else: print('unavailable',key, v,r, paths[:1])
for inst, k, folder, pattern in [
    ('strings','vsco','Violin Section/susVib/',r'_v[12]\.'),
    ('cello','vsco','Cello Section/susvib/',r'_v[13]_'),
    ('viola','vsco','Viola Section/susvib/',r'_v2_'),
    ('violin','vsco','Solo Violin/Arco Vib/',r'_f\.'),
    ('pizzicato','vsco','Violin Section/Pizz/',r'_v2_rr1'),
    ('upright','vsco','Solo Contrabass/Pizz/',r'_v[12]_rr1'),
    ('harp','vsco','Strings/Harp/',r'_mf\.'),
    ('clarinet','vsco','Clarinet/susLong/',r'_v2_'),
    ('trumpet','vsco','Trumpet/sus/',r'_v3_'),
    ('horn','vsco','F Horn/sus/',r'_v2_'),
    ('flute','vsco','Flute/susvib/',r'_v1_1'),
    ('oboe','vsco','Oboe/Sus/',r'_v1_'),
    ('vibraphone','vcsl','Vibraphone/Hard Mallets/',r'_v2_'),
    ('tenor','vcsl','Tenor Saxophone/Non-Vibrato/',r'_vl2_rr1'),
]:
    found = {}
    for p in sources[k]:
        if folder in p and re.search(pattern,p) and p.endswith('.wav'):
            vel = (47 if '_v1' in p else 102) if inst in ('strings','upright','cello') else 84
            found[midi(p,1),vel] = p
    if not found:print('no samples',inst,[p for p in sources[k] if folder in p][:3])
    for (key,v),p in sorted(found.items()):
        select(k,p,inst,key,v)
for i,p in enumerate(sorted(p for p in sources['vcsl'] if '/Tambourine 1/' in p and re.search(r'_(Hit|Shake)',p) and p.endswith('.wav'))):
    select('vcsl',p,'tamb',54,105 if '_Hit_v2_' in p else (74 if '_Hit_' in p else 45),i)
for i,p in enumerate(sorted(p for p in sources['vcsl'] if '/Shaker, Small/' in p and 'Faster_' in p and p.endswith('.wav'))):
    select('vcsl',p,'shaker',70,100 if 'High' in p else 50,i)
print(len(manifest),'regions,',round(sum(t['size'] for t in manifest)/1e6),'MB',collections.Counter(t['sound'] for t in manifest),flush=True)
(cache/'regions.json').write_text(json.dumps(manifest,indent=2))
def download(item):
    file=cache/item['file']
    if file.exists() and file.stat().st_size==item['size']:return 0
    repo,rev=repos[item['repo']]
    url=f"https://raw.githubusercontent.com/{repo}/{rev}/"+urllib.parse.quote(item['path'])
    result=subprocess.run(['curl','-fsSL','--max-time','35','--retry','3','--retry-delay','2','-o',str(file),url])
    if result.returncode or file.stat().st_size!=item['size']:
        print('download failed:',item['path'],flush=True)
        return 1
    return 0
if '--fetch' in sys.argv:
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        missing=sum(pool.map(download,manifest))
        print('Missing',missing)
        if missing:sys.exit(1)
