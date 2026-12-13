#!/bin/zsh
# Clear the brain's context once a day. Long-term memory lives in brain/memory, not in context.
# Uses /clear instead of a restart, so the channel stays connected and no startup prompt is needed.
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
SESSION=otto-brain
tmux has-session -t "$SESSION" 2>/dev/null || exit 0
# Escape first: with a permission prompt open, "/clear" + Enter could pick its highlighted "Yes".
tmux send-keys -t "$SESSION" Escape
sleep 1
tmux send-keys -t "$SESSION" "/clear" Enter
