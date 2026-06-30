#!/bin/sh
# herdr plugin action: dump the focused pane's scrollback to a file.
#
# Usage (from the manifest): sh dump-scrollback.sh <html|text>
#
# Herdr sets HERDR_PANE_ID to the focused pane when the action is invoked, so
# we just read the pane Herdr hands us.
#
# Output directory precedence (first that is set wins):
#   1. HERDR_SCROLLBACK_DIR              (env override)
#   2. output_dir in the config file     ($HERDR_PLUGIN_CONFIG_DIR/config)
#   3. ~/Desktop                          (default)
#
# Other overridable env:
#   HERDR_SCROLLBACK_LINES     scrollback lines to grab (default: 100000)
#   HERDR_SCROLLBACK_TEMPLATE  filename template, sans extension
#                              (default: "{workspace} %Y-%m-%d at %H-%M-%S")
#   HERDR_SCROLLBACK_THEME     HTML color theme: auto | dark | light
#                              (default: auto)
#
# The template is run through `date`, so any strftime placeholder works
# (%Y %m %d %H %M %S ...). The tokens {workspace} and {tab} are also expanded
# to the focused workspace / tab label. The file extension (.html / .txt) is
# appended automatically.
set -eu

MODE="${1:-html}"
HERDR="${HERDR_BIN_PATH:-herdr}"
PANE="${HERDR_PANE_ID:-}"
if [ -z "$PANE" ]; then
  echo "no focused pane (HERDR_PANE_ID unset)" >&2
  exit 1
fi

# --- config -----------------------------------------------------------------
# The config file is a simple `key = value` data file (NOT sourced as shell), so
# it can only ever set the keys we look for — it cannot clobber the script's own
# variables or run commands. Recognised keys:
#   output_dir = "$HOME/captures"
#   name_template = "{workspace} %Y-%m-%d"
CONFIG_FILE="${HERDR_PLUGIN_CONFIG_DIR:-}/config"

# Read one key from the config file: last `key = value` wins, surrounding
# quotes and trailing whitespace are stripped, commented lines are ignored.
read_config_value() {
  [ -f "$CONFIG_FILE" ] || return 0
  val="$(sed -n "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*//p" "$CONFIG_FILE" | tail -n1)"
  val="${val%"${val##*[![:space:]]}"}"   # trim trailing whitespace
  case "$val" in
    \"*\") val="${val#\"}"; val="${val%\"}" ;;
    \'*\') val="${val#\'}"; val="${val%\'}" ;;
  esac
  printf '%s' "$val"
}

output_dir="$(read_config_value output_dir)"
name_template="$(read_config_value name_template)"
theme="$(read_config_value theme)"

DEST_DIR="${HERDR_SCROLLBACK_DIR:-${output_dir:-$HOME/Desktop}}"
# Expand a leading ~ or a literal $HOME/${HOME} written in the config file.
# shellcheck disable=SC2088  # ~ here is a literal match pattern, not expansion
case "$DEST_DIR" in
  "~") DEST_DIR="$HOME" ;;
  "~/"*) DEST_DIR="$HOME/${DEST_DIR#~/}" ;;
esac
DEST_DIR="$(printf '%s' "$DEST_DIR" | sed -e "s|\${HOME}|$HOME|g" -e "s|\$HOME|$HOME|g")"

LINES="${HERDR_SCROLLBACK_LINES:-100000}"

# --- filename template ------------------------------------------------------
# Keep the default in its own var: a literal { } inside a ${x:-default} would
# terminate the parameter expansion at the first brace.
DEFAULT_TEMPLATE='{workspace} %Y-%m-%d at %H-%M-%S'
TEMPLATE="${HERDR_SCROLLBACK_TEMPLATE:-${name_template:-$DEFAULT_TEMPLATE}}"
# Expand {workspace} / {tab} from the invocation context, when available.
ws_label=""; tab_label=""
if [ -n "${HERDR_PLUGIN_CONTEXT_JSON:-}" ] && command -v jq >/dev/null 2>&1; then
  ws_label="$(printf '%s' "$HERDR_PLUGIN_CONTEXT_JSON" | jq -r '.workspace_label // ""' 2>/dev/null || true)"
  tab_label="$(printf '%s' "$HERDR_PLUGIN_CONTEXT_JSON" | jq -r '.tab_label // ""' 2>/dev/null || true)"
fi
TEMPLATE="$(printf '%s' "$TEMPLATE" | sed -e "s|{workspace}|${ws_label}|g" -e "s|{tab}|${tab_label}|g")"
# Resolve strftime placeholders, then strip any path separators so the
# template can only ever name a file, not escape into another directory.
NAME="$(date "+$TEMPLATE")"
NAME="$(printf '%s' "$NAME" | tr '/' '-')"
# Trim leading/trailing whitespace (e.g. an empty {workspace} leaving a gap).
NAME="$(printf '%s' "$NAME" | sed -e 's|^[[:space:]]*||' -e 's|[[:space:]]*$||')"
[ -n "$NAME" ] || NAME="term $(date '+%Y-%m-%d at %H-%M-%S')"

