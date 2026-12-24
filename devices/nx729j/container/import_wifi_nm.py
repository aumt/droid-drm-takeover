#!/usr/bin/env python3
"""Read Android WifiConfigStore.xml on stdin and write NetworkManager keyfiles.
Prints only SSID names (no secrets)."""
import sys, os, uuid, xml.etree.ElementTree as ET

D = "/etc/NetworkManager/system-connections"
os.makedirs(D, exist_ok=True)

def clean(s):
    if s is None:
        return None
    s = s.strip()
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        s = s[1:-1]
    return s

try:
    root = ET.fromstring(sys.stdin.buffer.read())
except Exception as e:
    print("parse error:", e)
    sys.exit(1)

count = 0
for cfg in root.iter():
    if cfg.tag != "WifiConfiguration" and cfg.tag != "Network":
        continue
    vals = {}
    for st in cfg.iter("string"):
        n = st.attrib.get("name")
        if n in ("SSID", "PreSharedKey", "KeyMgmt", "WepKey"):
            vals[n] = clean(st.text)
    ssid = vals.get("SSID")
    km = vals.get("KeyMgmt") or ""
    psk = vals.get("PreSharedKey")
    if not ssid or not psk:
        continue
    if km and "WPA-PSK" not in km and "WPA2-PSK" not in km:
        continue
    safe = "".join(c if c.isalnum() or c in "-_." else "_" for c in ssid)
    path = os.path.join(D, "android-" + safe + ".nmconnection")
    data = f"""[connection]
id={ssid}
uuid={uuid.uuid4()}
type=wifi
interface-name=wlan0

[wifi]
mode=infrastructure
ssid={ssid}
powersave=2

[wifi-security]
key-mgmt=wpa-psk
psk={psk}

[ipv4]
method=auto

[ipv6]
method=auto
"""
    with open(path, "w") as f:
        f.write(data)
    os.chmod(path, 0o600)
    print("imported SSID:", ssid, "->", os.path.basename(path))
    count += 1
if count == 0:
    print("no WPA-PSK networks imported")
