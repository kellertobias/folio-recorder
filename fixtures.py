"""Make the speech test files locally. Requires macOS say and ffmpeg."""
import array
import math
from pathlib import Path
import random
import subprocess
import sys
import wave

base = Path(sys.argv[1])
random.seed(100)
phrases = [
    "Engineering organizations are operating in unfamiliar territory.",
    "Are operating in unfamiliar territory. Not so long ago, hiring more engineers was",
    "Hiring more engineers was",
    "Not so long ago, hiring more engineers was the obvious solution.",
    "Am frühen Morgen ging ich mit meinem Hund in den Wald.",
    "Mit meinem Hund in den Wald. Die Luft war noch kühl.",
    "Silver birds flew over the quiet river.",
    "Golden birds flew over the quiet river.",
    "Am Morgen öffnete ich die rote Tür zum Garten.",
    "Am Morgen öffnete ich die blaue Tür zum Garten.",
    "The journey began. Silver birds flew over the quiet river.",
    "Golden birds flew over the quiet river."
]
for name, voice, parts in [('english', 'Samantha', [1, 2, 3, 4]), ('german', 'Anna', [5, 6]),
                           ('misread', 'Samantha', [7, 8]), ('falsch', 'Anna', [9, 10]),
                           ('prefix', 'Samantha', [11, 12])]:
    if len(sys.argv) > 2 and name not in sys.argv[2:]:
        continue
    sound = array.array('h')
    for num in parts:
        aiff = base / f'{num}.aiff'
        wav = base / f'{num}.wav'
        subprocess.run(['say', '-v', voice, '-o', aiff, phrases[num - 1]], check=True)
        subprocess.run(['ffmpeg', '-y', '-loglevel', 'error', '-i', aiff, '-ac', '1',
                        '-ar', '48000', wav], check=True)
        with wave.open(str(wav), 'rb') as f:
            assert f.getnframes() > 0
            sound.frombytes(f.readframes(f.getnframes()))
        if num != parts[-1]:
            for _ in range(1 if num in [1, 5] else 2):
                sound.extend([0] * 9600)
                sound.extend(int(random.uniform(-28000, 28000) * math.exp(-j / 100))
                             for j in range(800))
            sound.extend([0] * 13500)
    with wave.open(str(base / f'{name}.wav'), 'wb') as f:
        f.setparams((1, 2, 48000, 0, 'NONE', ''))
        f.writeframes(sound.tobytes())
