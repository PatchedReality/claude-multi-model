#!/bin/bash
# Test Codex with direct Ollama connection (bypassing LiteLLM)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
CODEX_CONFIG="$CODEX_HOME/config.toml"
MARKER_START="# >>> ollama-direct test config >>>"
MARKER_END="# <<< ollama-direct test config <<<"

echo "🧪 Setting up direct Ollama connection for Codex (bypassing LiteLLM)"
echo ""

# Check if Ollama is running
if ! nc -z 127.0.0.1 11434 2>/dev/null; then
    echo "❌ Ollama is not running on port 11434"
    echo "   Start it with: ollama serve"
    exit 1
fi

echo "✅ Ollama is running on port 11434"

# Check if granite3.3:2b is available
if ! curl -sf http://127.0.0.1:11434/api/tags 2>/dev/null | grep -q "granite3.3:2b"; then
    echo "⚠️  Model granite3.3:2b not found"
    echo "   Pull it with: ollama pull granite3.3:2b"
    exit 1
fi

echo "✅ Model granite3.3:2b is available"
echo ""

# Backup existing config
if [ -f "$CODEX_CONFIG" ]; then
    BACKUP="$CODEX_CONFIG.bak.$(date +%s)"
    cp "$CODEX_CONFIG" "$BACKUP"
    echo "📦 Backed up existing config to: $BACKUP"
fi

# Remove existing test config if present
if [ -f "$CODEX_CONFIG" ]; then
    if grep -q "$MARKER_START" "$CODEX_CONFIG"; then
        # Remove old test config
        sed -i.tmp "/$MARKER_START/,/$MARKER_END/d" "$CODEX_CONFIG"
        rm -f "$CODEX_CONFIG.tmp"
    fi
fi

# Append test config
mkdir -p "$CODEX_HOME"
cat >> "$CODEX_CONFIG" << 'EOF'

# >>> ollama-direct test config >>>
# Direct Ollama connection (bypassing LiteLLM) to test tool calling

[model_providers.ollama_direct]
name = "Ollama Direct (No LiteLLM)"
base_url = "http://127.0.0.1:11434/v1"
api_key = "dummy-key"
wire_api = "chat"
request_max_retries = 4
stream_idle_timeout_ms = 300000

[profiles."codex-ollama-direct"]
model = "granite3.3:2b"
model_provider = "ollama_direct"
approval_policy = "on-request"
# <<< ollama-direct test config <<<
EOF

echo "✅ Added direct Ollama profile to Codex config"
echo ""
echo "📋 Test profile created: codex-ollama-direct"
echo ""
echo "🧪 Test commands:"
echo ""
echo "   # Direct to Ollama (no LiteLLM):"
echo "   codex --profile codex-ollama-direct \"list files in current directory\""
echo ""
echo "   # Via LiteLLM (for comparison):"
echo "   codex-ollama-granite-2b \"list files in current directory\""
echo ""
echo "Compare tool calling behavior to see if LiteLLM is the issue."
echo ""
echo "🧹 To remove test config:"
echo "   sed -i '' '/$MARKER_START/,/$MARKER_END/d' $CODEX_CONFIG"
