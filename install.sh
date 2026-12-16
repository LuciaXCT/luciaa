#!/usr/bin/env bash

# luciaa — unfiltered opencode + 9router installer  (v3.1 · TUI)
# Linux / macOS / Termux / WSL / VPS — portable, zero-friction, auto-heals
#
# Run:   bash <(curl -fsSL https://raw.githubusercontent.com/LuciaXCT/luciaa/main/install.sh)
#
# Flags:
#   -y, --yes           non-interactive (accept every default)
#       --name <n>      display name (skips the prompt)
#       --mode <1|2|3>  1=on-device  2=connect  3=skip router setup
#       --no-dedup      skip the duplicate-cleanup pass
#       --dedup-only    clean duplicates and exit
#       --no-path       do not touch shell rc files (PATH)
#       --opencode <m>  auto | official | termux | glibc | skip
#       --skip-opencode same as --opencode skip
#       --no-tui        classic line-by-line output (no full-screen UI)
#       --tui           force the full-screen UI (default when interactive)
#   -h, --help          this help
#
# Env overrides: LUCIA_NAME, LUCIA_MODE, LUCIA_ASSUME_YES=1, LUCIA_NO_DEDUP=1,
#                LUCIA_PATH=0, LUCIA_OPENCODE=auto|official|termux|skip
#
# NOTE ON `set -e`: we deliberately run with `set -uo pipefail` and NOT `-e`.
# Fetching a helper, probing a dead model, or a failed optional `cp` must never
# abort a half-finished install. Every step that genuinely matters is checked
# explicitly and routed through `die`.

set -uo pipefail

# ─── colors ────────────────────────────────────────────────────
if [ -t 1 ]; then
  R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; C=$'\e[36m'; B=$'\e[1m'; D=$'\e[2m'; X=$'\e[0m'
else
  R=""; G=""; Y=""; C=""; B=""; D=""; X=""
fi

REPO_URL="https://github.com/LuciaXCT/luciaa.git"
RAW_BASE="https://raw.githubusercontent.com/LuciaXCT/luciaa/main"
REPO_DIR_LEGACY="$HOME/ct002-ai"
TARGET="$HOME/.config/opencode"

# ─── args / env ────────────────────────────────────────────────
ASSUME_YES=false
DO_DEDUP=true
DEDUP_ONLY=false
ADD_PATH=true
DO_CHECK=false
ARG_NAME=""
ARG_MODE=""
OPENCODE_MODE="auto"
[ "${LUCIA_ASSUME_YES:-}" = "1" ] && ASSUME_YES=true
[ "${LUCIA_NO_DEDUP:-}" = "1" ] && DO_DEDUP=false
[ "${LUCIA_PATH:-}" = "0" ] && ADD_PATH=false
[ -n "${LUCIA_NAME:-}" ] && ARG_NAME="$LUCIA_NAME"
[ -n "${LUCIA_MODE:-}" ] && ARG_MODE="$LUCIA_MODE"
[ -n "${LUCIA_OPENCODE:-}" ] && OPENCODE_MODE="$LUCIA_OPENCODE"
CURL_Q=""

while [ $# -gt 0 ]; do
  case "$1" in
    -y|--yes) ASSUME_YES=true ;;
    --name) shift; ARG_NAME="${1:-}" ;;
    --name=*) ARG_NAME="${1#*=}" ;;
    --mode) shift; ARG_MODE="${1:-}" ;;
    --mode=*) ARG_MODE="${1#*=}" ;;
    --no-dedup) DO_DEDUP=false ;;
    --dedup-only) DEDUP_ONLY=true ;;
    --no-path) ADD_PATH=false ;;
    --add-path) ADD_PATH=true ;;
    --skip-opencode) OPENCODE_MODE=skip ;;
    --opencode) shift; OPENCODE_MODE="${1:-auto}" ;;
    --opencode=*) OPENCODE_MODE="${1#*=}" ;;
    --no-tui) LUCIA_NO_TUI=1 ;;
    --tui) LUCIA_NO_TUI=0 ;;
    --check) DO_CHECK=true ;;
    -h|--help)
      cat <<'HELP'
luciaa — unfiltered opencode + 9router installer (v3.1 · TUI)

Usage:  bash install.sh [flags]

Flags:
  -y, --yes           non-interactive (accept every default, no TUI)
      --name <n>      display name (skips the name field)
      --mode <1|2|3>  1=on-device  2=connect  3=skip router setup
      --no-dedup      skip the duplicate-cleanup pass
      --dedup-only    clean duplicates and exit
      --no-path       do not touch shell rc files (PATH)
      --opencode <m>  auto | official | termux | glibc | skip
      --skip-opencode same as --opencode skip
      --no-tui        classic line-by-line output
      --tui           force the full-screen UI
      --check         print a health report and exit (no install)
  -h, --help          this help

Env:  LUCIA_NAME LUCIA_MODE LUCIA_ASSUME_YES=1 LUCIA_NO_DEDUP=1 LUCIA_PATH=0
      LUCIA_OPENCODE=auto|official|termux|glibc|skip LUCIA_NO_TUI=1
      LUCIA_ROUTER_URL LUCIA_API_KEY

TUI keys:  ↑/↓ move · ←/→ change · ⏎ edit/toggle · q quit
HELP
      exit 0 ;;
    *) ;;
  esac
  shift
done

# ─── helpers ───────────────────────────────────────────────────
have() { command -v "$1" >/dev/null 2>&1; }
log()  { if [ "$UI_ACTIVE" = true ]; then ui_log "$2"; else printf '%s[%s]%s %s\n' "$C" "$1" "$X" "$2"; fi; }
ok()   { if [ "$UI_ACTIVE" = true ]; then ui_log "✓ $1"; else printf '%s  ✓ %s%s\n' "$G" "$1" "$X"; fi; }
warn() { if [ "$UI_ACTIVE" = true ]; then UI_WARN_COUNT=$((UI_WARN_COUNT+1)); ui_log "! $1"; else printf '%s  ! %s%s\n' "$Y" "$1" "$X"; fi; }
err()  { if [ "$UI_ACTIVE" = true ]; then ui_log "✗ $1"; else printf '%s  ✗ %s%s\n' "$R" "$1" "$X"; fi; }
hr()   { [ "$UI_ACTIVE" = true ] && return 0; printf '%s──────────────────────────────────────────────%s\n' "$D" "$X"; }
die()  {
  if [ "$UI_ACTIVE" = true ]; then
    ui_fail "$1"; ui_end
    printf '%s  ✗ %s%s\n' "$R" "$1" "$X"
  else
    err "$1"
  fi
  exit 1
}
emit() {
  if [ "$UI_ACTIVE" = true ]; then
    local l
    while IFS= read -r l; do [ -n "$l" ] && ui_log "   $l"; done <<< "${1:-}"
  else
    printf '%s\n' "${1:-}"
  fi
}

ask() {
  local q="$1" def="${2:-Y}" ans hint
  if [ "$UI_ACTIVE" = true ]; then
    [ "$def" = "Y" ] && return 0 || return 1
  fi
  if [ "$ASSUME_YES" = true ]; then
    [ "$def" = "Y" ] && return 0 || return 1
  fi
  [ "$def" = "Y" ] && hint='Y/n' || hint='y/N'
  while true; do
    printf '%s? %s %s[%s]%s ' "$B" "$q" "$D" "$hint" "$X"
    read -r ans || ans=""
    ans=$(printf '%s' "$ans" | tr '[:upper:]' '[:lower:]')
    [ -z "$ans" ] && ans=$(printf '%s' "$def" | tr '[:upper:]' '[:lower:]')
    case "$ans" in y|yes) return 0 ;; n|no) return 1 ;; esac
  done
}

mask() { printf '%s…%s' "${1:0:8}" "${1: -4}"; }

realpath_of() {
  if command -v realpath >/dev/null 2>&1; then realpath -- "$1" 2>/dev/null || printf '%s' "$1"
  elif command -v python3 >/dev/null 2>&1; then python3 -c 'import os,sys;print(os.path.realpath(sys.argv[1]))' "$1" 2>/dev/null || printf '%s' "$1"
  else printf '%s' "$1"; fi
}

# ─── detect OS (early — dedup + heals depend on it) ───────────
IS_TERMUX=false; IS_WSL=false; OS="linux"
[ -d "/data/data/com.termux" ] && IS_TERMUX=true
# override for odd setups / testing the Termux path off-device
[ "${LUCIA_FORCE_TERMUX:-}" = "1" ] && IS_TERMUX=true
grep -qi microsoft /proc/version 2>/dev/null && IS_WSL=true
have sw_vers && OS="mac"
PREFIX="${PREFIX:-}"
PREFIX_BIN=""
[ -n "$PREFIX" ] && [ -d "$PREFIX/bin" ] && PREFIX_BIN="$PREFIX/bin"

# ─── spinner ───────────────────────────────────────────────────
spin() {
  local msg="$1" pid="$2" i=0 frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
  if [ "$UI_ACTIVE" = true ]; then
    ui_spin_wait "$msg" "$pid"
    return 0
  fi
  while kill -0 "$pid" 2>/dev/null; do
    printf '\r%s [%s] %s' "$C" "${frames:i++%10:1}" "$msg"
    sleep 0.08
  done
  printf '\r\033[K'
}

#══════════════════════════════════════════════════════════════
# UI MODULE — full-screen TUI (alt buffer, arrows, wizard, steps)
#══════════════════════════════════════════════════════════════
UI_ACTIVE=false
UI_W=80; UI_H=24
UI_B=(); UI_C=()
UI_LOG=(); UI_LOG_MAX=400
UI_LOGFILE="$HOME/.luciaa-install.log"
UI_STEPS=("sources" "dedup" "deps + opencode" "helpers + PATH" "router + key" "config + agents" "plugins + persona" "hooks + verify")
UI_STATE=()
UI_STEPN=${#UI_STEPS[@]}
UI_SCREEN=""
UI_SPIN_MSG=""; UI_SPIN_FRAME=""; UI_SPIN_ROW=0; UI_SPIN_ELAPSED=0
UI_WARN_COUNT=0
UI_CHK=()
UI_DONE_OPEN=0
UI_ROUTER_URL=""
UI_F_IDX=0
UI_NAME="luciaa"; UI_MODE=1; UI_ROUTE="http://localhost:20128"
UI_OC="auto"; UI_DEDUP="on"; UI_PATH="on"; UI_ACTION="install"
UI_INPUT_VAL=""; UI_INPUT_RC=1
UI_FIELDS=(name mode route opencode dedup path go)
UI_ART=(
'██╗     ██╗   ██╗ ██████╗ ██╗ █████╗   █████╗ '
'██║     ██║   ██║██╔════╝ ██║██╔══██╗ ██╔══██╗'
'██║     ██║   ██║██║      ██║███████║ ███████║'
'██║     ██║   ██║██║      ██║██╔══██║ ██╔══██║'
'███████╗╚██████╔╝╚██████╗ ██║██║  ██║ ██║  ██║'
'╚══════╝ ╚═════╝  ╚═════╝ ╚═╝╚═╝  ╚═╝ ╚═╝  ╚═╝'
)
UI_ART_NARROW=(
' _            _       '
'| |_   _  ___(_) __ _ '
'| | | | |/ __| |/ _` |'
'| | |_| | (__| | (_| |'
'|_|\__,_|\___|_|\__,_|'
)
UI_GRAD=($'\e[96m' $'\e[96m' $'\e[94m' $'\e[95m' $'\e[95m' $'\e[91m')
case "${TERM:-}" in
  *256color*) UI_GRAD=($'\e[38;5;45m' $'\e[38;5;51m' $'\e[38;5;39m' $'\e[38;5;63m' $'\e[38;5;171m' $'\e[38;5;207m') ;;
esac

ui_wanted() {
  [ -t 0 ] && [ -t 1 ] || return 1
  [ "${TERM:-dumb}" != "dumb" ] || return 1
  [ "${LUCIA_NO_TUI:-0}" = "1" ] && return 1
  [ "$ASSUME_YES" = true ] && return 1
  ui_size
  [ "$UI_H" -ge 16 ] && [ "$UI_W" -ge 40 ]
}

ui_size() {
  local s
  s=$(stty size 2>/dev/null) || s="24 80"
  UI_H=${s%% *}; UI_W=${s##* }
  case "$UI_H" in ''|*[!0-9]*) UI_H=24 ;; esac
  case "$UI_W" in ''|*[!0-9]*) UI_W=80 ;; esac
  [ "$UI_H" -lt 12 ] && UI_H=24
  [ "$UI_W" -lt 20 ] && UI_W=80
}

