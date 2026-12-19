#!/usr/bin/env bash
set -eo pipefail

# Configuration
if [[ "$(tmux show-options -gqv @tpad-debug)" == "true" ]]; then
  LOG_FILE="${XDG_CACHE_HOME:-$HOME/.cache}/tpad.log"
  exec &>>"$LOG_FILE"

  set -x
fi

readonly CURRENT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly TPAD_SCRIPT="${CURRENT_DIR}/tpad.tmux"
readonly RECENT_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/tpad/recent"
# A session's original name: how tpad still finds it after a rename
readonly TARGET_FORMAT='#{?@tpad-target,#{@tpad-target},#{session_name}}'

declare -A DEFAULTS=(
  [title]="#[fg=terminal,bold] 󱂬 TPad: @instance@ "
  [dir]="$HOME"
  [width]="60%"
  [height]="60%"
  [style]="fg=blue"
  [border_style]="fg=cyan,rounded"
)

main() {
  check_dependencies
  case "${1:-}" in
  toggle | open | close) toggle_popup "$2" "${3:-}" "$1" ;;
  fullscreen) toggle_fullscreen "${2:-}" ;;
  eject) eject_pane "${2:-}" ;;
  sessions) show_sessions "${2:-$(tmux display-message -p '#{client_name}')}" ;;
  # Used by the sessions menu and tree
  _tree) show_tree "$2" ;;
  _pick) pick_session "$2" ;;
  _reopen) toggle_popup "$2" "$3" open "$(base64 -d <<<"$4")" ;;
  "") initialize_instances ;;
  *)
    show_help
    exit 1
    ;;
  esac
}

get_global_config() {
  local key="$1"
  local default="$2"
  local val="$(tmux show-option -gqv "@tpad-${key}")"
  echo "${val:-$default}"
}

initialize_instances() {
  local fullscreen_key="$(get_global_config bind-fullscreen C-f)"
  local eject_key="$(get_global_config bind-eject C-e)"
  tmux bind-key -N "TPad: Fullscreen" "$fullscreen_key" run-shell "$TPAD_SCRIPT fullscreen '#{@tpad-float}'"
  tmux bind-key -N "TPad: Eject" "$eject_key" run-shell "$TPAD_SCRIPT eject '#{@tpad-float}'"
  local sessions_key="$(get_global_config bind-sessions "")"
  if [[ -n "$sessions_key" ]]; then
    tmux bind-key -N "TPad: Sessions" "$sessions_key" run-shell "$TPAD_SCRIPT sessions '#{client_name}'"
  fi
  tmux show-options -g | sed -n 's/^@tpad-\([^-]*\)-bind .*/\1/p' | sort -u | while read -r instance; do
    bind_key "$instance"
  done
  # Sessions opened by a version without @tpad-target: set it before they get renamed
  tmux list-sessions -f '#{?@tpad-target,,#{@tpad-instance}}' -F '#{session_id} #{session_name}' | while read -r id name; do
    tmux set -t "$id" @tpad-target "$name"
  done
}

