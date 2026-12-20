#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
PORT="${PORT:-8090}"

echo "Starting NewOrg-Planning on http://127.0.0.1:${PORT} ..."
PORT="${PORT}" exec ruby "${DIR}/backend/server.rb"
