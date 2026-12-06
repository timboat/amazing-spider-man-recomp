"""Probe/extract files from a PS3 disc ISO (plain regions read from sector 0; encrypted sectors
are AES-128-CBC with the disc key, IV = sector number). Needs the `cryptography` package for --key.
usage: iso_extract.py <iso> probe | list | get <out_dir> [--key HEX] (--all | PATH ...)
"""
import struct, sys, os
SECT = 2048

def regions(s0):
    n = struct.unpack('>I', s0[0:4])[0]
    return [struct.unpack('>II', s0[8 + i * 8:16 + i * 8]) for i in range(n)]

def dec(key, buf, lba):
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    d = Cipher(algorithms.AES(key), modes.CBC(b'\0' * 12 + struct.pack('>I', lba))).decryptor()
    return d.update(buf) + d.finalize()

def files_of(f):
    def rd(lba, n):
        f.seek(lba * SECT); return f.read(n)
    out = {}; pending = {}
    def walk(lba, size, path):
        d = rd(lba, size); i = 0
        while i < len(d):
            L = d[i]
            if L == 0: i = (i // SECT + 1) * SECT; continue
            r = d[i:i + L]; ext = struct.unpack('<I', r[2:6])[0]; sz = struct.unpack('<I', r[10:14])[0]
            name = r[33:33 + r[32]]
            if name not in (b'\0', b'\1'):
                nm = name.decode('latin1').split(';')[0]
                if r[25] & 2: walk(ext, sz, path + nm + '/')
                # Multi-extent file (flag 0x80 on every record but the last, ECMA-119 9.1.6): the records
                # follow each other and the extents concatenate. Streams2.dat is 1 GB + 40 MB; keeping only
                # the last record (as this used to) gave the game the 40 MB tail as the whole file.
                elif path + nm in out and pending.get(path + nm): out[path + nm] = out[path + nm] + [(ext, sz)]
                else: out[path + nm] = [(ext, sz)]
                if not r[25] & 2: pending[path + nm] = bool(r[25] & 0x80)
            i += L
    pvd = rd(16, SECT); root = pvd[156:190]
    walk(struct.unpack('<I', root[2:6])[0], struct.unpack('<I', root[10:14])[0], '/')
    return out   # path -> [(lba, size), ...] in file order

def main():
    a = sys.argv[1:]; key = None
    if '--key' in a:
        i = a.index('--key'); key = bytes.fromhex(a[i + 1]); del a[i:i + 2]
    f = open(a[0], 'rb'); s0 = f.read(SECT); f.seek(SECT); s1 = f.read(SECT)
    regs = regions(s0)
    fl = files_of(f)
    if a[1] == 'probe':
        print('regions', len(regs), regs[:6], '...')
        print('sector1 id', s1[:16])
        print('files', len(fl), 'total', sum(sz for v in fl.values() for _, sz in v) / 2**30, 'GiB')
        lba = fl['/PS3_GAME/USRDIR/EBOOT.BIN'][0][0]
        f.seek(lba * SECT); print('EBOOT lba', lba, 'first bytes', f.read(8))
        print('EBOOT in plain region:', any(s <= lba <= e for s, e in regs))
    elif a[1] == 'list':
        for k, v in sorted(fl.items(), key=lambda t: t[0]): print(f'{sum(z for _, z in v):12d} {v[0][0]:9d} {k}' + (f'  ({len(v)} extents)' if len(v) > 1 else ''))
    elif a[1] == 'get':
        od = a[2]
        paths = a[3:]
        if paths == ['--all']:
            paths = [k for k in fl if not k.startswith('/PS3_UPDATE/')]
        for n, p in enumerate(sorted(paths, key=lambda k: fl['/' + k.lstrip('/')][0][0])):
            p = '/' + p.lstrip('/'); o = os.path.join(od, p.lstrip('/')); os.makedirs(os.path.dirname(o), exist_ok=True)
            sz = sum(z for _, z in fl[p])
            with open(o, 'wb') as w:
                for lba, esz in fl[p]:
                    left = esz; l = lba
                    while left > 0:
                        f.seek(l * SECT); s = f.read(SECT)
                        if key and not any(st <= l <= e for st, e in regs): s = dec(key, s, l)
                        w.write(s[:min(SECT, left)]); left -= SECT; l += 1
            if len(paths) < 20 or n % 50 == 0: print('got', p, sz, flush=True)

main()
