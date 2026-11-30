#!/system/bin/sh
# Read-only probe: can a process in the zygote SELinux domain open /dev/uhid? (uses runcon; no persistent change)
echo "== ksu domain baseline =="
id; cat /proc/self/attr/current
echo "== runcon -> zygote domain: id + open /dev/uhid =="
runcon u:r:zygote:s0 /system/bin/sh -c 'id; cat /proc/self/attr/current; exec 3<>/dev/uhid; echo "uhid_open_rc=$?"; exec 3>&-; echo cap $(grep CapEff /proc/self/status)' 2>&1
echo "== runcon -> system_app (control) =="
runcon u:r:system_app:s0 /system/bin/sh -c 'cat /proc/self/attr/current; exec 3<>/dev/uhid; echo "uhid_open_rc=$?"' 2>&1
echo "== runcon -> shell (control) =="
runcon u:r:shell:s0 /system/bin/sh -c 'cat /proc/self/attr/current; exec 3<>/dev/uhid; echo "uhid_open_rc=$?"' 2>&1
echo "== can zygote domain setuid to 2000 + setgid 3011 (drop to shell-like identity)? =="
runcon u:r:zygote:s0 /system/bin/sh -c 'cat /proc/self/status | grep -E "^(Uid|Gid|CapEff|CapBnd)"' 2>&1
echo "== AVC denials from the last minute =="
dmesg 2>/dev/null | grep -iE 'avc:.*(denied|granted).*(uhid|zygote)' | tail -5
