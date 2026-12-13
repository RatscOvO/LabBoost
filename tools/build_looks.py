"""Render the offline look picker from the Bash palettes, with no desktop changes."""
import base64
import json
import subprocess
from pathlib import Path

body = Path('linux/lab.sh').read_text().split('case ${1:-menu} in')[0]
looks = []
for index in range(1, 9):
    command = body + f'\nlook_palette {index}; echo "$name $c1 $c2 $lake $style"; look_wall'
    head, wall = subprocess.check_output(['bash','-c',command]).split(b'\n',1)
    name, a, b, lake, style = head.decode().split()
    def rgb(n):
        n = int(n) - 16
        values = [0,95,135,175,215,255]
        return '#' + ''.join('%02x' % values[i] for i in [n//36,n//6%6,n%6])
    looks.append([name,rgb(a),rgb(b),'#'+lake,style,base64.b64encode(wall).decode()])
page = Path('linux/looks.html').read_text(encoding='utf8')
Path('dist').mkdir(exist_ok=True)
Path('dist/Looks.html').write_text(page.replace('/*PALETTES*/[]',json.dumps(looks)),encoding='utf8')
