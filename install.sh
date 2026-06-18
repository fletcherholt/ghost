#!/bin/bash
#
# Ghost installer. Sets up everything and walks you through the one-time
# macOS permission grants. Safe to re-run (idempotent).
#
# Usage:  ./install.sh        (from a clone)
#   or:   curl -fsSL https://raw.githubusercontent.com/fletcherholt/ghost/main/install.sh | bash
#
set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || echo "")"
SKILL_DIR="$HOME/.claude/skills/ghost"
BIN_DIR="$SKILL_DIR/bin"
RAW="https://raw.githubusercontent.com/fletcherholt/ghost/main"

bold(){ printf '\033[1m%s\033[0m\n' "$1"; }
ok(){ printf '  ok   %s\n' "$1"; }
info(){ printf '  ..   %s\n' "$1"; }
warn(){ printf '  warn %s\n' "$1"; }
step(){ printf '\n\033[1m%s\033[0m\n' "$1"; }
ask(){ printf '\n%s ' "$1"; read -r REPLY </dev/tty 2>/dev/null || REPLY=""; }

bold "Ghost installer"
echo "Background, invisible, non-interfering computer use for Claude Code."

# 1. platform
step "1. Checking platform"
if [ "$(uname)" != "Darwin" ]; then echo "Ghost is macOS only. Aborting."; exit 1; fi
ok "macOS detected"

# 2. Homebrew
step "2. Homebrew"
if ! command -v brew >/dev/null 2>&1; then
  warn "Homebrew not found. Install it from https://brew.sh then re-run this installer."
  exit 1
fi
BREW="$(command -v brew)"; ok "found at $BREW"

# 3. dependencies: Peekaboo (vision and pixel fallback) and BetterDisplay (off-screen display)
step "3. Dependencies"
if command -v peekaboo >/dev/null 2>&1; then
  ok "Peekaboo already installed"
else
  info "Installing Peekaboo (vision and pixel fallback)"
  brew tap steipete/tap >/dev/null 2>&1 || true
  brew install steipete/tap/peekaboo || { warn "Could not install Peekaboo automatically. Install it from https://peekaboo.sh then re-run."; }
fi
if [ -d "/Applications/BetterDisplay.app" ]; then
  ok "BetterDisplay already installed"
else
  info "Installing BetterDisplay (creates the invisible off-screen display)"
  brew install --cask betterdisplay || warn "Could not install BetterDisplay automatically. Install it from https://betterdisplay.pro then re-run."
fi

# 4. install the engine and the skill
step "4. Installing Ghost"
mkdir -p "$BIN_DIR"
if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/bin/ghost-ax" ]; then
  cp "$SELF_DIR/bin/ghost-ax" "$BIN_DIR/ghost-ax"
  cp "$SELF_DIR/skill/SKILL.md" "$SKILL_DIR/SKILL.md"
  ok "copied from clone"
else
  info "downloading files"
  curl -fsSL "$RAW/bin/ghost-ax" -o "$BIN_DIR/ghost-ax" && curl -fsSL "$RAW/skill/SKILL.md" -o "$SKILL_DIR/SKILL.md" \
    && ok "downloaded" || { echo "Download failed. Clone the repo and run ./install.sh instead."; exit 1; }
fi
chmod +x "$BIN_DIR/ghost-ax"
ok "engine at $BIN_DIR/ghost-ax"
ok "skill at $SKILL_DIR/SKILL.md"

# 5. register MCP servers with Claude Code
step "5. Claude Code MCP servers"
if command -v claude >/dev/null 2>&1; then
  claude mcp list 2>/dev/null | grep -q "^ghost:" || claude mcp add ghost --scope user -- peekaboo mcp serve >/dev/null 2>&1
  claude mcp list 2>/dev/null | grep -q "^ghost-web:" || claude mcp add ghost-web --scope user -- npx -y @playwright/mcp@latest --headless --isolated >/dev/null 2>&1
  ok "registered: ghost (native) and ghost-web (headless browser)"
  # allowlist so they never prompt
  SETTINGS="$HOME/.claude/settings.json"
  if command -v python3 >/dev/null 2>&1; then
    python3 - "$SETTINGS" <<'PY' && ok "tools allowlisted (no permission prompts)"
