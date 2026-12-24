#!/bin/bash
# Ensure the native Plasma panel battery widget exists and shows percentage.
# Runs as armada in the Plasma session; expects DBUS_SESSION_BUS_ADDRESS etc.
JS='
var ps = panels();
if (ps.length === 0) {
  print("no-panel");
} else {
  var p = ps[0];
  var ws = p.widgets();
  var w = null;
  for (var i = 0; i < ws.length; i++) {
    if (ws[i].type === "org.kde.plasma.battery") { w = ws[i]; break; }
  }
  if (w === null) {
    w = p.addWidget("org.kde.plasma.battery");
  }
  if (w !== null) {
    w.currentConfigGroup = ["General"];
    w.writeConfig("showPercentage", true);
    print("battery-ok id=" + w.id);
  } else {
    print("battery-add-failed");
  }
}
'
for i in $(seq 1 40); do
  out=$(qdbus-qt6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript "$JS" 2>/dev/null)
  echo "$out"
  case "$out" in
    *battery-ok*) exit 0 ;;
  esac
  sleep 0.5
done
exit 1
