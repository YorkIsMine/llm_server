#!/bin/bash
# Скрипт проверки LLM-сервиса
# Использование: ./test_api.sh [host] [port]

HOST="${1:-192.168.100.7}"
OLLAMA_PORT="${2:-11434}"
FRONTEND_PORT="${3:-3030}"
BASE="http://$HOST:$OLLAMA_PORT"
FRONTEND="http://$HOST:$FRONTEND_PORT"

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

pass() { echo -e "${GREEN}[PASS]${NC} $1"; }
fail() { echo -e "${RED}[FAIL]${NC} $1"; }

echo "======================================="
echo "  LLM Service Test Suite"
echo "  Ollama: $BASE"
echo "  Front:  $FRONTEND"
echo "======================================="
echo ""

# 1. Ollama health
echo "--- 1. Ollama доступность ---"
if curl -sf "$BASE/" > /dev/null 2>&1; then
  pass "Ollama отвечает"
else
  fail "Ollama недоступен"
fi

# 2. Список моделей
echo "--- 2. Список моделей ---"
models=$(curl -sf "$BASE/v1/models" 2>/dev/null)
if [ $? -eq 0 ]; then
  echo "$models" | python3 -c "import sys,json; [print(f'  - {m[\"id\"]}') for m in json.load(sys.stdin)['data']]" 2>/dev/null
  pass "Модели доступны"
else
  fail "Не удалось получить список моделей"
fi

# 3. Chat completion (OpenAI-совместимый API)
echo "--- 3. Chat API ---"
response=$(curl -sf "$BASE/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -d '{"model":"gemma3:1b","messages":[{"role":"user","content":"Say OK"}],"max_tokens":10}' 2>/dev/null)
if echo "$response" | python3 -c "import sys,json; d=json.load(sys.stdin); print(f'  Model: {d[\"model\"]}'); print(f'  Response: {d[\"choices\"][0][\"message\"][\"content\"]}')" 2>/dev/null; then
  pass "Chat API работает"
else
  fail "Chat API не работает"
fi

# 4. Frontend UI
echo "--- 4. Frontend UI ---"
frontend_code=$(curl -sf -o /dev/null -w "%{http_code}" "$FRONTEND/" 2>/dev/null)
if [ "$frontend_code" = "200" ]; then
  pass "Frontend доступен на $FRONTEND"
else
  fail "Frontend недоступен (HTTP $frontend_code)"
fi

# 5. Стабильность: 5 параллельных запросов
echo "--- 5. Стабильность (5 параллельных запросов) ---"
pids=()
tmpdir=$(mktemp -d)
for i in $(seq 1 5); do
  curl -sf -w "%{http_code} %{time_total}" -o /dev/null \
    "$BASE/v1/chat/completions" \
    -H "Content-Type: application/json" \
    -d "{\"model\":\"gemma3:1b\",\"messages\":[{\"role\":\"user\",\"content\":\"Count to $i\"}],\"max_tokens\":30}" \
    > "$tmpdir/$i.txt" 2>/dev/null &
  pids+=($!)
done
wait "${pids[@]}"
ok=0; total=0
for i in $(seq 1 5); do
  total=$((total+1))
  result=$(cat "$tmpdir/$i.txt" 2>/dev/null)
  code=$(echo "$result" | awk '{print $1}')
  time=$(echo "$result" | awk '{print $2}')
  if [ "$code" = "200" ]; then
    ok=$((ok+1))
    echo "  Request $i: OK (${time}s)"
  else
    echo "  Request $i: FAIL (HTTP $code)"
  fi
done
rm -rf "$tmpdir"
if [ "$ok" -eq "$total" ]; then
  pass "Все $total запросов успешны"
else
  fail "$ok/$total запросов успешны"
fi

# 6. Контекст и ограничения
echo "--- 6. Параметры модели ---"
model_info=$(curl -sf "$BASE/api/show" -d '{"name":"qwen3:8b"}' 2>/dev/null)
if [ $? -eq 0 ]; then
  echo "$model_info" | python3 -c "
import sys, json
d = json.load(sys.stdin)
params = d.get('model_info', {})
for k, v in params.items():
    if 'context' in k.lower():
        print(f'  Context length: {v}')
    if 'parameter' in k.lower() and 'size' not in k.lower():
        print(f'  {k}: {v}')
print(f'  Quantization: {d.get(\"details\",{}).get(\"quantization_level\",\"N/A\")}')
print(f'  Parameters: {d.get(\"details\",{}).get(\"parameter_size\",\"N/A\")}')
" 2>/dev/null
  pass "Информация о модели получена"
else
  fail "Не удалось получить информацию о модели"
fi

echo ""
echo "======================================="
echo "  Тесты завершены"
echo "======================================="