import json, os, sys
p = sys.argv[1]
try:
    d = json.load(open(p)) if os.path.exists(p) else {}
except Exception:
    d = {}
perm = d.setdefault("permissions", {})
allow = perm.setdefault("allow", [])
for t in ("mcp__ghost", "mcp__ghost-web"):
    if t not in allow:
        allow.append(t)
os.makedirs(os.path.dirname(p), exist_ok=True)
json.dump(d, open(p, "w"), indent=2)
PY
  fi
else
  warn "Claude Code CLI not found. Install it, then run: claude mcp add ghost -- peekaboo mcp serve"
fi

# 6. macOS permissions (one-time, requires your clicks)
step "6. macOS permissions"
PERMS="$(peekaboo permissions 2>/dev/null || true)"
NEED_AX=1; NEED_SR=1
printf '%s' "$PERMS" | grep -iq "Accessibility.*Granted" && NEED_AX=0
printf '%s' "$PERMS" | grep -iq "Screen Recording.*Granted" && NEED_SR=0
if [ "$NEED_AX" = 0 ] && [ "$NEED_SR" = 0 ]; then
  ok "Accessibility and Screen Recording already granted"
else
  echo "Ghost needs two macOS permissions for Peekaboo (your terminal app grants them on its behalf):"
  echo "  - Accessibility   (to read and control UI elements)"
  echo "  - Screen Recording (to see app windows)"
  ask "Open the permission panes now and walk through it? [Y/n]"
  case "${REPLY:-Y}" in
    [Nn]*) warn "Skipped. Grant them later in System Settings > Privacy and Security." ;;
    *)
      [ "$NEED_AX" = 1 ] && { open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" >/dev/null 2>&1; echo "  Enable your terminal under Accessibility, then return here."; ask "Done? [Enter]"; }
      [ "$NEED_SR" = 1 ] && { open "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture" >/dev/null 2>&1; echo "  Enable your terminal under Screen Recording, then return here."; ask "Done? [Enter]"; }
      PERMS="$(peekaboo permissions 2>/dev/null || true)"
      printf '%s' "$PERMS" | grep -iq "Accessibility.*Granted" && printf '%s' "$PERMS" | grep -iq "Screen Recording.*Granted" \
        && ok "permissions granted" || warn "Still missing one. macOS sometimes needs the terminal restarted after granting Screen Recording."
      ;;
  esac
fi

# 7. off-screen virtual display
step "7. Off-screen display"
if "$BIN_DIR/ghost-ax" ensure-display >/dev/null 2>&1; then
  ok "GhostDisplay virtual screen ready (renders off your monitor)"
else
  warn "Could not create the virtual display yet. It will be created on first use of 'stage'."
fi
# keep BetterDisplay available across reboots, launched hidden
osascript -e 'tell application "System Events" to make login item at end with properties {path:"/Applications/BetterDisplay.app", hidden:true}' >/dev/null 2>&1 \
  && ok "BetterDisplay set to launch hidden at login" || info "login item already present"

# 8. smoke test
step "8. Smoke test"
if "$BIN_DIR/ghost-ax" open "TextEdit" >/dev/null 2>&1; then
  sleep 1
  if "$BIN_DIR/ghost-ax" exists "TextEdit" "AX" "" >/dev/null 2>&1; then ok "drove a hidden app successfully"; else info "app opened (no element check)"; fi
  "$BIN_DIR/ghost-ax" quit "TextEdit" >/dev/null 2>&1
else
  info "smoke test skipped"
fi

step "Done"
echo "Ghost is installed. Restart Claude Code so the mcp__ghost tools load."
echo "The ghost-ax engine works right now:  $BIN_DIR/ghost-ax help"
echo
echo "In Claude Code, just ask it to do something in an app. It will use Ghost automatically,"
echo "invisibly, without taking over your screen. See $SKILL_DIR/SKILL.md for the full command set."
