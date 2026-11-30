#!/usr/bin/env bash
# OmaPenDriver — install / restore into the current Omarchy session.
#
# Copies the bar plugin, the pen daemon, the CLI, the systemd unit and the
# default config, then wires the widget into the bar and the main menu.
# Safe to run again: existing config and bar layout entries are preserved.
#
# Upgrading from the old "Pen Setup" release (1.x) is handled in place: the
# saved config, the plugin id, the bar entry, the menu row and the systemd
# unit are all migrated to the OmaPenDriver names.
set -euo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ID="oma-pen-driver"
MENU_KEY="omapen"
# Plugin ids used by older releases, removed/migrated on install.
LEGACY_IDS=("pen-setup" "dbeaudry.pensetup")
LEGACY_MENU_KEY="pensetup"
SHELL_JSON="$HOME/.config/omarchy/shell.json"
MENU_FILE="$HOME/.config/omarchy/extensions/omarchy-menu.jsonc"
UDEV_RULE_SRC="$HERE/files/etc/udev/rules.d/70-oma-pen.rules"
UDEV_RULE_DST="/etc/udev/rules.d/70-oma-pen.rules"
MODULE_CONF_SRC="$HERE/files/etc/modules-load.d/oma-pen.conf"
MODULE_CONF_DST="/etc/modules-load.d/oma-pen.conf"

say() { printf '  %s\n' "$*"; }

echo "OmaPenDriver — installing from $HERE"

# --- requirements ---------------------------------------------------------
if ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: python3 is required." >&2
  exit 1
fi
if ! python3 -c 'import evdev' >/dev/null 2>&1; then
  echo "ERROR: the python 'evdev' module is required." >&2
  echo "       Install it with:  sudo pacman -S python-evdev" >&2
  exit 1
fi

# --- migrate from Pen Setup 1.x -------------------------------------------
# Stop the old unit before replacing its files, so the daemon releases the
# tablet (which also clears any held button) instead of being killed mid-grab.
if systemctl --user list-unit-files wacom-pen.service >/dev/null 2>&1 \
   && systemctl --user cat wacom-pen.service >/dev/null 2>&1; then
  systemctl --user disable --now wacom-pen.service >/dev/null 2>&1 || true
  say "stopped the old wacom-pen.service"
fi
rm -f "$HOME/.config/systemd/user/wacom-pen.service"

if [ -d "$HOME/.config/wacom-pen" ] && [ ! -e "$HOME/.config/oma-pen" ]; then
  mv "$HOME/.config/wacom-pen" "$HOME/.config/oma-pen"
  say "moved the saved config to ~/.config/oma-pen/config.json"
fi

for legacy in "${LEGACY_IDS[@]}"; do
  if [ -d "$HOME/.config/omarchy/plugins/$legacy" ]; then
    rm -rf "$HOME/.config/omarchy/plugins/$legacy"
    say "removed the old plugin folder ($legacy)"
  fi
done

rm -f "$HOME/.local/bin/wacom-pen-daemon.py" "$HOME/.local/bin/wacom-pen-ctl"

# --- files ----------------------------------------------------------------
install -d "$HOME/.local/bin" \
           "$HOME/.config/omarchy/plugins/$PLUGIN_ID" \
           "$HOME/.config/systemd/user" \
           "$HOME/.config/oma-pen"

install -m 755 "$HERE/files/.local/bin/oma-pen-daemon.py" "$HOME/.local/bin/oma-pen-daemon.py"
install -m 755 "$HERE/files/.local/bin/oma-pen-ctl"       "$HOME/.local/bin/oma-pen-ctl"
install -m 644 "$HERE/files/.config/omarchy/plugins/$PLUGIN_ID/manifest.json" \
               "$HOME/.config/omarchy/plugins/$PLUGIN_ID/manifest.json"
install -m 644 "$HERE/files/.config/omarchy/plugins/$PLUGIN_ID/Panel.qml" \
               "$HOME/.config/omarchy/plugins/$PLUGIN_ID/Panel.qml"
install -m 644 "$HERE/files/.config/systemd/user/oma-pen.service" \
               "$HOME/.config/systemd/user/oma-pen.service"

if [ -f "$HOME/.config/oma-pen/config.json" ]; then
  say "kept existing config: ~/.config/oma-pen/config.json"
else
  install -m 644 "$HERE/files/.config/oma-pen/config.json" "$HOME/.config/oma-pen/config.json"
  say "installed default config: ~/.config/oma-pen/config.json"
fi

# --- device permissions ---------------------------------------------------
# Arch keeps /dev/input/event* in the input group and /dev/uinput root-only,
# so the user service can neither see a tablet nor create its virtual devices.
# A udev rule granting uaccess to the active seat user fixes both without a
# logout (and without adding the user to the input group). The uinput module
# is not loaded by default, so it is placed in modules-load.d too.
SUDO=()
if command -v sudo >/dev/null 2>&1; then
  if [ -t 0 ]; then
    SUDO=(sudo)
  elif sudo -n true >/dev/null 2>&1; then
    SUDO=(sudo -n)
  fi
fi

