#!/usr/bin/env python3
"""ChatGPT Mac exporter v8.4: one file, Python stdlib, no pip dependencies.

Public wrapper API: export_recent(rounds, folder=None, target_id=None,
                                 allow_restart=False, app_path=None)
Returns {status, path, rounds, messages}. May raise AppRestartRequired,
WindowChoiceRequired (choices property), or CdpError. No input() in this API.

This automates the existing CDP startup; it DOES NOT eliminate debug mode.
Only ordinary Chat's currently rendered turns are supported. No history loading.
Native startup/restart is not tested here on macOS. v8.3 extraction was reported
working by the user. CLI: python3 chatgpt_export_core.py [1|3|5|p] [--json].
Without a positional action, an interactive session permits repeated exports.

Developer notes:
1. Single-file core covering launch management, WebSocket CDP, DOM extraction,
   validation, and Markdown export. Requires Python 3.8+ standard library only.
2. Wrap in a native macOS window app offering All / 2 / 3 / Custom turn tiles,
   destination folder picker, and status feedback.
3. export_recent(3, folder=..., target_id=..., allow_restart=False) returns the
   saved UTF-8 Markdown path.
4. AppRestartRequired means ChatGPT is running without --remote-debugging-port;
   ask the user to save any draft, then retry with allow_restart=True (never force-kill).
5. WindowChoiceRequired.choices lists open chat windows so the user can pick one.
6. CLI mode: python3 chatgpt_export_core.py 3 --json.
7. Debug port binds strictly to 127.0.0.1:9230; closes when ChatGPT exits.
8. Default export directory: ~/Documents/ChatGPT-Exports.
9. Scrolls automatically to the latest turn and waits for stability; does not
   auto-load older history.
"""
from __future__ import annotations
import base64
import hashlib
import json
import secrets
import socket
import struct
import time
import urllib.parse
import urllib.request

MAX_BYTES = 24 * 1024 * 1024

class CdpError(Exception):
    pass


def list_targets(port):
    url = f'http://127.0.0.1:{port}/json/list'
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(url, timeout=2.5) as resp:
            return json.load(resp)
    except Exception as e:
        raise CdpError(f'Local debug port 127.0.0.1:{port} not detected: {e}')


