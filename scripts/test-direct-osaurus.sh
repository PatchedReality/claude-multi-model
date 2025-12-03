#!/bin/bash
# Test Codex with direct Osaurus connection (bypassing LiteLLM)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"

CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
CODEX_CONFIG="$CODEX_HOME/config.toml"
MARKER_START="# >>> osaurus-direct test config >>>"
MARKER_END="# <<< osaurus-direct test config <<<"

echo "🧪 Setting up direct Osaurus connection for Codex (bypassing LiteLLM)"
echo ""

# Check if Osaurus is running
if ! nc -z 127.0.0.1 1337 2>/dev/null; then
    echo "❌ Osaurus server is not running on port 1337"
    echo "   Open Osaurus.app and click the START button"
    exit 1
fi

echo "✅ Osaurus is running on port 1337"

# Check if API is responding
if ! curl -sf --max-time 2 http://127.0.0.1:1337/v1/models >/dev/null 2>&1; then
    echo "❌ Osaurus API not responding"
    exit 1
fi

echo "✅ Osaurus API is responding"

# Get available models
MODELS_JSON=$(curl -sf --max-time 2 http://127.0.0.1:1337/v1/models 2>/dev/null)
if [ -z "$MODELS_JSON" ]; then
    echo "❌ No models available"
    exit 1
fi

# Extract first model ID
FIRST_MODEL=$(echo "$MODELS_JSON" | grep -o '"id":"[^"]*"' | head -1 | sed 's/"id":"//' | sed 's/"$//')
if [ -z "$FIRST_MODEL" ]; then
    echo "❌ Could not find any models"
    exit 1
fi

echo "✅ Using model: $FIRST_MODEL"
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
cat >> "$CODEX_CONFIG" << EOF

$MARKER_START
# Direct Osaurus connection (bypassing LiteLLM) to test tool calling

[model_providers.osaurus_direct]
name = "Osaurus Direct (No LiteLLM)"
base_url = "http://127.0.0.1:1337/v1"
api_key = "dummy-key"
wire_api = "chat"
request_max_retries = 4
stream_idle_timeout_ms = 300000

[profiles."codex-osaurus-direct"]
model = "$FIRST_MODEL"
model_provider = "osaurus_direct"
approval_policy = "on-request"
$MARKER_END
EOF

echo "✅ Added direct Osaurus profile to Codex config"
echo ""
echo "📋 Test profile created: codex-osaurus-direct"
echo "   Model: $FIRST_MODEL"
echo ""
echo "🧪 Test commands:"
echo ""
echo "   # Direct to Osaurus (no LiteLLM):"
echo "   codex --profile codex-osaurus-direct \"list files in current directory\""
echo ""
echo "   # Via LiteLLM (for comparison):"
echo "   codex-osaurus-granite-2b \"list files in current directory\""
echo ""
echo "Compare tool calling behavior to see if LiteLLM is the issue."
echo ""
echo "🧹 To remove test config:"
echo "   sed -i '' '/$MARKER_START/,/$MARKER_END/d' $CODEX_CONFIG"