install_root_file() {
  local src="$1"
  local dst="$2"
  local label="$3"
  [ -f "$src" ] || return 0
  if [ -f "$dst" ] && cmp -s "$src" "$dst"; then
    say "$label already installed: $dst"
    return 0
  fi
  if [ ${#SUDO[@]} -eq 0 ]; then
    say "SKIPPED $label: sudo is needed to install $dst"
    say "run: sudo install -m 644 '$src' '$dst'"
    return 0
  fi
  say "installing $label"
  if ! "${SUDO[@]}" install -m 644 "$src" "$dst"; then
    echo "WARNING: could not install $dst" >&2
  fi
}

install_device_access() {
  install_root_file "$UDEV_RULE_SRC" "$UDEV_RULE_DST" "the tablet udev rule"
  install_root_file "$MODULE_CONF_SRC" "$MODULE_CONF_DST" "the uinput module-load rule"
  # The 1.x rules only differ in their file names; drop them once the new
  # ones are in place so a machine never carries both.
  if [ ${#SUDO[@]} -gt 0 ] && [ -f "$UDEV_RULE_DST" ]; then
    if [ -f /etc/udev/rules.d/70-wacom-pen.rules ]; then
      "${SUDO[@]}" rm -f /etc/udev/rules.d/70-wacom-pen.rules >/dev/null 2>&1 || true
      say "removed the old 70-wacom-pen.rules"
    fi
    if [ -f /etc/modules-load.d/wacom-pen.conf ]; then
      "${SUDO[@]}" rm -f /etc/modules-load.d/wacom-pen.conf >/dev/null 2>&1 || true
      say "removed the old wacom-pen.conf module rule"
    fi
  fi
  if [ ${#SUDO[@]} -eq 0 ]; then
    say "then: sudo modprobe uinput"
    say "and:  sudo udevadm control --reload-rules && sudo udevadm trigger --action=change --subsystem-match=input"
    return 0
  fi
  say "loading the uinput module (sudo password may be required once)"
  "${SUDO[@]}" modprobe uinput >/dev/null 2>&1 || true
  "${SUDO[@]}" udevadm control --reload-rules >/dev/null 2>&1 || true
  "${SUDO[@]}" udevadm trigger --action=change --subsystem-match=input >/dev/null 2>&1 || true
  "${SUDO[@]}" udevadm trigger --action=change --name-match=/dev/uinput >/dev/null 2>&1 || true
}

install_device_access

# --- bar widget -----------------------------------------------------------
if [ -f "$SHELL_JSON" ]; then
  python3 - "$SHELL_JSON" "$PLUGIN_ID" "${LEGACY_IDS[@]}" <<'PY'
import json, sys

path, plugin, *legacy = sys.argv[1:]
with open(path) as fh:
    data = json.load(fh)
layout = data.setdefault("bar", {}).setdefault("layout", {})
changed = False
for side in ("left", "center", "centerBegin", "centerEnd", "right"):
    entries = layout.get(side) or []
    rebuilt = []
    side_changed = False
    for e in entries:
        if isinstance(e, dict) and e.get("id") in legacy:
            # Drop the old id; keep the widget's position on the right side.
            if side == "right":
                rebuilt.append({"id": plugin})
            side_changed = True
            continue
        rebuilt.append(e)
    if side_changed:
        layout[side] = rebuilt
        changed = True
        print(f"  migrated the old bar entry on {side}")
right = layout.setdefault("right", [])
if not any(isinstance(e, dict) and e.get("id") == plugin for e in right):
    right.append({"id": plugin})
    changed = True
    print(f"  added {plugin} to the bar (right side)")
if changed:
    with open(path, "w") as fh:
        json.dump(data, fh, indent=2)
        fh.write("\n")
PY
else
  say "no shell.json found — add { \"id\": \"$PLUGIN_ID\" } to bar.layout.right yourself"
fi

# --- main menu entry ------------------------------------------------------
if [ -f "$MENU_FILE" ]; then
  python3 - "$MENU_FILE" "$PLUGIN_ID" "$MENU_KEY" "$LEGACY_MENU_KEY" "${LEGACY_IDS[@]}" <<'PY'
import sys, time, shutil

path, plugin, key, legacy_key, *legacy_ids = sys.argv[1:]
row = ('  "%s": {"icon":"\u270e","label":"OmaPenDriver",'
       '"aliases":["pen","omapen","oma pen driver","pen driver","zenpen",'
       '"wacom","tablet","stylus"],'
       '"description":"Mouse / pressure modes, tip curve and per-app pen rules",'
       '"action":"omarchy-shell ' + plugin + ' toggle"},\n') % key
with open(path) as fh:
    text = fh.read()
original = text
lines = text.splitlines(keepends=True)
out = []
found = False
for line in lines:
    stripped = line.strip()
    if stripped.startswith('"%s":' % legacy_key) or stripped.startswith('"%s":' % key):
        if not found:
            out.append(row)
            found = True
        continue
    out.append(line)
text = "".join(out)
if not found:
    idx = text.rfind("}")
    if idx == -1:
        raise SystemExit("could not find the end of the menu file")
    text = text[:idx] + row + text[idx:]
    print("  added the OmaPenDriver row to the main menu")
else:
    print("  wrote the OmaPenDriver menu row")
if text != original:
    shutil.copy2(path, path + ".bak." + str(int(time.time())))
    with open(path, "w") as fh:
        fh.write(text)
PY
else
  say "no menu file found — skip the Super+Space entry"
fi

# --- service --------------------------------------------------------------
systemctl --user daemon-reload
systemctl --user enable oma-pen.service
# Restart (not just enable --now) so an update actually picks up the new daemon.
systemctl --user restart oma-pen.service
sleep 1
if systemctl --user is-active --quiet oma-pen.service; then
  say "oma-pen.service is running"
else
  echo "WARNING: oma-pen.service did not start; check: journalctl --user -u oma-pen.service" >&2
fi

# --- shell reload ---------------------------------------------------------
if command -v omarchy >/dev/null 2>&1; then
  say "restarting the Omarchy shell"
  omarchy restart shell >/dev/null 2>&1 || true
fi

echo
echo "Done. Look for the pen icon on the right side of the bar,"
echo "or press Super+Space and type 'oma pen' (or 'pen')."
echo "If the widget is missing, run: omarchy restart shell"
