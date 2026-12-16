#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
exec ./run --play --demo breakshot
