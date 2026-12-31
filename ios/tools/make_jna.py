#!/usr/bin/env python3
"""Готовит нативную часть JNA для iOS: python3 ios/tools/make_jna.py jna-5.13.0.jar jna-5.15.0.jar

iOS 26+ не загружает неподписанные библиотеки из папки приложения, а JNA распаковывает туда свою.
Поэтому библиотека из официального jar (darwin-aarch64) лежит внутри IPA и подписывается вместе с ним.
Меняются только заголовки: платформа macOS -> iOS, путь к Foundation, старая подпись убирается.
"""
import os
import re
import struct
import sys
import zipfile

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'resources', 'frameworks')


def convert(b):
    b = bytearray(b)
    n, size = struct.unpack_from('<II', b, 16)
    o, seg, sig = 32, None, None
    for _ in range(n):
        cmd, length = struct.unpack_from('<II', b, o)
        if cmd == 0x32:  # LC_BUILD_VERSION
            struct.pack_into('<III', b, o + 8, 2, 14 << 16, 16 << 16)
        elif cmd == 0xc:  # LC_LOAD_DYLIB
            name = bytes(b[o + 24:o + length]).split(b'\0')[0]
            new = name.replace(b'.framework/Versions/C/', b'.framework/')
            b[o + 24:o + length] = new.ljust(length - 24, b'\0')
        elif cmd == 0x19 and b[o + 8:o + 18] == b'__LINKEDIT':
            seg = o
        elif cmd == 0x1d:  # LC_CODE_SIGNATURE
            sig = o, *struct.unpack_from('<II', b, o + 8)
        o += length
    at, start, length = sig
    assert at + 16 == o and start + length == len(b), 'подпись не последняя'
    b[at:at + 16] = bytes(16)
    struct.pack_into('<II', b, 16, n - 1, size - 16)
    fileoff, = struct.unpack_from('<Q', b, seg + 40)
    struct.pack_into('<Q', b, seg + 48, start - fileoff)
    return bytes(b[:start])


os.makedirs(OUT, exist_ok=True)
for jar in sys.argv[1:]:
    lib = zipfile.ZipFile(jar).read('com/sun/jna/darwin-aarch64/libjnidispatch.jnilib')
    version = re.search(rb'(?<![\d.])(\d)\.\d\.\d\0', lib).group(1).decode()
    path = os.path.join(OUT, f'libjnidispatch-{version}.dylib')
    with open(path, 'wb') as f:
        f.write(convert(lib))
    print(path, os.path.getsize(path))
