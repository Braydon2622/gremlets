#!/usr/bin/env node
// Gremlets for Windows: the iPhone remote for Claude Code sessions on this PC.
//
// The same remote desk as the Mac app (Sources/Gremlets/DeskLink.swift), without the pets: while you're away from
// the PC, Claude's permission prompts, questions and finished work (with the diff) go to your iPhone, and your answer
// comes back here. It talks to Apple's push service directly (the same .p8 key as the Mac) and to the phone through
// the CloudKit relay (GremletsCore/CloudBox.swift): this PC's desk is `dp-<room>`, its reviews `vp-<room>`, and it
// reads the phone's inbox `p-<room>` (and the watch's, `pw-<room>`), acting only on notes meant for the PC.
//
// Node 18+ and nothing else. Runs in the background from the Startup folder (install.ps1 puts it there); the hook
// script gremlets-gate.js talks to it on 127.0.0.1:47921.
//
// Files, all in %APPDATA%\Gremlets:
//   pc.json                   {"room": ..., "secret": ...} the pairing (same as the Mac's: Gremlets menu, Add iPhone Widget)
//   Push\AuthKey_<KEYID>.p8   Apple push key (team in Push\team.txt, else 3X47URKK6N)
//   CloudKit\eckey.pem        CloudKit server-to-server key, and CloudKit\keyid.txt its ID (env.txt: production)
//   Halt\<session>            "Stop it" from the phone, picked up by the hook before the next tool call
//   state.json                phone tokens, where we are in its inbox, queued tasks
//   done-alerts.txt           "on" to also buzz the phone for a plain "Claude is done" (off by default: questions,
//                             approvals and reviews always alert; a done note just waits under Finished in the app)
'use strict';
const http = require('http');
const http2 = require('http2');
const https = require('https');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

const PORT = Number(process.env.GREMLETS_PC_PORT || 47921);
// Not under AppData: packaged (MSIX) apps get a private copy of AppData, so files there may be invisible to Claude Code.
const HOME = process.env.GREMLETS_HOME || path.join(require('os').homedir(), '.gremlets');
const AWAY_AFTER = 300;            // seconds idle before the phone takes over
const CONTAINER = 'iCloud.com.braydonhart.gremlets';
const APP_ID = 'com.braydonhart.gremlets.ios';
const DEFAULT_TEAM = '3X47URKK6N';

// With --log (how the Startup launcher runs it, with no console), lines go to %APPDATA%\Gremlets\gremlets-pc.log.
const logFile = process.argv.includes('--log') ? path.join(HOME, 'gremlets-pc.log') : null;
const log = (...a) => {
  const line = [new Date().toISOString(), ...a].join(' ');
  if (!logFile) return console.log(line);
  try {
    fs.mkdirSync(HOME, { recursive: true });
    if (fs.existsSync(logFile) && fs.statSync(logFile).size > 1e6) fs.renameSync(logFile, logFile + '.old');
    fs.appendFileSync(logFile, line + '\n');
  } catch {}
};
const read = (f) => { try { return fs.readFileSync(path.join(HOME, f), 'utf8').trim(); } catch { return null; } };
const now = () => Date.now() / 1000;

// ---------------------------------------------------------------------------------------------------------------
// Pairing and sealing (GremletsCore NoteSeal: HKDF-SHA256 → AES-256-GCM, the room as additional data)

function pairing() {
  try {
    const p = JSON.parse(read('pc.json') || '{}');
    if (p.room && p.secret) return { room: p.room, secret: p.secret, key: Buffer.from(crypto.hkdfSync('sha256', Buffer.from(p.secret), Buffer.from('gremlets-terrarium-v1'), Buffer.from(p.room), 32)) };
  } catch {}
  return null;
}

function seal(obj, p) {
  const nonce = crypto.randomBytes(12);
  const c = crypto.createCipheriv('aes-256-gcm', p.key, nonce);
  c.setAAD(Buffer.from(p.room));
  const body = Buffer.concat([c.update(Buffer.from(JSON.stringify(obj))), c.final(), c.getAuthTag()]);
  return JSON.stringify({ c: body.toString('base64'), n: nonce.toString('base64'), v: 2 });
}

