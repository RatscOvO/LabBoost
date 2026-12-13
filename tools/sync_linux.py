"""Embed Linux Studio with LF line endings in the offline Windows UI."""
import json
from pathlib import Path

root = Path(__file__).resolve().parents[1]
web = root / 'app/web/index.html'
text = web.read_text(encoding='utf-8')
before, after = text.split('var linuxScript = ', 1)
_, after = after.split(';\n', 1)
script = (root / 'linux/lab.sh').read_text(encoding='utf-8')
data = json.dumps(script, ensure_ascii=False).replace('<', r'\u003c')
data = data.replace("://", r":\/\/")  # JSON strings can escape URL separators.
web.write_text(before + 'var linuxScript = ' + data + ';\n' + after, encoding='utf-8')
