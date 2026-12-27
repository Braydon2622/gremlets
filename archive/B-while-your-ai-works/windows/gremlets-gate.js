#!/usr/bin/env node
// Claude Code hook for Gremlets on Windows (the PC twin of scripts/gremlet-phone-gate):
//
//   PermissionRequest            Allow / Deny / Always allow from the iPhone.
//   Stop                         Reply from the iPhone and Claude carries on; a task queued on the phone starts here;
//                                with changes in the repo, the phone gets a review (Commit / Ask for changes / Discard).
//   PreToolUse AskUserQuestion   Pick an option from the iPhone.
//   PreToolUse (any), "halt"     "Stop it" on the phone ends the turn before the next tool call.
//
// While you're at the PC (or gremlets-pc.js isn't running) this does nothing and Claude asks in the terminal as usual.
'use strict';
const fs = require('fs');
const path = require('path');
const http = require('http');
const { execFileSync } = require('child_process');

const PORT = Number(process.env.GREMLETS_PC_PORT || 47921);
const HOME = process.env.GREMLETS_HOME || path.join(require('os').homedir(), '.gremlets');
const mode = process.argv[2] || '';

function readStdin() {
  try { return fs.readFileSync(0, 'utf8').replace(/^\uFEFF/, ''); } catch { return ''; }
}

function call(p, body, timeout = 3000) {
  return new Promise((resolve, reject) => {
    const data = body === undefined ? '' : JSON.stringify(body);
    const req = http.request({ host: '127.0.0.1', port: PORT, path: p, method: 'POST', timeout,
      headers: { 'X-Gremlets': '1', 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(data) } }, (res) => {
      let b = '';
      res.on('data', (c) => (b += c));
      res.on('end', () => { try { resolve(JSON.parse(b || '{}')); } catch { resolve({}); } });
    });
    req.on('error', reject);
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.end(data);
  });
}

