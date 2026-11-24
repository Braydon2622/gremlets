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

const project = (cwd) => path.basename(String(cwd || '').replace(/[\\/]+$/, '')) || 'Claude';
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
  if (sid) { try { fs.mkdirSync(path.join(HOME, 'Seen'), { recursive: true }); fs.writeFileSync(path.join(HOME, 'Seen', sid), project(d.cwd)); } catch {} }
  process.exit(0);
}

function git(cwd, args, limit = 200000) {
  try { return execFileSync('git', ['-C', cwd, ...args], { encoding: 'utf8', timeout: 10000, maxBuffer: 8e6, stdio: ['ignore', 'pipe', 'ignore'], windowsHide: true }).slice(0, limit); }
  catch { return null; }
}

const TEST_WORDS = ['test', 'pytest', 'jest', 'vitest', 'cargo t', 'go t', 'rspec', 'phpunit', 'mocha', 'check'];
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

function gatherReview(cwd, transcript, summary) {
  if (!cwd || git(cwd, ['rev-parse', '--is-inside-work-tree']) === null) return null;
  const files = [];
  for (const line of (git(cwd, ['diff', 'HEAD', '--numstat', '-M']) || '').split('\n')) {
    const p = line.split('\t');
    if (p.length >= 3) files.push({ path: p[p.length - 1], status: 'M', added: parseInt(p[0], 10) || 0, removed: parseInt(p[1], 10) || 0 });
  }
  for (const line of (git(cwd, ['diff', 'HEAD', '--name-status', '-M']) || '').split('\n')) {
    const p = line.split('\t');
    const f = p.length >= 2 && files.find((x) => x.path === p[p.length - 1]);
    if (f) f.status = p[0].slice(0, 1);
  }
  let began = 0;
  try { began = fs.statSync(transcript).birthtimeMs / 1000; } catch {}
  const newDiff = [];
  for (const p of (git(cwd, ['ls-files', '--others', '--exclude-standard']) || '').split('\n').filter(Boolean).slice(0, 200)) {
    const full = path.join(cwd, p);
    try {
      const st = fs.statSync(full);
      if ((began && st.mtimeMs / 1000 < began) || st.size > 200000) continue;
      const lines = fs.readFileSync(full, 'utf8').split('\n');
      files.push({ path: p, status: 'A', added: lines.length, removed: 0 });
      newDiff.push(`diff --git a/${p} b/${p}\nnew file\n--- /dev/null\n+++ b/${p}\n@@ -0,0 +1,${lines.length} @@\n` + lines.slice(0, 400).map((l) => '+' + l).join('\n'));
    } catch {}
  }
  if (!files.length) return null;
  const [tests, testCommand] = lastTests(transcript);
  return { files: files.slice(0, 60), diff: ((git(cwd, ['diff', 'HEAD', '-M'], 80000) || '') + newDiff.join('\n')).slice(0, 80000),
    branch: (git(cwd, ['branch', '--show-current']) || '').trim(), tests, testCommand, summary: String(summary || '').slice(-600) };
}

async function main() {
  if (mode === 'halt') return halt();
  let d; try { d = JSON.parse(readStdin()); } catch { process.exit(0); }
  const event = d.hook_event_name || '', tool = d.tool_name || '';
  if (!['PermissionRequest', 'Stop', 'PreToolUse'].includes(event)) process.exit(0);
  if (event === 'PreToolUse' && tool !== 'AskUserQuestion') process.exit(0);
  const input = d.tool_input || {};
  const ask = { event, session: d.session_id || 'default', project: project(d.cwd), tool };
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
  const deadline = Date.now() + (r.wait || 1800) * 1000;
  while (Date.now() < deadline) {
    await new Promise((res) => setTimeout(res, 1500));
    let a;
    try { a = await call(`/desk/wait?id=${encodeURIComponent(r.id)}`); } catch { process.exit(0); }
    if ((a.state || 'pending') !== 'pending') finish(a);
  }
  try { await call(`/desk/wait?id=${encodeURIComponent(r.id)}&timeout=1`); } catch {}
  process.exit(0);
}

main();
