#!/bin/zsh
# Start Otto's brain: an isolated, interactive Claude Code session in tmux, with the otto channel.
# First run: attach and answer the dev-channel warning (and log in once for this config dir).
set -euo pipefail
ROOT="${0:A:h:h}"
SESSION=otto-brain
CONFIG_DIR="$HOME/.otto/claude-config"
MODEL="${OTTO_MODEL:-sonnet}"
# To save usage: low effort (short spoken replies), only the built-in tools Otto uses
# (no Bash, agents, etc. in every request), and MCP tools loaded up front so a question doesn't
# start with a tool-search round trip.
EFFORT="${OTTO_EFFORT:-low}"
export PATH="/opt/homebrew/bin:$HOME/.local/bin:$HOME/.bun/bin:$PATH"

command -v claude >/dev/null || { echo "claude CLI not found on PATH. Install it: curl -fsSL https://claude.ai/install.sh | bash"; exit 1; }
command -v tmux >/dev/null || { echo "tmux not found: brew install tmux"; exit 1; }

# Isolated config: none of your other plugins, connectors or memory; short transcript retention.
mkdir -p "$CONFIG_DIR"
if [[ ! -f "$CONFIG_DIR/settings.json" ]]; then
  cat > "$CONFIG_DIR/settings.json" <<JSON
{
  "cleanupPeriodDays": 2,
  "disableClaudeAiConnectors": true
}
JSON
fi

if tmux has-session -t "$SESSION" 2>/dev/null; then
  echo "Brain already running. Attach with: tmux attach -t $SESSION"
  exit 0
fi

tmux new-session -d -s "$SESSION" -c "$ROOT/brain" \
  env CLAUDE_CONFIG_DIR="$CONFIG_DIR" \
      CLAUDE_CODE_PROJECT_DIR_NAME=otto-brain \
      ENABLE_CLAUDEAI_MCP_SERVERS=false \
      MCP_PROTOCOL_NEGOTIATION=legacy \
      ENABLE_TOOL_SEARCH=false \
      PATH="$PATH" \
  claude --model "$MODEL" --effort "$EFFORT" --strict-mcp-config --mcp-config .mcp.json \
         --tools "Read,Edit,Write,Glob,Grep,WebSearch" \
         --disallowedTools "Read(/$ROOT/bridge/.env)" \
         --dangerously-load-development-channels server:otto

echo "Brain started in tmux session '$SESSION' (model: $MODEL, effort: $EFFORT)."
echo "Attach to answer startup prompts: tmux attach -t $SESSION   (detach: Ctrl-b then d)"