const folderName = (cwd) => path.basename(String(cwd || '').replace(/[\\/]+$/, '')) || 'Claude';
// The name the phone shows for a session: the folder it actually works in. Claude is often started in one parent
// folder and works in a project inside it (or elsewhere in your home folder), so the folder the session touched most
// in its last ~200 KB of transcript wins; otherwise the folder it was started in.
function project(cwd, transcript) {
  const base = folderName(cwd);
  if (!transcript) return base;
  let text = '';
  try {
    const fd = fs.openSync(transcript, 'r'), size = fs.fstatSync(fd).size, n = Math.min(size, 200000);
    const buf = Buffer.alloc(n); fs.readSync(fd, buf, 0, n, size - n); fs.closeSync(fd); text = buf.toString('utf8');
  } catch { return base; }
  const norm = (p) => String(p).replace(/\\/g, '/').replace(/\/+$/, '');
  const root = norm(cwd || ''), home = norm(require('os').homedir());
  const counts = new Map();
  const add = (p) => {
    p = norm(p);
    if (!/^([A-Za-z]:)?\//.test(p)) p = root + '/' + p;
    const low = p.toLowerCase();
    let rel = null;
    if (root && low.startsWith(root.toLowerCase() + '/')) rel = p.slice(root.length + 1);
    else if (home && low.startsWith(home.toLowerCase() + '/')) rel = p.slice(home.length + 1);
    if (!rel) return;
    const parts = rel.split('/');
    if (parts.length < 2 || parts[0].startsWith('.') || /^(node_modules|AppData)$/i.test(parts[0])) return;
    if (/^(Desktop|Documents|Downloads|OneDrive)$/i.test(parts[0]) && parts.length < 3) return;
    const name = /^(Desktop|Documents|Downloads|OneDrive)$/i.test(parts[0]) ? parts[1] : parts[0];
    if (name && !name.startsWith('.')) counts.set(name, (counts.get(name) || 0) + 1);
  };
  for (const line of text.split('\n')) {
    if (!line.includes('"tool_use"')) continue;
    let j; try { j = JSON.parse(line); } catch { continue; }
    for (const c of (j.message && Array.isArray(j.message.content) ? j.message.content : [])) {
      if (!c || c.type !== 'tool_use' || !c.input) continue;
      for (const k of ['file_path', 'notebook_path', 'path']) if (typeof c.input[k] === 'string' && c.input[k]) add(c.input[k]);
      // A shell command that starts in a folder: cd "X" && …, or Set-Location X.
      const cmd = typeof c.input.command === 'string' ? c.input.command : '';
      const m = cmd.match(/(?:^|[;&|]\s*)(?:cd|Set-Location|pushd)\s+(?:"([^"]+)"|'([^']+)'|([^\s;&|]+))/i);
      if (m) add((m[1] || m[2] || m[3]) + '/.');
    }
  }
  let best = null, top = 0;
  for (const [k, v] of counts) if (v > top) { best = k; top = v; }
  return best && top >= 2 ? best.slice(0, 40) : base;
}
const out = (o) => { if (o) process.stdout.write(JSON.stringify(o)); process.exit(0); };

async function halt() {
  const d = (() => { try { return JSON.parse(readStdin()); } catch { return {}; } })();
  const sid = String(d.session_id || '').replace(/[^A-Za-z0-9-]/g, '');
  const f = path.join(HOME, 'Halt', sid);
  if (sid && fs.existsSync(f)) {
    try { fs.unlinkSync(f); } catch {}
    out({ continue: false, stopReason: 'Stopped from your iPhone.', hookSpecificOutput: { hookEventName: 'PreToolUse',
      permissionDecision: 'deny', permissionDecisionReason: 'The user stopped this session from their iPhone. Stop here and wait for them.' } });
  }
  // Let the helper know this session is alive (so the phone can send it a task or stop it): a file, never the
  // network, so this hook can't be slow (it runs before every tool call, and a slow one blocks the call).
  if (sid) { try { fs.mkdirSync(path.join(HOME, 'Seen'), { recursive: true }); fs.writeFileSync(path.join(HOME, 'Seen', sid), project(d.cwd, d.transcript_path)); } catch {} }
  process.exit(0);
}

function git(cwd, args, limit = 200000) {
  try { return execFileSync('git', ['-C', cwd, ...args], { encoding: 'utf8', timeout: 10000, maxBuffer: 8e6, stdio: ['ignore', 'pipe', 'ignore'], windowsHide: true }).slice(0, limit); }
  catch { return null; }
}

const TEST_WORDS = ['test', 'pytest', 'jest', 'vitest', 'cargo t', 'go t', 'rspec', 'phpunit', 'mocha', 'check'];
// A chat's title from its first prompt (GremletsCore DeskText.topic and the Mac hook do the same).
function cleanTopic(text) {
  let t = String(text || '');
  for (const tag of ['system-reminder', 'local-command-caveat', 'local-command-stdout', 'command-message', 'command-args']) {
    t = t.replace(new RegExp('<' + tag + '[^>]*>[\\s\\S]*?</' + tag + '>', 'g'), ' ');
  }
  t = t.replace(/<command-name>\s*([^<]*?)\s*<\/command-name>/g, '$1 ');
  const pasted = t.match(/<pasted_content[^>]*>([\s\S]*?)<\/pasted_content>/);
  const rest = t.replace(/<pasted_content[^>]*>[\s\S]*?<\/pasted_content>/g, ' ');
  t = (!rest.trim() && pasted) ? pasted[1] : rest;
  t = t.replace(/<[^>]+>/g, ' ').replace(/[A-Za-z0-9_\-]{24,}/g, '•••');
  const line = (t.split(/\r?\n/).map((l) => l.trim()).find((l) => l) || '');
  let s = line.split(/\s+/).filter(Boolean).join(' ');
  const m = /[.?!](\s|$)/.exec(s);
  if (m && m.index >= 12) s = s.slice(0, m.index) + (s[m.index] === '?' ? '?' : '');
  if (!s) return '';
  s = s[0].toUpperCase() + s.slice(1);
  return s.length <= 70 ? s : s.slice(0, 69).trimEnd() + '…';
}

// The name Claude shows for the session in its sidebar: one you gave it, else the one Claude wrote.
function sessionTitle(transcript) {
  let text;
  try {
    const fd = fs.openSync(transcript, 'r'), size = fs.fstatSync(fd).size, n = Math.min(size, 30000000), buf = Buffer.alloc(n);
    fs.readSync(fd, buf, 0, n, size - n); fs.closeSync(fd);
    text = buf.toString('utf8');
  } catch { return ''; }
  let custom = '', auto = '';
  for (const line of text.split('\n')) {
    if (!line.includes('"custom-title"') && !line.includes('"ai-title"')) continue;
    let e; try { e = JSON.parse(line); } catch { continue; }
    if (e && e.type === 'custom-title' && e.customTitle) custom = String(e.customTitle);
    else if (e && e.type === 'ai-title' && e.aiTitle) auto = String(e.aiTitle);
  }
  return cleanTopic(custom || auto);
}

// What the session is about: its name in Claude, else its first prompt that says something.
// A chat's tokens so far (input + output, cached reads left out), its subagents included, like GremletsCore's
// ChatTokens: each file is read only past where the last count stopped (kept in ~/.gremlets/Tokens), and each
// assistant message counts once (Claude Code repeats its usage on every line of one message).
function sessionTokens(transcript) {
  if (!transcript || !transcript.endsWith('.jsonl')) return undefined;
  const cacheFile = path.join(HOME, 'Tokens', path.basename(transcript, '.jsonl') + '.json');
  let cache = {};
  try { cache = JSON.parse(fs.readFileSync(cacheFile, 'utf8')); } catch {}
  const files = [transcript];
  try {
    const sub = path.join(transcript.slice(0, -'.jsonl'.length), 'subagents');
    for (const f of fs.readdirSync(sub)) if (f.endsWith('.jsonl')) files.push(path.join(sub, f));
  } catch {}
  let total = 0;
  for (const f of files) {
    const c = cache[f] || { offset: 0, tokens: 0, lastID: '' };
    try {
      const fd = fs.openSync(f, 'r'), size = fs.fstatSync(fd).size;
      if (size < c.offset) { c.offset = 0; c.tokens = 0; c.lastID = ''; }
      if (size > c.offset) {
        const buf = Buffer.alloc(size - c.offset);
        fs.readSync(fd, buf, 0, buf.length, c.offset);
        const end = buf.lastIndexOf(10);          // only whole lines; a half-written one waits
        if (end >= 0) {
          for (const line of buf.slice(0, end).toString('utf8').split('\n')) {
            if (!line.includes('"usage"')) continue;
            let o; try { o = JSON.parse(line); } catch { continue; }
            const m = o && o.message, u = m && m.usage;
            if (!u || o.type !== 'assistant') continue;
            if (m.id && m.id === c.lastID) continue;
            c.lastID = m.id || '';
            c.tokens += (u.input_tokens || 0) + (u.cache_creation_input_tokens || 0) + (u.output_tokens || 0);
          }
          c.offset += end + 1;
        }
      }
      fs.closeSync(fd);
    } catch { continue; }
    cache[f] = c;
    total += c.tokens;
  }
  try { fs.mkdirSync(path.dirname(cacheFile), { recursive: true }); fs.writeFileSync(cacheFile, JSON.stringify(cache)); } catch {}
  return total || undefined;
}

function sessionTopic(transcript) {
  if (!transcript) return '';
  const named = sessionTitle(transcript);
  if (named) return named;
  let lines;
  try {
    const fd = fs.openSync(transcript, 'r'), n = Math.min(fs.fstatSync(fd).size, 400000), buf = Buffer.alloc(n);
    fs.readSync(fd, buf, 0, n, 0); fs.closeSync(fd);
    lines = buf.toString('utf8').split('\n').slice(0, 400);
  } catch { return ''; }
  for (const line of lines) {
    let e; try { e = JSON.parse(line); } catch { continue; }
    if (!e || e.type !== 'user' || e.isMeta) continue;
    let c = (e.message || {}).content;
    if (Array.isArray(c)) c = c.filter((x) => x && x.type === 'text').map((x) => x.text || '').join(' ');
    if (typeof c === 'string') { const t = cleanTopic(c); if (t) return t; }
  }
  return '';
}

function lastTests(transcript) {
  let lines;
  try { lines = fs.readFileSync(transcript, 'utf8').split('\n').slice(-400); } catch { return [null, null]; }
  const calls = {}; let result = [null, null];
  for (const line of lines) {
    let e; try { e = JSON.parse(line); } catch { continue; }
    for (const c of ((e.message || {}).content || [])) {
      if (!c || typeof c !== 'object') continue;
      if (c.type === 'tool_use' && ['Bash', 'PowerShell'].includes(c.name)) {
        const cmd = String((c.input || {}).command || '');
        if (TEST_WORDS.some((w) => cmd.toLowerCase().includes(w))) calls[c.id] = cmd;
      } else if (c.type === 'tool_result' && calls[c.tool_use_id]) {
        result = [c.is_error ? 'failed' : 'passed', calls[c.tool_use_id].slice(0, 120)];
      }
    }
  }
  return result;
}

// What this session told its tools to change: paths given to Write/Edit/MultiEdit/NotebookEdit, and the text of
// every other tool call (a shell edit names its file there).
function claudeTouched(transcript) {
  const edited = new Set(), blob = [];
  let text = '';
  try {
    const fd = fs.openSync(transcript, 'r'), size = fs.fstatSync(fd).size, n = Math.min(size, 40000000), buf = Buffer.alloc(n);
    fs.readSync(fd, buf, 0, n, size - n); fs.closeSync(fd);
    text = buf.toString('utf8');
  } catch { return [edited, '']; }
  for (const line of text.split('\n')) {
    if (!line.includes('"tool_use"')) continue;
    let e; try { e = JSON.parse(line); } catch { continue; }
    for (const c of ((e && e.message) || {}).content || []) {
      if (!c || c.type !== 'tool_use') continue;
      const inp = c.input || {};
      for (const k of ['file_path', 'notebook_path', 'path']) if (typeof inp[k] === 'string' && inp[k]) edited.add(inp[k].replace(/\\/g, '/'));
      blob.push(JSON.stringify(inp).replace(/\\\\/g, '/'));
    }
  }
  return [edited, blob.join('\n')];
}

// The changed files (against the last commit) that Claude made in this session, with the repo root.
// Files nobody in this session named (build output, your own edits, other sessions) are left out.
function reviewFiles(cwd, transcript) {
  const top = (git(cwd, ['rev-parse', '--show-toplevel']) || '').trim();
  if (!top) return [null, []];
  const [edited, blob] = claudeTouched(transcript);
  const lowBlob = blob.toLowerCase(), lowEdited = new Set([...edited].map((x) => x.toLowerCase()));
  const mine = (rel) => {
    const full = (top + '/' + rel).toLowerCase(), r = rel.toLowerCase();
    return lowEdited.has(full) || lowEdited.has(r) || lowBlob.includes(r) || lowBlob.includes(full);
  };
  const files = [], status = {};
  for (const line of (git(top, ['diff', 'HEAD', '--name-status', '--no-renames']) || '').split('\n')) {
    const p = line.split('\t'); if (p.length >= 2) status[p[p.length - 1]] = p[0].slice(0, 1);
  }
  for (const line of (git(top, ['diff', 'HEAD', '--numstat', '--no-renames']) || '').split('\n')) {
    const p = line.split('\t');
    if (p.length >= 3 && mine(p[p.length - 1])) files.push({ path: p[p.length - 1], status: status[p[p.length - 1]] || 'M', added: parseInt(p[0], 10) || 0, removed: parseInt(p[1], 10) || 0 });
  }
  for (const rel of (git(top, ['ls-files', '--others', '--exclude-standard']) || '').split('\n').filter(Boolean).slice(0, 2000)) {
    if (!mine(rel)) continue;
    try {
      const full = path.join(top, rel);
      if (fs.statSync(full).size > 200000) continue;
      files.push({ path: rel, status: 'A', added: fs.readFileSync(full, 'utf8').split('\n').length, removed: 0 });
    } catch {}
  }
  return [top, files];
}

// Whether any of these files still differs from the last commit (committed or thrown away elsewhere: no).
function stillChanged(top, paths) {
  const out = git(top, ['status', '--porcelain', '--', ...paths.slice(0, 200)]);
  return out === null || !!out.trim();
}

// You typed in this chat yourself (at the PC, or in Claude on your phone): the phone ask is old news.
function movedOn(transcript, since) {
  let text = '';
  try {
    const fd = fs.openSync(transcript, 'r'), size = fs.fstatSync(fd).size;
    if (size <= since) { fs.closeSync(fd); return false; }
    const buf = Buffer.alloc(Math.min(size - since, 20000000));
    fs.readSync(fd, buf, 0, buf.length, since); fs.closeSync(fd);
    text = buf.toString('utf8');
  } catch { return false; }
  for (const line of text.split('\n')) {
    if (!line.includes('"user"')) continue;
    let e; try { e = JSON.parse(line); } catch { continue; }
    if (!e || e.type !== 'user' || e.isMeta) continue;
    const c = (e.message || {}).content;
    if (typeof c === 'string' && c.trim()) return true;
    if (Array.isArray(c) && c.some((b) => b && b.type === 'text')) return true;
  }
  return false;
}

function gatherReview(cwd, transcript, summary) {
  if (!cwd || git(cwd, ['rev-parse', '--is-inside-work-tree']) === null) return null;
  const [top, files] = reviewFiles(cwd, transcript);
  if (!files.length) return null;
  const tracked = files.filter((f) => f.status !== 'A').map((f) => f.path).slice(0, 200);
  let diff = tracked.length ? (git(top, ['diff', 'HEAD', '--no-renames', '--', ...tracked], 80000) || '') : '';
  for (const f of files) {
    if (f.status !== 'A' || diff.length > 80000) continue;
    try {
      const lines = fs.readFileSync(path.join(top, f.path), 'utf8').split('\n');
      diff += `\ndiff --git a/${f.path} b/${f.path}\nnew file\n--- /dev/null\n+++ b/${f.path}\n@@ -0,0 +1,${lines.length} @@\n` + lines.slice(0, 400).map((l) => '+' + l).join('\n');
    } catch {}
  }
  const [tests, testCommand] = lastTests(transcript);
  return { files: files.slice(0, 60), count: files.length, added: files.reduce((n, f) => n + f.added, 0),
    removed: files.reduce((n, f) => n + f.removed, 0), paths: files.map((f) => f.path).slice(0, 200), root: top,
    diff: diff.slice(0, 80000), branch: (git(top, ['branch', '--show-current']) || '').trim(), tests, testCommand,
    summary: String(summary || '').slice(-600) };
}

async function main() {
  if (mode === 'halt') return halt();
  let d; try { d = JSON.parse(readStdin()); } catch { process.exit(0); }
  const event = d.hook_event_name || '', tool = d.tool_name || '';
  if (!['PermissionRequest', 'Stop', 'PreToolUse'].includes(event)) process.exit(0);
  if (event === 'PreToolUse' && tool !== 'AskUserQuestion') process.exit(0);
  const input = d.tool_input || {};
  const ask = { event, session: d.session_id || 'default', project: project(d.cwd, d.transcript_path), tool };
  if (event === 'PermissionRequest') {
    const keep = {};
    for (const k of ['command', 'description', 'file_path', 'notebook_path', 'url', 'query', 'pattern', 'plan']) {
      if (typeof input[k] === 'string' && input[k]) keep[k] = input[k].slice(0, 600);
    }
    ask.input = keep;
    ask.always = Array.isArray(d.permission_suggestions) && d.permission_suggestions.length > 0;
  } else if (event === 'Stop') {
    const msg = d.last_assistant_message || '';
    ask.message = msg.slice(-1500);
    ask.topic = sessionTopic(d.transcript_path);
    ask.tokens = sessionTokens(d.transcript_path);
    ask.again = !!d.stop_hook_active;
    const review = gatherReview(d.cwd, d.transcript_path, msg);
    if (review) ask.review = review;
  } else {
    ask.questions = (input.questions || []).slice(0, 2).filter((q) => q && typeof q === 'object').map((q) => ({
      question: String(q.question || '').slice(0, 300),
      options: (q.options || []).filter((o) => o && typeof o === 'object').map((o) => String(o.label || '').slice(0, 60)).slice(0, 6),
    }));
  }

  let r;
  try { r = await call('/desk/ask', ask); } catch { process.exit(0); }

  const finish = (a) => {
    const st = a.state || 'pass', text = a.text || '';
    if (event === 'PermissionRequest') {
      if (st === 'allow' || st === 'always') {
        const dec = { behavior: 'allow' };
        if (st === 'always' && d.permission_suggestions) dec.updatedPermissions = d.permission_suggestions;
        out({ hookSpecificOutput: { hookEventName: 'PermissionRequest', decision: dec } });
      }
      if (st === 'deny') out({ hookSpecificOutput: { hookEventName: 'PermissionRequest', decision: { behavior: 'deny',
        message: 'The user said no from their iPhone.' + (text ? ` They added: ${text}` : '') } } });
      if (st === 'stop') out({ hookSpecificOutput: { hookEventName: 'PermissionRequest', decision: { behavior: 'deny',
        message: 'The user stopped this from their iPhone.', interrupt: true } } });
    } else if (event === 'Stop') {
      if (st === 'commit') out({ decision: 'block', reason: 'The user reviewed your changes on their iPhone and approved them. Commit them now with a clear message (do not push), then stop.' });
      if (st === 'discard') {
        git(d.cwd, ['stash', 'push', '--include-untracked', '-m', 'Discarded from iPhone (Gremlets) ' + new Date().toISOString().slice(0, 16).replace('T', ' ')]);
        out(null);
      }
      if (st === 'reply' && text) out({ decision: 'block', reason: (a.source === 'queue'
        ? 'The user queued this next task for you from their iPhone (they are away from the PC): '
        : 'The user replied from their iPhone (they are away from the PC): ') + text });
    } else if (st === 'reply' && a.answers && Object.keys(a.answers).length) {
      out({ hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'allow', updatedInput: { ...input, answers: a.answers } } });
    }
    out(null);
  };

  if (r.state) finish(r);
  if (!r.id) process.exit(0);
  let since = null;
  try { since = fs.statSync(d.transcript_path).size; } catch {}
  const watch = event === 'Stop' ? ask.review : null;
  const deadline = Date.now() + (r.wait || 1800) * 1000;
  let checked = Date.now();
  while (Date.now() < deadline) {
    await new Promise((res) => setTimeout(res, 1500));
    let a;
    try { a = await call(`/desk/wait?id=${encodeURIComponent(r.id)}`); } catch { process.exit(0); }
    if ((a.state || 'pending') !== 'pending') finish(a);
    if (Date.now() - checked >= 5000) {
      checked = Date.now();
      // Handled somewhere else: you answered in the chat, or the changes were committed or thrown away.
      if ((since !== null && movedOn(d.transcript_path, since)) || (watch && !stillChanged(watch.root, watch.paths))) break;
    }
  }
  try { await call(`/desk/wait?id=${encodeURIComponent(r.id)}&timeout=1`); } catch {}
  process.exit(0);
}

main();