function unseal(env, p) {
  try {
    const o = JSON.parse(env);
    if (o.v !== 2) return null;
    const n = Buffer.from(o.n, 'base64'), c = Buffer.from(o.c, 'base64');
    const d = crypto.createDecipheriv('aes-256-gcm', p.key, n);
    d.setAAD(Buffer.from(p.room));
    d.setAuthTag(c.subarray(c.length - 16));
    return JSON.parse(Buffer.concat([d.update(c.subarray(0, c.length - 16)), d.final()]).toString('utf8'));
  } catch { return null; }
}

// ---------------------------------------------------------------------------------------------------------------
// State that survives a restart

let state = { device: null, env: 'sandbox', seen: {}, queue: [], lastAlertError: null };
try { Object.assign(state, JSON.parse(read('state.json') || '{}')); } catch {}
function save() { try { fs.mkdirSync(HOME, { recursive: true }); fs.writeFileSync(path.join(HOME, 'state.json'), JSON.stringify(state, null, 1)); } catch {} }

// ---------------------------------------------------------------------------------------------------------------
// CloudKit Web Services (server-to-server key)

// One key ID per CloudKit environment: keyid.txt (Development: phones with Xcode builds) and keyid-production.txt
// (Production: App Store and TestFlight phones). Notes go to both; both phones' inboxes are read.
const ckHold = {}; let ckError = null;
function ckEnvs() {
  const pem = read('CloudKit/eckey.pem');
  if (!pem) return [];
  const key = crypto.createPrivateKey(pem), out = [];
  const dev = read('CloudKit/keyid.txt'), prod = read('CloudKit/keyid-production.txt');
  if (dev) out.push({ key, id: dev, env: 'development' });
  if (prod) out.push({ key, id: prod, env: 'production' });
  return out;
}
const ckKey = () => ckEnvs()[0] || null;

function ck(op, body, k) {
  return new Promise((resolve) => {
    if (!k || now() < (ckHold[k.env] || 0)) return resolve(null);
    const data = Buffer.from(JSON.stringify(body));
    const sub = `/database/1/${CONTAINER}/${k.env}/public/${op}`;
    const date = new Date().toISOString().replace(/\.\d{3}Z$/, 'Z');
    const msg = `${date}:${crypto.createHash('sha256').update(data).digest('base64')}:${sub}`;
    const sig = crypto.sign('sha256', Buffer.from(msg), { key: k.key, dsaEncoding: 'der' }).toString('base64');
    const req = https.request({ host: 'api.apple-cloudkit.com', path: sub, method: 'POST', timeout: 20000, headers: {
      'Content-Type': 'application/json', 'Content-Length': data.length,
      'X-Apple-CloudKit-Request-KeyID': k.id, 'X-Apple-CloudKit-Request-ISO8601Date': date, 'X-Apple-CloudKit-Request-SignatureV1': sig,
    } }, (res) => {
      let b = '';
      res.on('data', (c) => (b += c));
      res.on('end', () => {
        let j = null; try { j = JSON.parse(b); } catch {}
        if (res.statusCode === 200) { ckError = null; return resolve(j); }
        ckError = `${op}: ${(j && j.reason) || 'HTTP ' + res.statusCode}`;
        ckHold[k.env] = now() + ((j && j.retryAfter) || ([429, 503].includes(res.statusCode) ? 30 : [401, 403].includes(res.statusCode) ? 120 : 5));
        log('CloudKit', ckError);
        resolve(null);
      });
    });
    req.on('error', (e) => { ckError = String(e.message || e); ckHold[k.env] = now() + 5; resolve(null); });
    req.on('timeout', () => req.destroy(new Error('timeout')));
    req.end(data);
  });
}