toggle_popup() {
  local instance="$1"
  # Client that pressed the key; without it tmux guesses one, and guesses wrong inside popups
  local key_client="${2:-$(tmux display-message -p '#{client_name}')}"
  local mode="${3:-toggle}"
  # Per-dir only: use this directory instead of the pane's
  local dir="${4:-}"
  # A client passed from outside (e.g. a script) may be showing a popup; act as the popup's client
  local inner="$(popup_client "$key_client")"
  key_client="${inner:-$key_client}"
  # Likewise, inside a floating pane act as the client showing that pane
  local outer="$(float_client "$key_client")"
  key_client="${outer:-$key_client}"
  # Session in the floating pane that has the focus, if any
  local focused="$(tmux display-message -t "$key_client" -p '#{@tpad-float}')"
  if [[ -n "$focused" && ("$mode" == toggle || "$mode" == close) &&
    "$(tmux show-option -t "$focused" -qv @tpad-instance)" == "$instance" ]]; then
    close_float "$focused" "$mode"
    return
  fi
  local session="tpad_${instance}"
  local working_dir=""
  # Identifies the session (or per-dir window) for eject/reclaim tracking
  local target="$session"

  # Check if per-directory sessions/windows are enabled
  local per_dir="$(get_config "$instance" per-dir)"
  if [[ "$per_dir" == "true" || "$per_dir" == "window" ]]; then
    if [[ -n "$dir" ]]; then
      working_dir="$dir"
    else
      local pane_dir="$(tmux display-message -t "${focused:-$key_client}" -p '#{pane_current_path}')"
      local git_root="$(get_git_root "$pane_dir")"

      # Fall back to using pane's current directory if not in a git repo
      working_dir="${git_root:-$pane_dir}"
    fi
    target="tpad_${instance}_$(sanitize_dir_name "$working_dir")"
    # In window mode all directories share one session with a window per directory
    [[ "$per_dir" == "true" ]] && session="$target"
  fi
  local original_name="$session"
  local live_session="$(find_session "$session")"
  session="${live_session:-$session}"

  local current_session="$(tmux display-message -t "$key_client" -p '#{session_name}')"
  local current_instance="$(tmux display-message -t "$key_client" -p '#{@tpad-instance}')"

  if [[ -n "$live_session" ]] && float_toggles_off "$session" "$key_client" "$mode" "$working_dir"; then
    close_float "$(tmux display-message -t "=${session}:" -p '#{session_id}')" "$mode"
    return
  fi

  if [[ "$current_session" == "$session" ]]; then
    if [[ "$mode" == open && -n "$dir" && "$per_dir" == "window" ]]; then
      reclaim_ejected_pane "$instance" "$session" "$target" "$working_dir" || true
      select_dir_window "$instance" "$session" "$working_dir"
    fi
    [[ "$mode" == open || "$mode" == pick ]] && return
    if tmux show-env -g TPAD_ZOOMED | grep -q "$original_name"; then
      tmux setenv -g -u TPAD_ZOOMED
      tmux switch-client -c "$key_client" -t "$(tmux show-env -g TPAD_PARENT_SESSION | cut -d= -f2)"
    else
      tmux detach-client -t "$key_client"
    fi
  else
    [[ "$mode" == close ]] && return
    # The client showing the popup; inside a popup it's the outer client saved when the popup opened
    local client="$key_client"
    if [[ -n "$current_instance" ]]; then
      client="$(tmux show-option -t "$current_session" -qv @tpad-client)"
      if [[ -n "$client" ]]; then
        # Close the old popup synchronously; a detach races with the new display-popup
        tmux display-popup -C -c "$client"
      else
        tmux detach-client -t "$key_client"
      fi
    fi
    tmux setenv -g TPAD_PARENT_SESSION "$current_session"
    # A picked session is live, with the chosen window already selected
    if [[ "$mode" != pick ]]; then
      if ! reclaim_ejected_pane "$instance" "$session" "$target" "$working_dir"; then
        create_session_if_needed "$instance" "$session" "$working_dir"
      fi
      if [[ "$per_dir" == "window" ]]; then
        select_dir_window "$instance" "$session" "$working_dir"
      fi
    fi
    remember "$instance" "$working_dir" 2>/dev/null || true
    # By id: a renamed session's name may need quoting
    local session_id="$(tmux display-message -t "=${session}:" -p '#{session_id}')"

    if [[ "$(get_config "$instance" mode)" == pane ]]; then
      if floating_supported; then
        show_float "$instance" "$session_id" "${client:-$key_client}" "$working_dir"
        return
      elif [[ -z "$(tmux show-option -gqv @tpad-pane-warned)" ]]; then
        tmux set -g @tpad-pane-warned 1
        tmux display-message -c "${client:-$key_client}" "TPad: mode 'pane' needs tmux 3.8 or later, using a popup"
      fi
    fi

    local popup_opts=()
    while IFS= read -r opt; do
      popup_opts+=("$opt")
    done < <(build_popup_options "$instance" "$working_dir")

    local client_opts=()
    if [[ -n "$client" ]]; then
      tmux set -t "$session" @tpad-client "$client"
      client_opts=(-c "$client")
    fi
    # 129 (SIGHUP): a switch to another popup closed this one with display-popup -C
    tmux display-popup "${client_opts[@]}" "${popup_opts[@]}" -E "tmux attach -t '$session_id'" || (($? == 129))
  fi
}

