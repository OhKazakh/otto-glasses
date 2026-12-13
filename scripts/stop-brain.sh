#!/bin/zsh
export PATH="/opt/homebrew/bin:$PATH"
tmux kill-session -t otto-brain 2>/dev/null && echo "Brain stopped." || echo "Brain was not running."
