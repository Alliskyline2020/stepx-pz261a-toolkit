#!/system/bin/sh
# Read-only probe: zygote-domain process (entered via toolbox_exec -> openclaw_file node) opening /dev/uhid
R=/mnt/openclaw/rootfs
cat > $R/tmp/uhid_probe.js <<'EOF'
const fs = require('fs');
try { const fd = fs.openSync('/dev/uhid', 'r+'); console.log('uhid_open_rc=0 fd=' + fd); fs.closeSync(fd); }
catch (e) { console.log('uhid_open_err=' + e.message); }
const st = fs.readFileSync('/proc/self/status', 'utf8').split('\n').filter(l => /^(Uid|Gid|CapEff|CapBnd|CapPrm)/.test(l)).join(' | ');
console.log(st);
try { console.log('selinux=' + fs.readFileSync('/proc/self/attr/current', 'utf8').trim()); } catch (e) { console.log('selinux=read_err'); }
EOF
chown 0:0 $R/tmp/uhid_probe.js; chmod 644 $R/tmp/uhid_probe.js; chcon u:object_r:openclaw_file:s0 $R/tmp/uhid_probe.js 2>/dev/null
echo "== via runcon zygote + chroot + node =="
runcon u:r:zygote:s0 /system/bin/chroot $R /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin /usr/local/bin/node /tmp/uhid_probe.js 2>&1
echo "== control: same without runcon (ksu domain) =="
/system/bin/chroot $R /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin /usr/local/bin/node /tmp/uhid_probe.js 2>&1
echo "== AVC (last 60s) =="
dmesg 2>/dev/null | grep -iE 'avc:.*(uhid|zygote|openclaw)' | tail -6
rm -f $R/tmp/uhid_probe.js