# The client inside the tpad popup that outer client is showing, if any
popup_client() {
  local outer="$1" s
  while read -r s; do
    [[ "$(tmux show-option -t "$s" -qv @tpad-client)" == "$outer" ]] || continue
    tmux list-clients -t "$s" -F '#{client_name}' | head -1
    return
  done < <(tmux list-sessions -f '#{&&:#{@tpad-instance},#{session_attached}}' -F '#{session_name}')
}

floating_supported() {
  # -A (stay above a zoomed pane) came with floating panes in tmux 3.8
  tmux list-commands new-pane 2>/dev/null | grep -q '\[-A'
}

# The floating pane showing a session, by session id
find_float() {
  tmux list-panes -a -f "#{==:#{@tpad-float},$1}" -F '#{pane_id}' | head -1
}

# The client whose window holds the floating pane that client $1 runs in, if any
float_client() {
  local window="$(tmux list-panes -a -f "#{&&:#{@tpad-float},#{==:#{pane_tty},$1}}" -F '#{window_id}')"
  [[ -z "$window" ]] || tmux list-clients -f "#{==:#{window_id},$window}" -F '#{client_name}' | head -1
}

# Whether toggle or close should close the session's floating pane, rather than show it here
float_toggles_off() {
  local session="$1" client="$2" mode="$3" working_dir="$4"
  local float="$(find_float "$(tmux display-message -t "=${session}:" -p '#{session_id}')")"
  [[ -n "$float" ]] || return 1
  [[ "$mode" == close ]] && return
  [[ "$mode" == toggle ]] || return 1
  [[ "$(tmux display-message -t "$float" -p '#{window_id}')" == "$(tmux display-message -t "$client" -p '#{window_id}')" ]] || return 1
  # Window mode: the pane may be showing another directory's window
  local shown_dir="$(tmux display-message -t "=${session}:" -p '#{@tpad-dir}')"
  [[ -z "$shown_dir" || "$shown_dir" == "$working_dir" ]]
}

# Close a session's floating pane; the session lives on. Unless mode is close, remember its place
close_float() {
  local session_id="$1" mode="${2:-}"
  local float="$(find_float "$session_id")"
  if [[ "$mode" == close ]]; then
    tmux set -u -t "$session_id" @tpad-place
  else
    # A zoomed floating pane reports the window's size, and isn't floating
    if [[ "$(tmux display-message -t "$float" -p '#{pane_floating_flag}')" == 0 ]]; then
      tmux resize-pane -Z -t "$float"
    fi
    local x y w h lines border=1
    read -r x y w h lines < <(tmux display-message -t "$float" -p '#{pane_left} #{pane_top} #{pane_width} #{pane_height} #{pane-border-lines}')
    [[ "$lines" == none ]] && border=0
    tmux set -t "$session_id" @tpad-place "$((x - border)) $((y - border)) $((w + 2 * border)) $((h + 2 * border))"
  fi
  tmux kill-pane -t "$float"
}