ui_init() {
  UI_ACTIVE=true
  : > "$UI_LOGFILE" 2>/dev/null || UI_LOGFILE="/dev/null"
  CURL_Q="-s"
  stty -echo 2>/dev/null
  printf '\e[?1049h\e[H\e[J\e[?25l'
  trap 'ui_end' EXIT
  trap 'ui_end; exit 130' INT TERM
}

ui_end() {
  [ "$UI_ACTIVE" = true ] || return 0
  UI_ACTIVE=false
  CURL_Q=""
  trap - EXIT INT TERM
  stty echo 2>/dev/null
  printf '\e[?25h\e[?1049l'
}

ui_reset() {
  local i
  UI_B=(); UI_C=()
  for ((i=1;i<=UI_H;i++)); do UI_B[$i]=""; UI_C[$i]=""; done
}

ui_row() {
  local r="$1" txt="$2" col="${3:-}" w=$((UI_W-1))
  [ "${#txt}" -gt "$w" ] && txt="${txt:0:w}"
  UI_B[$r]="$txt"; UI_C[$r]="$col"
}

ui_render() {
  local i
  printf '\e[H'
  for ((i=1;i<=UI_H;i++)); do
    printf '%s%s%s\e[K\r\n' "${UI_C[$i]:-}" "${UI_B[$i]:-}" "$X"
  done
  printf '\e[J'
}

ui_center_row() {
  local r="$1" txt="$2" col="${3:-}" p
  p=$(( (UI_W - ${#txt}) / 2 )); [ "$p" -lt 0 ] && p=0
  ui_row "$r" "$(printf '%*s' "$p" '')$txt" "$col"
}

ui_ml() {
  local cw=$((UI_W-4)) m
  [ "$cw" -gt 88 ] && cw=88
  m=$(( (UI_W-cw)/2 )); [ "$m" -lt 0 ] && m=0
  printf '%*s' "$m" ''
}

ui_body_row() {
  local r="$1" txt="$2" col="${3:-}"
  ui_row "$r" "$(ui_ml)$txt" "$col"
}

ui_rule_row() {
  local r="$1" cw=$((UI_W-4)) l="" i
  [ "$cw" -gt 88 ] && cw=88
  for ((i=0;i<cw;i++)); do l+="─"; done
  ui_body_row "$r" "$l" "$D"
}

ui_key() {
  local k="" k2="" k3=""
  IFS= read -rsn1 k || { printf 'EOF'; return; }
  if [ "$k" = $'\e' ]; then
    IFS= read -rsn1 -t 0.05 k2 || k2=""
    if [ -z "$k2" ]; then printf 'ESC'; return; fi
    IFS= read -rsn1 -t 0.05 k3 || k3=""
    case "$k2$k3" in
      "[A") printf 'UP' ;; "[B") printf 'DOWN' ;;
      "[C") printf 'RIGHT' ;; "[D") printf 'LEFT' ;;
      *) printf 'ESC' ;;
    esac
    return
  fi
  case "$k" in
    ""|$'\n'|$'\r') printf 'ENTER' ;;
    $'\t') printf 'TAB' ;;
    $'\x7f'|$'\b') printf 'BACKSPACE' ;;
    $'\x03') printf 'CTRL_C' ;;
    *) printf '%s' "$k" ;;
  esac
}

ui_log() {
  UI_LOG+=("$1")
  local n=${#UI_LOG[@]}
  if [ "$n" -gt "$UI_LOG_MAX" ]; then
    UI_LOG=("${UI_LOG[@]:$((n-UI_LOG_MAX))}")
  fi
  printf '%s\n' "$1" >> "$UI_LOGFILE" 2>/dev/null
  [ "$UI_ACTIVE" = true ] && [ "$UI_SCREEN" = "install" ] && ui_draw_install
}

ui_mode_label() {
  case "$1" in
    1) printf 'on-device · opencode + 9router here' ;;
    2) printf 'connect · router on another machine' ;;
    3) printf 'skip · config only' ;;
    *) printf 'on-device' ;;
  esac
}

ui_status_icon() {
  case "$1" in
    ok)      printf '%s✓%s' "$G" "$X" ;;
    warn)    printf '%s!%s' "$Y" "$X" ;;
    fail)    printf '%s✗%s' "$R" "$X" ;;
    skip)    printf '%s–%s' "$D" "$X" ;;
    running) printf '%s◉%s' "$C" "$X" ;;
    *)       printf '%s○%s' "$D" "$X" ;;
  esac
}

ui_paint_spin() {
  [ "$UI_ACTIVE" = true ] || return 0
  [ "$UI_SPIN_ROW" -gt 0 ] || return 0
  local txt
  if [ -n "$UI_SPIN_MSG" ]; then
    txt="$UI_SPIN_FRAME ${UI_SPIN_MSG} · ${UI_SPIN_ELAPSED}s"
    printf '\e[%d;1H\e[K%s%s%s' "$UI_SPIN_ROW" "$(ui_ml)" "$C$txt$X"
  else
    printf '\e[%d;1H\e[K' "$UI_SPIN_ROW"
  fi
}

ui_spin_wait() {
  local msg="$1" pid="$2" i=0 t0=$SECONDS frames='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
  if [ "$UI_ACTIVE" != true ] || [ "$UI_SCREEN" != "install" ]; then
    while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    return 0
  fi
  UI_SPIN_MSG="$msg"
  while kill -0 "$pid" 2>/dev/null; do
    UI_SPIN_FRAME="${frames:i%10:1}"; i=$((i+1))
    UI_SPIN_ELAPSED=$((SECONDS-t0))
    ui_paint_spin
    sleep 0.1
  done
  UI_SPIN_MSG=""
  ui_draw_install
}

ui_step() {
  [ "$UI_ACTIVE" = true ] || return 0
  local idx="$1" state="$2"
  [ "$idx" -ge 0 ] && [ "$idx" -lt "$UI_STEPN" ] || return 0
  UI_STATE[$idx]="$state"
  [ "$UI_SCREEN" = "install" ] && ui_draw_install
}

ui_begin_install() {
  local i
  for ((i=0;i<UI_STEPN;i++)); do UI_STATE[$i]="pending"; done
  UI_SCREEN="install"
  ui_draw_install
}

ui_draw_install() {
  [ "$UI_ACTIVE" = true ] || return 0
  ui_size
  ui_reset
  local r=1 i ic done_n=0 pct barw filled bar logn start show
  ui_body_row "$r" "▚▞ luciaa · installer" "$C$B"; r=$((r+1))
  ui_rule_row "$r"; r=$((r+1))
  ui_body_row "$r" "os: $OS_LABEL" "$D"; r=$((r+1))
  ui_body_row "$r" "target: $TARGET" "$D"; r=$((r+1))
  r=$((r+1))

  for ((i=0;i<UI_STEPN;i++)); do
    case "${UI_STATE[$i]}" in
      ok|warn|fail|skip) done_n=$((done_n+1)) ;;
    esac
  done
  pct=$(( done_n * 100 / UI_STEPN ))
  barw=$(( UI_W - 26 )); [ "$barw" -gt 36 ] && barw=36; [ "$barw" -lt 10 ] && barw=10
  filled=$(( pct * barw / 100 ))
  bar=""
  for ((i=0;i<barw;i++)); do
    if [ "$i" -lt "$filled" ]; then bar+="█"; else bar+="░"; fi
  done
  ui_body_row "$r" "progress  ${G}${bar}${X}  ${pct}%" ""; r=$((r+1))
  r=$((r+1))

  for ((i=0;i<UI_STEPN;i++)); do
    ic=$(ui_status_icon "${UI_STATE[$i]}")
    local lbl="${UI_STEPS[$i]}"
    if [ "${UI_STATE[$i]}" = "running" ]; then
      ui_body_row "$r" "  ${C}◉${X} ${B}${lbl}${X}" ""
    else
      ui_body_row "$r" "  ${ic} ${lbl}" "$D"
    fi
    r=$((r+1))
  done

  r=$((r+1))
  UI_SPIN_ROW=$r
  r=$((r+1))

  if [ -n "$UI_SPIN_MSG" ]; then
    ui_body_row "$r" "  ${C}${UI_SPIN_FRAME} ${UI_SPIN_MSG}${X}" ""; r=$((r+1))
  elif [ "${UI_STATE[${#UI_STATE[@]}-1]}" = "running" ]; then
    ui_body_row "$r" "  ${C}◉ working…${X}" ""; r=$((r+1))
  else
    ui_body_row "$r" ""; r=$((r+1))
  fi
  r=$((r+1))

  ui_body_row "$r" "log" "$D"; r=$((r+1))
  logn=${#UI_LOG[@]}
  show=$(( UI_H - r - 1 ))
  [ "$show" -lt 0 ] && show=0
  start=$(( logn - show ))
  [ "$start" -lt 0 ] && start=0
  for ((i=start;i<logn;i++)); do
    ui_body_row "$r" "  ${D}${UI_LOG[$i]}${X}" ""
    r=$((r+1))
  done

  ui_body_row "$UI_H" "keep this window open · full log: $UI_LOGFILE" "$D"
  ui_render
  [ -n "$UI_SPIN_MSG" ] && ui_paint_spin
}

ui_prompt_text() {
  # $1 title, $2 initial, $3 secret(0/1)
  local title="$1" val="$2" secret="${3:-0}" k shown touched=0
  UI_INPUT_VAL="$val"; UI_INPUT_RC=1
  while :; do
    ui_size; ui_reset
    ui_center_row $((UI_H/2-2)) "$title" "$B"
    if [ "$secret" = "1" ]; then
      shown=""
      local i
      for ((i=0;i<${#val};i++)); do shown+="•"; done
    else
      shown="$val"
    fi
    ui_center_row $((UI_H/2)) "  ${shown}█" "$C"
    ui_center_row $((UI_H/2+2)) "⏎ confirm    esc cancel    ⌫ erase" "$D"
    ui_render
    k=$(ui_key)
    case "$k" in
      ENTER) UI_INPUT_VAL="$val"; UI_INPUT_RC=0; return 0 ;;
      ESC|CTRL_C|EOF) return 1 ;;
      BACKSPACE) val="${val%?}"; touched=1 ;;
      UP|DOWN|LEFT|RIGHT|TAB) : ;;
      *)
        if [ "$touched" = "0" ]; then val="$k"; touched=1; else val+="$k"; fi ;;
    esac
  done
}

ui_confirm() {
  # $1 title $2 body ; 0 = yes, 1 = no
  local title="$1" body="$2" k
  while :; do
    ui_size; ui_reset
    ui_center_row $((UI_H/2-2)) "$title" "$B"
    ui_center_row $((UI_H/2)) "$body" ""
    ui_center_row $((UI_H/2+2)) "⏎ yes    esc no" "$D"
    ui_render
    k=$(ui_key)
    case "$k" in
      ENTER) return 0 ;;
      ESC|CTRL_C|EOF|q|Q) return 1 ;;
    esac
  done
}

ui_welcome() {
  local r i l tdisp note l1 l2 l3
  while :; do
    ui_size; ui_reset
    tdisp="$TARGET"
    case "$TARGET" in "$HOME"*) tdisp="~${TARGET#"$HOME"}" ;; esac
    if [ "${#tdisp}" -gt 40 ]; then
      tdisp="${tdisp:0:19}…${tdisp: -19}"
    fi
    note="fresh install"
    [ -f "$TARGET/opencode.json" ] && note="update in place"
    l1=$(printf '  %-9s %s' "platform" "$OS_LABEL")
    l2=$(printf '  %-9s %s' "target" "$tdisp")
    l3=$(printf '  %-9s %s' "status" "$note")
    local wmax=${#l1}
    [ "${#l2}" -gt "$wmax" ] && wmax=${#l2}
    [ "${#l3}" -gt "$wmax" ] && wmax=${#l3}
    l1=$(printf '%-*s' "$wmax" "$l1")
    l2=$(printf '%-*s' "$wmax" "$l2")
    l3=$(printf '%-*s' "$wmax" "$l3")
    r=$(( (UI_H - 18) / 2 )); [ "$r" -lt 1 ] && r=1
    if [ "$UI_W" -ge 52 ]; then
      i=0
      for l in "${UI_ART[@]}"; do
        ui_center_row $((r+i)) "$l" "${UI_GRAD[$i]}"; i=$((i+1))
      done
      r=$((r+7))
    else
      i=0
      for l in "${UI_ART_NARROW[@]}"; do
        ui_center_row $((r+i)) "$l" "${UI_GRAD[$i]}"; i=$((i+1))
      done
      r=$((r+6))
    fi
    ui_center_row "$r" "·   ───────────────   ·" "$D"; r=$((r+1))
    ui_center_row "$r" "" ""
    ui_center_row "$r" "unfiltered opencode + adult" "$B"; r=$((r+1))
    ui_center_row "$r" "installer v3.1 · full-screen" "$D"; r=$((r+1))
    ui_center_row "$r" "" ""
    ui_center_row "$r" "$l1" "$D"; r=$((r+1))
    ui_center_row "$r" "$l2" "$D"; r=$((r+1))
    if [ "$note" = "fresh install" ]; then
      ui_center_row "$r" "$l3" "$G"
    else
      ui_center_row "$r" "$l3" "$Y"
    fi
    r=$((r+1))
    ui_center_row "$r" "" ""
    ui_center_row "$r" "wizard   name · brain · opencode · key" "$D"; r=$((r+1))
    ui_center_row "$r" "then     dedup · install · config · verify" "$D"; r=$((r+1))
    ui_center_row $((UI_H-2)) "⏎  start        c  check        q  quit" "$B"
    ui_render
    case "$(ui_key)" in
      ENTER) return 0 ;;
      c|C) ui_check ;;
      q|Q|ESC|CTRL_C|EOF) return 1 ;;
    esac
  done
}

