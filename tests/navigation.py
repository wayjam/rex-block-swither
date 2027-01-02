"""Run with python3 tests/navigation.py and a Rex 1.1 CLI."""
import json
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import time


def exercise(root, stalled):
    address = 'unix://' + str(root / 'stall')
    stalled.bind(str(root / 'stall'))
    stalled.listen(8)
    stalled.settimeout(4)
    src = Path(__file__).resolve().parents[1] / 'src'
    config = root / 'init.lua'
    config.write_text(
        f'package.path = {json.dumps(f"{src}/?.lua;{src}/?/init.lua;")} .. package.path\n'
        f'rex.host{{label="{address}", endpoint="{address}"}}\n'
        'require("rex_block_switcher").setup()\n'
        'rex.plugin{name="com.rex-block-switcher", module="rex_block_switcher.block"}\n'
    )
    env = dict(os.environ, REX_CONFIG=str(config), XDG_CONFIG_HOME=str(root),
               XDG_STATE_HOME=str(root / 'state'), XDG_DATA_HOME=str(root / 'data'))
    socket = root / 'server.sock'
    address = 'unix://' + str(socket)

    def cli(*args):
        return subprocess.check_output(['rex', '-S', address, *args], env=env, text=True, timeout=12)

    def api(method, /, **args):
        return json.loads(cli('api', 'call', method, json.dumps(dict(session_id=sid, **args))) or '{}')

    def event(kind, **payload):
        api('block.event', block_id=panel, event=dict(type=kind, payload=payload))

    def key(name):
        event('key', key=name, **({'text': name} if len(name) == 1 else {}))

    def resize(width, height):
        api('block.method', block_id=panel, method='resize', args=dict(columns=width, rows=height))

    def expect(*visible, absent=()):
        deadline = time.monotonic() + 4
        while True:
            screen = api('block.method', block_id=panel, method='format', args={
                'format': 'text', 'area': {'from': {'tag': 'active', 'x': 0, 'y': 0}}})['content']
            if all(s in screen for s in visible) and not any(s in screen for s in absent):
                return screen
            if time.monotonic() > deadline:
                raise AssertionError((visible, absent, screen))
            time.sleep(.05)

    log = (root / 'server.log').open('w')
    server = subprocess.Popen(['rex', 'server', 'run', '--listen', address], env=env, stdout=log, stderr=log)
    try:
        for _ in range(80):
            if socket.exists() and 'com.rex-block-switcher.switcher' in cli('block', 'types', '--json'):
                break
            time.sleep(.05)
        else:
            raise RuntimeError((root / 'server.log').read_text()[-1800:])
        sid = json.loads(cli('new', 'work', '--window', 'editor', '--json', '--', 'sh', '-c',
                             'for n in 01 02 03 04 05 06 07 08 09 10 11 12; do echo LINE_$n; done; sleep 30'))['session_id']
        editor = api('session.view')['windows'][0]
        origin = editor['layers'][0]['blocks'][0]['block_id']
        api('session.set_block_label', block_id=origin, label='代码')
        logs = api('session.new_window', layout={'block': {'flavor': 'com.superlogical.terminal.shell',
                   'options': {'command': ['sh', '-c', 'echo LOG_MARKER; sleep 30']}}})
        api('session.set_block_label', block_id=logs['block_ids'][0], label='日志')
        panel = api('session.new_window', layout={'block': {'flavor': 'com.rex-block-switcher.switcher',
                    'options': {'session_id': sid, 'block_id': origin}}})['block_ids'][0]
        resize(92, 12)
        pending, _ = stalled.accept()
        with pending:
            expect('Loading hosts 1', 'LINE_01', '代码')
            key('tab')
            expect('Loading hosts 1', 'LOCAL', 'LOG_MARKER')
            key('tab')
            expect('Loading hosts 1', 'Preview', 'LINE_01')
        stalled.close()
        expect('1 offline', 'LINE_01')
        key('p')
        key('j')
        expect('LINE_02', '代码', absent=['LINE_01'])
        key('?')
        expect('Shortcuts')
        key('tab')
        key('enter')
        expect('Shortcuts')
        key('escape')
        key('k')
        expect('LINE_01', absent=['Shortcuts'])
        key('escape')
        key('/')
        event('key', key='a', text='日志')
        expect('LOG_MARKER', '日志')
        vt = api('block.method', block_id=panel, method='format', args={
            'format': 'vt', 'area': {'from': {'tag': 'active', 'x': 0, 'y': 0}}})['content']
        assert re.search(r'\x1b\[48;[^m]+m日志\x1b\[', vt), vt
        key('tab')
        key('backspace')
        expect('LOG_MARKER', '/ 日█', absent=['LINE_01'])
        key('escape')
        key('escape')
        grid = expect('LOG_MARKER', 'LINE_01', 'Block · 日志')
        print(grid)
        event('mouse', action='press', button='left', x=grid.splitlines()[0].index('Tree'), y=0)
        expect('Preview', 'Block · 日志', 'LOG_MARKER')
        resize(26, 8)
        key('?')
        print(expect('Shortcuts'))
        key('escape')
        resize(92, 18)
        key('tab')
        event('key', key='space', text=' ')
        expect('LOG_MARKER', absent=['LINE_01'])
        key('escape')
        expect('LINE_01', 'LOG_MARKER')
        key('arrow_left')
        expect('> * editor')
        event('mouse', action='press', button='left', x=5, y=5)
        expect('Block · 代码')
        event('key', key='semicolon', text=':')
        expect('Actions', 'Rename', 'New window')
        key('r')
        key('enter')
        expect('Enter a new name')
        event('key', key='a', text='源码')
        key('enter')
        expect('Block · 源码', 'LINE_01')
        assert api('session.view')['windows'][0]['layers'][0]['blocks'][0]['label'] == '源码'
        event('key', key='semicolon', text=':')
        key('n')
        key('w')
        key('enter')
        expect('Title (optional)')
        event('key', key='a', text='scratch')
        key('enter')
        expect('Window · scratch')
        assert any(w.get('label') == 'scratch' for w in api('session.view')['windows'])
        event('mouse', action='press', button='left', x=22, y=0)
        expect('Rename', 'New window')
        key('r')
        key('enter')
        event('key', key='a', text='tools')
        key('enter')
        expect('Window · tools')
        key('tab')
        key('arrow_left')
        expect('Session · work')
        event('key', key='semicolon', text=':')
        key('r')
        key('enter')
        event('key', key='a', text='project')
        key('enter')
        expect('Session · project')
        view = api('session.view')
        assert view['label'] == 'project' and any(w.get('label') == 'tools' for w in view['windows'])
        key('tab')
        key('g')
        expect('> * editor')
        event('key', key='semicolon', text=':')
        expect('Switch', 'Rename')
        key('enter')
        for _ in range(30):
            view = api('session.view')
            if view['active_window_id'] == editor['window_id'] and len(view['windows']) == 3:
                break
            time.sleep(.05)
        else:
            raise AssertionError('Enter did not close the switcher and focus the editor')
        print('PASS stalled host, preview focus, modal isolation, Unicode highlights, tabs, zoom, rename, new window and jump')
    finally:
        server.terminate()
        server.wait(timeout=5)
        log.close()


if __name__ == '__main__':
    with tempfile.TemporaryDirectory(prefix='switcher-', dir='/tmp') as directory:
        with socket.socket(socket.AF_UNIX) as stalled:
            exercise(Path(directory), stalled)