async function ckSave(name, text) {
  const body = { operations: [{ operationType: 'forceReplace', record: {
    recordType: 'Box', recordName: name,
    fields: { data: { value: Buffer.from(text).toString('base64'), type: 'BYTES' }, at: { value: now(), type: 'DOUBLE' } } } }] };
  const results = await Promise.all(ckEnvs().map((k) => ck('records/modify', body, k)));
  return results.some((j) => !!(j && j.records && j.records[0] && !j.records[0].serverErrorCode));
}

async function ckFetch(names, k) {
  const j = await ck('records/lookup', { records: names.map((recordName) => ({ recordName })) }, k);
  if (!j || !j.records) return null;
  const out = {};
  for (const r of j.records) {
    const v = r.fields && r.fields.data && r.fields.data.value;
    if (r.recordName && v) out[r.recordName] = Buffer.from(v, 'base64').toString('utf8');
  }
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// Apple push (HTTP/2, ES256 token from the .p8 key)

let jwt = null;
function bearer() {
  const dir = path.join(HOME, 'Push');
  let file;
  try { file = fs.readdirSync(dir).filter((f) => /^AuthKey_.*\.p8$/.test(f)).sort().pop(); } catch {}
  if (!file) return null;
  if (jwt && now() - jwt.at < 40 * 60 && jwt.file === file) return jwt.token;
  const kid = file.slice(8, -3);
  const team = read('Push/team.txt') || DEFAULT_TEAM;
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const input = `${b64({ alg: 'ES256', kid })}.${b64({ iss: team, iat: Math.floor(now()) })}`;
  const sig = crypto.sign('sha256', Buffer.from(input), { key: fs.readFileSync(path.join(dir, file), 'utf8'), dsaEncoding: 'ieee-p1363' });
  jwt = { token: `${input}.${sig.toString('base64url')}`, at: now(), file };
  return jwt.token;
}

function push(payload, collapse, retry = true) {
  const token = state.device, auth = bearer();
  if (!token || !auth) return;
  const host = state.env === 'production' ? 'https://api.push.apple.com' : 'https://api.sandbox.push.apple.com';
  const client = http2.connect(host);
  client.on('error', (e) => { state.lastAlertError = String(e.message || e); });
  const headers = { ':method': 'POST', ':path': `/3/device/${token}`, authorization: `bearer ${auth}`, 'apns-topic': APP_ID,
    'apns-push-type': 'alert', 'apns-priority': '10' };
  if (collapse) headers['apns-collapse-id'] = String(collapse).slice(0, 64);
  const req = client.request(headers);
  let status = 0, body = '';
  req.on('response', (h) => { status = h[':status']; });
  req.on('data', (c) => (body += c));
  req.on('end', () => {
    client.close();
    if (status === 200) { state.lastAlertError = null; return; }
    let reason = ''; try { reason = JSON.parse(body).reason; } catch {}
    if (retry && status === 400 && reason === 'BadDeviceToken') {
      state.env = state.env === 'production' ? 'sandbox' : 'production'; save();
      return push(payload, collapse, false);
    }
    if (status === 403) jwt = null;
    state.lastAlertError = `${status} ${reason}`;
    log('push failed', status, reason);
  });
  req.end(JSON.stringify(payload));
}

// A plain "Claude is done" needs nothing from you, so it only buzzes the phone when done-alerts.txt says on.
const doneAlerts = () => /^(on|yes|true|1)$/i.test(read('done-alerts.txt') || '');
const needsYou = (a) => !(a.kind === 'question' && a.title === 'Claude is done');

// The asks that fit in a note: what needs you first, then "Claude is done" notes if there's room, in time order.
function fitAsks(asks, limit = 4) {
  const sorted = [...asks].sort((a, b) => a.at - b.at);
  const need = sorted.filter(needsYou).slice(-limit);
  const done = need.length < limit ? sorted.filter((a) => !needsYou(a)).slice(need.length - limit) : [];
  return need.concat(done).sort((a, b) => a.at - b.at);
}

function alert(title, body, category, urgent, extra, collapse) {
  push({ aps: { alert: { title, body }, sound: 'default', 'thread-id': 'claude-pc', category,
    'interruption-level': urgent ? 'time-sensitive' : 'active' }, to: 'pc', ...extra }, collapse);
}

// ---------------------------------------------------------------------------------------------------------------
// Are you at the PC? (seconds since the last key or mouse input, from a small PowerShell loop)

let idle = 0;
function watchIdle() {
  if (process.platform !== 'win32') return;
  const ps = `Add-Type @'
using System; using System.Runtime.InteropServices;
public static class Idle { [StructLayout(LayoutKind.Sequential)] struct L { public uint cb; public uint t; }
[DllImport("user32.dll")] static extern bool GetLastInputInfo(ref L l);
public static uint Seconds() { L l = new L(); l.cb = (uint)Marshal.SizeOf(l); GetLastInputInfo(ref l); return ((uint)Environment.TickCount - l.t) / 1000; } }
'@
while ($true) { [Console]::Out.WriteLine([Idle]::Seconds()); [Console]::Out.Flush(); Start-Sleep -Seconds 1 }`;
  const child = spawn('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', ps], { windowsHide: true });
  let buf = '';
  child.stdout.on('data', (d) => { buf += d; const lines = buf.split(/\r?\n/); buf = lines.pop(); const v = Number(lines.pop()); if (!Number.isNaN(v)) idle = v; });
  child.on('exit', () => setTimeout(watchIdle, 5000));
}
const away = () => (process.env.GREMLETS_FORCE_AWAY ? true : idle >= AWAY_AFTER);

