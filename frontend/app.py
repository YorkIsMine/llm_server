import os
from typing import Any, Dict

import requests
from flask import Flask, jsonify, request, send_from_directory

app = Flask(__name__, static_folder="static")
OLLAMA_BASE_URL = os.getenv("OLLAMA_BASE_URL", "http://host.docker.internal:11434").rstrip("/")
REQUEST_TIMEOUT = float(os.getenv("REQUEST_TIMEOUT", "120"))


def _proxy_json(method: str, path: str, payload: Dict[str, Any] | None = None):
    url = f"{OLLAMA_BASE_URL}{path}"
    try:
        response = requests.request(
            method=method,
            url=url,
            json=payload,
            timeout=REQUEST_TIMEOUT,
        )
        return jsonify(response.json()), response.status_code
    except requests.exceptions.Timeout:
        return jsonify({"error": "upstream timeout", "upstream": url}), 504
    except requests.exceptions.RequestException as exc:
        return jsonify({"error": "upstream unavailable", "detail": str(exc), "upstream": url}), 502
    except ValueError:
        return jsonify({"error": "invalid upstream response", "upstream": url}), 502


@app.get("/")
def index():
    return send_from_directory(app.static_folder, "index.html")


@app.get("/api/health")
def health():
    url = f"{OLLAMA_BASE_URL}/"
    try:
        response = requests.get(url, timeout=REQUEST_TIMEOUT)
        payload = {
            "ok": response.ok,
            "status": response.status_code,
            "message": response.text.strip(),
        }
        return jsonify(payload), 200 if response.ok else 502
    except requests.exceptions.Timeout:
        return jsonify({"ok": False, "error": "upstream timeout", "upstream": url}), 504
    except requests.exceptions.RequestException as exc:
        return jsonify({"ok": False, "error": "upstream unavailable", "detail": str(exc), "upstream": url}), 502


@app.get("/api/models")
def models():
    return _proxy_json("GET", "/v1/models")


@app.post("/api/chat")
def chat():
    body = request.get_json(silent=True) or {}
    model = body.get("model")
    messages = body.get("messages")

    if not model:
        return jsonify({"error": "model is required"}), 400
    if not isinstance(messages, list) or not messages:
        return jsonify({"error": "messages must be a non-empty list"}), 400

    payload: Dict[str, Any] = {
        "model": model,
        "messages": messages,
        "stream": False,
    }
    if "max_tokens" in body:
        payload["max_tokens"] = body["max_tokens"]
    if "temperature" in body:
        payload["temperature"] = body["temperature"]

    return _proxy_json("POST", "/v1/chat/completions", payload)


@app.get("/<path:path>")
def assets(path: str):
    return send_from_directory(app.static_folder, path)


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.getenv("PORT", "3000")))
