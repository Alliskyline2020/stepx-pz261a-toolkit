#!/system/bin/sh
# Diagnose GMS/USER-APP install state: who crashed, is gms running, are account types registered?
echo "== crash process (headers + first lines) =="
logcat -d -b crash -v brief 2>/dev/null | grep -E '^--------- beginning|Process:|FATAL EXCEPTION|Caused by|^[EW]/AndroidRuntime.*(Exception|Error)' | tail -15
echo "== processes =="
ps -A -o PID,USER,NAME 2>/dev/null | grep -E 'gms|vending|gsf' | head -10
echo "== gms flags =="
dumpsys package com.google.android.gms 2>/dev/null | grep -E 'stopped=|notLaunched=|enabled=' | head -2
dumpsys package com.android.vending 2>/dev/null | grep -E 'stopped=|notLaunched=|enabled=' | head -2
echo "== account types on device =="
dumpsys account 2>/dev/null | grep -iE 'type=com.google|Accounts:|Account \{' | head -10
echo "== does Settings show a Google entry? (query authenticators) =="
cmd package query-services --brief -a android.accounts.AccountAuthenticator 2>/dev/null | grep -i google || echo "  no google AccountAuthenticator service registered"
echo "== vending activities stack =="
dumpsys activity activities 2>/dev/null | grep -E 'Hist #|ActivityRecord.*(vending|gms)' | head -10
echo "== recent vending/gms log errors =="
logcat -d -v brief 2>/dev/null | grep -iE 'gms|vending' | grep -E ' [EW]/' | tail -20
