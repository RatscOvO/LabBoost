"""Build a read-only data disc using pycdlib. Run from the repository root."""
from pathlib import Path
from io import BytesIO
import pycdlib

target = Path('dist/LabBoost.iso')
target.parent.mkdir(exist_ok=True)
iso = pycdlib.PyCdlib()
iso.new(vol_ident='LABBOOST', rock_ridge='1.09', joliet=3)
for file in ['lab.sh', 'guide.txt']:
    iso.add_file('linux/' + file, iso_path='/' + file.upper() + ';1',
                 rr_name=file, joliet_path='/' + file)
iso.write(str(target))
iso.close()
iso.open(str(target))
for file in ['lab.sh', 'guide.txt']:
    check = BytesIO()
    iso.get_file_from_iso_fp(check, rr_path='/' + file)
    assert check.getvalue() == (Path('linux') / file).read_bytes()
iso.close()