// ---------------------------------------------------------------------------------------------------------------
// The desk

const open = new Map();      // id → {ask, key, event, questions, answer, source, polled}
const sessions = new Map();  // short id → {key, project, at}
let reviews = [];
let dirty = true, lastPosted = '', lastPostedAt = 0;

const ALPHA = 'abcdefghijkmnpqrstuvwxyz23456789';
const newID = (n = 10) => Array.from(crypto.randomBytes(n), (b) => ALPHA[b % ALPHA.length]).join('');
const clip = (s, n) => { const t = String(s || '').split(/\s+/).filter(Boolean).join(' '); return t.length <= n ? t : t.slice(0, n - 1) + '…'; };
// Like clip, but keeps line breaks (paragraphs, lists, code), so the phone can show a whole message (GremletsCore's DeskText.excerpt).
const FULL = 4000;
const excerpt = (s, n) => {
  const t = String(s || '').replace(/\r/g, '').split('\n').map((l) => l.replace(/\s+$/, '')).join('\n').replace(/\n{3,}/g, '\n\n').trim();
  return t.length <= n ? t : t.slice(0, n - 1) + '…';
};
const message = (m) => excerpt(String(m || '').replace(/```/g, '').replace(/\*\*/g, ''), FULL);
// Recent chats (GremletsCore's DeskChat.keep / textLimit).
const CHAT_KEEP = 6, CHAT_TEXT = 1500;

function shortID(key) {
  for (const [s, v] of sessions) if (v.key === key) return s;
  // From the key, so a chat keeps its id across restarts (a counter restarted at w1 and mixed chats up).
  const s = 'w' + key.toLowerCase().replace(/[^a-z0-9]/g, '').slice(0, 8);
  sessions.set(s, { key, project: 'Claude', at: now() });
  return s;
}

function seen(key, project) {
  const s = shortID(key);
  const v = sessions.get(s);
  if (v.project !== project) dirty = true;
  v.project = project; v.at = now();
  return s;
}

function permissionText(tool, input) {
  const t = String(tool || '');
  if (t === 'Bash') return ['Run a command', input.command];
  if (['Edit', 'MultiEdit', 'Write', 'NotebookEdit'].includes(t)) return [t === 'Write' ? 'Write a file' : 'Edit a file', input.file_path || input.notebook_path];
  if (t === 'WebFetch') return ['Open a web page', input.url];
  if (t === 'WebSearch') return ['Search the web', input.query];
  if (t === 'ExitPlanMode') return ['Start on its plan', input.plan];
  if (t.startsWith('mcp__')) { const p = t.split('__'); return [`Use ${p[2] || t} (${p[1] || 'tool'})`, JSON.stringify(input).slice(0, 300)]; }
  return [`Use ${t}`, JSON.stringify(input).slice(0, 300)];
}

function lastQuestion(msg) {
  const lines = String(msg || '').split('\n').map((l) => l.trim()).filter(Boolean);
  const q = lines.reverse().find((l) => l.includes('?'));
  return clip(q || lines[0] || '', 300);
}

function json(res, code, o) { res.writeHead(code, { 'Content-Type': 'application/json' }); res.end(JSON.stringify(o)); }

function ask(j) {
  const t = now();
  const event = j.event || '';
  const key = String(j.session || 'default').replace(/[^A-Za-z0-9-]/g, '').slice(0, 64);
  const project = clip(j.project || 'Claude', 40);
  const short = seen(key, project);

  if (event === 'Stop') {
    // Every reply Claude finishes goes on the phone's Recent chats.
    const text = excerpt(message(j.message), CHAT_TEXT);
    if (text) {
      const before = (state.chats || []).find((x) => x.session === short);
      const topic = clip(String(j.topic || '').replace(/[<>]/g, ' ').trim(), 70) || (before && before.topic) || undefined;
      const tokens = Number.isFinite(j.tokens) && j.tokens > 0 ? Math.round(j.tokens) : (before && before.tokens) || undefined;
      const c = { session: short, project, text, at: t, asking: lastQuestion(j.message).includes('?'), topic, tokens };
      // Three days (DeskChat.window), so a daily scheduled task is seen running again.
      state.chats = (state.chats || []).filter((x) => x.session !== short && t - x.at < 3 * 24 * 3600).concat([c])
        .sort((a, b) => b.at - a.at).slice(0, CHAT_KEEP);
      save(); dirty = true;
    }
    const i = state.queue.findIndex((q) => !q.session || q.session === short);
    if (i >= 0) {
      const q = state.queue.splice(i, 1)[0]; save(); dirty = true;
      return { state: 'reply', text: q.text, source: 'queue' };
    }
  }
  if (!state.device || !pairing() || !ckKey()) return { pass: true };
  if (!away()) {
    // You're at the PC: no alert, but the session listens so a reply from the phone goes straight in.
    // Touching the PC hands it back to the terminal (tick).
    if (event !== 'Stop' || j.review) return { pass: true };
    const id = newID();
    open.set(id, { ask: { id, session: short, project, kind: 'question', title: 'Claude is done', detail: message(j.message) || undefined, at: t },
      key, event, polled: t, answer: null, quiet: true });
    dirty = true;
    return { id, wait: 12 * 3600 };
  }

  const id = newID();
  let o, wait = 3600;
  if (event === 'PermissionRequest') {
    const [title, detail] = permissionText(j.tool, j.input || {});
    o = { ask: { id, session: short, project, kind: 'permission', title, detail: detail ? excerpt(detail, 2000) : undefined, canAlways: !!j.always, at: t } };
    alert(`${project}: ${title}?`, 'On your PC. Tap to see what it wants to do, then Allow or Deny.', j.always ? 'APPROVE_ALWAYS' : 'APPROVE', true, { ask: id, session: short }, short);
  } else if (event === 'Stop' && j.review && Array.isArray(j.review.files) && j.review.files.length) {
    const r = j.review;
    const files = r.files.slice(0, 60).map((f) => ({ path: String(f.path).slice(0, 300), status: String(f.status || 'M').slice(0, 1), added: f.added | 0, removed: f.removed | 0 }));
    const add = files.reduce((a, f) => a + f.added, 0), rem = files.reduce((a, f) => a + f.removed, 0);
    const tests = ['passed', 'failed'].includes(r.tests) ? r.tests : undefined;
    const line = [`${files.length} file${files.length === 1 ? '' : 's'}`, `+${add} −${rem}`].concat(tests ? [`tests ${tests}`] : []).join(' · ');
    let diff = String(r.diff || ''); const truncated = Buffer.byteLength(diff) > 60000; if (truncated) diff = Buffer.from(diff).subarray(0, 60000).toString('utf8');
    reviews = reviews.filter((x) => x.id !== id).concat([{ id, project, branch: r.branch || undefined, files, diff, truncated, tests,
      testCommand: r.testCommand ? clip(r.testCommand, 120) : undefined, summary: r.summary ? clip(r.summary, 600) : undefined, at: t }]).slice(-3);
    const p = pairing(); if (p) ckSave(`vp-${p.room}`, seal({ type: 'reviews', reviews }, p));
    o = { ask: { id, session: short, project, kind: 'review', title: 'Review changes', detail: line, at: t } };
    wait = 12 * 3600;
    alert(`${project} (PC): review Claude's changes`, `${line}. Commit, ask for changes, or discard.`, 'REVIEW', false, { ask: id, session: short }, short);
  } else if (event === 'Stop') {
    const q = lastQuestion(j.message);
    const asking = q.includes('?');
    o = { ask: { id, session: short, project, kind: 'question', title: asking ? 'Claude asks' : 'Claude is done', detail: message(j.message) || q || undefined, at: t } };
    wait = 12 * 3600;
    if (asking || doneAlerts()) alert(`${project} (PC): ${o.ask.title}`, asking ? 'Claude has a question. Reply here and it carries on.' : 'Reply here to give it the next step.', 'REPLY', asking, { ask: id, session: short }, short);
  } else if (event === 'PreToolUse') {
    const qs = (j.questions || []).filter((q) => q && q.question);
    if (!qs.length) return { pass: true };
    o = { ask: { id, session: short, project, kind: 'choice', title: 'Claude asks', detail: excerpt(qs[0].question, 2000), options: qs[0].options || [], at: t }, questions: qs };
    alert(`${project} (PC): Claude asks`, `Claude has a question with ${(qs[0].options || []).length} choices. Reply with a number.`, 'REPLY', true, { ask: id, session: short }, short);
  } else {
    return { pass: true };
  }
  Object.assign(o, { key, event, polled: t, answer: null });
  open.set(id, o);
  dirty = true;
  return { id, wait };
}