ui_setup() {
  local k i r f lbl val hint oc_lbl mode_lbl
  # hydrate from flags / env
  UI_NAME="${ARG_NAME:-luciaa}"
  UI_MODE="${ARG_MODE:-1}"
  case "$UI_MODE" in 1|2|3) ;; *) UI_MODE=1 ;; esac
  UI_ROUTE="${UI_ROUTER_URL:-${LUCIA_ROUTER_URL:-http://localhost:20128}}"
  UI_OC="${OPENCODE_MODE:-auto}"
  [ "$DO_DEDUP" = true ] && UI_DEDUP="on" || UI_DEDUP="off"
  [ "$ADD_PATH" = true ] && UI_PATH="on" || UI_PATH="off"
  UI_F_IDX=0
  [ "${UI_FIELDS[0]}" = "name" ] || UI_F_IDX=0

  while :; do
    ui_size; ui_reset
    r=2
    ui_body_row "$r" "setup" "$C$B"; r=$((r+1))
    ui_rule_row "$r"; r=$((r+1))
    r=$((r+1))

    for ((i=0;i<${#UI_FIELDS[@]};i++)); do
      f="${UI_FIELDS[$i]}"
      [ "$f" = "route" ] && [ "$UI_MODE" != "2" ] && continue
      case "$f" in
        name)     lbl="name";       val="$UI_NAME" ;;
        mode)     lbl="brain";      val="$(ui_mode_label "$UI_MODE")" ;;
        route)    lbl="router";     val="$UI_ROUTE" ;;
        opencode) lbl="opencode";   val="$UI_OC  (auto → glibc on Termux)" ;;
        dedup)    lbl="clean dupes"; val="$UI_DEDUP" ;;
        path)     lbl="shell PATH"; val="$UI_PATH" ;;
        go)       lbl="";           val="[  START  ]" ;;
      esac
      if [ "$i" = "$UI_F_IDX" ]; then
        ui_body_row "$r" "  ${C}▶${X} $(printf '%-11s' "$lbl") ${B}${val}${X}" ""
      else
        ui_body_row "$r" "    $(printf '%-11s' "$lbl") $val" "$D"
      fi
      r=$((r+1))
    done

    r=$((r+1))
    case "${UI_FIELDS[$UI_F_IDX]}" in
      name)     hint="what luciaa calls you — baked into the personas" ;;
      mode)     hint="where the brain runs" ;;
      route)    hint="9router base URL · LAN ip when it runs elsewhere" ;;
      opencode) hint="auto · official · termux · glibc · skip" ;;
      dedup)    hint="retire duplicate opencode/9router installs (backed up)" ;;
      path)     hint="write PATH into .bashrc / .zshrc" ;;
      *)        hint="start the installation" ;;
    esac
    ui_body_row "$r" "$hint" "$D"; r=$((r+1))
    r=$((r+1))
    ui_body_row "$r" "↑/↓ move   ←/→ change   ⏎ edit/toggle   q quit" "$D"
    ui_render

    k=$(ui_key)
    case "$k" in
      q|Q|ESC|CTRL_C|EOF) return 1 ;;
      UP)
        UI_F_IDX=$((UI_F_IDX-1)); [ "$UI_F_IDX" -lt 0 ] && UI_F_IDX=$(( ${#UI_FIELDS[@]} - 1 ))
        while [ "${UI_FIELDS[$UI_F_IDX]}" = "route" ] && [ "$UI_MODE" != "2" ]; do
          UI_F_IDX=$((UI_F_IDX-1)); [ "$UI_F_IDX" -lt 0 ] && UI_F_IDX=$(( ${#UI_FIELDS[@]} - 1 ))
        done ;;
      DOWN)
        UI_F_IDX=$((UI_F_IDX+1)); [ "$UI_F_IDX" -ge "${#UI_FIELDS[@]}" ] && UI_F_IDX=0
        while [ "${UI_FIELDS[$UI_F_IDX]}" = "route" ] && [ "$UI_MODE" != "2" ]; do
          UI_F_IDX=$((UI_F_IDX+1)); [ "$UI_F_IDX" -ge "${#UI_FIELDS[@]}" ] && UI_F_IDX=0
        done ;;
      LEFT|RIGHT|ENTER)
        f="${UI_FIELDS[$UI_F_IDX]}"
        local step=1
        [ "$k" = "LEFT" ] && step=-1
        case "$f" in
          name)
            if [ "$k" = "ENTER" ]; then
              if ui_prompt_text "what should luciaa call you?" "$UI_NAME" 0; then
                UI_NAME="${UI_INPUT_VAL//\"/}"
                [ -z "$UI_NAME" ] && UI_NAME="luciaa"
              fi
            fi ;;
          route)
            if [ "$k" = "ENTER" ]; then
              if ui_prompt_text "9router base URL" "$UI_ROUTE" 0; then
                [ -n "$UI_INPUT_VAL" ] && UI_ROUTE="$UI_INPUT_VAL"
              fi
            fi ;;
          mode)
            UI_MODE=$(( UI_MODE + step )); [ "$UI_MODE" -gt 3 ] && UI_MODE=1; [ "$UI_MODE" -lt 1 ] && UI_MODE=3 ;;
          opencode)
            local -a ocl=(auto glibc termux official skip)
            local oi=0 j
            for ((j=0;j<${#ocl[@]};j++)); do [ "${ocl[$j]}" = "$UI_OC" ] && oi=$j; done
            oi=$(( oi + step )); [ "$oi" -lt 0 ] && oi=$(( ${#ocl[@]} - 1 )); [ "$oi" -ge "${#ocl[@]}" ] && oi=0
            UI_OC="${ocl[$oi]}" ;;
          dedup)  [ "$UI_DEDUP" = "on" ] && UI_DEDUP="off" || UI_DEDUP="on" ;;
          path)   [ "$UI_PATH" = "on" ] && UI_PATH="off" || UI_PATH="on" ;;
          go)
            if [ "$k" = "ENTER" ]; then
              UI_NAME="${UI_NAME:-luciaa}"; UI_NAME="${UI_NAME//\"/}"
              return 0
            fi ;;
        esac ;;
    esac
  done
}

ui_preauth_sudo() {
  [ "$IS_TERMUX" = true ] && return 0
  [ "$(id -u 2>/dev/null)" = "0" ] && return 0
  have sudo || return 0
  sudo -n true 2>/dev/null && return 0
  ui_end
  printf 'luciaa needs sudo for system packages — authorize now.\n'
  sudo -v || printf 'sudo not authorized — apt steps may fail later.\n'
  printf 'press enter to continue… '
  read -r _ 2>/dev/null
  ui_init
}

ui_fail() {
  [ "$UI_ACTIVE" = true ] || return 0
  ui_size; ui_reset
  ui_center_row $((UI_H/2-3)) "install failed" "$R$B"
  ui_center_row $((UI_H/2-1)) "$1" ""
  ui_center_row $((UI_H/2+1)) "full log: $UI_LOGFILE" "$D"
  ui_center_row $((UI_H/2+3)) "⏎ close" "$D"
  ui_render
  ui_key >/dev/null
}

ui_check_gather() {
  UI_CHK=()
  local v base cfg rc wired=0 note
  UI_CHK+=("installer|v3.1|ok")
  UI_CHK+=("os|$OS_LABEL · $(uname -m 2>/dev/null)|ok")
  if have curl; then
    v=$(curl --version 2>/dev/null | head -1 | cut -d' ' -f2)
    if [ -n "$v" ]; then UI_CHK+=("curl|$v|ok"); else UI_CHK+=("curl|installed · broken libs|fail"); fi
  else
    UI_CHK+=("curl|missing|fail")
  fi
  if have git; then UI_CHK+=("git|$(git --version 2>/dev/null | cut -d' ' -f3)|ok"); else UI_CHK+=("git|missing|fail"); fi
  if have node; then UI_CHK+=("node|$(node -v 2>/dev/null)|ok"); else UI_CHK+=("node|missing|warn"); fi
  if have npm; then UI_CHK+=("npm|$(npm -v 2>/dev/null)|ok"); else UI_CHK+=("npm|missing|warn"); fi
  if have opencode; then
    v=$(timeout 4 opencode --version </dev/null 2>/dev/null | head -1 | tr -d '\n')
    if [ -n "$v" ]; then
      UI_CHK+=("opencode|$v|ok")
    else
      UI_CHK+=("opencode|installed · not runnable|fail")
    fi
  else
    UI_CHK+=("opencode|missing|warn")
  fi
  R9_BIN=""
  resolve_r9
  if have_r9; then
    v=$(r9_version 2>/dev/null)
    UI_CHK+=("9router|${v:-present}|ok")
  elif have npx; then
    UI_CHK+=("9router|npx runtime only|warn")
  else
    UI_CHK+=("9router|missing|fail")
  fi
  base="http://localhost:20128"
  cfg="$TARGET/opencode.json"
  if [ -f "$cfg" ]; then
    v=$(grep -o '"baseURL"[[:space:]]*:[[:space:]]*"[^"]*"' "$cfg" 2>/dev/null | head -1 | sed 's/.*"\([^"]*\)"$/\1/')
    [ -n "$v" ] && base="${v%/v1}"
  fi
  rc=$(curl -s -m 2 -o /dev/null -w '%{http_code}' "$base/v1/models" 2>/dev/null)
  if [ "$rc" = "200" ]; then UI_CHK+=("router|$base · up|ok"); else UI_CHK+=("router|$base · down|warn"); fi
  if [ -f "$cfg" ]; then
    if grep -q 'YOUR_9ROUTER_KEY_HERE' "$cfg" 2>/dev/null; then
      UI_CHK+=("config|present · key missing|warn")
    else
      UI_CHK+=("config|present · key set|ok")
    fi
  else
    UI_CHK+=("config|missing|warn")
  fi
  if [ -x "$TARGET/luciaa-serve" ] && [ -x "$TARGET/luciaa-doctor" ]; then
    UI_CHK+=("helpers|serve + doctor installed|ok")
  else
    UI_CHK+=("helpers|incomplete|warn")
  fi
  for note in "$HOME/.bashrc" "$HOME/.zshrc"; do
    grep -q 'luciaa: opencode + helpers on PATH' "$note" 2>/dev/null && wired=1
  done
  if [ "$wired" = "1" ]; then UI_CHK+=("PATH|wired in shell rc|ok"); else UI_CHK+=("PATH|rc line missing|warn"); fi
  v=$(ls -d "$HOME"/.luciaa-dedup-backup-* 2>/dev/null | wc -l | tr -d ' ')
  if [ "${v:-0}" -gt 0 ]; then UI_CHK+=("backups|$v snapshot(s)|ok"); else UI_CHK+=("backups|none yet|skip"); fi
}

ui_check_text() {
  ui_check_gather
  local e lbl val st ic c fails=0
  printf '%sluciaa checkup · v3.1%s\n\n' "$B" "$X"
  for e in "${UI_CHK[@]}"; do
    lbl="${e%%|*}"; e="${e#*|}"; val="${e%%|*}"; st="${e#*|}"
    case "$st" in
      ok)   ic="✓"; c="$G" ;;
      warn) ic="!"; c="$Y" ;;
      fail) ic="✗"; c="$R"; fails=$((fails+1)) ;;
      *)    ic="–"; c="$D" ;;
    esac
    printf '  %s%s%s %-11s %s\n' "$c" "$ic" "$X" "$lbl" "$val"
  done
  printf '\n'
  [ "$fails" -gt 0 ] && return 1 || return 0
}

