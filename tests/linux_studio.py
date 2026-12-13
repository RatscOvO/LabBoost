"""Integration checks with isolated shell functions instead of real system modifications."""
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

src = (Path(__file__).resolve().parents[1]/'linux/lab.sh').read_text()
prefix = src.split('case ${1:-menu} in')[0]
with TemporaryDirectory() as tmp:
    home = Path(tmp)
    def check(action, keys='', mocks='', ok=True):
        # Replace all privileged actions with a trace-only dispatcher.
        body = prefix + """
admin=(fake)
fake() { echo "TRACE $*"; }
""" + mocks + '\n' + action
        r = subprocess.run(['bash','-c',body],input=keys,env={'HOME':tmp},capture_output=True,text=True)
        if ok:
            assert r.returncode == 0, (r.stdout,r.stderr)
        return r.stdout

    check('setup_lab','f\n')
    p = home/'LinuxLab/notes/lab.md'
    p.write_text('keep')
    check('setup_lab','f\n')
    assert p.read_text() == 'keep'
    assert not (home/'.bashrc').exists()
    assert 'TRACE' not in check('mini','2\nnewuser\n\n')
    assert 'TRACE useradd -m newuser' in check('mini','2\nnewuser\ny\n')
    assert 'TRACE' not in check('mini','2\nabc;id\ny\n',ok=False)
    assert '255.255.255.192' in check('subnet','192.168.8.129/26\n')
    assert 'Network' not in check('subnet','256.2.2.2/24\n',ok=False)
    assert '32' in check('subnet','10.0.0.1/32\n')
    assert 'inode' in check('diagnose','No space left on device\n')
    assert 'TRACE' not in check('theme','1\n\n')
    f = home/'a $(echo example).sh'
    f.write_bytes(b'a\r\n')
    check('mini',f'15\n{f}\ny\n')
    assert Path(str(f)+'.lf').read_bytes()==b'a\n'
    for part in ['BaseOS','AppStream']:
        meta=home/part/'repodata'
        meta.mkdir(parents=True)
        (meta/'repomd.xml').touch()
    offline = """
dnf() { :; }
rpm() { return 1; }
fake() { echo "TRACE $*"; return 5; }
"""
    out = check('install_lab',f'1\n{home}\ny\n',offline,False)
    assert 'TRACE dnf --disablerepo=*' in out and 'AppStream' in out and 'BaseOS' in out and '退出码 5' in out
    assert 'TRACE' not in check('install_lab','1\n/missing\ny\n',offline,False)
    assert 'TRACE' not in check('install_lab','3\n','distro=rhel; major=9\n'+offline,False)
    nm = """
nmcli() {
    case "$*" in
        *DEVICE,TYPE*) echo ens33:ethernet;;
        *UUID,DEVICE*active*) echo '11111111-1111-1111-1111-111111111111:ens33';;
        *UUID,NAME*) echo "22222222-2222-2222-2222-222222222222:$name";;
    esac
}
"""
    keys='ens33\n192.168.1.10/24\n192.168.1.1\n'
    assert 'TRACE' not in check('net_change 2',keys+'\n',nm)
    assert 'TRACE' not in check('net_change 2','ens33\nbad\n',nm,False)
    out=check('net_change 2',keys+'y\n\n',nm)
    assert 'TRACE nmcli connection clone --temporary' in out and 'TRACE nmcli connection delete uuid 2222' in out
    out=check('net_change 3','ens33\ny\nt\n',nm)
    assert 'ipv4.method auto' in out and 'delete uuid' not in out
    out=check('net_change 4','ens33\n10.0.0.8\ny\np\n',nm)
    assert 'connection.autoconnect-priority 999' in out
    out=check('net_change 5','ens33\n10.0.0.0/8\n192.168.1.1\ny\nt\n',nm)
    assert '+ipv4.routes' in out
    # No subsequent input (EOF) follows the same rollback path as a timed-out read.
    assert 'delete uuid 2222' in check('net_change 2',keys+'y\n',nm)
    assert 'TRACE' not in check('net_change 2',keys+'y\n',nm+'\nSSH_TTY=/dev/pts/0',False)
    mock_curl = """
distro=rocky
major=9
curl() {
    while [[ $1 != -o ]]; do shift; done
    echo '<repomd/>' > "$2"
    case ${!#} in *tuna*) echo 0.7;; *aliyun*) echo 0.1;; *) return 1;; esac
}
"""
    assert 'https://mirrors.aliyun.com/rocky/9/' in check('sources','3\n',mock_curl)
print('Linux Studio integration checks passed')