# Show a session in a floating pane in the client's window
show_float() {
  local instance="$1" session_id="$2" client="$3" working_dir="$4"
  local window win_w win_h
  read -r window win_w win_h < <(tmux display-message -t "$client" -p '#{window_id} #{window_width} #{window_height}')
  # Left over from popup mode, it would make popup_client take this for a popup
  tmux set -u -t "$session_id" @tpad-client

  local float="$(find_float "$session_id")"
  if [[ -n "$float" ]]; then
    if [[ "$(tmux display-message -t "$float" -p '#{window_id}')" == "$window" ]]; then
      tmux select-pane -t "$float"
      return
    fi
    close_float "$session_id"
  fi

  local -A opt=()
  local flag val
  while IFS= read -r flag && IFS= read -r val; do
    opt[$flag]="$val"
  done < <(build_popup_options "$instance" "$working_dir")

  local x y w h
  local place="$(tmux show-option -t "$session_id" -qv @tpad-place)"
  if [[ -n "$place" ]]; then
    read -r x y w h <<<"$place"
  else
    w="$(to_cells "${opt[-w]}" "$win_w")"
    h="$(to_cells "${opt[-h]}" "$win_h")"
    x="$(to_offset "${opt[-x]}" $((win_w - w)))"
    # Like display-popup, a number is the bottom row
    y="$(to_offset "${opt[-y]}" $((win_h - h)) "$h")"
  fi
  # tmux refuses a place outside the window, which may have shrunk
  w="$(clamp "$w" "$win_w")" h="$(clamp "$h" "$win_h")"
  x="$(clamp "$x" $((win_w - w)))" y="$(clamp "$y" $((win_h - h)))"

  local pane_opts=(-x "$w" -y "$h" -X "$x" -Y "$y" -S "${opt[-S]}" -s "${opt[-s]}")
  # Border types only popups have
  case "${opt[-b]}" in
  "") ;;
  rounded) pane_opts+=(-B single) ;;
  padded) pane_opts+=(-B spaces) ;;
  *) pane_opts+=(-B "${opt[-b]}") ;;
  esac
  [[ -n "${opt[-e]}" ]] && pane_opts+=(-e "${opt[-e]}")

  # Without TMUX tmux attaches inside a pane, but then it needs the socket
  float="$(tmux new-pane -A -P -F '#{pane_id}' -t "$window" "${pane_opts[@]}" \
    env -u TMUX tmux -S "$(tmux display-message -p '#{socket_path}')" attach -t "$session_id")"
  tmux set -p -t "$float" @tpad-float "$session_id"
  tmux set -p -t "$float" pane-border-format "${opt[-T]}"
  tmux set -p -t "$float" pane-border-status top-floating
}

# A popup size in cells: a number, or a percentage of the total
to_cells() {
  if [[ "$1" == *% ]]; then echo $((${1%\%} * $2 / 100)); else echo "$1"; fi
}

# A popup position in cells, given the free space. Like display-popup, 80% is cell 80
to_offset() {
  local pos="${1%\%}" free="$2" size="${3:-0}"
  case "$pos" in
  left | top) echo 0 ;;
  R | right | bottom) echo "$free" ;;
  "" | *[!0-9]*) echo $((free / 2)) ;;
  *) echo $((10#$pos - size)) ;;
  esac
}

clamp() {
  echo $(($1 < 0 ? 0 : $1 > $2 ? $2 : $1))
}

# Current name of the session created as original name, if it's live
find_session() {
  tmux list-sessions -F "${TARGET_FORMAT}"$'\t''#{session_name}' |
    awk -F '\t' -v target="$1" '$1 == target && !found++ { print $2 }'
}

# Put an instance and directory at the top of the recent list
remember() {
  local entry="$1"$'\t'"$2"
  mkdir -p "$(dirname "$RECENT_FILE")"
  {
    echo "$entry"
    grep -vxF -- "$entry" "$RECENT_FILE" | head -n 49 || true
  } >"${RECENT_FILE}.$$"
  mv "${RECENT_FILE}.$$" "$RECENT_FILE"
}

# Recent entries that aren't live and whose directory still exists
list_recent() {
  [[ -f "$RECENT_FILE" ]] || return 0
  local live="$(tmux list-windows -a -f '#{@tpad-instance}' -F "${TARGET_FORMAT}"$'\t''#{@tpad-dir}')"
  local instance dir key
  while IFS=$'\t' read -r instance dir; do
    [[ -z "$dir" || -d "$dir" ]] || continue
    key="tpad_${instance}"$'\t'
    case "$(get_config "$instance" per-dir)" in
    window) key+="$dir" ;;
    true) key="tpad_${instance}_$(sanitize_dir_name "$dir")"$'\t' ;;
    esac
    grep -qxF -- "$key" <<<"$live" || printf '%s\t%s\n' "$instance" "$dir"
  done <"$RECENT_FILE"
}