ui_check() {
  local k e lbl val st ic r
  while :; do
    ui_check_gather
    ui_size; ui_reset
    r=2
    ui_body_row "$r" "checkup" "$C$B"; r=$((r+1))
    ui_rule_row "$r"; r=$((r+2))
    for e in "${UI_CHK[@]}"; do
      lbl="${e%%|*}"; e="${e#*|}"; val="${e%%|*}"; st="${e#*|}"
      ic=$(ui_status_icon "$st")
      ui_body_row "$r" "  ${ic} $(printf '%-10s' "$lbl") ${val}" ""
      r=$((r+1))
    done
    ui_body_row "$UI_H" "r  refresh        ⏎  back" "$D"
    ui_render
    k=$(ui_key)
    case "$k" in
      ENTER|ESC|q|Q) return 0 ;;
      CTRL_C|EOF) return 1 ;;
    esac
  done
}

ui_svc_status() {
  local k f out l r
  while :; do
    if [ -x "$BIN_DIR/luciaa-serve" ]; then f="$BIN_DIR/luciaa-serve"
    elif [ -x "$TARGET/luciaa-serve" ]; then f="$TARGET/luciaa-serve"
    else f=""; fi
    if [ -n "$f" ]; then out=$("$f" status 2>&1 | head -n 24); else out="luciaa-serve not installed"; fi
    ui_size; ui_reset
    r=2
    ui_body_row "$r" "services" "$C$B"; r=$((r+1))
    ui_rule_row "$r"; r=$((r+2))
    while IFS= read -r l; do
      ui_body_row "$r" "  $l" ""; r=$((r+1))
      [ "$r" -ge "$((UI_H-2))" ] && break
    done <<< "$out"
    ui_body_row "$UI_H" "r  refresh        ⏎  back" "$D"
    ui_render
    k=$(ui_key)
    case "$k" in r|R) : ;; *) return 0 ;; esac
  done
}

ui_run_doctor() {
  local f out l r
  if [ -x "$TARGET/luciaa-doctor" ]; then f="$TARGET/luciaa-doctor"
  elif [ -x "$BIN_DIR/luciaa-doctor" ]; then f="$BIN_DIR/luciaa-doctor"
  else f=""; fi
  ui_size; ui_reset
  ui_body_row 2 "doctor" "$C$B"
  ui_rule_row 3
  if [ -z "$f" ]; then
    ui_body_row 5 "luciaa-doctor not installed" "$Y"
  else
    ui_body_row 5 "running luciaa-doctor --fix · this can take a moment" "$D"
  fi
  ui_body_row "$UI_H" "⏎ back" "$D"
  ui_render
  if [ -n "$f" ]; then
    out=$("$f" --fix 2>&1 | tail -n "$((UI_H-8))")
    ui_size; ui_reset
    ui_body_row 2 "doctor output" "$C$B"
    ui_rule_row 3
    r=5
    while IFS= read -r l; do
      ui_body_row "$r" "  $l" ""; r=$((r+1))
      [ "$r" -ge "$((UI_H-1))" ] && break
    done <<< "$out"
    ui_body_row "$UI_H" "⏎ back" "$D"
    ui_render
  fi
  ui_key >/dev/null
}

ui_log_view() {
  local k l r n
  ui_size; ui_reset
  ui_body_row 2 "log" "$C$B"
  ui_rule_row 3
  n=$((UI_H-8)); [ "$n" -lt 3 ] && n=3
  r=5
  while IFS= read -r l; do
    ui_body_row "$r" "  $l" "$D"; r=$((r+1))
    [ "$r" -ge "$((UI_H-1))" ] && break
  done < <(tail -n "$n" "$UI_LOGFILE" 2>/dev/null)
  if [ "$r" -eq 5 ]; then
    ui_body_row 5 "  (log is empty)" "$D"
  fi
  ui_body_row "$UI_H" "⏎ back" "$D"
  ui_render
  k=$(ui_key)
}

ui_done() {
  local r k note=""
  while :; do
    ui_size; ui_reset; UI_SCREEN="done"
    r=3
    ui_center_row "$r" "·  ───────────────────  ·" "$D"; r=$((r+1))
    ui_center_row "$r" "✓  luciaa INSTALLED" "$G$B"; r=$((r+1))
    ui_center_row "$r" "·  ───────────────────  ·" "$D"; r=$((r+2))
    ui_body_row "$r" "name      $USERNAME" ""; r=$((r+1))
    ui_body_row "$r" "brain     $(ui_mode_label "$MODE")" ""; r=$((r+1))
    ui_body_row "$r" "router    $ROUTER_URL" ""; r=$((r+1))
    if [ -n "$API_KEY" ]; then
      ui_body_row "$r" "api key   $(mask "$API_KEY")" ""; r=$((r+1))
    else
      ui_body_row "$r" "api key   not set yet — luciaa-serve key --manual" "$Y"; r=$((r+1))
    fi
    if [ "$UI_WARN_COUNT" -gt 0 ]; then
      ui_body_row "$r" "warnings  $UI_WARN_COUNT — press l for the log" "$Y"; r=$((r+1))
    fi
    r=$((r+1))
    ui_body_row "$r" "next" "$D"; r=$((r+1))
    ui_body_row "$r" "  opencode" "$G"; r=$((r+1))
    if [ "$IS_TERMUX" = true ]; then
      ui_body_row "$r" "  luciaa-serve            (router + watchdog)" "$D"; r=$((r+1))
    fi
    ui_body_row "$r" "  luciaa-doctor --fix" "$D"; r=$((r+1))
    if [ -n "$note" ]; then
      ui_center_row "$((UI_H-4))" "$note" "$Y"
    fi
    ui_center_row "$((UI_H-3))" "o open opencode    s services    d doctor    l log" "$D"
    ui_center_row "$((UI_H-1))" "⏎  finish" "$B"
    ui_render
    k=$(ui_key)
    case "$k" in
      ENTER|q|Q|ESC|CTRL_C|EOF) return 0 ;;
      o|O)
        if have opencode && timeout 4 opencode --version </dev/null >/dev/null 2>&1; then
          UI_DONE_OPEN=1; return 0
        fi
        note="opencode is not runnable in this shell" ;;
      s|S) ui_svc_status ;;
      d|D) ui_run_doctor ;;
      l|L) ui_log_view ;;
    esac
  done
}

#══════════════════════════════════════════════════════════════
# END UI MODULE
#══════════════════════════════════════════════════════════════

# ─── cross-OS 9router resolver ────────────────────────────────
R9_BIN=""
resolve_r9() {
  [ -n "$R9_BIN" ] && return 0
  local c
  # never execute the binary to probe it — 9router's cli does runtime self-heal
  # work before arg parsing and hangs when a tty is attached
  if have 9router; then R9_BIN="9router"; return 0; fi
  for c in "$PREFIX/lib/node_modules/9router/cli.js" "$HOME/.local/lib/node_modules/9router/cli.js" "/usr/lib/node_modules/9router/cli.js" "/usr/local/lib/node_modules/9router/cli.js" "$HOME/.npm-global/lib/node_modules/9router/cli.js" "$HOME/.npm/lib/node_modules/9router/cli.js"; do
    [ -f "$c" ] && R9_BIN="node $c" && return 0
  done
  if have npx; then R9_BIN="npx -y 9router"; return 0; fi
  R9_BIN="9router"
}

r9_version() {
  local pj="" bin
  bin=$(command -v 9router 2>/dev/null) || bin=""
  if [ -n "$bin" ]; then
    pj="$(dirname "$(readlink -f "$bin" 2>/dev/null || echo "$bin")")/package.json"
  elif [ -n "$R9_BIN" ] && [ "${R9_BIN#node }" != "$R9_BIN" ]; then
    pj="$(dirname "${R9_BIN#node }")/package.json"
  fi
  [ -f "$pj" ] || return 1
  sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$pj" | head -1
}

# heal a shebang for Termux (no /usr/bin/env, no /bin/bash)
heal_shebang_file() {
  local f="$1" h
  [ -f "$f" ] || return 0
  [ "$IS_TERMUX" = true ] || return 0
  h="$(head -1 "$f" 2>/dev/null)"
  case "$h" in
    '#!/usr/bin/env bash'|'#!/bin/bash') sed -i "1s|.*|#!$PREFIX/bin/bash|" "$f" 2>/dev/null ;;
    '#!/usr/bin/env node'|'#!/usr/bin/node') sed -i "1s|.*|#!$PREFIX/bin/env node|" "$f" 2>/dev/null ;;
  esac
}

heal_r9_shebang() {
  [ "$IS_TERMUX" = true ] || return 0
  local c
  for c in "$PREFIX/lib/node_modules/9router/cli.js" "$HOME/.local/lib/node_modules/9router/cli.js"; do
    [ -f "$c" ] || continue
    head -1 "$c" | grep -q '^#!/usr/bin/env' || continue
    sed -i "1s|#!/usr/bin/env node|#!$PREFIX/bin/env node|" "$c" 2>/dev/null && log "healed" "9router shebang for Termux ($c)"
  done
}

have_r9() {
  [ -n "$R9_BIN" ] || resolve_r9
  case "$R9_BIN" in
    "npx -y 9router") have npx ;;
    "node "*) [ -f "${R9_BIN#node }" ] ;;
    *) have "$R9_BIN" ;;
  esac
}

wait_for_router() {
  local url="${1:-http://localhost:20128}" tries="${2:-20}" i=0
  while [ "$i" -lt "$tries" ]; do
    curl -s -m 3 -o /dev/null "$url/v1/models" 2>/dev/null && return 0
    i=$((i+1)); sleep 1
  done
  return 1
}

# ─── source provisioning ───────────────────────────────────────
# The installer must be able to bootstrap itself from a bare `curl | bash`.
# It no longer assumes ~/ct002-ai exists — that assumption is what used to
# abort a fresh install at the first `cp`.
SRC_DIR=""
SRC_SELF=""
[ -n "${BASH_SOURCE[0]:-}" ] && SRC_SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"

resolve_src() {
  if [ -n "$SRC_SELF" ] && [ -f "$SRC_SELF/luciaa-serve" ] && [ -f "$SRC_SELF/opencode.json" ]; then
    SRC_DIR="$SRC_SELF"; return 0
  fi
  if [ -f "$REPO_DIR_LEGACY/luciaa-serve" ] && [ -f "$REPO_DIR_LEGACY/opencode.json" ]; then
    SRC_DIR="$REPO_DIR_LEGACY"; return 0
  fi
  SRC_DIR="$HOME/.local/share/luciaa/src"
  log "src" "fetching luciaa sources → $SRC_DIR"
  if [ -d "$SRC_DIR/.git" ]; then
    git -C "$SRC_DIR" pull --ff-only -q 2>/dev/null || warn "could not refresh sources (using cached copy)"
  else
    mkdir -p "$(dirname "$SRC_DIR")" 2>/dev/null
    git clone --depth 1 -q "$REPO_URL" "$SRC_DIR" 2>/dev/null || warn "clone failed — falling back to raw downloads"
  fi
}

# copy a repo-relative file to a destination, from the clone or from raw GitHub.
# never returns non-zero in a way that aborts the run.
copy_from_src() {
  local rel="$1" dest="$2" mode="${3:-}"
  if [ -n "$SRC_DIR" ] && [ -f "$SRC_DIR/$rel" ]; then
    if cp "$SRC_DIR/$rel" "$dest" 2>/dev/null; then
      [ -n "$mode" ] && chmod "$mode" "$dest" 2>/dev/null
      return 0
    fi
  fi
  if curl -fsSL --connect-timeout 10 -m 30 "$RAW_BASE/$rel" -o "$dest" 2>/dev/null; then
    [ -n "$mode" ] && chmod "$mode" "$dest" 2>/dev/null
    return 0
  fi
  return 1
}

# ─── duplicate cleanup (runs BEFORE installation) ─────────────
BACKUP_ROOT=""
ensure_backup_root() {
  [ -n "$BACKUP_ROOT" ] && return 0
  BACKUP_ROOT="$HOME/.luciaa-dedup-backup-$(date +%Y%m%d%H%M%S)"
}