function choose(text, options) {
  const t = String(text).trim();
  const n = parseInt(t, 10);
  if (String(n) === t && n >= 1 && n <= options.length) return options[n - 1];
  const hit = options.find((o) => o.toLowerCase() === t.toLowerCase()) || options.find((o) => o.toLowerCase().startsWith(t.toLowerCase()));
  return hit || t;
}

function waitFor(q) {
  const o = open.get(q.id);
  if (!o) return { state: 'pass' };
  if (q.timeout) { open.delete(q.id); dirty = true; return { state: 'pass' }; }
  if (!o.answer) { o.polled = now(); return { state: 'pending' }; }
  open.delete(q.id); dirty = true;
  const a = o.answer;
  const wire = { state: a.state };
  if (a.text) wire.text = a.text;
  if (o.source) wire.source = o.source;
  if (o.event === 'PermissionRequest' && a.state === 'reply') return { state: 'deny', text: a.text };
  if (o.event === 'PreToolUse' && a.state === 'reply') {
    const parts = a.text.split(';').map((s) => s.trim());
    wire.answers = {};
    o.questions.forEach((item, i) => { wire.answers[item.question] = choose(parts[i] || parts[0] || a.text, item.options || []); });
  }
  return wire;
}

// A note from the phone (or the watch).
function phone(n) {
  for (const k of ['device']) if (n[k] && state[k] !== n[k]) { state[k] = n[k]; save(); }
  if (!n.action || (n.to || 'mac') !== 'pc' || now() - n.at > 120) return;
  const t = now();
  if (n.action === 'queue') {
    const text = String(n.text || '').trim().slice(0, 2000);
    if (!text) return;
    const target = n.session || null;
    const stop = [...open.entries()].find(([, o]) => o.event === 'Stop' && !o.answer && (!target || o.ask.session === target));
    if (stop) { stop[1].answer = { state: 'reply', text }; stop[1].source = 'queue'; }
    else { state.queue.push({ id: newID(), session: target || undefined, text, at: t }); state.queue = state.queue.slice(-10); save(); }
    dirty = true; return;
  }
  if (n.action === 'unqueue' && n.ask) { state.queue = state.queue.filter((q) => q.id !== n.ask); save(); dirty = true; return; }
  if (n.action === 'stop' && !n.ask && n.session) { const s = sessions.get(n.session); if (s) halt(s.key); return; }
  const o = n.ask && open.get(n.ask);
  if (!o || o.answer) return;
  const act = n.action;
  const kind = o.ask.kind;
  if (kind === 'permission') {
    if (['allow', 'always', 'deny', 'stop'].includes(act)) o.answer = { state: act };
    else if (act === 'reply' && n.text) o.answer = { state: 'reply', text: String(n.text).slice(0, 2000) };
  } else if (kind === 'review') {
    if (['commit', 'discard'].includes(act)) o.answer = { state: act };
    else if (act === 'reply' && n.text) o.answer = { state: 'reply', text: String(n.text).slice(0, 2000) };
    else if (['stop', 'deny'].includes(act)) o.answer = { state: 'pass' };
  } else {
    if (act === 'reply' && n.text) o.answer = { state: 'reply', text: String(n.text).slice(0, 2000) };
    else if (['stop', 'deny'].includes(act)) o.answer = { state: 'pass' };
  }
  dirty = true;
}