mkdir -p "$DEST_DIR"

notify() { "$HERDR" notification show "$1" --body "$2" --sound "$3" >/dev/null 2>&1 || true; }

# Best-effort guess of whether the surrounding terminal is "light" or "dark".
# Order: COLORFGBG (if the terminal exports it), then Ghostty's resolved
# background color. Falls back to dark when there is no signal. (Herdr renders
# the scrollback in its own theme but exposes no way to query it, so the host
# terminal's background is used as a proxy — few people pair a dark terminal
# with a light multiplexer theme.)
detect_theme() {
  # 1. COLORFGBG is "fg;bg" (or "fg;;bg"); a light bg index means a light bg.
  case "${COLORFGBG:-}" in
    *\;*) case "${COLORFGBG##*;}" in 7|9|15) echo light; return ;; *) echo dark; return ;; esac ;;
  esac
  # 2. Ghostty: ask it for its resolved background (includes theme + defaults).
  if [ "${TERM_PROGRAM:-}" = "ghostty" ] || [ -n "${GHOSTTY_BIN_DIR:-}" ]; then
    gb="${GHOSTTY_BIN_DIR:+$GHOSTTY_BIN_DIR/ghostty}"
    [ -n "$gb" ] && [ -x "$gb" ] || gb="$(command -v ghostty || true)"
    if [ -n "$gb" ]; then
      hex="$("$gb" +show-config 2>/dev/null \
        | sed -n 's/^[[:space:]]*background[[:space:]]*=[[:space:]]*#\{0,1\}//p' | tail -n1)"
      case "$hex" in
        [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
          # printf '%d' on a 0x constant is portable; sh's 16# base form is not.
          r=$(printf '%d' "0x${hex%????}"); t="${hex#??}"
          g=$(printf '%d' "0x${t%??}"); b=$(printf '%d' "0x${t#??}")
          # perceived luminance 0..255; >= 128 reads as a light background
          if [ $(( (299*r + 587*g + 114*b) / 1000 )) -ge 128 ]; then echo light; else echo dark; fi
          return ;;
      esac
    fi
  fi
  # 3. No usable signal.
  echo dark
}

case "$MODE" in
  text)
    OUT="${DEST_DIR}/${NAME}.txt"
    # recent-unwrapped joins soft-wrapped rows back into logical lines, which
    # is what you want in a plain-text artifact you might paste or grep later.
    "$HERDR" pane read "$PANE" --source recent-unwrapped --lines "$LINES" >"$OUT"
    ;;
  html)
    OUT="${DEST_DIR}/${NAME}.html"
    AHA="$(command -v aha || true)"
    for cand in /opt/homebrew/bin/aha /usr/local/bin/aha /usr/bin/aha; do
      [ -n "$AHA" ] && break
      [ -x "$cand" ] && AHA="$cand"
    done
    if [ -z "$AHA" ]; then
      notify "Scrollback capture failed" "aha not found — install it (brew install aha)" request
      echo "aha not found on PATH" >&2
      exit 1
    fi
    # Resolve the page theme. "auto" detects from the terminal (see detect_theme);
    # OS appearance is deliberately ignored — a dark terminal in light mode is
    # common, so it would be a misleading signal.
    THEME="${HERDR_SCROLLBACK_THEME:-${theme:-auto}}"
    [ "$THEME" = "auto" ] && THEME="$(detect_theme)"
    # aha --black gives white-on-black; plain aha gives black-on-white (light).
    [ "$THEME" = "light" ] && AHA_THEME="" || AHA_THEME="--black"

    TMP="$(mktemp -t herdr-dump)"
    trap 'rm -f "$TMP"' EXIT
    # --source recent : rendered scrollback as the user sees it
    # --ansi          : keep SGR colors (aha turns truecolor escapes into CSS)
    "$HERDR" pane read "$PANE" --source recent --lines "$LINES" --ansi >"$TMP"
    # --ignore-cr avoids doubled blank lines from the \r herdr emits per row.
    # shellcheck disable=SC2086  # AHA_THEME is intentionally unquoted (may be empty)
    "$AHA" $AHA_THEME --ignore-cr --title "$NAME" <"$TMP" \
      | sed 's|</title>|</title><style>pre { font-family: "Hack Nerd Font", monospace; font-size: 14px; }</style>|' \
      >"$OUT"
    ;;
  *)
    echo "unknown mode: $MODE (expected html or text)" >&2
    exit 1
    ;;
esac

notify "Scrollback saved" "$OUT" "done"
echo "$OUT"
