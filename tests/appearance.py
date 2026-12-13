"""Isolated GSettings and interactive Bash tests. Run unprivileged with gsettings + pexpect."""
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import pexpect

script = Path(__file__).resolve().parents[1]/'linux/lab.sh'
assert os.geteuid() != 0
with TemporaryDirectory(prefix='appearance ') as tmp:
    env = dict(HOME=tmp, XDG_CONFIG_HOME=tmp, GSETTINGS_BACKEND='keyfile',
               XDG_CURRENT_DESKTOP='GNOME', DISPLAY=':999', TERM='xterm-256color', LANG='C.UTF-8',
               PATH='/usr/local/bin:/usr/bin:/bin')
    def run(*args, keys=''):
        return subprocess.check_output(args, env=env, input=keys, text=True)
    def apply(keys):
        return run('bash',script,'theme',keys=keys)
    def snapshot():
        return {k:run('gsettings','list-recursively','org.gnome.desktop.'+k) for k in ('interface','background')}
    run('gsettings','set','org.gnome.desktop.interface','cursor-size','31')
    original=snapshot()
    apply('c\n568\n1\nn\n')
    assert snapshot()==original
    for i in range(1,9):
        apply(f'c\n56789\n{i}\ny\n')
        new=snapshot()
        assert new['background']!=original['background']
        assert new['interface']!=original['interface']
    apply('r\n6\n')
    partial=snapshot()
    assert partial['background']==original['background']
    assert partial['interface']==new['interface']
    apply('r\nall\n')
    assert snapshot()==original
    for i in range(1,5):
        child=pexpect.spawn('bash',[str(script),'theme'],env=env,encoding='utf8',timeout=6)
        child.expect('Style >')
        if i==1:
            child.sendline('a')
        else:
            child.sendline('s')
            child.expect('颜色 1-8')
            child.sendline(str(i))
            child.expect('布局')
            child.sendline(str(i))
            child.expect('y 执行')
            child.sendline('y')
        child.expect('返回工具箱')
        child.sendline('false')
        child.expect('exit 1')
        child.sendline('exit 0')
        child.expect(pexpect.EOF)
        child.close()
        assert child.exitstatus==0
        if i==1:
            assert snapshot()!=original
            apply('r\nall\n')
        assert snapshot()==original
    assert not (Path(tmp)/'.bashrc').exists()
print('Appearance checks passed')