function halt(key) {
  const dir = path.join(HOME, 'Halt');
  fs.mkdirSync(dir, { recursive: true });
  fs.writeFileSync(path.join(dir, key), 'stop');
  for (const o of open.values()) if (o.key === key && !o.answer) o.answer = { state: 'stop' };
  dirty = true;
}

function deskNote() {
  const t = now();
  const live = {};
  for (const [s, v] of sessions) if (t - v.at < 3600) live[s] = v.project;
  return {
    type: 'desk', at: t, machine: 'pc', via: 'cloud',
    asks: fitAsks([...open.values()].filter((o) => !o.answer && !o.quiet).map((o) => o.ask)),
    queue: state.queue.slice(-4).map((q) => ({ ...q, text: clip(q.text, 160) })),
    jobs: [], sessions: live,
    listening: [...open.values()].filter((o) => o.event === 'Stop' && !o.answer).map((o) => o.ask.session),
    recent: (state.chats || []).filter((c) => t - c.at < 3 * 24 * 3600),
  };
}

async function postDesk() {
  const p = pairing();
  if (!p || !ckKey() || !dirty) return;
  const n = deskNote();
  const sig = JSON.stringify({ ...n, at: 0 });
  // Something changed for the phone, or a heartbeat every 10 minutes so it knows the PC is still here.
  if (sig === lastPosted && now() - lastPostedAt < 600) { dirty = false; return; }
  dirty = false;
  if (await ckSave(`dp-${p.room}`, seal(n, p))) { lastPosted = sig; lastPostedAt = now(); } else dirty = true;
}

