#!/bin/bash
# Z.AI Direct Claude Integration

# Source common utilities
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common-utils.sh"

# Select model variant (default GLM-4.5)
MODEL_ID="glm-4.5"
MODEL_LABEL="GLM-4.5"
HAIKU_MODEL="glm-4.5-air"

case "$1" in
    --air)
        MODEL_ID="glm-4.5-air"
        MODEL_LABEL="GLM-4.5-Air"
        HAIKU_MODEL="glm-4.5-air"
        shift
        ;;
    --glm5|--glm-5.2|--5.2)
        MODEL_ID="glm-5.2"
        MODEL_LABEL="GLM-5.2"
        HAIKU_MODEL="glm-4.7"
        shift
        ;;
    --model)
        MODEL_ID="$2"
        MODEL_LABEL="$2"
        HAIKU_MODEL="$2"
        shift 2
        ;;
esac

# Stop any running local services first
log_with_time "🛑 Stopping local services (switching to Z.AI direct)..."
stop_all_services >/dev/null 2>&1 || true

# Load environment variables
load_env_file

# Check if ZAI_API_KEY is set
if [ -z "$ZAI_API_KEY" ]; then
    error "ZAI_API_KEY not found in .env file"
fi

log_with_time "🚀 Starting Claude Code with $MODEL_LABEL via Z.AI direct connection"

# Set Z.AI environment and run Claude
export ANTHROPIC_BASE_URL="https://api.z.ai/api/anthropic"
export ANTHROPIC_API_KEY="$ZAI_API_KEY"
export ANTHROPIC_AUTH_TOKEN="$ZAI_API_KEY"

# Map Claude's model tiers onto Z.AI GLM models so requests resolve to $MODEL_ID
export ANTHROPIC_DEFAULT_OPUS_MODEL="$MODEL_ID"
export ANTHROPIC_DEFAULT_SONNET_MODEL="$MODEL_ID"
export ANTHROPIC_DEFAULT_HAIKU_MODEL="$HAIKU_MODEL"

log_with_time "🌐 Connecting to Z.AI at $ANTHROPIC_BASE_URL (model: $MODEL_ID)"

exec claude "$@"
