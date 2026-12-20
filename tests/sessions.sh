#!/usr/bin/env bash
# Session manager and floating pane check, on tmux servers of its own; needs tmux 3.8
set -euo pipefail
unset TMUX TMUX_PANE

TPAD="$(cd "$(dirname "$0")/.." && pwd)/tpad.tmux"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
# Keeps the test's sockets out of the user's tmux directory
export TMUX_TMPDIR="$TMP"
IN=in OUT=out
export XDG_STATE_HOME="$TMP/state"

# The plugin runs on the inner server; the outer one is the terminal showing it
inner() { tmux -L "$IN" "$@"; }
outer() { tmux -L "$OUT" "$@"; }
screen() { outer capture-pane -p -t o; }
keys() { outer send-keys -t o "$@"; }
trap 'inner kill-server; outer kill-server; rm -rf "$TMP"' EXIT

wait_for() {
  for _ in $(seq 100); do
    eval "$1" && return
    sleep 0.05
  done
  echo "FAIL (line ${BASH_LINENO[0]}): $1" >&2
  screen >&2
  inner list-windows -a -F '#{session_name} #{window_name} #{session_attached}' >&2
  exit 1
}
refute() {
  if "$@"; then
    echo "FAIL (line ${BASH_LINENO[0]}): unexpected: $*" >&2
    exit 1
  fi
}
shown() { screen | grep -qF -- "$1"; }
attached() { [[ "$(inner display-message -p -t "=$1:" '#{session_attached}' 2>/dev/null)" == 1 ]]; }
live() { inner has-session -t "=$1" 2>/dev/null; }
no_popup() { [[ "$(inner list-clients | wc -l)" == 1 ]]; }

# app is a prefix of app2, and "it's #1 \$x" needs quoting
mkdir -p "$TMP/app" "$TMP/app2" "$TMP/it's #1 \$x"
inner -f /dev/null new-session -d -s main -c "$TMP/app" -x 120 -y 40
inner set -g default-shell /bin/sh
inner respawn-pane -k -t main:
inner set -g @tpad-bind-sessions C-l
inner set -g @tpad-git-bind C-g
inner set -g @tpad-git-per-dir true
inner set -g @tpad-win-bind C-w
inner set -g @tpad-win-per-dir window
inner run-shell "$TPAD"
outer -f /dev/null new-session -d -s o -x 120 -y 40 "env -u TMUX tmux -L $IN attach -t main"
wait_for '[[ -n "$(inner list-clients)" ]]'

# A new name that breaks unless it's quoted everywhere
NAME="zed's two"

# Open with the key, then rename in the tree: the list holds only tpad sessions
keys C-b C-g
wait_for 'attached tpad_git_app'
# Eject needs the prefix: a bare C-e belongs to the program in the popup
refute grep -qw C-e <<<"$(inner list-keys -T tpad_git)"
keys C-g
wait_for no_popup
keys C-b C-l
wait_for 'shown "tpad_git_app: git: $TMP/app"'
refute shown 'main: '
keys :
wait_for 'shown "(current)"'
keys "rename-session \"$NAME\"" Enter
wait_for 'live "$NAME"'

# Enter opens the renamed session; its key closes and opens it, without a second one
keys Enter
wait_for 'attached "$NAME"'
keys C-g
wait_for no_popup
keys C-b C-g
wait_for 'attached "$NAME"'
refute live tpad_git_app
keys C-g
wait_for no_popup

# Kill it in the tree, then reopen it from recent while app2 is live
inner send-keys -t main: "cd '$TMP/app2'" Enter
wait_for '[[ "$(inner display-message -p -t main: "#{pane_current_path}")" == "$TMP/app2" ]]'
keys C-b C-g
wait_for 'attached tpad_git_app2'
keys C-g
wait_for no_popup
keys C-b C-l
wait_for 'shown "$NAME: git: "'
inner kill-session -t =tpad_git_app2
keys x
wait_for 'shown "Kill session $NAME"'
keys y
wait_for '! live "$NAME"'
keys q
inner send-keys -t main: "cd '$TMP/app2'" Enter
keys C-b C-g
wait_for 'attached tpad_git_app2'
keys C-g
wait_for no_popup
keys C-b C-l
wait_for 'shown "git: $TMP/app "'
refute shown "git: $TMP/app2"
keys 1
wait_for 'attached tpad_git_app'
[[ "$(inner display-message -p -t =tpad_git_app: '#{session_path}')" == "$TMP/app" ]]
keys C-g
wait_for no_popup