class WebSocket:
    """Tiny RFC6455 client (text, ping, continuation); no pip install."""
    def __init__(self, url):
        u = urllib.parse.urlsplit(url)
        if u.scheme != 'ws' or u.hostname not in ('127.0.0.1', 'localhost', '::1'):
            raise CdpError('For security, only local WebSocket debug endpoints are allowed.')
        port = u.port or 80
        self.sock = socket.create_connection((u.hostname, port), timeout=5)
        self.sock.settimeout(9)
        key = base64.b64encode(secrets.token_bytes(16)).decode()
        path = (u.path or '/') + (('?' + u.query) if u.query else '')
        req = f'GET {path} HTTP/1.1\r\nHost: {u.hostname}:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n'
        self.sock.sendall(req.encode('ascii'))
        data = b''
        while b'\r\n\r\n' not in data:
            chunk = self.sock.recv(4096)
            if not chunk: raise CdpError('Debug port handshake interrupted.')
            data += chunk
            if len(data) > 8192: raise CdpError('Debug port handshake response too large.')
        header, self.leftover = data.split(b'\r\n\r\n', 1)
        if b' 101 ' not in header.split(b'\r\n', 1)[0]:
            raise CdpError('Debug port rejected WebSocket connection.')
        expected = base64.b64encode(hashlib.sha1((key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
        if (b'sec-websocket-accept: ' + expected.encode().lower()) not in header.lower():
            raise CdpError('WebSocket handshake verification failed.')

    def recv_bytes(self, count):
        out = bytearray()
        while len(out) < count:
            if self.leftover:
                take = min(count-len(out), len(self.leftover))
                out += self.leftover[:take]
                self.leftover = self.leftover[take:]
            else:
                chunk = self.sock.recv(min(65536, count-len(out)))
                if not chunk: raise CdpError('WebSocket connection interrupted.')
                out += chunk
        return bytes(out)

    def send_frame(self, op, payload=b''):
        header = bytearray([0x80 | op])
        n = len(payload)
        if n < 126: header.append(0x80 | n)
        elif n < 65536: header += bytes([0x80 | 126]) + struct.pack('!H', n)
        else: header += bytes([0x80 | 127]) + struct.pack('!Q', n)
        mask = secrets.token_bytes(4)
        header += mask
        self.sock.sendall(header + bytes(b ^ mask[i % 4] for i,b in enumerate(payload)))

    def read_message(self):
        payload = bytearray()
        while True:
            b1,b2 = self.recv_bytes(2)
            fin,op = bool(b1 & 0x80), b1 & 0x0F
            size = b2 & 0x7F
            if size == 126: size = struct.unpack('!H', self.recv_bytes(2))[0]
            elif size == 127: size = struct.unpack('!Q', self.recv_bytes(8))[0]
            if size > MAX_BYTES or len(payload) + size > MAX_BYTES:
                raise CdpError('Response exceeded 24 MB; aborted to avoid excessive memory usage.')
            mask = self.recv_bytes(4) if (b2 & 0x80) else b''
            chunk = self.recv_bytes(size)
            if mask: chunk = bytes(b ^ mask[i%4] for i,b in enumerate(chunk))
            if op == 8: raise CdpError('Debug port closed the connection.')
            if op == 9:
                self.send_frame(10, chunk)
                continue
            if op == 10: continue
            if op not in (0,1): raise CdpError(f'Unsupported WebSocket frame opcode: {op}')
            payload += chunk
            if fin: return payload.decode('utf-8')

    def evaluate(self, expression):
        payload = json.dumps({'id':1,'method':'Runtime.evaluate','params':{'expression':expression,'returnByValue':True,'awaitPromise':False}}, ensure_ascii=False)
        self.send_frame(1, payload.encode('utf-8'))
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            try: msg = json.loads(self.read_message())
            except socket.timeout: break
            if msg.get('id') != 1: continue
            if 'error' in msg: raise CdpError(f"CDP error: {msg['error'].get('message','unknown')}")
            result = msg.get('result',{})
            if 'exceptionDetails' in result: raise CdpError('Renderer rejected page read: JavaScript exception')
            obj = result.get('result',{})
            if obj.get('type') != 'object' or 'value' not in obj:
                raise CdpError('Renderer did not return expected object data')
            return obj['value']
        raise CdpError('Timed out reading renderer process')

    def close(self):
        try: self.send_frame(8)
        except Exception: pass
        try: self.sock.close()
        except Exception: pass


import argparse
import json
import pathlib
import sys
import time
from datetime import datetime

PORT = 9230
ALL_ROUNDS = 100000  # Upper bound for "all" loaded turns
JS = r'''(() => {
  'use strict';
  const mode = __MODE__;
  const exportContent = __EXPORT__;
  // Validate and export only the latest `want` turns; ignore older incomplete turns.
  const want = __ROUNDS__;
  const roots = [document];
  for (let i=0; i<roots.length && i<24; i++) {
    for (const el of roots[i].querySelectorAll('*')) {
      if (el.shadowRoot && !roots.includes(el.shadowRoot)) roots.push(el.shadowRoot);
    }
  }
  const nodeText = e => (e?.innerText || '').trim();
  const len = e => nodeText(e).length;
  const contains = (a,b) => !!a && !!b && a.contains(b);
  const following = (a,b) => !!(a.compareDocumentPosition(b) & Node.DOCUMENT_POSITION_FOLLOWING);
  const position = e => { const r=e.getBoundingClientRect(); return {top:Math.round(r.top),bottom:Math.round(r.bottom)}; };
  function visible(e) {
    for (let n=e; n; n=n.parentElement || n.getRootNode()?.host) {
      const s=getComputedStyle(n);
      if (s.display==='none' || s.visibility==='hidden' || s.visibility==='collapse') return false;
    }
    const r=e.getBoundingClientRect();
    return r.width>0 && r.height>0;
  }
  const threads = [...new Set(roots.flatMap(r=>[...r.querySelectorAll('.thread-scroll-container')]))]
    .filter(e=>visible(e) && e.querySelector('.bg-user-message,.text-user-message'));
  const context = {focused:document.hasFocus(),visible:document.visibilityState==='visible',
    url:location.href,title:document.title,threadCount:threads.length};
  if (threads.length!==1) return {found:false,status:threads.length?'ambiguous-chat-containers':'no-chat-scroll-container',context};
  const thread=threads[0];
  const reversed = getComputedStyle(thread).flexDirection==='column-reverse' ||
    (thread.firstElementChild && getComputedStyle(thread.firstElementChild).flexDirection==='column-reverse');
  const maxScroll=Math.max(0,thread.scrollHeight-thread.clientHeight);
  if (mode==='scroll') {
    const before=thread.scrollTop;
    // Instant scroll overrides smooth-scrolling styles; no clicks or composer edits.
    thread.scrollTo({top:reversed?0:maxScroll,behavior:'instant'});
    return {found:true,status:'scrolled',context,before:Math.round(before),after:Math.round(thread.scrollTop),reversed:!!reversed};
  }
  let bubbles=[...thread.querySelectorAll('.bg-user-message')];
  if (!bubbles.length) bubbles=[...thread.querySelectorAll('.text-user-message')];
  bubbles=bubbles.filter(x=>!bubbles.some(y=>x!==y && contains(y,x)));
  // Prefer [data-turn-key] (2026-11 layout) and fall back to .group on older builds.
  const rootsByBubble=bubbles.map(b=>({bubble:b,outer:b.closest('[data-turn-key]')||b.closest('.group')}));
  const outers=[...new Set(rootsByBubble.map(x=>x.outer).filter(Boolean))];
  outers.sort((a,b)=>a===b?0:following(a,b)?-1:1);
  const turns=[],nodes=[];
  for (let i=0; i<outers.length; i++) {
    const outer=outers[i];
    const pairBubbles=rootsByBubble.filter(p=>p.outer===outer).map(p=>p.bubble);
    const bubble=pairBubbles[0];
    const descendants=[...outer.querySelectorAll('.group')];
    const candidates=descendants.filter(g=>!pairBubbles.some(b=>contains(g,b)||contains(b,g)) &&
      len(g)>0 && !!bubble && following(bubble,g));
    const tops=candidates.filter(g=>!candidates.some(h=>h!==g && contains(h,g)));
    const leaves=candidates.filter(g=>!candidates.some(h=>h!==g && contains(g,h)));
    const inner=tops.length===1?tops[0]:null;
    const controls=outer.querySelectorAll('.turn-action-controls').length;
    const ownChars=len(outer),userChars=len(bubble),assistantChars=len(inner);
    const extra=ownChars-userChars-assistantChars;
    const uniqueBubble=pairBubbles.length===1 && !!bubble;
    const uniqueReply=tops.length===1 && !!inner;
    const noOverlap=uniqueReply && uniqueBubble && !contains(inner,bubble) && !contains(bubble,inner);
    const check={uniqueBubble,uniqueReply,noOverlap,ordered:noOverlap && following(bubble,inner),
      toolbarsOK:controls===2,coverageOK:extra>=0 && extra<=Math.max(120,Math.round(ownChars*0.12)),
      payloadOK:userChars>0 && assistantChars>0};
    // Handle aborted turns (user bubble with no reply blocks).
    const stopped=uniqueBubble && userChars>0 && tops.length===0 && check.coverageOK && controls<=2;
    turns.push({index:i+1,outerChars:ownChars,userChars,assistantChars,controls,
      nestedGroups:descendants.length,assistantCandidateRoots:tops.length,
      assistantCandidateLeaves:leaves.length,extraChars:extra,check,stopped});
    nodes.push({outer,bubble,inner});
  }
  const noOverlaps=outers.every((g,i)=>outers.every((h,j)=>i===j || (!contains(g,h)&&!contains(h,g))));
  const nearEnd=reversed?Math.abs(thread.scrollTop)<=8:Math.abs(thread.scrollTop-maxScroll)<=8;
  const last=nodes[nodes.length-1],rThread=position(thread),rLast=last?position(last.inner||last.outer):null;
  const lastVisible=!!rLast && rLast.top<=rThread.bottom+10 && rLast.bottom>=rThread.top-10;
  // The stop control can be beside the composer, outside the thread.
  const incomplete=roots.some(r=>[...r.querySelectorAll('[data-testid="stop-button"],[data-testid="stop-streaming-button"],[aria-label*="Stop generating"]')].some(visible));
  const tail=turns.slice(-want);
  const paired=tail.length>0 && tail.every(x=>x.stopped || Object.values(x.check).every(Boolean));
  const strict=paired && bubbles.length===outers.length && noOverlaps && nearEnd && lastVisible && !incomplete;
  const out={found:true,status:strict?'candidate':'diagnostic-only',context,
    summary:{threadChars:len(thread),threadElements:thread.querySelectorAll('*').length,
      userBubbles:bubbles.length,outerGroups:outers.length,totalGroups:thread.querySelectorAll('.group').length,
      totalToolbars:thread.querySelectorAll('.turn-action-controls').length,reversed:!!reversed,nearEnd,lastVisible,incomplete,
      scrollTop:Math.round(thread.scrollTop),maxScroll:Math.round(maxScroll)},turns,
    checks:{oneUserPerTurn:bubbles.length===outers.length,noOverlaps,nearEnd,lastVisible,incomplete,paired,strict}};
  if (!exportContent || !strict) return out;

  // Keep [contenteditable] so ChatGPT Canvas / ProseMirror blocks are preserved.
  // Text-first conversion. Exclude identified UI containers by structure,
  // never delete ordinary conversation text.
  const skipSelector='.turn-action-controls,[aria-hidden="true"],[hidden],button,[role="button"],nav,textarea,input,select,svg,script,style,video,audio,canvas,iframe,img,'+
    '[data-testid="file-card"],[data-testid="attachment-card"],[data-testid="file-attachment"],'+
    '[data-testid="download-button"],[data-testid="code-block-header"],.code-block-header,.code-toolbar,.file-card,.attachment-card,.cm-gutters,'+
    // Skip attachment card lines and source citation pills
    '[class~="group/resource-row"],[data-testid="chatgpt-citation"],'+
    // Skip screen-reader speaker heading ("ChatGPT said:")
    '.sr-only';
  const blockTags=new Set(['p','div','section','article','header','footer','blockquote','ul','ol','li','h1','h2','h3','h4','h5','h6']);
  const codeSelector='pre,[data-testid="code-block"],.code-block,.cm-content';
  function codeText(e) {
    // CodeMirror renders one div per line; textContent alone joins them.
    const cm=e.matches('.cm-content')?e:e.querySelector('.cm-content');
    if (cm) return [...cm.querySelectorAll('.cm-line')].map(l=>l.textContent||'').join('\n');
    const code=e.matches('code')?e:e.querySelector('pre code,code');
    const source=code || e.querySelector('pre') || e;
    const lineNodes=[...source.children];
    if (lineNodes.length && lineNodes.every(n=>n.matches('.line,.code-line,[data-line-number]'))) {
      return lineNodes.map(n=>n.textContent||'').join('\n');
    }
    const clone=source.cloneNode(true);
    for (const ui of clone.querySelectorAll(skipSelector)) ui.remove();
    // Keep explicit BR line breaks inside code; preserve whitespace exactly.
    function raw(n) {
      if (n.nodeType===3) return n.nodeValue||'';
      if (n.nodeType!==1) return '';
      if (n.localName==='br') return '\n';
      const content=[...n.childNodes].map(raw).join('');
      return n!==clone && n.localName==='div'?content+'\n':content;
    }
    return raw(clone);
  }
  let conversionFailure=false;
  function convert(root) {
    const snippets=[];
    function render(node,depth=0) {
      if (depth>180) {conversionFailure=true;return '';}
      if (node.nodeType===3) return node.nodeValue||'';
      if (node.nodeType!==1) return '';
      const e=node,tag=e.localName;
      // Inline file reference buttons -> inline code
      if (e.matches('[data-file-reference][data-markdown-copy-text]')) {
        const ref=e.getAttribute('data-markdown-copy-text').trim();
        return ref?'`'+ref.replace(/`/g,"'")+'`':'';
      }
      if (e.matches(skipSelector)) return '';
      const style=getComputedStyle(e);
      if (style.display==='none' || style.visibility==='hidden') return '';
      // Desktop code blocks live inside _CodeBlock_ with a language header bar
      const block=e.matches('[class*="_CodeBlock_"]') && e.querySelector('pre');
      if (block || e.matches(codeSelector) || (tag==='code' && (style.whiteSpace==='pre' || style.whiteSpace==='pre-wrap'))) {
        let lang='';
        if (block) {
          const label=[...e.querySelectorAll('.truncate')].find(x=>!x.closest('pre'));
          lang=(label?.textContent||'').trim().toLowerCase();
          if (!/^[a-z0-9_+#.-]{1,24}$/.test(lang)) lang='';
        }
        const text=codeText(block||e).replace(/\r\n?/g,'\n');
        const ticks='`'.repeat(Math.max(3,...[...text.matchAll(/`+/g)].map(m=>m[0].length+1)));
        const token='\uE000CODE'+snippets.length+'\uE001';
        snippets.push({token,text:ticks+lang+'\n'+text+(text.endsWith('\n')?'':'\n')+ticks});
        return '\n\n'+token+'\n\n';
      }
      const children=()=>[...e.childNodes].map(n=>render(n,depth+1)).join('');
      if (tag==='br') return '\n';
      if (tag==='hr') return '\n\n';
      if (tag==='a') return children();
      if (tag==='table') {
        // Standard Markdown table with header separator and escaped pipes
        const rows=[...e.querySelectorAll('tr')].map(tr=>[...tr.children]
          .filter(td=>td.matches('th,td')).map(td=>render(td,depth+1).trim().replace(/\n+/g,' / ').replace(/\|/g,'\\|')));
        if (!rows.length) return '';
        const width=Math.max(...rows.map(r=>r.length));
        const line=r=>'| '+[...r,...Array(width-r.length).fill('')].join(' | ')+' |';
        return '\n\n'+[line(rows[0]),'|'+' --- |'.repeat(width),...rows.slice(1).map(line)].join('\n')+'\n\n';
      }
      if (tag==='li') {
        const parent=e.parentElement;
        const label=parent?.localName==='ol'?String((Number(parent.getAttribute('start'))||1)+[...parent.children].indexOf(e))+'. ':'- ';
        // Keep list items compact without blank lines between items
        return '\n'+label+children().trim().replace(/\n{2,}/g,'\n');
      }
      const text=children();
      // User plain-text bubbles already carry their original newlines.
      if (e===root && (e.matches('.bg-user-message,.text-user-message'))) return text;
      return blockTags.has(tag)?'\n\n'+text+'\n\n':text;
    }
    let text=render(root).replace(/\r\n?/g,'\n').replace(/[ \t]+\n/g,'\n').replace(/\n{3,}/g,'\n\n').trim();
    for (const snippet of snippets) text=text.replace(snippet.token,()=>snippet.text);
    return text;
  }
  out.entries=nodes.slice(-want).map(({bubble,inner})=>inner?{user:convert(bubble),assistant:convert(inner)}:
    {user:convert(bubble),assistant:'',stopped:true});
  if (conversionFailure || out.entries.some(e=>!e.user || (!e.assistant && !e.stopped) || e.user.length>500000 || e.assistant.length>500000)) {
    delete out.entries;out.status='diagnostic-only';out.failure='empty-large-or-too-deep-content';return out;
  }
  out.status='export-ready';
  return out;
})()
'''


def examine(target, mode='inspect', do_export=False, rounds=30):
    ws = WebSocket(target['webSocketDebuggerUrl'])
    try:
        expression = JS.replace('__MODE__', json.dumps(mode)).replace('__EXPORT__', 'true' if do_export else 'false').replace('__ROUNDS__', str(int(rounds)))
        return ws.evaluate(expression)
    finally:
        ws.close()


def identity(res):
    context = res.get('context', {})
    return context.get('url'), context.get('title'), context.get('threadCount')


def ready_snapshot(target, initial, reader=examine, pause=time.sleep, attempts=12, rounds=30):
    # rounds=None means export all loaded turns on the page.
    want = ALL_ROUNDS if rounds is None else rounds
    """Scroll only this target, then require three identical complete snapshots."""
    start_identity = identity(initial)
    previous = None
    stable = 0
    latest = initial
    for _ in range(attempts):
        moved = reader(target, 'scroll', False)
        if not moved.get('found') or identity(moved) != start_identity:
            raise CdpError('Conversation switched or page structure changed during export; please retry.')
        pause(0.7)
        latest = reader(target, 'inspect', True, want)
        if identity(latest) != start_identity:
            raise CdpError('Conversation switched during export; no file saved.')
        if latest.get('summary', {}).get('incomplete'):
            raise CdpError('Reply is still generating; wait until it finishes.')
        if latest.get('status') != 'export-ready':
            stable = 0
            previous = None
            continue
        # Compare all extracted turns, not just a hash of the final reply.
        current = latest.get('entries', [])
        stable = stable + 1 if current == previous else 1
        previous = current
        if stable >= 3:
            return latest
    diagnostic(latest)
    # Report specific reason when validation fails.
    turns = latest.get('turns', [])
    if rounds is not None and 0 < len(turns) < rounds:
        raise CdpError(f'Only {len(turns)} turns loaded on the page (requested {rounds}); export fewer turns or scroll up in ChatGPT.')
    for back, row in enumerate(reversed(turns[-want:]), 1):
        if not row.get('stopped') and not all(row.get('check', {}).values()):
            raise CdpError(f'Turn -{back} could not be parsed cleanly; no file saved to avoid misalignment.')
    raise CdpError('Page did not stabilize after scrolling or failed structure check; no file saved.')


def diagnostic(res):
    s = res.get('summary', {})
    print('\n==== Page Structure (no message text) ====')
    print(f"userBubbles={s.get('userBubbles')}; outerGroups={s.get('outerGroups')}; toolbars={s.get('totalToolbars')}")
    print(f"reversed={s.get('reversed')}; nearEnd={s.get('nearEnd')}; lastVisible={s.get('lastVisible')}; incomplete={s.get('incomplete')}")
    print(f"scrollTop={s.get('scrollTop')} maxScroll={s.get('maxScroll')}")
    for row in res.get('turns', []):
        flags = ','.join(k for k, v in row.get('check', {}).items() if not v) or 'all passed'
        print(f"Turn {row['index']}: user={row['userChars']} chars, ai={row['assistantChars']} chars; roots={row['assistantCandidateRoots']}; check={flags}")
    print('status:', res.get('status'))
    if res.get('failure'):
        print('failure:', res['failure'])


def rounds_label(n):
    if n < 1:
        raise ValueError('Turn count must be >= 1')
    return '1 turn' if n == 1 else f'{n} turns'


STOPPED_NOTE = '*(Generation was stopped before any reply was produced.)*'


def save_markdown(res, n, out_dir=None, now=None):
    entries = res.get('entries', [])
    if res.get('status') != 'export-ready' or not entries:
        raise CdpError('Validation failed; no file saved.')
    every = n is None
    if every:
        n = len(entries)
    if n > len(entries):
        raise CdpError(f'Only {len(entries)} loaded turns found (requested {n}); no file saved.')
    rows = []
    for i, entry in enumerate(entries[-n:]):
        if i:
            rows.extend(['---', ''])
        reply = entry['assistant'] if not entry.get('stopped') else STOPPED_NOTE
        rows.extend(['## User', '', entry['user'], '', '## ChatGPT', '', reply, ''])
    now = now or datetime.now().astimezone()
    tag = f'All{n}' if every else f'Last{n}'
    base = f'{now.month}.{now.day}_{now.hour}.{now.minute:02d}_{tag}_ChatGPT'
    out_dir = pathlib.Path(out_dir) if out_dir is not None else pathlib.Path.home() / 'Documents' / 'ChatGPT-Exports'
    out_dir.mkdir(parents=True, exist_ok=True)
    index = 1
    while True:
        path = out_dir / (base + (f'_{index}' if index > 1 else '') + '.md')
        try:
            with path.open('x', encoding='utf-8', newline='\n') as fp:
                fp.write('\n'.join(rows).rstrip() + '\n')
            return path
        except FileExistsError:
            index += 1


# Application lifecycle and GUI-facing API. No dependency on files beside this
# script; the DOM extractor and WebSocket transport above are embedded.
import contextlib
import io
import os
import plistlib
import subprocess


class AppRestartRequired(CdpError):
    code = 'restart_required'


class WindowChoiceRequired(CdpError):
    code = 'choose_window'

    def __init__(self, choices):
        super().__init__('Multiple chat windows found; please specify a target window.')
        self.choices = choices


def run_native(args, timeout=12):
    try:
        result = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise CdpError('System operation timed out.') from None
    if result.returncode:
        # Do not echo arbitrary AppleEvent error output or command arguments.
        raise CdpError('System operation did not complete; check app path and macOS Automation permissions.')
    return result.stdout.strip()


def find_app(app_path=None):
    choices = [pathlib.Path(app_path).expanduser()] if app_path else [
        pathlib.Path('/Applications/ChatGPT.app'), pathlib.Path.home() / 'Applications' / 'ChatGPT.app']
    for path in choices:
        info_path = path / 'Contents' / 'Info.plist'
        if not info_path.is_file():
            continue
        try:
            info = plistlib.loads(info_path.read_bytes())
        except (OSError, plistlib.InvalidFileException):
            continue
        executable = info.get('CFBundleExecutable', '')
        # Reuse the same ChatGPT application the original launcher supported.
        if executable == 'ChatGPT' and os.access(path / 'Contents' / 'MacOS' / executable, os.X_OK):
            return path.resolve()
    raise CdpError('ChatGPT.app not found; pass app_path or --app to specify its location.')


def running_pids(app):
    executable = str(app / 'Contents' / 'MacOS' / 'ChatGPT')
    output = run_native(['/bin/ps', '-axo', 'pid=,comm='])
    found = []
    for line in output.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) == 2 and parts[0].isdigit() and parts[1] == executable:
            found.append(int(parts[0]))
    return found


def try_targets():
    try:
        result = list_targets(PORT)
    except CdpError:
        return None
    if not isinstance(result, list) or not all(isinstance(t, dict) for t in result):
        raise CdpError('Port 9230 returned unexpected data; check if another program is using it.')
    return result


def check_port_owner(app):
    # A fixed port may be used by another app. Do not read or restart it.
    listed = subprocess.run(['/usr/sbin/lsof', '-nP', '-iTCP:' + str(PORT), '-sTCP:LISTEN', '-Fp'],
                            capture_output=True, text=True, timeout=5)
    pids = [int(line[1:]) for line in listed.stdout.splitlines() if line.startswith('p') and line[1:].isdigit()]
    if not pids:
        raise CdpError('Could not confirm debug port belongs to ChatGPT; aborted.')
    expected_prefix = str(app / 'Contents') + '/'
    owners = set()
    for pid in set(pids):
        mapped = subprocess.run(['/usr/sbin/lsof', '-a', '-p', str(pid), '-d', 'txt', '-Fn'],
                                capture_output=True, text=True, timeout=5)
        if any(line.startswith('n' + expected_prefix) for line in mapped.stdout.splitlines()):
            owners.add(pid)
    if not owners:
        raise CdpError('Port 9230 belongs to another application; aborted without quitting anything.')
    # Allow ChatGPT and its child processes (e.g. Codex Computer Use) only.
    table = run_native(['/bin/ps', '-axo', 'pid=,ppid='])
    parent = {}
    for line in table.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
            parent[int(parts[0])] = int(parts[1])
    for pid in set(pids) - owners:
        node, seen = parent.get(pid), set()
        while node and node not in owners and node not in seen and node > 1:
            seen.add(node)
            node = parent.get(node)
        if node not in owners:
            raise CdpError('Port 9230 belongs to another application; aborted without quitting anything.')


def ensure_session(*, allow_restart=False, app_path=None, wait_seconds=18):
    if sys.platform != 'darwin':
        raise CdpError('App launch management is only supported on macOS.')
    app = find_app(app_path)
    targets = try_targets()
    if targets is not None:
        check_port_owner(app)
        return targets
    pids = running_pids(app)
    if pids:
        if not allow_restart:
            raise AppRestartRequired('ChatGPT is running in normal mode. Save any draft, then quit and relaunch in debug mode to connect.')
        # A standard quit AppleEvent, never force-kill. The permission decision
        # belongs to the wrapper/user, exposed above as AppRestartRequired.
        script = 'on run argv\n tell application (item 1 of argv) to quit\nend run'
        run_native(['/usr/bin/osascript', '-e', script, str(app)], timeout=15)
        deadline = time.monotonic() + 12
        while running_pids(app):
            if time.monotonic() >= deadline:
                raise CdpError('ChatGPT did not finish quitting cleanly; handle any prompt in ChatGPT and retry.')
            time.sleep(0.3)
    run_native(['/usr/bin/open', '-a', str(app), '--args',
                '--remote-debugging-address=127.0.0.1', '--remote-debugging-port=' + str(PORT)])
    deadline = time.monotonic() + wait_seconds
    while time.monotonic() < deadline:
        targets = try_targets()
        if targets is not None:
            check_port_owner(app)
            return targets
        time.sleep(0.35)
    raise CdpError('Debug endpoint did not appear after launch; check client launch flags.')


def inspect_windows(targets):
    matches = []
    for target in targets:
        if target.get('type') not in ('page', 'webview') or not target.get('webSocketDebuggerUrl'):
            continue
        try:
            result = examine(target)
        except CdpError:
            continue
        if isinstance(result, dict) and result.get('found'):
            matches.append((target, result))
    return matches


def window_choices(matches):
    return [{'id': target.get('id'), 'title': result.get('context', {}).get('title', ''),
             'loaded_rounds': len(result.get('turns', [])),
             'visible': result.get('context', {}).get('visible', False),
             'focused': result.get('context', {}).get('focused', False)} for target, result in matches]


def select_window(matches, target_id=None):
    if target_id is not None:
        selected = [m for m in matches if m[0].get('id') == target_id]
        if len(selected) != 1:
            raise CdpError('Selected window was closed or is not a supported chat window; refresh the list.')
        return selected[0]
    visible = [m for m in matches if m[1].get('context', {}).get('visible')]
    focused = [m for m in visible if m[1].get('context', {}).get('focused')]
    if len(focused) == 1:
        return focused[0]
    candidates = visible or matches
    if len(candidates) == 1:
        return candidates[0]
    if not candidates:
        raise CdpError('Open a ChatGPT conversation before exporting.')
    raise WindowChoiceRequired(window_choices(candidates))


def list_windows(*, allow_restart=False, app_path=None):
    """Optional wrapper action: start/check the app, list windows, no scrolling."""
    return window_choices(inspect_windows(ensure_session(allow_restart=allow_restart, app_path=app_path)))


def export_recent(rounds=3, *, folder=None, target_id=None, allow_restart=False, app_path=None):
    """GUI-friendly, non-interactive entry point. Never sends or edits messages.

    If a restart or window selection is necessary, raise a typed error so the
    wrapper can show its own dialog and retry. allow_restart defaults to False.
    """
    # rounds=None exports all loaded turns on the page.
    if rounds is not None and (not isinstance(rounds, int) or isinstance(rounds, bool) or not 1 <= rounds <= 30):
        raise ValueError('Turn count must be an integer between 1 and 30.')
    targets = ensure_session(allow_restart=allow_restart, app_path=app_path)
    target, initial = select_window(inspect_windows(targets), target_id)
    # ready_snapshot prints structural diagnostics only on timeout. Keep the
    # public API silent; the exception still gives a human-readable reason.
    with contextlib.redirect_stdout(io.StringIO()):
        result = ready_snapshot(target, initial, rounds=rounds)
    path = save_markdown(result, rounds, out_dir=folder)
    entries = result['entries'] if rounds is None else result['entries'][-rounds:]
    stopped = sum(1 for e in entries if e.get('stopped'))
    return {'status': 'ok', 'path': str(path.resolve()), 'rounds': len(entries), 'messages': len(entries) * 2,
            'stopped': stopped}


def error_data(error):
    result = {'status': 'error', 'code': getattr(error, 'code', 'export_failed'), 'message': str(error)}
    if isinstance(error, WindowChoiceRequired):
        result['choices'] = error.choices
    return result


def cli_action(action, args):
    if action == 'p':
        # p never starts/restarts the app or scrolls. No lifecycle side effects.
        if sys.platform != 'darwin':
            raise CdpError('Only supported on macOS.')
        app = find_app(args.app)
        targets = try_targets()
        if targets is None:
            return {'status': 'not_connected', 'message': 'Debug endpoint not active; app may be in normal mode or not running.'}
        check_port_owner(app)
        return {'status': 'connected', 'windows': window_choices(inspect_windows(targets))}
    if action == 'open':
        # Launch ChatGPT in debug mode without exporting (reuses existing debug session if open).
        ensure_session(allow_restart=args.allow_restart, app_path=args.app)
        return {'status': 'connected'}
    if action != 'all' and (not action.isdigit() or not 1 <= int(action) <= 30):
        raise ValueError('Enter 1-30, all, p, or q.')
    options = dict(folder=args.folder.expanduser() if args.folder else None,
                   target_id=args.target, allow_restart=args.allow_restart, app_path=args.app)
    while True:
        try:
            return export_recent(None if action == 'all' else int(action), **options)
        except AppRestartRequired as error:
            if args.json or args.action is not None:
                raise
            print(str(error))
            answer = input('After saving any draft, allow normal restart of ChatGPT? [y/N]\n> ').strip().lower()
            if answer != 'y':
                raise
            options['allow_restart'] = True
        except WindowChoiceRequired as error:
            if args.json or args.action is not None:
                raise
            for i, choice in enumerate(error.choices, 1):
                title = ''.join(c for c in choice['title'] if c.isprintable())[:80] or 'ChatGPT Chat'
                print(f'{i}. {title} ({choice["loaded_rounds"]} loaded turns)')
            choice = input('Window number (Enter to cancel):\n> ').strip()
            if not choice.isdigit() or not 1 <= int(choice) <= len(error.choices):
                raise CdpError('Window selection cancelled.') from None
            options['target_id'] = error.choices[int(choice) - 1]['id']


def main(argv=None):
    parser = argparse.ArgumentParser(description='ChatGPT Mac v8.4 single-file export core')
    parser.add_argument('action', nargs='?', help='1-30, all, p, or open; omit for interactive mode')
    parser.add_argument('--folder', type=pathlib.Path)
    parser.add_argument('--app', help='Path to ChatGPT.app')
    parser.add_argument('--target', help='Explicit WebView target id')
    parser.add_argument('--allow-restart', action='store_true', help='Allow clean quit and relaunch in debug mode')
    parser.add_argument('--json', action='store_true', help='Emit single-line JSON for GUI wrapper')
    args = parser.parse_args(argv)
    if args.json and args.action is None:
        parser.error('--json requires a turn count or p')
    interactive = args.action is None
    if interactive:
        print('ChatGPT Mac v8.4 | Single-File Exporter')
        print('Reuses local debug connection; normal-mode restart asks once.')
    while True:
        action = (input('\nEnter 1/3/5/N to export, p to probe, q to quit:\n> ') if interactive else args.action).strip().lower()
        if action in ('q', 'quit', 'exit'):
            return 0
        try:
            data = cli_action(action, args)
            if args.json:
                print(json.dumps(data, ensure_ascii=False))
            elif data.get('status') == 'ok':
                print(f'Saved {data["rounds"]} turns: {data["path"]}')
            else:
                print(json.dumps(data, ensure_ascii=False, indent=2))
        except (CdpError, OSError, ValueError, subprocess.TimeoutExpired) as error:
            data = error_data(error)
            if args.json:
                print(json.dumps(data, ensure_ascii=False))
            else:
                print('Error: ' + data['message'])
            if not interactive:
                return 2
        if not interactive:
            return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (EOFError, KeyboardInterrupt):
        print('\nExited.', file=sys.stderr)
        sys.exit(1)


