"""Collect notices directly from the versions in the lockfile, without absolute build paths."""
import json, pathlib, subprocess, sys
here=pathlib.Path(__file__).resolve().parent
metadata=json.loads(subprocess.check_output(['cargo','metadata','--format-version','1','--locked','--offline','--filter-platform',sys.argv[1]],cwd=here))
files={}
for dep in metadata['packages']:
    if not dep['source']: continue
    folder=pathlib.Path(dep['manifest_path']).parent
    title=f"{dep['name']} {dep['version']}  ({dep['license'] or 'see crate'})"
    print(title)
    print(f"https://crates.io/crates/{dep['name']}/{dep['version']}")
    for name in sorted(folder.iterdir()):
        if name.is_file() and name.name.lower().startswith(('license','copying','notice','licence','copyright')):
            text=name.read_text(encoding='utf-8',errors='replace').strip()
            files.setdefault(text,[]).append(title)
for text,deps in files.items():
    print('\n'+'-'*60+'\n'+'\n'.join(deps)+'\n\n'+text)
