"""Run from a Linux checkout with Python 3.8+ and Bash."""
import json
import os
from pathlib import Path
from subprocess import run
import tarfile
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
script = root / 'linux/lab.sh'
web = (root / 'app/web/index.html').read_text(encoding='utf-8')
embedded = web.split('var linuxScript = ', 1)[1].split(';\n', 1)[0]
assert json.loads(embedded).encode() == script.read_bytes()

with TemporaryDirectory(prefix='lab test ') as base:
    home = Path(base)

    def lab(action, answers=''):
        return run(['bash', str(script), action], input=answers, text=True,
                   env=dict(os.environ, HOME=base), capture_output=True)

    assert 'rwx     r-x     ---' in lab('permission', '750\n').stdout
    assert lab('permission', '999\n').returncode
    assert lab('service', '--all\n').returncode
    assert '0/4' in lab('practice', '\n').stdout
    assert lab('snapshot').returncode == 0
    report = next(home.glob('LabReport.*/report.txt'))
    assert 'Network' in report.read_text() and report.stat().st_mode & 0o077 == 0
    assert lab('pack', base+'\ny\n').returncode
    project = home / '中文 project'
    project.mkdir()
    (project / 'a.txt').write_text('test')
    lab('pack', str(project)+'\nn\n')
    assert not list(home.glob('LabSubmit.*'))
    assert lab('pack', str(project)+'\ny\n').returncode == 0
    with tarfile.open(next(home.glob('LabSubmit.*/*.gz'))) as archive:
        assert archive.extractfile('./a.txt').read() == b'test'
    assert lab('menu', '7\n\n0\n').returncode == 0
print('Linux Lab checks passed')
