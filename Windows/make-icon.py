from pathlib import Path
import struct
frames=[(size,Path(f'obj/Icons/icon_{size}x{size}.png').read_bytes()) for size in (16,32,128,256)]
header=struct.pack('<HHH',0,1,len(frames))
offset=6+16*len(frames)
for size,data in frames:
    header+=struct.pack('<BBBBHHII',size%256,size%256,0,0,1,32,len(data),offset)
    offset+=len(data)
Path('BrandDesk.ico').write_bytes(header+b''.join(data for size,data in frames))