show_sessions() {
  local client="$1"
  local active="$(tmux list-sessions -f '#{@tpad-instance}' -F x)"
  local recent="$(list_recent | head -n 9)"
  if [[ -z "$recent" ]]; then
    if [[ -n "$active" ]]; then
      show_tree "$client"
    else
      tmux display-message -c "$client" "TPad: no sessions"
    fi
    return
  fi

  local items=() instance dir label n=0
  if [[ -n "$active" ]]; then
    items+=("Active sessions" a "run-shell \"$TPAD_SCRIPT _tree '$client'\"" "")
  fi
  while IFS=$'\t' read -r instance dir; do
    label="${instance}${dir:+: ${dir/#"$HOME"/\~}}"
    # base64 keeps the directory intact through tmux and shell quoting
    items+=("${label//#/##}" "$((++n))"
      "run-shell \"$TPAD_SCRIPT _reopen $instance '$client' '$(printf %s "$dir" | base64 | tr -d '\n')'\"")
  done <<<"$recent"
  tmux display-menu -c "$client" -T " TPad sessions " -x C -y C "${items[@]}"
}

show_tree() {
  local client="$1"
  tmux choose-tree -Zw -t "$client" -f '#{@tpad-instance}' \
    -F '#{?session_format,#{@tpad-instance}: #{?@tpad-dir,windows: #{session_windows},#{session_path}},#{window_name}  #{@tpad-dir}}' \
    "set -g @tpad-picked \"%%%\" ; run-shell \"$TPAD_SCRIPT _pick '$client'\""
}

# Open the session or window chosen in the tree
pick_session() {
  local client="$1"
  # Passed as an option: a session name may hold quotes
  local picked="$(tmux show-option -gqv @tpad-picked)"
  local instance="$(tmux display-message -t "$picked" -p '#{@tpad-instance}')"
  # tmux drops a filter that matches nothing, so the tree can end up listing other sessions
  [[ -z "$instance" ]] && return
  local dir="$(tmux display-message -t "$picked" -p '#{?@tpad-dir,#{@tpad-dir},#{session_path}}')"
  tmux select-window -t "$picked"
  toggle_popup "$instance" "$client" pick "$dir"
}

create_session_if_needed() {
  local instance="$1"
  local session="$2"
  local working_dir="$3"
  # "=" is an exact match: without it a longer name with this prefix counts
  tmux has-session -t "=$session" 2>/dev/null && return

  # Use provided working_dir or fall back to config
  local dir="${working_dir:-$(get_config "$instance" dir)}"
  local session_id="$(tmux new-session -dP -s "$session" -c "$dir" -F '#{session_id}')"
  tmux set -t "$session_id" @tpad-target "$session"
  if [[ "$(get_config "$instance" per-dir)" == "window" ]]; then
    tmux set -w -t "${session_id}:" @tpad-dir "$dir"
    tmux rename-window -t "${session_id}:" "$(basename "$dir")"
  fi
  configure_session "$instance" "$session_id"
}

configure_session() {
  local instance="$1"
  local session_id="$2"
  apply_session_config "$instance" "$session_id"
  run_cmd "$instance" "$session_id"
}

run_cmd() {
  local instance="$1"
  local target="$2"
  local cmd="$(get_config "$instance" cmd)"
  if [[ -n "$cmd" ]]; then
    local use_shell="$(get_config "$instance" shell)"
    if [[ "$use_shell" == "true" ]]; then
      tmux send-keys -t "$target" "$cmd" C-m
    else
      tmux send-keys -t "$target" "exec $cmd" C-m
    fi
  fi
}

