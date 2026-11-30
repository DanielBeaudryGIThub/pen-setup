#!/usr/bin/env bash
# OmaPenDriver — remove the plugin, daemon, CLI and service.
#
# The saved config (~/.config/oma-pen/config.json) is kept unless you pass
# --purge, so a reinstall keeps your button maps, app rules, tip curve and
# active area.
set -euo pipefail

PLUGIN_ID="oma-pen-driver"
MENU_KEY="omapen"
LEGACY_IDS=("pen-setup" "dbeaudry.pensetup")
LEGACY_MENU_KEY="pensetup"
SHELL_JSON="$HOME/.config/omarchy/shell.json"
PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1

echo "OmaPenDriver — uninstalling"

systemctl --user disable --now oma-pen.service >/dev/null 2>&1 || true
systemctl --user disable --now wacom-pen.service >/dev/null 2>&1 || true
rm -f "$HOME/.config/systemd/user/oma-pen.service" \
      "$HOME/.config/systemd/user/wacom-pen.service"
systemctl --user daemon-reload

rm -rf "$HOME/.config/omarchy/plugins/$PLUGIN_ID"
for legacy in "${LEGACY_IDS[@]}"; do
  rm -rf "$HOME/.config/omarchy/plugins/$legacy"
done
rm -f "$HOME/.local/bin/oma-pen-daemon.py" "$HOME/.local/bin/oma-pen-ctl" \
      "$HOME/.local/bin/wacom-pen-daemon.py" "$HOME/.local/bin/wacom-pen-ctl"

UDEV_RULE_DST="/etc/udev/rules.d/70-oma-pen.rules"
MODULE_CONF_DST="/etc/modules-load.d/oma-pen.conf"
OLD_UDEV="/etc/udev/rules.d/70-wacom-pen.rules"
OLD_MODULE="/etc/modules-load.d/wacom-pen.conf"
if [ -f "$UDEV_RULE_DST" ] || [ -f "$MODULE_CONF_DST" ] \
   || [ -f "$OLD_UDEV" ] || [ -f "$OLD_MODULE" ]; then
  if [ -t 0 ] && command -v sudo >/dev/null 2>&1; then
    sudo rm -f "$UDEV_RULE_DST" "$MODULE_CONF_DST" "$OLD_UDEV" "$OLD_MODULE"
    sudo udevadm control --reload-rules >/dev/null 2>&1 || true
    sudo udevadm trigger --action=change --subsystem-match=input >/dev/null 2>&1 || true
    echo "  removed the tablet udev and module-load rules"
  else
    echo "  kept the tablet udev/module-load rules; remove them with:"
    echo "    sudo rm -f $UDEV_RULE_DST $MODULE_CONF_DST $OLD_UDEV $OLD_MODULE"
  fi
fi

if [ "$PURGE" = 1 ]; then
  rm -rf "$HOME/.config/oma-pen" "$HOME/.config/wacom-pen"
  echo "  removed saved config"
else
  echo "  kept saved config: ~/.config/oma-pen/config.json"
fi

if [ -f "$SHELL_JSON" ]; then
  python3 - "$SHELL_JSON" "$PLUGIN_ID" "${LEGACY_IDS[@]}" <<'PY'
import json, sys

path, plugin, *legacy = sys.argv[1:]
with open(path) as fh:
    data = json.load(fh)
layout = data.get("bar", {}).get("layout", {})
removed = False
for side in ("left", "center", "centerBegin", "centerEnd", "right"):
    entries = layout.get(side) or []
    kept = [e for e in entries
            if not (isinstance(e, dict) and e.get("id") in [plugin, *legacy])]
    if len(kept) != len(entries):
        layout[side] = kept
        removed = True
if removed:
    with open(path, "w") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
    print("  removed the bar entry")
else:
    print("  no bar entry to remove")
PY
fi

echo "  (the '$MENU_KEY' / '$LEGACY_MENU_KEY' row in omarchy-menu.jsonc was left in place — delete it by hand if you want it gone)"

if command -v omarchy >/dev/null 2>&1; then
  omarchy restart shell >/dev/null 2>&1 || true
fi

echo "Done."