let polling = false, lastPoll = 0;
async function pollPhone() {
  const p = pairing();
  const fast = [...open.values()].some((o) => !o.answer);
  if (!p || polling || now() - lastPoll < (fast ? 2 : 8)) return;
  polling = true; lastPoll = now();
  try {
    for (const k of ckEnvs()) {
    const recs = await ckFetch([`p-${p.room}`, `pw-${p.room}`], k);
    if (!recs) continue;
    for (const slot of ['p', 'pw']) {
      let box; try { box = JSON.parse(recs[`${slot}-${p.room}`] || '{"seq":0,"notes":[]}'); } catch { continue; }
      const sk = k.env === 'development' ? slot : `${k.env}:${slot}`;
      const seenSeq = state.seen[sk] || 0;
      const items = seenSeq > box.seq ? box.notes : box.notes.filter((x) => x.s > seenSeq);
      if (box.seq !== seenSeq) { state.seen[sk] = box.seq; save(); }
      for (const n of items.map((x) => unseal(x.n, p)).filter((n) => n && n.type === 'phone').sort((a, b) => a.at - b.at)) phone(n);
    }
    }
  } finally { polling = false; }
}

// Sessions the halt hook has seen (it leaves a file per session in Seen/, touched on every tool call).
let lastSeenScan = 0;
function scanSeen() {
  const t = now();
  if (t - lastSeenScan < 5) return;
  lastSeenScan = t;
  const dir = path.join(HOME, 'Seen');
  let names = [];
  try { names = fs.readdirSync(dir); } catch { return; }
  for (const sid of names) {
    try {
      const f = path.join(dir, sid), st = fs.statSync(f);
      if (t - st.mtimeMs / 1000 > 3600) { fs.unlinkSync(f); continue; }
      const s = sessions.get(shortID(sid));
      const proj = clip(fs.readFileSync(f, 'utf8') || 'Claude', 40);
      if (s.project !== proj) dirty = true;
      s.project = proj; s.at = Math.max(s.at, st.mtimeMs / 1000);
    } catch {}
  }
}

