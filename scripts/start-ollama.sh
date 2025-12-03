#!/bin/bash
# Ollama Model Server Startup Script

set -e

# Source common utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common-utils.sh"

# Validate and setup config
CONFIG_FILE=$(validate_config_file "$1")
check_config_exists "$CONFIG_FILE"

# Check if Ollama is installed
OLLAMA_CMD=""
if command -v ollama &> /dev/null; then
    OLLAMA_CMD="ollama"
elif [ -f "/Applications/Ollama.app/Contents/Resources/ollama" ]; then
    OLLAMA_CMD="/Applications/Ollama.app/Contents/Resources/ollama"
else
    error "Ollama not found\nPlease install Ollama:\n  brew install ollama\nOr download from: https://ollama.ai/"
fi

echo "🚀 Starting Ollama model server..."

# Stop existing services first
log "🛑 Stopping existing services..."
stop_all_services >/dev/null 2>&1 || true

# Extract model info from config
MODEL_NAME=$(grep "model_name:" "$CONFIG_FILE" | grep "ollama_config" -A 3 | grep "model_name:" | head -1 | sed 's/.*model_name: *"\([^"]*\)".*/\1/')

if [ -z "$MODEL_NAME" ]; then
    # Fallback to litellm_params model extraction
    MODEL_NAME=$(grep "model:" "$CONFIG_FILE" | grep "ollama/" | head -1 | sed 's/.*ollama\/\([^ ]*\).*/\1/')
fi

if [ -z "$MODEL_NAME" ]; then
    error "Could not find model name in config file"
fi

echo "📦 Model: $MODEL_NAME"

# Start Ollama server if not already running
OLLAMA_PORT=11434
if ! nc -z 127.0.0.1 $OLLAMA_PORT 2>/dev/null; then
    echo "🌐 Starting Ollama server..."
    nohup "$OLLAMA_CMD" serve > ollama-server.log 2>&1 &
    OLLAMA_PID=$!
    echo $OLLAMA_PID > ollama-server.pid
    echo "📝 Ollama server PID: $OLLAMA_PID"

    # Wait for server to be ready
    echo "⏳ Waiting for Ollama server to start..."
    for i in {1..30}; do
        if nc -z 127.0.0.1 $OLLAMA_PORT 2>/dev/null; then
            echo "✅ Ollama server is ready!"
            break
        fi
        if [ $i -eq 30 ]; then
            echo "❌ Ollama server failed to start after 30 seconds"
            echo "📋 Check the log for errors: tail -50 ollama-server.log"
            error "Ollama server failed to start"
        fi
        sleep 1
    done
else
    echo "✅ Ollama server already running on port $OLLAMA_PORT"
fi

# Check if model is downloaded
echo "📋 Checking if model is available..."
AVAILABLE_MODELS=$(curl -s http://127.0.0.1:$OLLAMA_PORT/api/tags 2>/dev/null || echo "")

if ! echo "$AVAILABLE_MODELS" | grep -q "\"name\":\"$MODEL_NAME\""; then
    echo "❌ Model '$MODEL_NAME' not found locally"
    echo ""
    echo "📥 Pulling model (this may take a few minutes)..."
    "$OLLAMA_CMD" pull "$MODEL_NAME"

    if [ $? -ne 0 ]; then
        error "Failed to pull model '$MODEL_NAME'"
    fi
    echo "✅ Model downloaded successfully!"
else
    echo "✅ Model '$MODEL_NAME' is available"
fi

# Pre-load the model by making a dummy inference request
echo "🔥 Pre-loading model into memory..."
PREWARM_RESPONSE=$(curl -sf --max-time 60 \
    -H "Content-Type: application/json" \
    -d "{\"model\": \"$MODEL_NAME\", \"messages\": [{\"role\": \"user\", \"content\": \"hi\"}], \"stream\": false}" \
    http://127.0.0.1:$OLLAMA_PORT/api/chat 2>&1)

if [ $? -ne 0 ]; then
    echo "❌ Model loading failed. Response:"
    echo "$PREWARM_RESPONSE"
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

# Start LiteLLM using Python method
PROXY_PORT=18080
LITELLM_MODEL_NAME=$(grep "model_name:" "$CONFIG_FILE" | grep -A 5 "model_list:" | grep "model_name:" | head -1 | sed 's/.*model_name: *\([^ ]*\).*/\1/')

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
         -d '{"model": "'$LITELLM_MODEL_NAME'", "messages": [{"role": "user", "content": "test"}], "max_tokens": 1}' \
         http://localhost:18080/v1/chat/completions >/dev/null 2>&1; then
        echo "✅ LiteLLM proxy is ready and model is functional!"
        break
    fi
    if [ $i -eq 60 ]; then
        echo "❌ LiteLLM proxy failed to start or model configuration is invalid"
        echo "📋 Check the log for errors: tail -50 litellm-proxy.log"
        kill $LITELLM_PID 2>/dev/null || true
        if [ -f ollama-server.pid ]; then
            kill $(cat ollama-server.pid) 2>/dev/null || true
            rm ollama-server.pid
        fi
        error "LiteLLM proxy failed to start - check configuration and logs"
    fi
    sleep 1
done

echo ""
echo "🎉 Successfully started Ollama + LiteLLM setup!"
echo "🌐 Claude Code: http://localhost:18080"
echo "📊 Status: ./scripts/status.sh"
echo "🛑 Stop: ./scripts/stop.sh"
echo ""
echo "💡 Use: ANTHROPIC_BASE_URL=http://localhost:18080 ANTHROPIC_API_KEY=dummy-key claude"