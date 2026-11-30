import lzma, os, sys, struct, hashlib
base = r"D:\re-tools\images\bootchain"
outdir = os.path.join(base, "abl_b_fv")
os.makedirs(outdir, exist_ok=True)

def u16(s): return s.encode("utf-16le")

def scan_strings(buf, needles):
    res = {}
    for n in needles:
        for enc, name in ((u16(n), "utf16"), (n.encode(), "ascii")):
            i = buf.find(enc)
            if i >= 0:
                res.setdefault(n, []).append(f"{name}@0x{i:x}")
    return res

data = open(os.path.join(base, "abl_b.img"), "rb").read()
print("abl_b size", len(data), "sha256", hashlib.sha256(data).hexdigest()[:16])
# ELF header info
e_shoff = struct.unpack_from("<I", data, 0x20)[0]
e_shnum = struct.unpack_from("<H", data, 0x30)[0]
e_shentsize = struct.unpack_from("<H", data, 0x31)[0]
e_shstrndx = struct.unpack_from("<H", data, 0x32)[0]
print(f"ELF32 shoff=0x{e_shoff:x} shnum={e_shnum}")
shstr = struct.unpack_from("<II", data, e_shoff + e_shstrndx * e_shentsize)[0]
sections = []
for i in range(e_shnum):
    off = e_shoff + i * e_shentsize
    name, typ, addr, offset, size = struct.unpack_from("<10I", data, off)[:5]
    nm = data[shstr + name: data.index(b"\0", shstr + name)].decode(errors="replace")
    sections.append((nm, typ, addr, offset, size))
    print(f"  [{i}] {nm:16s} type={typ:2d} addr=0x{addr:08x} off=0x{offset:06x} size=0x{size:x}")

needles = ["efisp", "nulls", "locked", "unlocked", "androidboot.vbmeta.device_state",
           "BOOTAA64.EFI", ".efi", "LinuxLoader", "fastboot", "Bootloader", "GBL", "BDS",
           "abl", "persist", "superfastboot", "efisp/"]
print("raw image strings:", scan_strings(data, needles))

# scan LZMA-alone streams
found = 0
blobs = []
pos = 0
while True:
    pos = data.find(b"\x5d\x00\x00", pos)
    if pos < 0:
        break
    usize = struct.unpack_from("<Q", data, pos + 5)[0] if pos + 13 <= len(data) else 0
    ok = False
    try:
        d = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE)
        out = d.decompress(data[pos:pos + 2 * 1024 * 1024], 16 * 1024 * 1024)
        if len(out) > 64:
            ok = True
            found += 1
            fn = os.path.join(outdir, f"lzma_{pos:08x}.bin")
            open(fn, "wb").write(out)
            s = scan_strings(out, needles)
            print(f"LZMA @0x{pos:x} usize_hdr={usize} decoded={len(out)} -> {os.path.basename(fn)} strings={s}")
            blobs.append((pos, out))
    except Exception as e:
        pass
    pos += 1
print("lzma streams:", found)

# Also: PE/TE images inside raw ELF (MZ / VZ signatures)
for sig, nm in ((b"MZ", "PE"), (b"VZ", "TE")):
    c = data.count(sig)
    print(f"{nm} signature count in raw: {c}")

# efisp analysis
ef = open(os.path.join(base, "efisp.img"), "rb").read()
nz = sum(1 for b in ef if b != 0)
print("efisp size", len(ef), "nonzero bytes", nz)
if nz:
    first_nz = next(i for i, b in enumerate(ef) if b != 0)
    print(f"  first nonzero @0x{first_nz:x}: {ef[first_nz:first_nz+32].hex()}")
    print("  efisp strings:", scan_strings(ef, needles))
for tag, off in ((b"MSDOS", 3), (b"FAT", 0x36), (b"FAT", 0x52), (b"EFI PART", 0x200)):
    if ef[off:off+len(tag)] == tag:
        print("  efisp looks like:", tag, "at", hex(off))
# devinfo
dv = open(os.path.join(base, "devinfo.img"), "rb").read()
print("devinfo:", dv[:32].hex(), "| nonzero count", sum(1 for b in dv if b != 0))
