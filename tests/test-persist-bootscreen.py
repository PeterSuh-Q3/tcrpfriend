#!/usr/bin/env python3
import json
import subprocess
import tempfile
from pathlib import Path

script = Path(__file__).resolve().parents[1] / 'buildroot/board/tcrpfriend/rootfs-overlay/root/tools/persist-bootscreen.py'
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    config = root / 'config.json'
    source = root / 'screen.log'
    config.write_text(json.dumps({'wifi': {'ssid': 'MyAP', 'psk': 'a' * 64, 'password': 'Pa55word!'}, 'general': {'serial': 'SERIAL123'}}))
    source.write_text('\x1b[31mSerial : SERIAL123 Mac: 00:11:22:33:44:55\x1b[0m\npsk=' + 'a' * 64 + '\npassword=Pa55word!\n' + 'x' * 300000)
    subprocess.run(['python3', str(script), str(source), str(config), str(root)], check=True)
    latest = root / 'friend-bootscreen.log'
    assert latest.stat().st_size <= 256 * 1024
    source.write_text('Serial : SERIAL123\n00:11:22:33:44:55 aabbccddeeff\npsk=' + 'a' * 64 + '\npassword=Pa55word!\n')
    subprocess.run(['python3', str(script), str(source), str(config), str(root)], check=True)
    output = latest.read_text()
    for secret in ['SERIAL123', '00:11:22:33:44:55', 'aabbccddeeff', 'a' * 64, 'Pa55word!']:
        assert secret not in output, secret
    assert '[REDACTED]' in output and (root / 'friend-bootscreen.previous.log').exists()
    before = latest.read_bytes()
    config.write_text('invalid json')
    result = subprocess.run(['python3', str(script), str(source), str(config), str(root)], check=False)
    assert result.returncode != 0 and latest.read_bytes() == before
print('FRIEND persistent screen log redaction tests passed')