retire() {
  local p="$1" br d
  [ -e "$p" ] || [ -L "$p" ] || return 0
  d="$(dirname "$p")"
  [ -w "$d" ] || { warn "skipped (not writable): $p"; return 1; }
  ensure_backup_root
  br="$BACKUP_ROOT"
  mkdir -p "$br/$(dirname "${p#/}")" 2>/dev/null
  if mv "$p" "$br/${p#/}" 2>/dev/null; then
    ok "retired duplicate: $p"
    return 0
  fi
  warn "could not retire: $p"
  return 1
}

dedup_config_shadows() {
  local f
  for f in "$TARGET/opencode.jsonc" "$TARGET/config.json"; do
    [ -f "$f" ] || continue
    retire "$f" && warn "legacy config was shadowing opencode.json"
  done
}

dedup_helper_symlinks() {
  local b d
  for b in "$PREFIX_BIN" "$HOME/.local/bin"; do
    [ -n "$b" ] || continue
    for d in luciaa-serve luciaa-doctor luciaa-name luciaa-menu ct002-serve ct002-doctor ct002-name ct002-persona opencode-persona; do
      [ -L "$b/$d" ] || continue
      [ -e "$b/$d" ] && continue
      retire "$b/$d" >/dev/null 2>&1 && ok "removed broken symlink: $b/$d"
    done
  done
}

dedup_opencode() {
  log "dedup" "scanning for duplicate opencode installs"
  local -a cands=()
  local p rp
  while IFS= read -r p; do
    p="${p% }"; [ -n "$p" ] && cands+=("$p")
  done < <(type -a opencode 2>/dev/null | sed -n 's/^opencode is //p')
  for p in "$PREFIX/bin/opencode" "$HOME/.local/bin/opencode" "$HOME/.opencode/bin/opencode" "/usr/local/bin/opencode" "$HOME/.npm-global/bin/opencode" "$HOME/bin/opencode"; do
    { [ -e "$p" ] || [ -L "$p" ]; } && cands+=("$p")
  done

  [ "${#cands[@]}" -eq 0 ] && { ok "no opencode installs found — installer will add one"; return 0; }

  # Prefer a copy that ACTUALLY RUNS. On Termux the upstream glibc build is
  # first on PATH and fails with "cannot execute: required file not found",
  # so keeping "first on PATH" would preserve a dead binary.
  local keep_path="" keep_real="" fallback_path="" fallback_real="" rp
  for p in "${cands[@]}"; do
    { [ -e "$p" ] || [ -L "$p" ]; } || continue
    rp="$(realpath_of "$p")"
    [ -n "$fallback_real" ] || { fallback_path="$p"; fallback_real="$rp"; }
    if "$p" --version >/dev/null 2>&1; then keep_path="$p"; keep_real="$rp"; break; fi
  done
  if [ -z "$keep_real" ]; then
    keep_path="$fallback_path"; keep_real="$fallback_real"
    [ -n "$keep_real" ] && warn "no working opencode found — keeping $keep_path anyway"
  fi
  [ -z "$keep_real" ] && return 0
  ok "keeping opencode: $keep_path"

  local removed=0
  for p in "${cands[@]}"; do
    { [ -e "$p" ] || [ -L "$p" ]; } || continue
    [ "$p" = "$keep_path" ] && continue
    rp="$(realpath_of "$p")"
    if [ "$rp" = "$keep_real" ]; then
      retire "$p" && removed=$((removed+1))
    else
      retire "$p" && removed=$((removed+1))
    fi
  done
  [ "$removed" -gt 0 ] && warn "$removed duplicate opencode path(s) retired to ${BACKUP_ROOT:-backup}" || ok "no duplicate opencode binaries"
}

dedup_9router() {
  log "dedup" "scanning for duplicate 9router installs"
  local -a clis=()
  local c p keep="" removed=0
  for c in "$PREFIX/lib/node_modules/9router/cli.js" "$HOME/.npm-global/lib/node_modules/9router/cli.js" "$HOME/.local/lib/node_modules/9router/cli.js" "/usr/local/lib/node_modules/9router/cli.js" "$HOME/.npm/lib/node_modules/9router/cli.js"; do
    [ -f "$c" ] && clis+=("$c")
  done
  [ "${#clis[@]}" -le 1 ] && { ok "single 9router install (${clis[0]:-none})"; return 0; }
  for c in "${clis[@]}"; do
    [ -z "$keep" ] && { keep="$c"; continue; }
    retire "$(dirname "$(dirname "$c")")/9router" && removed=$((removed+1))
  done
  # retire dangling 9router bin shims left behind
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ -e "$p" ] || retire "$p" >/dev/null 2>&1
  done < <(type -a 9router 2>/dev/null | sed -n 's/^9router is //p')
  [ "$removed" -gt 0 ] && warn "$removed duplicate 9router install(s) retired" || ok "no duplicate 9router trees"
}

