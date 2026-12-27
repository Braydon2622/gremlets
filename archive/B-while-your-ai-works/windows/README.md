# Gremlets for Windows

Answer Claude Code on your PC from the same iPhone (and Apple Watch) as the Mac: permission prompts, questions,
multiple-choice picks, and a review of what Claude changed (Commit / Ask for changes / Discard), once you've been
away from the PC for 5 minutes. Touch the PC again and everything goes back to the terminal.

Needs Node.js 18 or newer. No other installs.

## Set up

1. On the Mac: Gremlets menu → iPhone Widget → **Copy Pairing Code for Your PC**.
2. On the PC, in this folder:

   ```powershell
   powershell -ExecutionPolicy Bypass -File install.ps1 -Code <paste the code>
   ```

3. Put the keys in `%USERPROFILE%\.gremlets` (not under AppData: packaged apps such as the Claude desktop app see a private copy of it):
   - `Push\AuthKey_<KEYID>.p8`: the same Apple push key as the Mac's.
   - `CloudKit\eckey.pem` and `CloudKit\keyid.txt`: the CloudKit server-to-server key (the Mac's is in
     `~/Library/Application Support/Gremlets/CloudKit`).
4. Open Gremlets on the iPhone once, so the PC learns where to send alerts.

`install.ps1 -Remove` turns it off (stops the helper, removes the Startup entry and the hooks).

The phone buzzes for questions, approvals and reviews. A plain "Claude is done" waits quietly under Finished in the
app; to get an alert for those too, put the word `on` in `%USERPROFILE%\.gremlets\done-alerts.txt`.

## What's where

- `gremlets-pc.js`: the helper. It runs in the background from the Startup folder and listens on 127.0.0.1:47921.
  Its log is `%USERPROFILE%\.gremlets\gremlets-pc.log`.
- `gremlets-gate.js`: the Claude Code hook (the PC twin of `scripts/gremlet-phone-gate`).
- `hooks.js`: adds and removes the hooks in `~/.claude/settings.json`, keeping a backup.

Check it: `Invoke-RestMethod -Method Post http://127.0.0.1:47921/status -Headers @{'X-Gremlets'='1'}`
