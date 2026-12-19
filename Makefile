.PHONY: install test

PLUGINS ?= $(or $(XDG_DATA_HOME),$(HOME)/.local/share)/tmux/plugins
# ls, not wildcard: the link may dangle after its worktree is removed
LINK ?= $(shell ls -d "$(PLUGINS)"/tmux-tpad* 2>/dev/null | head -1)

# Point tmux's plugin symlink at this checkout and reload the default server,
# even when run from a pane of another tmux server
install:
	@test -L "$(LINK)" || { echo "no tmux-tpad symlink in $(PLUGINS)" >&2; exit 1; }
	ln -sfn "$(CURDIR)" "$(LINK)"
	tmux -L default run-shell "$(LINK)/tpad.tmux"

test:
	tests/sessions.sh