# Window mode: select the session's window for dir, creating it if needed
select_dir_window() {
  local instance="$1"
  local session="$2"
  local dir="$3"
  local window_id="" id win_dir

  while IFS=$'\t' read -r id win_dir; do
    if [[ "$win_dir" == "$dir" ]]; then
      window_id="$id"
      break
    fi
  done < <(tmux list-windows -t "$session" -F $'#{window_id}\t#{@tpad-dir}')

  if [[ -z "$window_id" ]]; then
    window_id="$(tmux new-window -dP -t "${session}:" -c "$dir" -F '#{window_id}')"
    tmux set -w -t "$window_id" @tpad-dir "$dir"
    tmux rename-window -t "$window_id" "$(basename "$dir")"
    run_cmd "$instance" "$window_id"
  fi
  tmux select-window -t "$window_id"
}

apply_session_config() {
  local instance="$1"
  local session_id="$2"
  tmux set -t "$session_id" default-terminal "$TERM"
  tmux set -t "$session_id" key-table "tpad_$instance"
  tmux set -t "$session_id" status off
  tmux set -t "$session_id" detach-on-destroy on
  tmux set -t "$session_id" @tpad-instance "$instance"
  # Window mode: close the popup when a window exits instead of showing another directory's window
  if [[ "$(get_config "$instance" per-dir)" == "window" ]]; then
    tmux set-hook -t "$session_id" window-unlinked "detach-client -s '$session_id'"
  fi
  set_opts "$instance" "$session_id"

  local prefix="$(get_config "$instance" prefix)"
  if [[ -n "$prefix" ]]; then
    tmux set -t "$session_id" prefix "$prefix"
  fi
}

set_opts() {
  local instance="$1"
  local session_id="$2"
  local opts="$(get_config "$instance" opts)"
  [[ -z "$opts" ]] && return

  while IFS=';' read -r opt; do
    [[ -n "$opt" ]] && tmux set-option -t "$session_id" $opt
  done <<<"$opts"
}

get_config() {
  local instance="$1"
  local key="$2"
  local tmux_var="@tpad-${instance}-${key}"
  local val="$(tmux show-option -gqv "$tmux_var")"

  if [[ -z "$val" ]]; then
    val="${DEFAULTS[$key]/@instance@/${instance^}}"
  fi

  echo "$val"
}

bind_key() {
  local instance="$1"
  local key="$(get_config "$instance" bind)"
  [[ -z "$key" ]] && return

  local table="$(get_config "$instance" table)"

  # Mouse events always require the root table
  if [[ -z "$table" ]]; then
    case "$key" in
    Mouse* | DoubleClick* | TripleClick* | WheelUp* | WheelDown*) table="root" ;;
    esac
  fi

  if [[ -n "$table" ]]; then
    tmux bind-key -T "$table" -N "TPad: Toggle $instance" "$key" run-shell "$TPAD_SCRIPT toggle $instance '#{client_name}'"
  else
    tmux bind-key -N "TPad: Toggle $instance" "$key" run-shell "$TPAD_SCRIPT toggle $instance '#{client_name}'"
  fi

  local eject_key="$(get_global_config bind-eject C-e)"
  tmux bind-key -T "tpad_$instance" -N "TPad: Toggle $instance" "$key" run-shell "$TPAD_SCRIPT toggle $instance '#{client_name}'"
  tmux bind-key -T "tpad_$instance" -N "TPad: Eject" "$eject_key" run-shell "$TPAD_SCRIPT eject"
}

build_popup_options() {
  local instance="$1"
  local working_dir="$2"
  declare -A opt_map=(
    [T]="title"
    [S]="style"
    [s]="border_style"
    [b]="border_lines"
    [h]="height"
    [w]="width"
    [x]="pos_x"
    [y]="pos_y"
    [d]="dir"
    [e]="env"
  )

  for opt in "${!opt_map[@]}"; do
    local val=""
    # Use provided working_dir for the dir option if available
    if [[ "$opt" == "d" && -n "$working_dir" ]]; then
      val="$working_dir"
    elif [[ "$opt" == "T" && -n "$working_dir" && "$(get_config "$instance" per-dir)" != "window" ]]; then
      # Append directory name to title if per-dir sessions are enabled
      val="$(get_config "$instance" "${opt_map[$opt]}")"
      local dir_name="$(basename "$working_dir")"
      val="${val% } [${dir_name}]  "
    else
      val="$(get_config "$instance" "${opt_map[$opt]}")"
    fi
    if [[ -n "$val" ]]; then
      echo "-${opt}"
      echo "${val}"
    fi
  done
}

