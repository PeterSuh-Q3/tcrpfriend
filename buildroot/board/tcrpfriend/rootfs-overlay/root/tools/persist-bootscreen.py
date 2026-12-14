#!/usr/bin/env python3
"""Save a bounded, redacted snapshot of FRIEND's existing screen log."""
import json
import os
import re
import sys
import tempfile
from pathlib import Path

LIMIT = 256 * 1024
SENSITIVE = re.compile(r'(?:password|passphrase|psk|secret|token|credential|serial|^sn$)', re.I)
ANSI = re.compile(r'\x1b\[[0-?]*[ -/]*[@-~]')
MAC = re.compile(r'(?<![0-9A-Fa-f])(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f])|(?<![0-9A-Fa-f])[0-9A-Fa-f]{12}(?![0-9A-Fa-f])')
KEY_VALUE = re.compile(r'''(?i)(\b(?:password|passwd|passphrase|psk|secret|token|credential|serial(?:\s+number)?|sn|mac\d*)\b\s*[=:]\s*)(?:"[^"]*"|'[^']*'|[^\s,;]+)''')


def secrets(value):
    if isinstance(value, dict):
        for key, item in value.items():
            if SENSITIVE.search(key) and isinstance(item, str) and item:
                yield item
            else:
                yield from secrets(item)
    elif isinstance(value, list):
        for item in value:
            yield from secrets(item)


def main():
    source, config, directory = map(Path, sys.argv[1:4])
    # Fail closed if configuration cannot be read; never save an unredacted log.
    private_values = sorted(set(secrets(json.loads(config.read_text()))), key=len, reverse=True)
    with source.open('rb') as stream:
        stream.seek(0, os.SEEK_END)
        size = stream.tell()
        stream.seek(max(0, size - LIMIT))
        data = stream.read(LIMIT).decode('utf-8', errors='replace')
    data = ANSI.sub('', data)
    for value in private_values:
        data = data.replace(value, '[REDACTED]')
    data = KEY_VALUE.sub(r'\1[REDACTED]', data)
    data = MAC.sub('[REDACTED-MAC]', data)
    data = ''.join(ch for ch in data if ch in '\n\r\t' or ord(ch) >= 32)
    encoded = data.encode('utf-8')
    if len(encoded) > LIMIT:
        encoded = encoded[-LIMIT:]
    directory.mkdir(exist_ok=True)
    fd, temp = tempfile.mkstemp(prefix='.friend-bootscreen-', dir=directory)
    try:
        with os.fdopen(fd, 'wb') as output:
            os.fchmod(output.fileno(), 0o600)
            output.write(encoded)
            output.flush()
            os.fsync(output.fileno())
        latest = directory / 'friend-bootscreen.log'
        previous = directory / 'friend-bootscreen.previous.log'
        if latest.exists():
            os.replace(latest, previous)
        os.replace(temp, latest)
    finally:
        if os.path.exists(temp):
            os.unlink(temp)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, IndexError, TypeError):
        # Diagnostics must never block boot or write an unredacted fallback.
        sys.exit(1)
