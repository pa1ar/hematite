"""Match the Electron baseline's file mix on local disk."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

results = []
for k in range(5):
    with tempfile.TemporaryDirectory() as tmp:
        vault = Path(tmp) / 'Fieldwork'
        shutil.copytree('Fieldwork', vault)
        archive = vault / 'Archive'
        archive.mkdir()
        for i in range(986):
            (archive / f'Log {i}.md').write_text(
                f'# Log {i}\n\n[[Log {i+1}]]\n\n' + 'The water was still at first light. ' * 24)
        env = dict(os.environ, HEMATITE_VAULT=str(vault), HEMATITE_HOME=str(Path(tmp) / 'Profile'))
        env.pop('HEMATITE_SHOT', None)
        exe = 'dist/Hematite.app/Contents/MacOS/Hematite'
        start = time.monotonic()
        p = subprocess.Popen([exe, '--desktop'],
                             env=env, stdout=subprocess.PIPE)
        try:
            assert p.stdout.readline() == b'ready\n'
            ready = round(1000 * (time.monotonic()-start))
            time.sleep(1.2)
            rss = int(subprocess.check_output(['ps','-p',str(p.pid),'-o','rss=']))
            def query(*args):
                out = subprocess.check_output([exe, *args], env=env, timeout=15)
                response = json.loads(out)
                assert response['ok'], response
                return response['data']

            assert query('status')['notes'] == 1000
            started = time.monotonic()
            assert 'Archive/Log 500.md' in query('quick', 'Log 500')
            quick = round(1000 * (time.monotonic() - started))
            results.append(dict(ready_ms=ready, rss_mib=round(rss/1024, 1), cli_quick_ms=quick))
            query('quit')
            p.wait(timeout=5)
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=5)
print(results)
Path('docs/workspace-benchmark.json').write_text(json.dumps(results, indent=2)+'\n')
