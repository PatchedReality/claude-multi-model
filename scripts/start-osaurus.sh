#!/bin/bash
# Osaurus Model Server Startup Script

set -e

# Source common utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common-utils.sh"

# Validate and setup config
CONFIG_FILE=$(validate_config_file "$1")
check_config_exists "$CONFIG_FILE"

# Check if Osaurus is installed
OSAURUS_PATH="/Applications/Osaurus.app"
if [ ! -d "$OSAURUS_PATH" ] && ! command -v osaurus &> /dev/null; then
    error "Osaurus not found\nPlease install Osaurus:\n  brew install --cask osaurus\nDownload from: https://osaurus.ai/"
fi

echo "🚀 Starting Osaurus model server..."

# Stop existing services first
log "🛑 Stopping existing services..."
stop_all_services >/dev/null 2>&1 || true

# Extract model info from config
MODEL_ID=$(grep "model_id:" "$CONFIG_FILE" | head -1 | sed 's/.*model_id: *"\([^"]*\)".*/\1/')
MODEL_NAME=$(grep "model_name:" "$CONFIG_FILE" | head -1 | sed 's/.*model_name: *\([^ ]*\).*/\1/')

if [ -z "$MODEL_ID" ]; then
    error "Could not find model_id in config file"
fi

echo "📦 Model: $MODEL_NAME"
echo "🔑 ID: $MODEL_ID"

# Convert model ID to Osaurus naming format (lowercase with hyphens)
# e.g., "mlx-community/granite-8b-code-instruct-8bit" -> "granite-8b-code-instruct-8bit"
OSAURUS_MODEL_NAME=$(echo "$MODEL_ID" | sed 's|.*/||' | tr '[:upper:]' '[:lower:]' | tr '_' '-')
echo "🏷️  Osaurus name: $OSAURUS_MODEL_NAME"

# Check if Osaurus server is running and start if needed
OSAURUS_PORT=1337

# Helper function to check if Osaurus app is running
is_osaurus_app_running() {
    pgrep -f "Osaurus.app" > /dev/null 2>&1
}

if ! nc -z 127.0.0.1 $OSAURUS_PORT 2>/dev/null; then
    echo "⚠️  Osaurus server is not running on port $OSAURUS_PORT"

    # Try to open Osaurus app if it's not running
    if ! is_osaurus_app_running; then
        if [ -d "/Applications/Osaurus.app" ]; then
            echo "🚀 Launching Osaurus app..."
            open "/Applications/Osaurus.app"
            sleep 3
        else
            error "Osaurus app not found\nInstall with: brew install --cask osaurus"
        fi
    fi

    # Check if server started automatically (might have auto-start enabled)
    echo "⏳ Checking if Osaurus server starts automatically..."
    for i in {1..15}; do
        if nc -z 127.0.0.1 $OSAURUS_PORT 2>/dev/null; then
            echo "✅ Osaurus server is now running on port $OSAURUS_PORT!"
            break
        fi
        if [ $i -eq 15 ]; then
            echo ""
            echo "⚠️  Server didn't start automatically."
            echo ""
            echo "📱 To start the Osaurus server:"
            echo "   1. Look for Osaurus in your menu bar or Dock"
            echo "   2. Click the window to bring it to focus"
            echo "   3. Click the green 'START' button"
            echo "   4. Wait for the status indicator to turn green"
            echo ""
            echo "💡 Tip: Enable auto-start in Osaurus preferences for next time"
            error "Please start the Osaurus server and run this script again"
        fi
        sleep 1
    done
else
    echo "✅ Osaurus server already running on port $OSAURUS_PORT"
fi

