"""Run actual Linux pipelines in a disposable workspace and compare exported scripts."""
from pathlib import Path
import os
from subprocess import run
from tempfile import TemporaryDirectory

script=Path(__file__).resolve().parents[1]/'linux/lab.sh'
with TemporaryDirectory() as d:
    home=Path(d)
    def craft(*keys):
        p=run(['bash',script,'craft'],cwd=d,env=dict(os.environ,HOME=d),text=True,
              input='\n'.join([*keys,'0','']),capture_output=True,timeout=8)
        assert p.returncode==0, p.stderr
        return p.stdout
    log=home/"日志 foo's $(touch oops).txt"
    log.write_text('aa TEST\nbb TEST\naa test\ncc other\n')
    out=craft('t','1',str(log),'test','s','o','y')
    exported=next(home.glob('LabPlan.*/commands.sh'))
    recipe=exported.with_name('recipe.lbp')
    printed=next(home.glob('LabOutput.*/result.txt')).read_text()
    assert '2 aa' in printed and '1 bb' in printed
    assert run(['bash',exported],cwd=d,text=True,capture_output=True,check=True).stdout==printed
    assert not (home/'oops').exists()
    assert '2 aa' in craft('l',str(recipe),'x','y')
    assert '最终退出码' not in craft('t','8','x','n')
    assert '文件不存在或读取失败\n最终退出码 0' in craft('t','7',d+'/missing','x','y')
    assert 'cc other\n最终退出码 0' in craft('t','7',str(log),'x','y')
    assert '3 linux' in craft('t','8','i','2','18','Linux','d','3','x','y')
    assert '最终退出码 1' in craft('a','17','data','p','18','xyz','p','31','x','y')
    assert 'hello\n最终退出码 0' in craft('a','17','hey','e','1','17','hello','x','y')
    assert 'world\n最终退出码 0' in craft('a','17','hi','n','17','world','x','y')
    recipe.write_text('LABBOOST-PLAN-1\nSTART\n99\nabc\nEND\n')
    assert '无效方案' in craft('l',str(recipe))
    assert '3 linux' in craft('t','8','l',str(recipe),'x','y')
    assert '未添加' in craft('a','17','data','p','24','-2')
print('Command Studio checks passed')
