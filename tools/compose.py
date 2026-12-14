"""Original loopable MIDI-era fantasy score. Python standard library only."""
from array import array
from functools import lru_cache
import math
from pathlib import Path
import random
import sys
import wave

RATE = 22050
BEAT = 0.77
BAR = 3 * BEAT
CHORDS = [
    (50, 57, 62, 65), (46, 53, 58, 62), (48, 55, 60, 64), (45, 52, 57, 64),
    (50, 57, 62, 65), (43, 50, 55, 58), (46, 53, 58, 62), (45, 52, 57, 61),
    (53, 60, 65, 69), (48, 55, 60, 67), (46, 53, 58, 65), (50, 57, 62, 69),
    (43, 50, 55, 62), (46, 53, 58, 65), (48, 55, 60, 64), (45, 52, 57, 64),
    (50, 57, 62, 65), (46, 53, 58, 62), (43, 50, 55, 58), (45, 52, 57, 61),
    (50, 57, 62, 65), (48, 55, 60, 64), (46, 53, 58, 65), (45, 52, 57, 61)
]
# Hand-composed modal melody, durations in beats. -1 denotes a rest.
MELODY = [
    [(69,1),(72,.5),(74,.5),(77,1)],[(74,1.5),(72,.5),(69,1)],
    [(67,1),(69,1),(72,1)],[(73,1),(69,1),(-1,1)],
    [(65,.5),(69,.5),(74,1),(72,1)],[(70,1.5),(67,.5),(65,1)],
    [(65,1),(70,1),(74,1)],[(73,1.5),(69,.5),(-1,1)],
    [(77,1),(76,.5),(74,.5),(72,1)],[(67,.5),(72,.5),(76,1),(79,1)],
    [(77,1.5),(74,.5),(72,1)],[(69,1),(74,2)],
    [(70,1),(74,1),(67,1)],[(65,.5),(70,.5),(74,1),(77,1)],
    [(76,1),(72,1),(67,1)],[(69,2),(-1,1)],
    [(69,1),(72,.5),(74,.5),(77,1)],[(74,1),(70,1),(65,1)],
    [(67,1),(70,.5),(74,.5),(70,1)],[(69,1),(73,1),(-1,1)],
    [(74,1),(77,1),(81,1)],[(79,1),(76,.5),(72,.5),(67,1)],
    [(70,1),(74,1),(77,1)],[(73,1),(69,1),(-1,1)]
]
N = round(len(CHORDS) * BAR * RATE)
mix = array('f', [0.0]) * N
TAU = 2 * math.pi

@lru_cache(maxsize=160)
def tone(midi, duration_frames, voice):
    f = 440 * 2 ** ((midi - 69) / 12)
    dur = duration_frames / RATE
    release = {'lute':.20, 'flute':.13, 'strings':.35, 'bell':.45, 'bass':.22}[voice]
    size = duration_frames + round(release * RATE)
    out = array('f')
    for i in range(size):
        t = i / RATE
        attack = {'lute':.012, 'flute':.075, 'strings':.18, 'bell':.008, 'bass':.035}[voice]
        env = min(1, t/attack) * min(1, max(0, (dur+release-t)/release))
        ph = TAU*f*t
        if voice == 'lute':
            v = (math.sin(ph)+.42*math.sin(2*ph)+.21*math.sin(3*ph)+.10*math.sin(5*ph)) * math.exp(-3.1*t)
        elif voice == 'flute':
            ph += .27*math.sin(TAU*5.2*t)*min(1,t*3)
            v = .85*math.sin(ph)+.19*math.sin(2*ph)+.08*math.sin(3*ph)
        elif voice == 'strings':
            v = .46*math.sin(ph)+.27*math.sin(ph*1.003)+.17*math.sin(2*ph)+.09*math.sin(3*ph)+.045*math.sin(4*ph)
            v *= .90+.10*math.sin(TAU*.65*t)
        elif voice == 'bell':
            v = (math.sin(ph)+.28*math.sin(2.01*ph)+.15*math.sin(3.98*ph))*math.exp(-2.6*t)
        else:
            v = math.sin(ph)+.28*math.sin(2*ph)
        out.append(v*env)
    return out

def note(start, midi, beats, voice, gain):
    if midi < 0:
        return
    data = tone(midi, round(beats*BEAT*RATE), voice)
    offset = round(start * RATE)
    echo = round(.24 * RATE)
    for i, v in enumerate(data):
        mix[(offset+i)%N] += v*gain
        if voice in ('flute','bell','lute'):
            mix[(offset+i+echo)%N] += v*gain*.11

for j, ch in enumerate(CHORDS):
    start = j*BAR
    root, fifth, third, high = ch
    note(start, root-12, 2.8, 'bass', .075)
    for pitch in (root,fifth,third):
        note(start, pitch, 2.75, 'strings', .030)
    pattern = (root, fifth, third, high, third, fifth)
    for k,pitch in enumerate(pattern):
        note(start+k*BEAT*.5, pitch, .46, 'lute', .10 if k in (0,3) else .065)
    t = start
    for pitch,d in MELODY[j]:
        note(t, pitch, d*.92, 'flute', .105)
        t += d*BEAT
    if j % 4 == 2:
        note(start+BEAT*2, high+12, .8, 'bell', .033)

peak = max(abs(x) for x in mix) or 1
pcm = array('h', (round(max(-1,min(1,x/peak*.83))*32767) for x in mix))
if sys.byteorder != 'little':
    pcm.byteswap()
path = Path(__file__).resolve().parent.parent / 'music' / 'woodland.wav'
path.parent.mkdir(parents=True,exist_ok=True)
with wave.open(str(path),'wb') as out:
    out.setnchannels(1)
    out.setsampwidth(2)
    out.setframerate(RATE)
    out.writeframes(pcm.tobytes())
print(f'Original woodland score: {N/RATE:.1f}s, {path.stat().st_size} bytes')