# Check if model is downloaded (with retries for initial load)
log_with_time "📋 Checking available models..."
AVAILABLE_MODELS=""
for i in {1..60}; do
    AVAILABLE_MODELS=$(curl -sf --max-time 5 http://127.0.0.1:$OSAURUS_PORT/v1/models 2>/dev/null || echo "")
    if [ -n "$AVAILABLE_MODELS" ]; then
        break
    fi
    if [ $i -eq 1 ]; then
        echo "⏳ Waiting for Osaurus to finish loading (this can take 30-60 seconds for first-time model load)..."
    fi
    if [ $i -eq 60 ]; then
        error "Failed to query Osaurus models endpoint after 60 seconds\nIs Osaurus running correctly?"
    fi
    sleep 1
done
echo "✅ Osaurus API is responding!"

if ! echo "$AVAILABLE_MODELS" | grep -q "$OSAURUS_MODEL_NAME"; then
    log_with_time "❌ Model '$OSAURUS_MODEL_NAME' not found in Osaurus"
    log_with_time "Available models:"
    echo "$AVAILABLE_MODELS" | grep -o '"id":"[^"]*"' | sed 's/"id":"/  - /' | sed 's/"$//'
    echo ""
    echo "📥 To download the model:"
    echo "  1. Open Osaurus from menu bar"
    echo "  2. Click 'Models'"
    echo "  3. Search for '$MODEL_ID'"
    echo "  4. Download the model"
    echo "  5. Run this script again"
    echo ""
    echo "Model URL: https://huggingface.co/$MODEL_ID"
    error "Please download the model using Osaurus GUI first"
fi

echo "✅ Model '$OSAURUS_MODEL_NAME' is downloaded"
echo ""

# Give the server time to fully initialize and load the model list
echo "⏳ Waiting for Osaurus API to be fully ready..."
sleep 3

# Pre-load the model by making a dummy inference request
# This loads the model into memory so the first real request is fast
echo "🔥 Pre-loading model into memory (this may take 10-30 seconds)..."
PREWARM_RESPONSE=$(curl -sf --max-time 120 -H "Content-Type: application/json" \
    -d "{\"model\": \"$OSAURUS_MODEL_NAME\", \"messages\": [{\"role\": \"user\", \"content\": \"hi\"}], \"max_tokens\": 5}" \
    http://127.0.0.1:$OSAURUS_PORT/v1/chat/completions 2>&1)

if [ $? -ne 0 ]; then
    echo "❌ Model loading failed. Response:"
    echo "$PREWARM_RESPONSE"
    echo ""
    echo "This could mean:"
    echo "  • Model '$OSAURUS_MODEL_NAME' is not downloaded"
    echo "  • Model name doesn't match (check model ID format)"
    echo "  • Osaurus server is having issues"
    error "Model failed to load - cannot proceed"
else
    echo "✅ Model loaded and responding correctly!"
fi

# Start LiteLLM proxy
echo "🔄 Starting LiteLLM proxy..."
cd "$PROJECT_DIR"

# Setup environment (Python and .env file)
setup_python_env
load_env_file

# Save current config for status script
echo "$CONFIG_FILE" > current-config.txt

# Start LiteLLM using Python method (like start-local.sh)
PROXY_PORT=18080
nohup python3 -c "
import sys
sys.argv = ['litellm', '--config', '$CONFIG_FILE', '--port', '$PROXY_PORT']
from litellm import run_server
run_server()
" > litellm-proxy.log 2>&1 &
LITELLM_PID=$!
echo $LITELLM_PID > litellm-proxy.pid

# Wait for LiteLLM to be ready and test model functionality
echo "⏳ Waiting for LiteLLM proxy to be ready..."
for i in {1..60}; do
    if curl -sf --max-time 10 -H "Authorization: Bearer dummy-key" -H "Content-Type: application/json" \
         -d '{"model": "'$MODEL_NAME'", "messages": [{"role": "user", "content": "test"}], "max_tokens": 1}' \
         http://localhost:18080/v1/chat/completions >/dev/null 2>&1; then
        echo "✅ LiteLLM proxy is ready and model is functional!"
        break
    fi
    if [ $i -eq 60 ]; then
        echo "❌ LiteLLM proxy failed to start or model configuration is invalid"
        echo "📋 Check the log for errors: tail -50 litellm-proxy.log"
        kill $LITELLM_PID 2>/dev/null || true
        if [ -f osaurus-server.pid ]; then
            kill $(cat osaurus-server.pid) 2>/dev/null || true
            rm osaurus-server.pid
        fi
        error "LiteLLM proxy failed to start - check configuration and logs"
    fi
    sleep 1
done

echo ""
echo "🎉 Successfully started Osaurus + LiteLLM setup!"
echo "🌐 Claude Code: http://localhost:18080"
echo "📊 Status: ./scripts/status.sh"
echo "🛑 Stop: ./scripts/stop.sh"
echo ""
echo "💡 Use: ANTHROPIC_BASE_URL=http://localhost:18080 ANTHROPIC_API_KEY=dummy-key claude"