function tick() {
  const t = now();
  scanSeen();
  // Back at the PC: anything still open goes back to the terminal.
  if (idle < 2 && !process.env.GREMLETS_FORCE_AWAY) {
    for (const o of open.values()) if (!o.answer && t - o.ask.at > 3) { o.answer = { state: 'pass' }; dirty = true; }
  }
  for (const [id, o] of open) if (t - o.polled > 30) { open.delete(id); dirty = true; }
  pollPhone().catch(() => {});
  postDesk().catch(() => {});
}

// ---------------------------------------------------------------------------------------------------------------
// The local server (127.0.0.1 only; the hook needs the X-Gremlets header, so a web page can't call it)

function serve() {
  const server = http.createServer((req, res) => {
    if (req.headers['x-gremlets'] !== '1') return json(res, 403, { ok: false });
    const url = new URL(req.url, 'http://127.0.0.1');
    const q = Object.fromEntries(url.searchParams);
    let body = '';
    req.on('data', (c) => { body += c; if (body.length > 2e6) req.destroy(); });
    req.on('end', () => {
      let j = {}; try { j = body ? JSON.parse(body) : {}; } catch {}
      switch (url.pathname) {
        case '/desk/ask': return json(res, 200, ask(j));
        case '/desk/wait': return json(res, 200, waitFor(q));
        case '/seen': seen(String(j.session || '').replace(/[^A-Za-z0-9-]/g, '').slice(0, 64) || 'default', clip(j.project || 'Claude', 40)); return json(res, 200, { ok: true });
        case '/status': return json(res, 200, {
          ok: true, paired: !!pairing(), cloud: !!ckKey(), cloudError: ckError, pushKey: !!bearer(), phone: !!state.device,
          pushError: state.lastAlertError, idle, away: away(), open: [...open.values()].filter((o) => !o.answer).length,
          sessions: Object.fromEntries([...sessions].map(([s, v]) => [s, v.project])), queue: state.queue.length,
        });
        default: return json(res, 404, { ok: false });
      }
    });
  });
  server.on('error', (e) => { log('server', e.message); process.exit(1); });
  server.listen(PORT, '127.0.0.1', () => log(`Gremlets for Windows on 127.0.0.1:${PORT}`));
}

if (require.main === module) {
  watchIdle();
  serve();
  setInterval(tick, 1000);
}

module.exports = { seal, unseal, choose, permissionText, lastQuestion, excerpt, message, ask, waitFor, phone, deskNote, state, open };
