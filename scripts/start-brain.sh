#!/bin/zsh
# Start Otto's brain in tmux. OTTO_BRAIN (here or in bridge/.env) picks it:
#   claude (default): an isolated, interactive Claude Code session with the otto channel.
#     First run: attach and answer the dev-channel warning (and log in once for this config dir).
#   codex: OpenAI's Codex CLI behind bridge/src/brain/main.ts.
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

setting() {
  [[ -f "$ROOT/bridge/.env" ]] || return 0
  sed -n "s/^$1=//p" "$ROOT/bridge/.env" | tail -1 | tr -d "\"'"
}
BRAIN="${OTTO_BRAIN:-$(setting OTTO_BRAIN)}"
BRAIN="${BRAIN:-claude}"
BRAIN="${BRAIN:l}"

case "$BRAIN" in
  claude) ;;
  codex)
    command -v codex >/dev/null || { echo "codex CLI not found on PATH. See the README: Another model as the brain."; exit 1; }
    command -v tmux >/dev/null || { echo "tmux not found: brew install tmux"; exit 1; }
    STATE="${OTTO_STATE_DIR:-$(setting OTTO_STATE_DIR)}"
    CODEX_DIR="${STATE:-$HOME/.otto}/codex-home"
    mkdir -p "$CODEX_DIR"
    CODEX_HOME="$CODEX_DIR" codex login status >/dev/null 2>&1 || {
      echo "Codex isn't signed in for Otto yet. Sign in with your ChatGPT account, then run this again:"
      echo "  CODEX_HOME='$CODEX_DIR' codex login"
      exit 1
    }
    if tmux has-session -t "$SESSION" 2>/dev/null; then
      echo "Brain already running. Stop it first to switch: scripts/stop-brain.sh"
      exit 0
    fi
    tmux new-session -d -s "$SESSION" -c "$ROOT/bridge" \
      env OTTO_BRAIN=codex OTTO_MODEL="${OTTO_MODEL:-}" PATH="$PATH" bun src/brain/main.ts
    echo "Brain started in tmux session '$SESSION' (codex)."
    echo "Log: tmux attach -t $SESSION   (detach: Ctrl-b then d)"
    exit 0
    ;;
  *) echo "Unknown OTTO_BRAIN '$BRAIN' (claude or codex)."; exit 1 ;;
esac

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
