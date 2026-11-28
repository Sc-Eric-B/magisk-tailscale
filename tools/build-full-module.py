from pathlib import Path
import hashlib
import json
import zipfile

ROOT = Path(__file__).resolve().parents[1]
MODULE = ROOT / 'full-module'
EXPECTED = {
    'bin/jq': '100d88b043eb9286eb71f1a28fd3f7f92adca98f78796af82a738c930e57f87b',
    'bin/tailscaled': '7e7fd38b44fa128dc15e9b387b0c3350ec87c6f553ce40ab373df8fa2bd6dcda',
}
archive = ROOT / 'dist/Tailscale-Integrated-v3.1.1-ts1.98.8-arm64.zip'
archive.parent.mkdir(exist_ok=True)
manifest = {}
with zipfile.ZipFile(archive, 'w', zipfile.ZIP_DEFLATED) as output:
    for path in sorted(MODULE.rglob('*')):
        if not path.is_file() or path.name == '.gitattributes':
            continue
        name = path.relative_to(MODULE).as_posix()
        assert path.suffix not in {'.state', '.log', '.sock', '.zip'}, name
        data = path.read_bytes()
        digest = hashlib.sha256(data).hexdigest()
        if name in EXPECTED:
            assert data[:5] == b'\x7fELF\x02'
            assert digest == EXPECTED[name], name
        else:
            assert b'\r' not in data, name
            assert b'tailc5859.ts.net' not in data, f'Private tailnet data: {name}'
        info = zipfile.ZipInfo(name, (2026, 10, 23, 0, 0, 0))
        info.create_system = 3
        executable = name.endswith('.sh') or name in EXPECTED or name.endswith('update-binary')
        info.external_attr = (0o100755 if executable else 0o100644) << 16
        info.compress_type = zipfile.ZIP_DEFLATED
        output.writestr(info, data)
        manifest[name] = digest
with zipfile.ZipFile(archive) as check:
    assert check.testzip() is None
    assert {'module.prop', 'customize.sh', 'service.sh', 'uninstall.sh',
            'manager.sh', 'bin/tailscaled', 'bin/jq'} <= set(check.namelist())
digest = hashlib.sha256(archive.read_bytes()).hexdigest()
archive.with_suffix('.zip.sha256').write_text(f'{digest}  {archive.name}\n')
(archive.parent / 'integrated-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(f'{archive}\nSHA256: {digest}\nFiles: {len(manifest)}')
