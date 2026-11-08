#!/usr/bin/env bash
# Starts vLLM, waits for its OpenAI-compatible API, then launches OpenCode.
set -euo pipefail

export HOME="${HOME:-/root}"
export VLLM_MODEL="${VLLM_MODEL:-Qwen/Qwen2.5-Coder-32B-Instruct}"
export VLLM_HOST="${VLLM_HOST:-127.0.0.1}"
export VLLM_PORT="${VLLM_PORT:-8000}"
export VLLM_MAX_MODEL_LEN="${VLLM_MAX_MODEL_LEN:-32768}"
export VLLM_GPU_MEMORY_UTILIZATION="${VLLM_GPU_MEMORY_UTILIZATION:-0.90}"
export VLLM_TENSOR_PARALLEL_SIZE="${VLLM_TENSOR_PARALLEL_SIZE:-1}"

VLLM_PID=""
cleanup() {
    if [ -n "$VLLM_PID" ]; then
        kill "$VLLM_PID" 2>/dev/null || true
        wait "$VLLM_PID" 2>/dev/null || true
    fi
}
trap cleanup EXIT INT TERM

if [ "${VLLM_USE_RUNNING_SERVER:-0}" != "1" ]; then
    /opt/vllm/bin/vllm serve "$VLLM_MODEL" \
        --host "$VLLM_HOST" \
        --port "$VLLM_PORT" \
        --max-model-len "$VLLM_MAX_MODEL_LEN" \
        --gpu-memory-utilization "$VLLM_GPU_MEMORY_UTILIZATION" \
        --tensor-parallel-size "$VLLM_TENSOR_PARALLEL_SIZE" &
    VLLM_PID=$!
fi

echo "[vllm] Waiting for the API at http://${VLLM_HOST}:${VLLM_PORT}/v1..."
elapsed=0
until curl -sf "http://${VLLM_HOST}:${VLLM_PORT}/health" >/dev/null 2>&1; do
    if [ -n "$VLLM_PID" ] && ! kill -0 "$VLLM_PID" 2>/dev/null; then
        echo "[vllm] ERROR: vLLM exited before becoming ready." >&2
        wait "$VLLM_PID" || true
        exit 1
    fi
    if [ "$elapsed" -ge "$timeout" ]; then
        echo "[vllm] ERROR: API was not ready within ${timeout}s." >&2
        exit 1
    fi
    sleep 1
    elapsed=$((elapsed + 1))
done
echo "[vllm] API is ready after ${elapsed}s (model: ${VLLM_MODEL})."

if [ "${VLLM_SERVER_ONLY:-0}" = "1" ]; then
    wait "$VLLM_PID"
fi

# Configure OpenCode to use vLLM's OpenAI-compatible endpoint.
export OPENCODE_CONFIG_CONTENT="$(python3 -c 'import json, os; m=os.environ["VLLM_MODEL"]; print(json.dumps({"$schema":"https://opencode.ai/config.json","model":"vllm/"+m,"provider":{"vllm":{"npm":"@ai-sdk/openai-compatible","name":"vLLM","options":{"baseURL":"http://"+os.environ["VLLM_HOST"]+":"+os.environ["VLLM_PORT"]+"/v1","apiKey":os.environ.get("VLLM_API_KEY","not-needed")},"models":{m:{"name":m}}}}}))')"

if [ "$#" -gt 0 ]; then
    "$@"
else
    opencode
fi
