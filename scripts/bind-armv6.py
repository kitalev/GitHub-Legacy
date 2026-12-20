"""Resolve classic armv6 imports at launch, before signing the staged app.

The bundled ld64 accepts -bind_at_load but leaves lazy pointers in the image.
Both pointer types use the same indirect symbol table. Keep the stub addresses
and symbol indices intact so GHRebindClassicImage can still handle weak imports.
"""
from pathlib import Path
import plistlib
import struct
import sys
import uuid


def armv6_offset(data):
    if data[:4] == b'\xce\xfa\xed\xfe':
        return 0
    magic, count = struct.unpack_from('>II', data)
    if magic != 0xcafebabe:
        raise ValueError('Expected a universal Mach-O')
    for index in range(count):
        cpu, subtype, offset = struct.unpack_from('>III', data, 8 + 20 * index)
        if cpu == 12 and subtype == 6:
            return offset
    raise ValueError('Missing armv6 slice')


def bind(data, diagnose=False):
    base = armv6_offset(data)
    magic, cpu, subtype, kind, commands = struct.unpack_from('<5I', data, base)
    if (magic, cpu, subtype, kind) != (0xfeedface, 12, 6, 2):
        raise ValueError('Expected an armv6 executable')
    pos = base + 28
    identifier = None
    pointers = 0
    tables = []
    required = {}
    for _ in range(commands):
        cmd, size = struct.unpack_from('<II', data, pos)
        if cmd == 2:  # LC_SYMTAB
            symbols, nsyms, strings, strsize = struct.unpack_from('<4I', data, pos + 8)
        if cmd == 11:  # LC_DYSYMTAB
            indirect, nindirect = struct.unpack_from('<II', data, pos + 56)
        if cmd == 0x1b:  # LC_UUID
            identifier = pos + 8
        if cmd == 1:  # LC_SEGMENT
            if data[pos + 8:pos + 15] == b'__TEXT\0':
                base_vm, = struct.unpack_from('<I', data, pos + 24)
            count, = struct.unpack_from('<I', data, pos + 48)
            if size != 56 + 68 * count:
                raise ValueError('Invalid section table')
            for section in range(pos + 56, pos + size, 68):
                length, offset = struct.unpack_from('<II', data, section + 36)
                flags = section + 56
                if data[flags] == 7:  # S_LAZY_SYMBOL_POINTERS
                    addr, = struct.unpack_from('<I', data, section + 32)
                    first, = struct.unpack_from('<I', data, section + 60)
                    tables.append((addr, first, length // 4))
                    data[flags] = 6  # S_NON_LAZY_SYMBOL_POINTERS
                    start = base + offset
                    if length % 4 or start + length > len(data):
                        raise ValueError('Invalid pointer range')
                    data[start:start + length] = bytes(length)
                    pointers += length // 4
        pos += size
    if not pointers or identifier is None:
        raise ValueError('Expected classic lazy imports and UUID')
    if diagnose:
        # Only relax function imports in the test build. Data, classes and
        # previously optional APIs keep their original binding semantics.
        for addr, first, count in tables:
            if first + count > nindirect:
                raise ValueError('Invalid indirect table')
            for i in range(count):
                index, = struct.unpack_from('<I', data, base + indirect + 4 * (first + i))
                if index >= nsyms:
                    raise ValueError('Invalid function symbol')
                entry = base + symbols + 12 * index
                nameoff, kind, _, desc = struct.unpack_from('<IBBH', data, entry)
                if kind != 1 or nameoff >= strsize:
                    raise ValueError('Expected an undefined external function')
                if desc & 0x40:  # N_WEAK_REF, already optional
                    continue
                start = base + strings + nameoff
                name = data[start:data.index(0, start, base + strings + strsize)].decode()
                required[name] = addr + 4 * i - base_vm
                data[entry + 6] |= 0x40
    original = uuid.UUID(bytes=bytes(data[identifier:identifier + 16]))
    updated = uuid.uuid5(original, 'armv6-import-check' if diagnose else 'armv6-nonlazy')
    data[identifier:identifier + 16] = updated.bytes
    print(f'armv6 {updated} — {pointers} imports bound at launch, {len(required)} diagnostics')
    return required


if __name__ == '__main__':
    path = Path(sys.argv[1])
    image = bytearray(path.read_bytes())
    check = bind(image, '--diagnose' in sys.argv[2:])
    if check:
        path.with_name('GHImportCheck.plist').write_bytes(plistlib.dumps(check))
    path.write_bytes(image)
