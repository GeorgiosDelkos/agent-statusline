#!/usr/bin/env bash
# Lints the scripts and runs the tests. Run it before every commit.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

shellcheck ./*.sh tests/*.sh
shfmt -d -i 2 ./*.sh tests/*.sh
/bin/bash tests/statusline.test.sh
/bin/bash tests/install.test.sh
