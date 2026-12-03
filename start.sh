#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
make up "$@"
echo "Server is booting. A Discord notification with the Game ID arrives in a few minutes; it shuts down automatically after 8 hours."
