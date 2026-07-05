#!/bin/bash
# Robust Remote Model Starter

set -euo pipefail

# Source common utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common-utils.sh"

PROXY_PORT=18080

# Validate and setup config
CONFIG_PATH=$(validate_config_file "$1")
check_config_exists "$CONFIG_PATH"

# Setup environment
setup_python_env
load_env_file

# Check dependencies
require_command "litellm" "Install with: pip3 install 'litellm[proxy]'"

# Extract model info using shared function
if get_config_metadata "$CONFIG_PATH"; then
    MODEL_NAME="$CONFIG_NAME"
    PROVIDER=$(get_yaml_value_python "$CONFIG_PATH" "provider")
    if [ -z "$PROVIDER" ] || [ "$PROVIDER" = "None" ]; then
        PROVIDER="Unknown Provider"
    fi
else
    MODEL_NAME="Unknown Model"
    PROVIDER="Unknown Provider"
fi

log_with_time "🚀 Starting $MODEL_NAME"
log_with_time "📝 Provider: $PROVIDER"
log_with_time "📝 Port: $PROXY_PORT"

# Check if port is available and stop existing services
if is_port_in_use "$PROXY_PORT"; then
    log_with_time "⚠️  Port $PROXY_PORT is in use. Stopping existing services..."
    stop_all_services
    sleep 2

    if ! wait_for_port_free "$PROXY_PORT" 5; then
        error "Could not free port $PROXY_PORT"
    fi
fi

# Explicitly export environment variables for envsubst
export DEEPSEEK_API_KEY
export GEMINI_API_KEY
export OPENROUTER_API_KEY
export ZAI_API_KEY

# Create temporary config with environment variables substituted
TEMP_CONFIG_PATH="${CONFIG_PATH}.tmp"
log_with_time "🔧 Preprocessing config with environment variables..."
envsubst < "$CONFIG_PATH" > "$TEMP_CONFIG_PATH"

# Start LiteLLM Proxy
start_litellm_proxy "$TEMP_CONFIG_PATH" "$PROXY_PORT"
PROXY_PID=$(cat litellm-proxy.pid)

# Save state (fix current-config to point to original file)
echo "$CONFIG_PATH" > current-config.txt
echo "$TEMP_CONFIG_PATH" > temp-config.txt

# Test connectivity
if wait_for_service "http://localhost:$PROXY_PORT/health" "LiteLLM Proxy" 15; then
    echo ""
    log_with_time "✅ Started successfully!"
    log_with_time "📝 PID: $PROXY_PID"
    log_with_time "🌐 URL: http://localhost:$PROXY_PORT"
    log_with_time "📄 Logs: tail -f litellm-proxy.log"
    echo ""
    log_with_time "Commands:"
    log_with_time "  Stop: $SCRIPT_DIR/stop.sh"
    log_with_time "  Status: $SCRIPT_DIR/status.sh"
else
    log_with_time "❌ Service failed to start or pass health check."
    log_with_time "📄 Check logs: tail -n 20 litellm-proxy.log"
    exit 1
fi