# Window mode: reopen a closed directory from inside the same instance's popup
printf 'win\t%s\n' "$TMP/it's #1 \$x" >>"$XDG_STATE_HOME/tpad/recent"
keys C-b C-w
wait_for 'attached tpad_win'
keys C-b C-l
wait_for 'shown "win: $TMP/it'"'"'s #1 \$x"'
keys 1
wait_for '[[ "$(inner display-message -p -t =tpad_win: "#{@tpad-dir}")" == "$TMP/it'"'"'s #1 \$x" ]]'
attached tpad_win
keys C-w
wait_for no_popup

# Floating panes
floats() { inner list-panes -t main: -f '#{@tpad-float}' -F '#{pane_left},#{pane_top} #{pane_width}x#{pane_height}'; }
active() { inner display-message -p -t main: '#{pane_id}'; }
tile="$(active)"
inner set -g @tpad-pad-bind C-p
inner set -g @tpad-pad-mode pane
inner set -g @tpad-pad-border_lines rounded
inner set -g @tpad-pad-width 50%
inner set -g @tpad-pad-height 10
inner set -g @tpad-pad-pos_x 350%
inner set -g @tpad-pad-pos_y 15
inner run-shell "$TPAD"

# Opens where a popup would, and the pane beside it takes keys
keys C-b C-p
wait_for 'attached tpad_pad'
wait_for 'shown "TPad: Pad"'
[[ "$(floats)" == "61,6 58x8" ]]
keys 'echo in-$((40 + 2))' Enter
wait_for 'inner capture-pane -p -t =tpad_pad: | grep -q in-42'
inner select-pane -t "$tile"
keys 'echo beside-$((40 + 2))' Enter
wait_for 'inner capture-pane -p -t "$tile" | grep -q beside-42'

# The key hides it from the pane beside it, and shows it where it was moved, with its scrollback
float="$(inner list-panes -t main: -f '#{@tpad-float}' -F '#{pane_id}')"
inner move-pane -t "$float" -X 5 -Y 3
keys C-b C-p
wait_for '[[ -z "$(floats)" ]]'
live tpad_pad
keys C-b C-p
wait_for 'attached tpad_pad'
[[ "$(floats)" == "6,4 58x8" ]]
wait_for 'shown in-42'

# Full-screen, then hide from inside, without the prefix: the place survives
keys C-b C-f
wait_for '[[ "$(floats)" == "0,0 120x39" ]]'
keys C-p
wait_for '[[ -z "$(floats)" ]]'
keys C-b C-p
wait_for '[[ "$(floats)" == "6,4 58x8" ]]'

# A popup opens over it and leaves it alone
wait_for 'attached tpad_pad'
keys C-b C-g
wait_for 'shown "TPad: Git"'
[[ "$(floats)" == "6,4 58x8" ]]
keys C-g
wait_for '! shown "TPad: Git"'

# close forgets the place
client="$(inner list-clients -f '#{==:#{session_name},main}' -F '#{client_name}')"
inner run-shell "$TPAD close pad $client"
wait_for '[[ -z "$(floats)" ]]'
live tpad_pad
inner run-shell "$TPAD open pad $client"
wait_for '[[ "$(floats)" == "61,6 58x8" ]]'

# Eject into the window beside it, with the outer prefix, and reclaim
wait_for 'attached tpad_pad'
keys C-b C-e
wait_for '[[ -z "$(floats)" && "$(inner list-panes -t main: | wc -l)" == 2 ]]'
keys C-b C-p
wait_for 'attached tpad_pad'
wait_for '[[ -n "$(floats)" && "$(inner list-panes -t main: | wc -l)" == 2 ]]'
keys C-p
wait_for '[[ -z "$(floats)" ]]'

# tmux without floating panes: a popup, and one warning
mkdir "$TMP/bin"
printf '#!/bin/sh\n[ "$1" = list-commands ] && exit 1\nexec %s "$@"\n' "$(command -v tmux)" >"$TMP/bin/tmux"
chmod +x "$TMP/bin/tmux"
inner set-environment -g PATH "$TMP/bin:$PATH"
keys C-b C-p
wait_for 'shown "needs tmux 3.8"'
wait_for 'attached tpad_pad'
[[ -z "$(floats)" ]]
keys C-p
wait_for no_popup
inner display-message -d 1 ' '
wait_for '! shown "needs tmux 3.8"'
keys C-b C-p
wait_for 'attached tpad_pad'
refute shown "needs tmux 3.8"

echo PASS
