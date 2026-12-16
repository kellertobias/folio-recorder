"""Verify the RIFF cue table, labels, frame counts, padding, and time remapping."""
import pathlib,struct,sys
def chunks(data):
    while data:
        tag,n=struct.unpack_from('<4sI',data)
        assert len(data)>=8+n+n%2
        yield tag,data[8:8+n]
        data=data[8+n+n%2:]
def check(path):
    wav=path.read_bytes()
    riff,n,kind=struct.unpack_from('<4sI4s',wav)
    assert riff==b'RIFF' and n==len(wav)-8 and kind==b'WAVE'
    items=dict(chunks(wav[12:]))
    fmt,ch,hz,rate,align,bits=struct.unpack('<HHIIHH',items[b'fmt '])
    assert ch==1 and bits in [16,24,32] and fmt==(3 if bits==32 else 1)
    count=len(items[b'data'])//align
    cues=items[b'cue ']
    assert struct.unpack_from('<I',cues)[0]==2
    offsets=[struct.unpack_from('<II4sIII',cues,4+i*24)[-1] for i in range(2)]
    labels=[data[4:-1].decode() for tag,data in chunks(items[b'LIST'][4:]) if tag==b'labl']
    assert labels==['Chapter one','Stimme • Jörg'] and offsets[0]==0
    assert abs(offsets[1]-(count-hz))<=2
    print(path.name,hz,bits,count,labels,offsets)
for path in pathlib.Path(sys.argv[1]).glob('*-*.wav'):
    if path.stem.split('-')[-1] in ['16','24','32']:check(path)
