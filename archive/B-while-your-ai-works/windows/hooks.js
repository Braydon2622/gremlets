#!/usr/bin/env node
// Adds (or with --remove, takes out) the Gremlets hooks in Claude Code's user settings (~/.claude/settings.json).
// A backup of the old file is kept beside it. Usage: node hooks.js <path to gremlets-gate.js> [--remove]
'use strict';
const fs = require('fs');
const path = require('path');
const os = require('os');

const gate = (process.argv[2] || '').replace(/\\/g, '/');
const remove = process.argv.includes('--remove');
const file = path.join(os.homedir(), '.claude', 'settings.json');
let s = {};
try { s = JSON.parse(fs.readFileSync(file, 'utf8')); } catch {}
if (fs.existsSync(file)) fs.copyFileSync(file, `${file}.before-gremlets-${Date.now()}`);

const mine = (h) => (h.hooks || []).some((x) => String(x.command || '').includes('gremlets-gate.js'));
s.hooks = s.hooks || {};
for (const ev of Object.keys(s.hooks)) {
  s.hooks[ev] = (s.hooks[ev] || []).filter((h) => !mine(h));
  if (!s.hooks[ev].length) delete s.hooks[ev];
}
if (!remove) {
  const cmd = (arg) => `node "${gate}"${arg ? ' ' + arg : ''}`;
  const add = (ev, entry) => { (s.hooks[ev] = s.hooks[ev] || []).push(entry); };
  add('PermissionRequest', { hooks: [{ type: 'command', command: cmd(), timeout: 3600 }] });
  add('Stop', { hooks: [{ type: 'command', command: cmd(), timeout: 43200 }] });
  add('PreToolUse', { matcher: 'AskUserQuestion', hooks: [{ type: 'command', command: cmd(), timeout: 3600 }] });
  add('PreToolUse', { matcher: '*', hooks: [{ type: 'command', command: cmd('halt'), timeout: 5 }] });
}
if (!Object.keys(s.hooks).length) delete s.hooks;
fs.mkdirSync(path.dirname(file), { recursive: true });
fs.writeFileSync(file, JSON.stringify(s, null, 2) + '\n');
console.log(remove ? 'Removed the Gremlets hooks from' : 'Added the Gremlets hooks to', file);
