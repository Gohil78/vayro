import sys, json, subprocess, time, os
from playwright.sync_api import sync_playwright
root = sys.argv[1]; mb = sys.argv[2] if len(sys.argv) > 2 else '512'
srv = subprocess.Popen([sys.executable, '-m', 'http.server', '8765', '--bind', '127.0.0.1'], cwd=root, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
time.sleep(1)
try:
    with sync_playwright() as p:
        b = p.chromium.launch(args=['--allow-loopback-in-peer-connection'])
        pg = b.new_page()
        pg.on('console', lambda m: print('console:', m.text) if 'p2p' in m.text else None)
        pg.goto(f'http://127.0.0.1:8765/app_flutter/test/js/p2p_loopback.html?mb={mb}')
        r = pg.evaluate('window.__done', )
        print(json.dumps(r))
        b.close()
finally:
    srv.kill()