check_dependencies() {
  if ! command -v tmux &>/dev/null; then
    echo "Error: tmux is required but not installed" >&2
    exit 1
  fi
}

get_git_root() {
  local pane_dir="$1"
  if [[ -d "$pane_dir/.git" ]]; then
    echo "$pane_dir"
    return
  fi

  (cd "$pane_dir" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null) || echo ""
}

sanitize_dir_name() {
  local dir="$1"
  # Get the basename and convert to safe session name suffix
  basename "$dir" | tr '[:upper:]' '[:lower:]' | tr -c '[:alnum:]' '_' | sed 's/_*$//'
}

toggle_fullscreen() {
  # $1: session of the focused floating pane, where the outer client gets the key
  local current_session="${1:-$(tmux display-message -p '#{session_name}')}"
  local float="$(find_float "$(tmux display-message -t "${current_session}:" -p '#{session_id}')")"
  if [[ -n "$float" ]]; then
    # Above a zoomed pane, the first -Z only unzooms that pane
    if [[ "$(tmux display-message -t "$float" -p '#{window_zoomed_flag}#{pane_floating_flag}')" == 11 ]]; then
      tmux resize-pane -Z -t "$float"
    fi
    tmux resize-pane -Z -t "$float"
    return
  fi
  local parent_session="$(tmux show-env -g TPAD_PARENT_SESSION | cut -d= -f2)"
  local instance="$(tmux show-option -t "$current_session" -qv @tpad-instance)"

  if [[ -n "$instance" ]]; then
    local zoomed_session="$(tmux show-env -g TPAD_ZOOMED | cut -d= -f2)"
    if [[ -n "$zoomed_session" ]]; then
      # Exiting fullscreen mode - clear fullscreen settings and restore config
      tmux setenv -g -u TPAD_ZOOMED
      tmux set -u -t "$current_session" status-left
      tmux set -u -t "$current_session" status-right
      tmux set -u -t "$current_session" status-justify
      tmux set -u -t "$current_session" status-position
      tmux set -u -t "$current_session" status-style
      apply_session_config "$instance" "$current_session"
      tmux switch-client -t "$parent_session"
      toggle_popup "$instance"
    else
      # Entering fullscreen mode
      tmux setenv -g TPAD_ZOOMED "$(tmux display-message -t "$current_session" -p "$TARGET_FORMAT")"
      tmux detach
      tmux switch-client -t "$current_session"

      local title="$(get_config "$instance" title)"
      tmux set -t "$current_session" status on
      tmux set -t "$current_session" status-justify centre
      tmux set -t "$current_session" status-position top
      tmux set -t "$current_session" status-left ""
      tmux set -t "$current_session" status-right "${title} [FULLSCREEN]"
      tmux set -t "$current_session" status-style "bg=terminal,fg=terminal"
    fi
  fi
}

