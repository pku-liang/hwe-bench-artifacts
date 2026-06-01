#!/bin/bash
set -euo pipefail

apt-get update
apt-get install -y curl

curl -LsSf https://astral.sh/uv/install.sh | bash
export PATH="$HOME/.local/bin:$PATH"


uv tool install --python 3.13 kimi-cli


kimi --version