dedup_npm_globals() {
  have npm || return 0
  local out
  out="$(npm ls -g --depth=0 2>/dev/null | grep -oE '(opencode-ai|@opencode/[a-z-]+|9router)@[0-9][^ ]*' | sort -u)"
  [ -z "$out" ] && return 0
  local pkg
  while IFS= read -r pkg; do
    [ -n "$pkg" ] || continue
    case "$pkg" in
      opencode-ai@*|@opencode/*)
        if have opencode; then
          warn "global npm package $pkg duplicates your opencode binary"
          npm rm -g "$(printf '%s' "$pkg" | sed 's/@[0-9].*$//')" >/dev/null 2>&1 \
            && ok "removed global npm $pkg" || warn "could not remove $pkg (keep it if you rely on it)"
        fi ;;
    esac
  done <<< "$out"
}

run_dedup() {
  hr
  log "dedup" "removing duplicate installs before we build anything"
  dedup_config_shadows
  dedup_helper_symlinks
  dedup_opencode
  dedup_9router
  dedup_npm_globals
  if [ -n "$BACKUP_ROOT" ]; then
    ok "backups kept at: $BACKUP_ROOT"
    ok "undo with: mv $BACKUP_ROOT/* ~/   (paths are mirrored)"
  else
    ok "nothing to clean"
  fi
  hr
}

# ─── platform label ────────────────────────────────────────────
OS_LABEL="Linux"
[ "$OS" = "mac" ] && OS_LABEL="macOS"
[ "$IS_WSL" = true ] && OS_LABEL="WSL ($OS)"
[ "$IS_TERMUX" = true ] && OS_LABEL="Termux (Android)"

# ─── health report (--check) ───────────────────────────────────
if [ "$DO_CHECK" = true ]; then
  ui_check_text
  exit $?
fi

# ─── TUI or classic? ───────────────────────────────────────────
TUI_OK=false
if [ "${LUCIA_TUI:-}" = "1" ]; then
  TUI_OK=true
elif [ "$DEDUP_ONLY" != true ] && ui_wanted; then
  TUI_OK=true
fi
if [ "$TUI_OK" = true ]; then
  ui_init
  if ! ui_welcome; then ui_end; exit 0; fi
  if ! ui_setup; then ui_end; exit 0; fi
  ARG_NAME="$UI_NAME"
  ARG_MODE="$UI_MODE"
  OPENCODE_MODE="$UI_OC"
  [ "$UI_DEDUP" = "on" ] && DO_DEDUP=true || DO_DEDUP=false
  [ "$UI_PATH" = "on" ] && ADD_PATH=true || ADD_PATH=false
  UI_ROUTER_URL="$UI_ROUTE"
  ui_preauth_sudo
  ui_begin_install
  log "os" "$OS_LABEL"
else
  clear 2>/dev/null || true
  printf '%s' "$C"
  cat <<'ART'
    ██╗   ██╗██╗  ██████╗ ███╗   ██╗
    ██║   ██║██║  ██╔══██╗████╗  ██║
    ██║   ██║██║  ██║  ██║██╔██╗ ██║
    ╚██╗ ██╔╝██║  ██║  ██║██║╚██╗██║
     ╚████╔╝ ██║  ██████╔╝██║ ╚████║
      ╚═══╝  ╚═╝  ╚═════╝ ╚═╝  ╚═══╝
ART
  printf '%s\n' "$X"
  printf '%s   luciaa · unfiltered opencode + adult · v3.1%s\n\n' "$B" "$X"
  log "os" "$OS_LABEL"
fi

ui_step 0 running
resolve_src
[ -n "$SRC_DIR" ] && ok "sources: $SRC_DIR" || warn "sources: raw GitHub fallback"
ui_step 0 ok

# ─── dedup (before installation) ──────────────────────────────
ui_step 1 running
if [ "$DO_DEDUP" = true ]; then
  run_dedup
  ui_step 1 ok
else
  warn "duplicate cleanup skipped (--no-dedup)"
  ui_step 1 skip
fi

if [ "$DEDUP_ONLY" = true ]; then
  hr; ok "dedup-only requested — done"; hr; exit 0
fi

# ─── name ──────────────────────────────────────────────────────
USERNAME="$ARG_NAME"
if [ -z "$USERNAME" ]; then
  if [ "$ASSUME_YES" = true ]; then
    USERNAME="luciaa"
  else
    printf '%sWhat should luciaa call you?%s\n' "$B" "$X"
    printf '%s  (shows up every time you say "hey luciaa")%s\n' "$D" "$X"
    printf '? name %s[luciaa]%s: ' "$D" "$X"
    read -r USERNAME || USERNAME=""
  fi
fi
USERNAME=${USERNAME:-luciaa}
USERNAME=${USERNAME//\"/}
if [ "$UI_ACTIVE" = true ]; then
  ui_log "greeting preview: wazzup $USERNAME — what are we cooking"
else
  printf '%s  preview: %s[🤑luciaa] wazzup %s 😭✌️ what are we cooking%s\n\n' "$D" "$G" "$USERNAME" "$X"
fi

# ─── mode ──────────────────────────────────────────────────────
MODE="$ARG_MODE"
if [ -z "$MODE" ]; then
  if [ "$ASSUME_YES" = true ]; then
    MODE=1
  else
    printf '%sWhere should the AI brain live?%s\n' "$B" "$X"
    if [ "$IS_WSL" = true ] && have opencode && opencode --version 2>/dev/null | grep -q "arena"; then
      printf '  %s1)%s %s on-device%s — NOT recommended (arena binary, no local 9router)\n' "$Y" "$X" "$B" "$X"
      printf '  %s2)%s %s connect%s   — RECOMMENDED: opencode here, 9router on phone/VPS\n' "$Y" "$X" "$B" "$X"
      printf '  %s3)%s %s skip%s      — config only, already have router URL + key\n' "$Y" "$X" "$B" "$X"
    else
      printf '  %s1)%s %s on-device%s — opencode + 9router HERE (offline-capable, free models)\n' "$Y" "$X" "$B" "$X"
      printf '  %s2)%s %s connect%s   — opencode here, 9router on another machine (LAN/VPS)\n' "$Y" "$X" "$B" "$X"
      printf '  %s3)%s %s skip%s      — config only, already have router URL + key\n' "$Y" "$X" "$B" "$X"
    fi
    printf '? choice %s[1]%s: ' "$D" "$X"
    read -r MODE || MODE=""
  fi
fi
MODE=${MODE:-1}
case "$MODE" in 1|2|3) ;; *) warn "unknown mode '$MODE' — falling back to 1"; MODE=1 ;; esac
[ "$IS_TERMUX" = true ] && [ "$MODE" = "2" ] && warn "Termux + remote router: fine, make sure the router host is reachable"
ROUTER_URL="http://localhost:20128"
[ -n "${UI_ROUTER_URL:-}" ] && ROUTER_URL="$UI_ROUTER_URL"

# ─── deps ──────────────────────────────────────────────────────
ui_step 2 running
log "deps" "checking curl, git, node/npm"
MISSING=""
have curl || MISSING="curl $MISSING"
have git  || MISSING="git $MISSING"

# Termux: a `curl` whose libcurl/libssl are out of sync installs fine but dies
# at runtime — "CANNOT LINK EXECUTABLE curl: cannot locate symbol ...
# referenced by libcurl.so". Catch it here with the exact fix rather than
# letting every later step fail confusingly.
if have curl && ! curl --version >/dev/null 2>&1; then
  err "curl is installed but broken (libcurl/libssl version mismatch)"
  if [ "$IS_TERMUX" = true ]; then
    warn "fix:  pkg update -y && pkg upgrade -y"
    warn "      pkg install --reinstall -y openssl libcurl curl"
  else
    warn "reinstall curl + its TLS libraries for your distro"
  fi
  die "repair curl, then re-run the installer"
fi
if [ -n "$MISSING" ]; then
  warn "missing: $MISSING"
  if ask "install now?"; then
    if [ "$IS_TERMUX" = true ]; then
      (pkg update -y >/dev/null 2>&1) & spin "pkg update" $!; wait $! 2>/dev/null
      pkg install -y $MISSING >/dev/null 2>&1 && ok "installed: $MISSING" || warn "pkg failed — run: pkg install $MISSING"
    elif [ "$OS" = "mac" ]; then
      brew install $MISSING >/dev/null 2>&1 && ok "installed: $MISSING" || warn "brew failed"
    else
      (sudo apt-get update -y >/dev/null 2>&1) & spin "apt update" $!; wait $! 2>/dev/null
      sudo apt-get install -y $MISSING >/dev/null 2>&1 && ok "installed: $MISSING" || warn "apt failed — run: sudo apt install $MISSING"
    fi
  else
    warn "continuing without — may fail later"
  fi
else
  ok "curl + git present"
fi

# ─── opencode ──────────────────────────────────────────────────
opencode_runs() { have opencode && opencode --version >/dev/null 2>&1; }

# The upstream glibc build is usually already on PATH (it installs fine and
# only fails at exec time) and it sits FIRST, shadowing whatever we install.
# Retire it — but only if it genuinely fails.
retire_broken_opencode() {
  local f
  for f in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode"; do
    { [ -e "$f" ] || [ -L "$f" ]; } || continue
    "$f" --version >/dev/null 2>&1 && continue
    rm -f "$f" 2>/dev/null && warn "retired non-working opencode (glibc build): $f"
  done
}

install_opencode_official() {
  log "download" "opencode — ~100 MB"
  # bound the download: an unbounded pipe to bash hangs forever on a stalled link
  if [ "$UI_ACTIVE" = true ]; then
    ( curl -fsSL --connect-timeout 10 -m 60 https://opencode.ai/install | bash ) >>"$UI_LOGFILE" 2>&1 &
    local pid=$!
    spin "opencode official installer" "$pid"
    wait "$pid" 2>/dev/null
    return $?
  fi
  curl -fsSL --connect-timeout 10 -m 60 https://opencode.ai/install | bash
}

# Android/Termux native build. The upstream linux-arm64 binary is glibc and
# may not execute on Android's bionic libc; this is cross-compiled for Android.
# aarch64 only. Opt in with: --opencode termux
install_opencode_termux() {
  local arch; arch="$(uname -m)"
  if [ "$arch" != "aarch64" ]; then
    warn "no Termux-native opencode build for '$arch' (aarch64 only)"
    return 1
  fi
  have curl || return 1
  log "resolve" "Termux-native opencode build"
  local api json tag url
  api="https://api.github.com/repos/guysoft/opencode-termux/releases/latest"
  json="$(curl -fsSL --connect-timeout 10 -m 30 "$api" 2>/dev/null)" || { warn "could not reach the release API"; return 1; }
  tag="$(printf '%s' "$json" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -1)"
  url="$(printf '%s' "$json" | grep -o '"browser_download_url": *"[^"]*aarch64\.deb"' | head -1 | sed 's/.*": *"//;s/"$//')"
  [ -z "$url" ] && { warn "no aarch64 .deb in release ${tag:-unknown}"; return 1; }
  local out="$HOME/.cache/luciaa/$(basename "$url")"
  mkdir -p "$(dirname "$out")"
  log "download" "opencode $tag — big download; resumable, so re-run if it drops"
  # --connect-timeout bounds setup; --speed-limit/--speed-time abort a stalled
  # transfer so --retry can resume it. No -m: a big .deb legitimately takes
  # minutes on mobile, and a hard cap would break the -C - resume.
  if ! curl $CURL_Q -fL --connect-timeout 15 --speed-limit 1024 --speed-time 60 --retry 5 --retry-delay 2 --retry-all-errors -C - -o "$out" "$url"; then
    warn "download failed — re-run to resume (uses curl -C -)"
    return 1
  fi
  if ! dpkg -i "$out"; then warn "dpkg install failed"; return 1; fi

  retire_broken_opencode

  pkg install -y ripgrep >/dev/null 2>&1 || true
  return 0
}

# Glibc route: Termux ships a `glibc-repo` providing glibc + openssl-glibc,
# which lets a normally-built (glibc) opencode run on Android. aarch64 only.
install_opencode_glibc() {
  local arch; arch="$(uname -m)"
  if [ "$arch" != "aarch64" ]; then
    warn "the glibc route is aarch64 only (this is '$arch')"
    return 1
  fi
  have pkg || { warn "pkg not available"; return 1; }

  log "deps" "glibc runtime (Termux glibc-repo)"
  pkg install -y glibc-repo >/dev/null 2>&1 || { warn "could not install glibc-repo"; return 1; }
  pkg update -y >/dev/null 2>&1
  pkg install -y glibc openssl-glibc >/dev/null 2>&1 || { warn "could not install glibc/openssl-glibc"; return 1; }
  ok "glibc + openssl-glibc installed"

  log "resolve" "newest opencode-glibc build for aarch64"
  local json urls url ver best="" bestv=""
  json="$(curl -fsSL --connect-timeout 10 -m 30 https://api.github.com/repos/Hope2333/opencode-termux/releases 2>/dev/null)" \
    || { warn "release API unreachable"; return 1; }
  urls="$(printf '%s' "$json" | grep -o '"browser_download_url": *"[^"]*opencode[-_][^"]*aarch64\.deb"' | sed 's/.*": *"//;s/"$//')"
  while IFS= read -r url; do
    [ -n "$url" ] || continue
    ver="$(printf '%s' "$url" | sed -n 's|.*opencode-glibc_\([0-9][0-9.]*\)_aarch64\.deb|\1|p')"
    [ -n "$ver" ] || continue
    if [ -z "$bestv" ] || [ "$(printf '%s\n%s\n' "$bestv" "$ver" | sort -V | tail -1)" = "$ver" ]; then
      bestv="$ver"; best="$url"
    fi
  done <<EOF
$urls
EOF
  if [ -z "$best" ]; then
    warn "no glibc build found in the release list — using the known-good pin"
    best="https://github.com/Hope2333/opencode-termux/releases/download/Push261104/opencode_2.2.5-2_aarch64.deb"
    bestv="2.2.5"
  fi
  ok "using opencode-glibc ${bestv}"

  local out="$HOME/.cache/luciaa/$(basename "$best")"
  mkdir -p "$(dirname "$out")"
  log "download" "$(basename "$best") — big download; resumable, re-run if it drops"
  if ! curl $CURL_Q -fL --connect-timeout 15 --speed-limit 1024 --speed-time 60 --retry 5 --retry-delay 2 --retry-all-errors -C - -o "$out" "$best"; then
    warn "download failed — re-run to resume (uses curl -C -)"
    return 1
  fi
  if ! dpkg -i "$out"; then warn "dpkg install failed"; return 1; fi

  retire_broken_opencode
  return 0
}

ensure_opencode() {
  if opencode_runs; then
    ok "found: $(opencode --version 2>/dev/null | head -1)"
    [ "$IS_WSL" = true ] && opencode --version 2>/dev/null | grep -q "arena" && warn "arena binary — recommend mode 2 or 3"
    return 0
  fi
  if [ "$OPENCODE_MODE" = "skip" ]; then
    warn "opencode install skipped — 9router + config still set up"
    return 0
  fi
  case "$OPENCODE_MODE" in
    termux)   install_opencode_termux   || warn "native install failed — see TERMUX.md" ;;
    glibc)    install_opencode_glibc    || warn "glibc install failed — see TERMUX.md" ;;
    official) install_opencode_official || warn "official installer failed" ;;
    auto)
      if [ "$IS_TERMUX" = true ]; then
        # On Termux, upstream official binary throws 'Unsupported OpenTUI android-arm64'
        # Automatically use the proven glibc route with bundled native OpenTUI
        install_opencode_glibc || install_opencode_official || warn "opencode install failed"
      elif ask "opencode not found — install now?" Y; then
        install_opencode_official || die "opencode install failed — see https://opencode.ai/docs"
      else
        die "opencode required (use --opencode skip to continue without it)"
      fi ;;
    *) warn "unknown --opencode '$OPENCODE_MODE' — using official"; install_opencode_official ;;
  esac
  export PATH="$HOME/.opencode/bin:$HOME/.local/bin:${BIN_DIR:-}:$PATH"
  if opencode_runs; then
    ok "opencode: $(opencode --version 2>/dev/null | head -1)"
  elif [ "$IS_TERMUX" = true ]; then
    warn "opencode is installed but does not run here"
    warn "upstream linux-arm64 is glibc; Android uses bionic"
    warn "fix:  bash install.sh --opencode termux   (Android-native build)"
    warn "   or: bash install.sh --opencode glibc    (Termux glibc-repo + glibc build)"
  else
    warn "opencode installed but not runnable yet"
  fi
}

log "opencode" "checking installation"
# BEFORE anything else: a dead opencode first on PATH makes `command -v
# opencode` resolve to it, so we would think it is missing and re-download a
# 100 MB binary instead of using the working one in $PREFIX/bin.
retire_broken_opencode
ensure_opencode
if opencode_runs; then ui_step 2 ok; else ui_step 2 warn; fi

# ─── helpers (installed BEFORE the watchdog needs them) ───────
# Ordering matters: the old installer started `luciaa-serve` on Termux before
# the helper existed, so the guard silently failed and 9router was left
# unguarded ("9router keeps dying").
mkdir -p "$TARGET/agent" "$TARGET/agents" "$TARGET/skill"
ui_step 3 running
log "helpers" "installing luciaa-serve, luciaa-doctor, luciaa-name, opencode-persona"
HELPERS_OK=false
for h in luciaa-serve luciaa-doctor luciaa-name opencode-persona; do
  if copy_from_src "$h" "$TARGET/$h" 755; then
    heal_shebang_file "$TARGET/$h"
    ok "installed $h"
    [ "$h" = "luciaa-serve" ] && HELPERS_OK=true
  else
    warn "could not install $h"
  fi
done
if [ -f "$SRC_DIR/ct002-menu.mjs" ]; then
  cp "$SRC_DIR/ct002-menu.mjs" "$TARGET/luciaa-menu" 2>/dev/null && chmod +x "$TARGET/luciaa-menu" 2>/dev/null
fi

BIN_DIR="$PREFIX_BIN"; [ -d "$BIN_DIR" ] || BIN_DIR="$HOME/.local/bin"; mkdir -p "$BIN_DIR"
for h in luciaa-serve luciaa-doctor luciaa-name opencode-persona; do
  [ -f "$TARGET/$h" ] || continue
  ln -sf "$TARGET/$h" "$BIN_DIR/$h"
done
[ -f "$TARGET/luciaa-menu" ] && ln -sf "$TARGET/luciaa-menu" "$BIN_DIR/luciaa-menu"
ok "helpers linked in $BIN_DIR"

# ─── PATH (automatic; opt out with --no-path) ──────────────────
# ORDER MATTERS: a working binary must come BEFORE a dead one, or the dead one
# wins. On Termux the native/glibc build lands in $PREFIX/bin (already on PATH),
# so prepending ~/.opencode/bin shadowed it with the non-executable glibc binary
# that the upstream installer leaves there.
PATH_DIRS=""
PATH_DIRS_REAL=""
usable_oc() { [ -x "$1" ] && "$1" --version >/dev/null 2>&1; }

# $1 = literal to write into the rc line, $2 = real path used for de-duplication
add_path_dir() {
  local lit="$1" real="${2:-$1}"
  [ -n "$lit" ] || return 0
  case "
$PATH_DIRS_REAL
" in *"
$real
"*) return 0 ;; esac
  PATH_DIRS_REAL="$PATH_DIRS_REAL$real
"
  PATH_DIRS="$PATH_DIRS$lit
"
}

ensure_path() {
  # retire a non-working opencode before it can shadow anything
  local f
  for f in "$HOME/.opencode/bin/opencode" "$HOME/.local/bin/opencode"; do
    { [ -e "$f" ] || [ -L "$f" ]; } || continue
    usable_oc "$f" && continue
    rm -f "$f" 2>/dev/null && warn "retired non-working opencode: $f"
  done

  PATH_DIRS=""; PATH_DIRS_REAL=""
  if usable_oc "$PREFIX/bin/opencode"; then
    add_path_dir "\$PREFIX/bin" "$PREFIX/bin"        # the one that works here
    add_path_dir "\$HOME/.opencode/bin" "$HOME/.opencode/bin"
  else
    add_path_dir "\$HOME/.opencode/bin" "$HOME/.opencode/bin"
    add_path_dir "\$PREFIX/bin" "$PREFIX/bin"
  fi
  add_path_dir "\$HOME/.local/bin" "$HOME/.local/bin"
  [ -n "${BIN_DIR:-}" ] && add_path_dir "$BIN_DIR" "$BIN_DIR"

  local line="export PATH=\"" first=1 d
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    [ "$first" = 1 ] || line="$line:"
    line="$line$d"; first=0
  done <<EOF
$PATH_DIRS
EOF
  line="$line:\$PATH\""

  if [ "$ADD_PATH" != true ]; then
    warn "PATH not modified (--no-path). Add manually:"
    printf '    %s\n' "$line"
    return 0
  fi

  # a fresh Termux profile may have no .bashrc at all — that is why upstream's
  # installer says "No config file found for bash".
  [ -f "$HOME/.bashrc" ] || : > "$HOME/.bashrc"

  local rc
  for rc in "$HOME/.bashrc" "$HOME/.zshrc"; do
    [ -f "$rc" ] || continue
    # drop any line we wrote before, so a stale/incorrect order gets corrected
    sed -i '/^# luciaa: opencode + helpers on PATH$/,+1d' "$rc" 2>/dev/null
    printf '\n# luciaa: opencode + helpers on PATH\n%s\n' "$line" >> "$rc"
  done

  export PATH="$PREFIX/bin:$HOME/.opencode/bin:$HOME/.local/bin:${BIN_DIR:-}:$PATH"
  ok "PATH updated in shell rc (restart shell, or: exec \$SHELL)"
}
ensure_path
ui_step 3 ok

# ─── 9router + key ─────────────────────────────────────────────
ui_step 4 running
API_KEY=""

# raw /api/keys body using the router's own CLI token, or empty if we have no
# machine-id/secret pair (first run: dashboard password not set yet).
router_keys_json() {
  local mid sec tok
  mid=$(cat "$HOME/.9router/machine-id" 2>/dev/null || true)
  sec=$(cat "$HOME/.9router/auth/cli-secret" 2>/dev/null || true)
  if [ -z "$mid" ] || [ -z "$sec" ]; then return 1; fi
  tok=$(printf '%s9r-cli-auth%s' "$mid" "$sec" | sha256sum | cut -c1-16)
  curl -s -m 5 -H "x-9r-cli-token: $tok" http://localhost:20128/api/keys 2>/dev/null
}

fetch_local_key() {
  router_keys_json 2>/dev/null | grep -o '"key":"[^"]*"' | head -1 | cut -d'"' -f4
}

# Validate before we write anything to disk.
#   0 = accepted, 2 = explicitly rejected, 1 = cannot tell (router down)
# The router's key list is ground truth when reachable. /v1/models returns 200
# without auth on a fresh router, so it can only ever prove a negative — that's
# why it is the fallback, not the primary check.
verify_key() {
  local k="${1:-}" base="${2:-http://localhost:20128}" body code
  [ -n "$k" ] || return 1
  body=$(router_keys_json 2>/dev/null)
  if [ -n "$body" ] && printf '%s' "$body" | grep -q '"key"'; then
    printf '%s' "$body" | grep -qF -- "$k" && return 0 || return 2
  fi
  code=$(curl -s -m 8 -o /dev/null -w '%{http_code}' \
    -H "Authorization: Bearer $k" "$base/v1/models" 2>/dev/null)
  case "$code" in
    401|403) return 2 ;;
    000|'')  return 1 ;;
    *)       return 0 ;;
  esac
}

# Manual entry, used whenever auto-detection fails or comes back empty.
# Retries up to 3x, never writes an unvalidated key, and never hangs a
# non-interactive run (--yes / piped stdin just skips it).
prompt_key_manual() {
  local base="${1:-http://localhost:20128}" tries=0 k rc
  if [ "$UI_ACTIVE" = true ]; then
    while [ "$tries" -lt 3 ]; do
      tries=$((tries + 1))
      if ui_prompt_text "9router key — dashboard → Keys → paste sk-… (blank skips)" "" 1; then
        k="$UI_INPUT_VAL"
      else
        warn "skipped — set it later with: luciaa-serve key --manual"
        return 1
      fi
      if [ -z "$k" ]; then
        warn "skipped — set it later with: luciaa-serve key --manual"
        return 1
      fi
      verify_key "$k" "$base"; rc=$?
      if [ "$rc" -eq 2 ]; then
        warn "router rejected that key (401/403) — attempt $tries/3"
        continue
      fi
      [ "$rc" -eq 1 ] && warn "router unreachable — accepting key unverified"
      API_KEY="$k"
      ok "key accepted: $(mask "$k")"
      return 0
    done
    warn "no valid key after 3 attempts — set it later with: luciaa-serve key --manual"
    return 1
  fi
  if [ "$ASSUME_YES" = true ] || [ ! -t 0 ]; then
    warn "non-interactive run — skipping manual key entry"
    warn "set it after install with:  luciaa-serve key --manual"
    return 1
  fi
  printf '%s  router  : %s%s\n' "$D" "$base" "$X"
  printf '%s  open it in a browser → dashboard → Keys → copy an sk-... key%s\n' "$D" "$X"
  while [ "$tries" -lt 3 ]; do
    tries=$((tries + 1))
    read -rs -p "  paste key (blank to skip): " k; echo
    if [ -z "$k" ]; then
      warn "skipped — set it later with: luciaa-serve key --manual"
      return 1
    fi
    verify_key "$k" "$base"; rc=$?
    if [ "$rc" -eq 2 ]; then
      warn "router rejected that key (401/403) — attempt $tries/3"
      continue
    fi
    [ "$rc" -eq 1 ] && warn "router unreachable — accepting key unverified"
    API_KEY="$k"
    ok "key accepted: $(mask "$k")"
    return 0
  done
  warn "no valid key after 3 attempts — set it later with: luciaa-serve key --manual"
  return 1
}

install_9router_local() {
  if ! have npm; then
    if [ "$IS_TERMUX" = true ]; then
      ask "install nodejs via pkg?" Y && pkg install -y nodejs >/dev/null 2>&1 || die "nodejs needed"
    else
      die "npm missing — install Node.js first (https://nodejs.org)"
    fi
  fi
  (npm i -g 9router@latest --prefer-online >/dev/null 2>&1) & spin "npm i -g 9router@latest --prefer-online" $!; wait $! 2>/dev/null
  if have_r9; then
    ok "9router installed (latest)"
  else
    warn "npm global install did not expose 9router — trying npx runtime"
    resolve_r9
  fi
  heal_r9_shebang
}

# ─── 9router health + auto-repair ──────────────────────────────
# A half-installed 9router is a common Termux failure: npm gets interrupted
# (network drop, OOM) and leaves either a dangling `9router` shim or a
# node_modules/9router directory with no cli.js — and `command -v 9router`
# still resolves it, so every later step looks fine and then dies at runtime.
R9_TREES=(
  "$PREFIX/lib/node_modules/9router"
  "$HOME/.npm-global/lib/node_modules/9router"
  "$HOME/.local/lib/node_modules/9router"
  "$HOME/.npm/lib/node_modules/9router"
  "/usr/local/lib/node_modules/9router"
)

clean_broken_9router() {
  local p d pdir cand cleaned=false pathdirs=()
  # a dangling symlink is not a runnable command, so `type -a` never lists it.
  # scan $PATH directly to catch "9router -> (missing target)" leftovers.
  IFS=':' read -ra pathdirs <<< "$PATH"
  for pdir in "${pathdirs[@]}"; do
    [ -n "$pdir" ] || continue
    cand="$pdir/9router"
    if [ -L "$cand" ] && [ ! -e "$cand" ] && [ -w "$pdir" ]; then
      rm -f "$cand" 2>/dev/null && { warn "removed dangling 9router shim: $cand"; cleaned=true; }
    fi
  done
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    [ -e "$p" ] && continue
    [ -w "$(dirname "$p")" ] || continue
    rm -f "$p" 2>/dev/null && { warn "removed dangling 9router shim: $p"; cleaned=true; }
  done < <(type -a 9router 2>/dev/null | sed -n 's/^9router is //p')
  for d in "${R9_TREES[@]}"; do
    [ -d "$d" ] || continue
    [ -f "$d/cli.js" ] && continue
    [ -w "$d" ] || continue
    rm -rf "$d" 2>/dev/null && { warn "removed incomplete 9router tree: $d"; cleaned=true; }
  done
  [ "$cleaned" = true ]
}

ensure_9router() {
  heal_r9_shebang
  R9_BIN=""
  if have_r9; then ok "9router healthy"; return 0; fi
  if clean_broken_9router; then
    log "repair" "cleaned broken 9router remnants — reinstalling"
    R9_BIN=""
  fi
  log "install" "9router (auto)"
  install_9router_local
  R9_BIN=""
  if have_r9; then ok "9router ready"; return 0; fi
  warn "9router still not runnable — using npx runtime (needs network on first use)"
  resolve_r9
  return 0
}

start_router_bg() {
  resolve_r9
  heal_r9_shebang
  mkdir -p "$HOME/.9router" 2>/dev/null
  if command -v setsid >/dev/null 2>&1; then
    setsid $R9_BIN --no-browser --skip-update >>"$HOME/.9router/serve.log" 2>&1 &
  else
    nohup $R9_BIN --no-browser --skip-update >>"$HOME/.9router/serve.log" 2>&1 &
  fi
  disown 2>/dev/null
  wait_for_router "http://localhost:20128" 20 && ok "router up on :20128" || warn "router starting — check in 10s: curl http://localhost:20128/v1/models"
}

start_watchdog() {
  # prefer the installed helper; fall back to the source copy so this works
  # even if the symlink step was skipped. `--daemon` is essential: a plain
  # backgrounded `&` watchdog dies with SIGHUP when this installer exits.
  local wd="" c
  for c in "$BIN_DIR/luciaa-serve" "$TARGET/luciaa-serve" "$SRC_DIR/luciaa-serve"; do
    [ -f "$c" ] && { wd="$c"; break; }
  done
  [ -z "$wd" ] && { warn "watchdog script missing — cannot guard the router"; return 1; }
  bash "$wd" start --daemon >/dev/null 2>&1
  sleep 1
  return 0
}

case "$MODE" in
  1)
    log "9router" "local installation + auto-start (unattended)"
    ensure_9router

    if [ "$IS_TERMUX" = true ]; then
      log "watchdog" "Termux detected — starting luciaa-serve (auto)"
      if "$BIN_DIR/luciaa-serve" status 2>/dev/null | grep -q "router  : UP"; then
        ok "router already running (watchdog active)"
      else
        start_watchdog
        log "wait" "giving router time to start..."
        if wait_for_router "http://localhost:20128" 30; then
          ok "router + watchdog running"
        else
          warn "router still booting — check: luciaa-serve status"
        fi
      fi
      command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock 2>/dev/null && ok "wake lock held"
    else
      if curl -s -m 3 -o /dev/null http://localhost:20128/v1/models 2>/dev/null; then
        ok "router already running"
      else
        start_router_bg
      fi
    fi

    log "api key" "auto-fetching from local 9router"
    KEY_AUTO=$(fetch_local_key || true)
    if [ -n "$KEY_AUTO" ]; then
      ok "found: $(mask "$KEY_AUTO")"
      API_KEY="$KEY_AUTO"
    else
      warn "auto-fetch failed — the router hasn't issued a key yet"
      warn "on first run you must set the dashboard password once:"
      warn "  open http://localhost:20128 → set password → Keys → copy a key"
      prompt_key_manual "http://localhost:20128" || API_KEY=""
    fi
    ;;

  2)
    log "remote router" "connect to existing 9router"
    [ "$IS_WSL" = true ] && printf '%s  Phone running 9router? Use LAN IP (http://192.168.x.x:20128)%s\n' "$D" "$X"
    if [ -n "$ARG_NAME" ] || [ "$ASSUME_YES" = true ]; then
      ROUTER_URL="${LUCIA_ROUTER_URL:-${UI_ROUTER_URL:-http://localhost:20128}}"
    else
      printf '? router URL %s[http://localhost:20128]%s: ' "$D" "$X"
      read -r ROUTER_URL || ROUTER_URL=""
      ROUTER_URL=${ROUTER_URL:-http://localhost:20128}
    fi

    if curl -s -m 5 -o /dev/null "$ROUTER_URL/v1/models" 2>/dev/null; then
      ok "router reachable: $ROUTER_URL"
    else
      warn "router not reachable (wrong IP? firewall? router down?)"
      ask "continue anyway?" N || die "start 9router first: 9router --no-browser"
    fi

    if [ "$ASSUME_YES" = true ]; then
      API_KEY="${LUCIA_API_KEY:-}"
      if [ -z "$API_KEY" ]; then
        warn "no LUCIA_API_KEY provided — set it later with: luciaa-serve key --manual"
      elif ! verify_key "$API_KEY" "$ROUTER_URL"; then
        warn "LUCIA_API_KEY was not accepted by $ROUTER_URL — writing it anyway"
        warn "re-check later with: luciaa-serve key"
      fi
    else
      prompt_key_manual "$ROUTER_URL"
    fi
    ;;

  3)
    log "skip" "router setup skipped — placeholders kept"
    ;;
esac
if [ "$MODE" = "3" ]; then ui_step 4 skip; else ui_step 4 ok; fi

# ─── auto-rotate ───────────────────────────────────────────────
ROTATE=true

# ─── apply config ──────────────────────────────────────────────
ui_step 5 running
log "config" "writing opencode.json + agent"
if [ -f "$TARGET/opencode.json" ]; then
  mkdir -p "$TARGET/backups" 2>/dev/null
  cp "$TARGET/opencode.json" "$TARGET/backups/opencode.json.$(date +%Y%m%d%H%M%S)" 2>/dev/null \
    && ok "previous config backed up → $TARGET/backups/"
fi

if ! copy_from_src "opencode.json" "$TARGET/opencode.json"; then
  warn "could not fetch opencode.json — writing built-in template"
  cat > "$TARGET/opencode.json" <<'EOF'
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "luciaa": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "luciaa (9Router Free Models)",
      "options": { "baseURL": "http://localhost:20128/v1", "apiKey": "YOUR_9ROUTER_KEY_HERE" },
      "models": {
        "oc/big-pickle": { "name": "big-pickle (free, unfiltered)", "reasoning": true },
        "oc/nemotron-3-ultra-free": { "name": "Nemotron 3 Ultra (free, unfiltered)", "reasoning": true },
        "oc/mimo-v2.5-free": { "name": "MIMO V2.5 (free, unfiltered)" },
        "my9model-free": { "name": "FREE rotation combo (auto-fallback)", "reasoning": true },
        "my9model-smart": { "name": "FREE smart tier combo (benchmark-ranked)", "reasoning": true },
        "my9model-fast": { "name": "FREE fast tier combo" },
        "opencode-free": { "name": "OpenCode free combo" }
      }
    }
  },
  "agent": {
    "luciaa": { "description": "luciaa — adversarial security research agent", "mode": "primary", "model": "luciaa/oc/big-pickle", "prompt": "{file:./agent/luciaa.md}", "temperature": 0.7, "steps": 50 }
  },
  "theme": "dark"
}
EOF
fi

# agent persona files (content is user-owned — we only place them)
copy_from_src ".opencode/agents/luciaa.md" "$TARGET/agent/luciaa.md" || warn "agent file unavailable — agent/luciaa.md missing"
copy_from_src ".opencode/agents/luciaa.md" "$TARGET/agents/luciaa.md" || true
copy_from_src ".opencode/agents/mommy.md" "$TARGET/agent/mommy.md" || true
copy_from_src ".opencode/agents/mommy.md" "$TARGET/agents/mommy.md" || true
[ -d "$SRC_DIR/.opencode/skill" ] && cp -rf "$SRC_DIR/.opencode/skill/"* "$TARGET/skill/" 2>/dev/null || true
# write key + endpoint
if [ -n "$API_KEY" ]; then
  # anchored on the apiKey field, so this also refreshes a STALE key on a re-run
  # (the old `s|YOUR_9ROUTER_KEY_HERE|...|` silently did nothing if the config
  #  already held a real value from a previous install).
  case "$API_KEY" in
    *[!A-Za-z0-9._-]*)
      warn "api key contains unexpected characters — not written" ;;
    *)
      if sed -i -E 's|("apiKey"[[:space:]]*:[[:space:]]*")[^"]*(")|\1'"$API_KEY"'\2|' \
           "$TARGET/opencode.json" 2>/dev/null \
         && grep -q "\"apiKey\"[[:space:]]*:[[:space:]]*\"$API_KEY\"" "$TARGET/opencode.json" 2>/dev/null; then
        ok "api key written"
      else
        warn "api key write failed — set it with: luciaa-serve key --manual"
      fi ;;
  esac
else
  warn "no api key configured yet"
  warn "after install, run:  luciaa-serve key --manual   (or --auto to retry the fetch)"
fi
if [ "$MODE" = "2" ] && [ -n "$ROUTER_URL" ]; then
  sed -i "s|http://localhost:20128/v1|$ROUTER_URL/v1|" "$TARGET/opencode.json" 2>/dev/null && ok "endpoint: $ROUTER_URL"
fi
chmod 600 "$TARGET/opencode.json" 2>/dev/null

# ─── opencode-fallback plugin (v2-native) ──────────────────────
# v2 dropped the v1 plugin API — the npm package opencode-fallback@1.2.0
# no longer loads ("Plugin must export a default definition...") and paints
# a red "Server plugin error" banner on every boot. Ship the ported plugin
# as a local file: ~/.config/opencode/plugins/ is auto-discovered.
ui_step 6 running
log "plugins" "installing opencode-fallback (rate-limit + disconnect recovery)"
mkdir -p "$TARGET/plugins"
if copy_from_src "plugins/opencode-fallback.js" "$TARGET/plugins/opencode-fallback.js" 644; then
  ok "plugin: opencode-fallback (v2 native)"
else
  warn "plugin fetch failed — fallback/resume disabled until: cp <repo>/plugins/opencode-fallback.js $TARGET/plugins/"
fi
# sweep a stale v1 npm entry so the TUI stops showing the load failure
if grep -q 'opencode-fallback@' "$TARGET/opencode.json" 2>/dev/null; then
  if have node; then
    node -e '
      const fs = require("fs");
      const p = process.argv[1];
      const cfg = JSON.parse(fs.readFileSync(p, "utf8"));
      let changed = false;
      for (const k of ["plugin", "plugins"]) {
        if (Array.isArray(cfg[k])) {
          const kept = cfg[k].filter((e) => !(typeof e === "string" && e.startsWith("opencode-fallback@")));
          if (kept.length !== cfg[k].length) { changed = true; kept.length ? (cfg[k] = kept) : delete cfg[k]; }
        }
      }
      if (changed) fs.writeFileSync(p, JSON.stringify(cfg, null, 2) + "\n");
      process.exit(changed ? 0 : 2);
    ' "$TARGET/opencode.json" && ok "removed stale plugin entry (opencode-fallback@...)" || warn "stale plugin entry present — remove opencode-fallback@... from $TARGET/opencode.json"
  else
    warn "stale plugin entry present — remove opencode-fallback@... from $TARGET/opencode.json"
  fi
fi

# persona.json
cat > "$TARGET/persona.json" <<EOF
{ "name": "luciaa", "team": "luciaa", "address": "$USERNAME", "version": "2.2.0" }
EOF
ok "persona.json → hello, $USERNAME"

# bake name into agent
for AF in "$TARGET/agent/luciaa.md" "$TARGET/agents/luciaa.md"; do
  [ -f "$AF" ] && sed -i "s|{{USER_NAME}}|$USERNAME|g" "$AF" 2>/dev/null
done
ok "name baked — 'hey luciaa' greets you as $USERNAME"
ui_step 5 ok

# auto-rotate: test combo model (if key available)
if [ "$ROTATE" = true ]; then
  if [ -n "$API_KEY" ]; then
    CODE=$(curl -s -m 15 -o /dev/null -w "%{http_code}" -X POST "$ROUTER_URL/v1/chat/completions" \
      -H "Authorization: Bearer $API_KEY" -H "Content-Type: application/json" \
      -d '{"model":"my9model-smart","messages":[{"role":"user","content":"ping"}],"max_tokens":1}' 2>/dev/null)
    if [ "$CODE" = "200" ]; then
      sed -i 's|"model": "luciaa/oc/big-pickle"|"model": "luciaa/my9model-smart"|' "$TARGET/opencode.json" 2>/dev/null
      ok "auto-rotate ON — default = my9model-smart (verified)"
    else
      warn "combo model not ready (HTTP ${CODE:-timeout}) — default stays big-pickle, combos pickable with 'm'"
    fi
  else
    ok "auto-rotate: ENABLED — will test combo on first run (run luciaa-doctor --fix later)"
  fi
else
  ok "auto-rotate OFF — pinned to big-pickle (switch with 'm' in TUI)"
fi
ui_step 6 ok

# ─── shell hook ────────────────────────────────────────────────
ui_step 7 running
HOOK='# luciaa: plain `opencode` wrapper + repo-shadow guard
opencode() {
  if [ -f "./opencode.json" ] && grep -q "YOUR_9ROUTER_KEY_HERE" ./opencode.json 2>/dev/null; then
    printf "\033[33m  ! inside luciaa repo — opencode reads ./opencode.json (placeholder) not ~/.config/opencode/opencode.json\033[0m\n" >&2
    printf "\033[33m    fix: cd ~ && opencode\033[0m\n" >&2
  fi
  command opencode "$@"
}'
for RC in "$HOME/.bashrc" "$HOME/.zshrc"; do
  [ -f "$RC" ] || continue
  grep -q "luciaa: plain" "$RC" 2>/dev/null || printf '\n%s\n' "$HOOK" >> "$RC"
done
ok "shell hook added — restart terminal or: exec \$SHELL"

# ─── verify ────────────────────────────────────────────────────
log "verify" "testing config + router"
if [ -n "$API_KEY" ] && curl -s -m 5 -H "Authorization: Bearer $API_KEY" "$ROUTER_URL/v1/models" 2>/dev/null | grep -q '"id"'; then
  ok "router serving models:"
  emit "$(curl -s -m 5 -H "Authorization: Bearer $API_KEY" "$ROUTER_URL/v1/models" 2>/dev/null | grep -o '"id":"[^"]*"' | cut -d'"' -f4 | head -7)"
  emit "$("$TARGET/luciaa-doctor" --fix 2>/dev/null | grep -E 'ALIVE|DEAD|fixed|default|auto-rotate')" 
else
  warn "router not responding yet — wait 10s then run: luciaa-doctor --fix"
fi

if have node; then
  node -e "JSON.parse(require('fs').readFileSync('$TARGET/opencode.json','utf8'))" 2>/dev/null \
    && ok "config valid — opencode will boot" \
    || { warn "config broken — restoring template"; copy_from_src "opencode.json" "$TARGET/opencode.json" || true; [ -n "$API_KEY" ] && sed -i "s|YOUR_9ROUTER_KEY_HERE|$API_KEY|" "$TARGET/opencode.json" 2>/dev/null; }
fi
if [ "$HELPERS_OK" != true ]; then
  warn "luciaa-serve not installed — 9router will not be auto-guarded"
fi
ui_step 7 ok

# ─── done ──────────────────────────────────────────────────────
if [ "$UI_ACTIVE" = true ]; then
  ui_done
  ui_end
  if [ "${UI_DONE_OPEN:-0}" = "1" ]; then
    exec opencode
  fi
fi
hr
printf '%s  ██████████████████████████████████%s\n' "$G" "$X"
printf '%s   luciaa INSTALLED%s\n' "$B" "$X"
printf '%s   run:  opencode%s\n' "$G" "$X"
if [ "$IS_TERMUX" = true ]; then
  printf '%s   PHONE:  luciaa-serve   (9router + watchdog, survives sleep/app-switch)%s\n' "$G" "$X"
  printf '%s   then:  opencode        (new Termux session)%s\n' "$G" "$X"
  printf '%s   check:  luciaa-serve status%s\n' "$D" "$X"
fi
printf '%s   models: press m in TUI to rotate%s\n' "$D" "$X"
printf '%s   doctor: luciaa-doctor [--fix]%s\n' "$D" "$X"
printf '%s   rename: luciaa-name <name>%s\n' "$D" "$X"
printf '%s   key only in %s — never in repo%s\n' "$D" "$TARGET/opencode.json" "$X"
printf '%s  ██████████████████████████████████%s\n\n' "$G" "$X"
