# tmux-tpad

A lightweight floating window manager for tmux that allows you to create customizable popup sessions for different workflows.

![tpad](https://github.com/user-attachments/assets/b2c0e701-e9dd-45a8-9849-ae6328a6f933)

## Features

- Create multiple named popup sessions with different configurations
- Customize appearance, size, and position of each popup
- Run specific commands automatically when opening a popup
- Set custom working directories per popup
- Support for custom key bindings and tmux prefix keys
- Per-directory sessions or windows: create separate sessions (or windows) for each git repository
- Eject a pane from the popup into the parent session, and reclaim it back
- List, kill and rename popup sessions, and reopen recent ones
- Open an instance in a floating pane instead of a popup, and keep working beside it (tmux 3.8)

## Installation

### Using TPM or tpack (recommended)

1. Install [Tmux Plugin Manager (TPM)](https://github.com/tmux-plugins/tpm) or [tpack](https://github.com/tmuxpack/tpack) if you haven't already
1. Add the following to your `~/.tmux.conf`:
   ```tmux
   set -g @plugin 'subbeh/tmux-tpad'
   ```
1. Reload your tmux config, then install the plugin:
   - TPM: press `prefix` + <kbd>I</kbd>
   - tpack: press `prefix` + <kbd>I</kbd>, or run `tpack install`

## Configuration

TPad sessions are configured using tmux options in the format: `@tpad-<session_name>-<option>`.

### Global Options

| Option | Default | Description |
| --------------------- | ------- | ------------------------------------------------- |
| @tpad-debug | false | Enable debug logging to `~/.cache/tpad.log` |
| @tpad-bind-fullscreen | C-f | Key to toggle fullscreen mode (prefix + key) |
| @tpad-bind-eject | C-e | Key to eject a pane from the popup (prefix + key) |
| @tpad-bind-sessions | | Key to list popup sessions (prefix + key); not bound by default |

### Required Options

| Option | Description |
| ------ | ---------------------------------------------------------------- |
| bind | Key binding to toggle the popup session (e.g., "C-p" for Ctrl+P) |

### Appearance Options

| Option | Default | Description |
| ------------ | ---------------------------------------- | -------------------------------------------------------------- |
| title | `#[fg=terminal,bold] 󱂬 TPad: @instance@ ` | Popup window title |
| width | 60% | Popup width (percentage or columns) |
| height | 60% | Popup height (percentage or rows) |
| style | fg=blue | Popup window style |
| border_style | | Border style (e.g., "fg=cyan") |
| border_lines | rounded | Border line style (rounded/none/etc) |
| pos_x | C | Column of the left edge, `C` (centre) or `R` (right) |
| pos_y | C | Row of the bottom edge, or `C` (centre) |

tmux ignores a `%` in `pos_x` and `pos_y`: `80%` is column or row 80. A number past the edge of the screen stops at the edge, so `999` for `pos_y` is the bottom.

### Behavior Options

| Option | Default | Description |
| ----------- | ------- | ---------------------------------------------------------------------------- |
| cmd | | Command to execute when popup opens (runs with `exec` by default) |
| dir | $HOME | Working directory for the session |
| env | | Additional environment variables |
| mode | popup | `popup`, or `pane` to open in a [floating pane](#floating-panes) (tmux 3.8 or later) |
| opts | | Session-specific tmux options (semicolon-separated) |
| per-dir | false | `true`: a session per git repository/directory; `window`: a window per git repository/directory in one session |
| prefix | | Custom tmux prefix for the session |
| shell | false | Keep the shell process (for compound commands like `cmd1 && cmd2`) |
| table | | Key table for the binding (e.g., `root`). Auto-detected for mouse events. |
| eject-split | | Where to place the ejected pane: `right`, `left`, `above`, `below` (default) |
| eject-size | | Size of the ejected pane as a percentage (e.g. `30`) |

## Example Configuration

Here's a comprehensive example showing different use cases:

```tmux
# Simple scratchpad
set -g @tpad-scratchpad-bind    "C-p"
set -g @tpad-scratchpad-opts    "status on"
set -g @tpad-scratchpad-dir     "#{pane_current_path}"

# Git management with lazygit (separate session per git repo)
set -g @tpad-git-bind           "C-g"
set -g @tpad-git-cmd            "git rev-parse --is-inside-work-tree && exec lazygit"
set -g @tpad-git-per-dir        "true"
set -g @tpad-git-shell          "true"
set -g @tpad-git-style          "fg=red"

# Claude sessions (separate session per git repo)
set -g @tpad-claude-bind        "C-c"
set -g @tpad-claude-height      "90%"
set -g @tpad-claude-width       "30%"
set -g @tpad-claude-pos_x       "R"
set -g @tpad-claude-pos_y       "999"
set -g @tpad-claude-per-dir     "true"
set -g @tpad-claude-cmd         "claude"
set -g @tpad-claude-opts        "status on"
set -g @tpad-claude-eject-split "right"
set -g @tpad-claude-eject-size  "40"

# Notes with Neovim
set -g @tpad-notes-bind         "C-n"
set -g @tpad-notes-dir          "${NOTES_DIR}"
set -g @tpad-notes-cmd          "nvim -c NvimTreeOpen"
set -g @tpad-notes-prefix       "None"
set -g @tpad-notes-width        "80%"
set -g @tpad-notes-height       "80%"

# K9s
set -g @tpad-k9s-bind           "C-k"
set -g @tpad-k9s-style          "fg=blue"
set -g @tpad-k9s-height         "80%"
set -g @tpad-k9s-width          "80%"
set -g @tpad-k9s-cmd            "k9s"

# Task management
set -g @tpad-tasks-bind         "C-t"
set -g @tpad-tasks-style        "fg=green"
set -g @tpad-tasks-height       "40%"
set -g @tpad-tasks-width        "40%"
set -g @tpad-tasks-pos_x        "R"
set -g @tpad-tasks-pos_y        "999"
set -g @tpad-tasks-cmd          "taskwarrior-tui"

# Right-click to open a scratchpad (table auto-detected as root for mouse events)
set -g @tpad-scratch-bind       "MouseDown3Pane"

# Keyboard shortcut without prefix key (explicit root table)
set -g @tpad-quick-bind         "C-Space"
set -g @tpad-quick-table        "root"
```

## Usage

1. Configure your popup sessions in `tmux.conf` as shown above
1. Press your tmux prefix key (default: <kbd>Ctrl</kbd>+<kbd>b</kbd>), then press the configured key binding to toggle the popup (e.g., <kbd>Ctrl</kbd>+<kbd>g</kbd> for the git session)
1. For root-table bindings (`table "root"` or mouse events), no prefix key is needed
1. The popup will close automatically when the command exits

### Scripting

`tpad.tmux` also takes commands, for scripts and other key bindings:

```sh
tpad.tmux toggle <instance> [client]  # what the key binding runs
tpad.tmux open <instance> [client]    # open it, or switch to it from another popup; never closes
tpad.tmux close <instance> [client]   # close it if it's open; otherwise do nothing
tpad.tmux sessions [client]           # list active and recent popup sessions
```

`client` is the tmux client to act on (`#{client_name}`, e.g. `/dev/pts/0`); it defaults to the current one. Pass the terminal's client even while a popup is open on it. Run it through `tmux run-shell -b`: called directly from outside tmux, `display-popup` waits until the popup closes.

```sh
tmux run-shell -b "~/.tmux/plugins/tmux-tpad/tpad.tmux open git /dev/pts/0"
```

### Full-screen mode

Full-screen mode can be toggled by pressing the tmux prefix key with <kbd>Ctrl</kbd>+<kbd>f</kbd> from within a tpad session (configurable via `@tpad-bind-fullscreen`).

### Eject & reclaim

A pane can be ejected from the popup into the parent session by pressing <kbd>prefix</kbd>+<kbd>Ctrl</kbd>+<kbd>e</kbd> from within a tpad session (configurable via `@tpad-bind-eject`). The popup closes and the pane is moved into the parent session as a split, with position and size controlled by `eject-split` and `eject-size`.

To reclaim the pane back into the popup, simply toggle the popup again with its normal key binding. If the ejected pane still exists it will be moved back into the tpad session (as a new window if the session has other windows); otherwise a fresh session is created as usual.

```tmux
# Eject to the right at 40% width, reclaim with C-c
set -g @tpad-claude-bind         "C-c"
set -g @tpad-claude-eject-split  "right"
set -g @tpad-claude-eject-size   "40"
```

### Floating panes

A popup blocks the panes under it. With `mode` set to `pane`, the instance opens in a tmux floating pane instead, so you can keep typing in the panes beside it:

```tmux
set -g @tpad-scratchpad-mode "pane"
```

It needs tmux 3.8 or later. Older versions show one warning and use a popup.

The other options work as they do for a popup, except that floating panes have no `rounded` or `padded` borders: they use `single` and `spaces`.

- **Hide and show:** the key binding hides the pane and shows it again where you left it, with its size and scrollback. From another window, it moves the pane there.
- **Close:** `tpad.tmux close` also closes the pane and keeps the session, but the next open uses the configured place.
- **Switching:** floating panes don't close each other, and opening a popup leaves them open.
- **Full-screen:** the key zooms the floating pane with tmux's own zoom.
- **Eject:** the pane moves into the window that holds the floating pane. Toggle the instance to reclaim it.
- **Prefix:** your own tmux gets the prefix first. Press it twice to send it to the session inside, or give the instance a different `prefix`.
- **`per-dir` set to `window`:** from a pane in another directory, the key switches the floating pane to that directory's window instead of hiding it.

### Session manager

Set a key to list your popup sessions:

```tmux
set -g @tpad-bind-sessions "C-l"
```

<kbd>prefix</kbd>+<kbd>Ctrl</kbd>+<kbd>l</kbd> then opens a menu:

- **Active sessions** (<kbd>a</kbd>) lists the open popup sessions in tmux's `choose-tree`. With nothing recent, the key opens this list directly.
- Below it are up to 9 recent popups that are no longer running, one per instance and directory. Choose one to open it again in its directory.

In the list of active sessions:

| Key | Action |
| --- | ------ |
| <kbd>Enter</kbd> | Open the selected session or window in its popup |
| <kbd>x</kbd> | Kill it |
| <kbd>:</kbd> | Run a command on it: `rename-session <name>` renames it, and its key binding keeps working |
| <kbd>q</kbd> | Close the list |

After you kill the last popup session, tmux drops the filter and the list shows all your sessions: close it with <kbd>q</kbd>.

Recent popups are stored in `~/.local/state/tpad/recent` (or under `$XDG_STATE_HOME`).

### Per-Directory Sessions

When `per-dir` is enabled, tmux-tpad creates separate sessions for each git repository or directory. This is particularly useful for tools like lazygit, where you want independent sessions for different projects.

**How it works:**

- Detects the git root of your current pane's directory
- Creates a unique session per git root (e.g., `tpad_git_project1`, `tpad_git_project2`)
- Automatically sets the working directory to the git root
- Falls back to the current directory if not in a git repository

**Example:**

```tmux
set -g @tpad-git-bind "C-g"
set -g @tpad-git-cmd "lazygit"
set -g @tpad-git-per-dir "true"
```

Now pressing `Ctrl-g` in different git repositories will open separate lazygit sessions for each project.

**Windows instead of sessions:**

Set `per-dir` to `window` to keep a single `tpad_<instance>` session with one window per git root/directory. Toggling the popup selects (or creates) the window for the current directory. Windows are named after their directory, and the popup title omits the directory suffix. When a window's command exits, the popup closes rather than showing another directory's window.

```tmux
set -g @tpad-git-per-dir "window"
```

### Shell Mode

By default, commands run with `exec`, which replaces the shell process — no leftover shell when the command exits. For compound commands (using `&&`, `||`, or `;`), enable `shell` mode to keep the shell:

```tmux
# Compound command needs shell mode
set -g @tpad-git-cmd   "git rev-parse --is-inside-work-tree && exec lazygit"
set -g @tpad-git-shell "true"
```

The `exec` inside the command string is optional but recommended — it replaces the shell once the condition passes, so no extra process remains.

### Session-specific Options

You can set session-specific tmux options using the `opts` configuration. Multiple options can be separated with semicolons:

```tmux
# Enable the statusline for a specific popup
set -g @tpad-scratchpad-opts "status on"

# Multiple options
set -g @tpad-scratchpad-opts "status on; status-position top"
```

## Credits

This project was inspired by:

- [Dismissable Popup Shell in tmux](https://willhbr.net/2023/02/07/dismissable-popup-shell-in-tmux/)
- [omerxx/tmux-floax](https://github.com/omerxx/tmux-floax)

## License

MIT