eject_pane() {
  # $1: session of the focused floating pane, where the outer client gets the key
  local current_session="${1:-$(tmux display-message -p '#{session_name}')}"
  local instance="$(tmux show-option -t "$current_session" -qv @tpad-instance)"
  if [[ -z "$instance" ]]; then return; fi

  local parent_session="$(tmux show-env -g TPAD_PARENT_SESSION | cut -d= -f2)"
  if [[ -z "$parent_session" ]]; then return; fi

  local pane_id="$(tmux display-message -t "${current_session}:" -p '#{pane_id}')"

  local split_dir="$(get_config "$instance" eject-split)"
  local split_size="$(get_config "$instance" eject-size)"
  local join_opts=()
  case "$split_dir" in
  right) join_opts+=(-h) ;;
  left) join_opts+=(-h -b) ;;
  above) join_opts+=(-b) ;;
  *) ;;
  esac
  if [[ -n "$split_size" ]]; then
    join_opts+=(-l "${split_size}%")
  fi

  # Window mode: track the ejected pane per directory window, not per session
  local target="$(tmux display-message -t "$current_session" -p "$TARGET_FORMAT")"
  local win_dir="$(tmux display-message -t "${current_session}:" -p '#{@tpad-dir}')"
  if [[ -n "$win_dir" ]]; then
    target="tpad_${instance}_$(sanitize_dir_name "$win_dir")"
  fi

  local session_id="$(tmux display-message -t "${current_session}:" -p '#{session_id}')"
  local float="$(find_float "$session_id")"
  if [[ -n "$float" ]]; then
    parent_session="$(tmux display-message -t "$float" -p '#{window_id}')"
    # First, or the ejected pane would split the floating pane
    close_float "$session_id"
  fi

  tmux join-pane "${join_opts[@]}" -s "$pane_id" -t "$parent_session"
  local env_key="TPAD_EJECTED_$(echo "$target" | tr '[:lower:]' '[:upper:]' | tr -c '[:alnum:]' '_')"
  tmux setenv -g "$env_key" "$pane_id"
  # Close the popup — detach-on-destroy won't fire if other windows remain
  tmux detach-client -s "$current_session" 2>/dev/null || true
}

reclaim_ejected_pane() {
  local instance="$1"
  local session="$2"
  local target="$3"
  local working_dir="$4"
  local per_dir="$(get_config "$instance" per-dir)"
  local env_key="TPAD_EJECTED_$(echo "$target" | tr '[:lower:]' '[:upper:]' | tr -c '[:alnum:]' '_')"
  local pane_id="$(tmux show-env -g "$env_key" 2>/dev/null | cut -d= -f2)"

  if [[ -z "$pane_id" ]]; then return 1; fi
  # Check the pane still exists
  if ! tmux display-message -t "$pane_id" -p "" &>/dev/null; then
    tmux setenv -g -u "$env_key"
    return 1
  fi

  tmux setenv -g -u "$env_key"
  if [[ "$per_dir" == "window" ]] && tmux has-session -t "=$session" 2>/dev/null; then
    # Window mode — move the pane back into its own window
    tmux break-pane -d -s "$pane_id" -t "${session}:"
  elif tmux has-session -t "=$session" 2>/dev/null; then
    # Session still exists (had multiple windows) — add pane as a new window
    local new_win="$(tmux new-window -dP -t "${session}:" -F '#{pane_id}')"
    tmux join-pane -s "$pane_id" -t "${session}:"
    tmux kill-pane -t "$new_win"
  else
    # Session was destroyed — recreate it around the ejected pane
    local dir="${working_dir:-$(tmux display-message -t "$pane_id" -p '#{pane_current_path}')}"
    local session_id="$(tmux new-session -dP -s "$session" -c "$dir" -F '#{session_id}')"
    local placeholder="$(tmux display-message -t "${session_id}:" -p '#{pane_id}')"
    tmux set -t "$session_id" @tpad-target "$session"
    apply_session_config "$instance" "$session_id"
    tmux join-pane -s "$pane_id" -t "${session}:"
    tmux kill-pane -t "$placeholder"
  fi
  if [[ "$per_dir" == "window" ]]; then
    tmux set -w -t "$pane_id" @tpad-dir "$working_dir"
    tmux rename-window -t "$pane_id" "$(basename "$working_dir")"
  fi
}

show_help() {
  cat <<EOF
TPad - Tmux Popup Manager

Usage:
  tpad.tmux [command]

Commands:
  (no command)  Initialize all configured instances
  toggle <instance> [client]  Toggle a popup instance
  open <instance> [client]    Open a popup instance, or switch to it from another popup
  close <instance> [client]   Close a popup instance if it is open
  sessions [client]           List active and recent popup sessions
EOF
}

main "$@"
