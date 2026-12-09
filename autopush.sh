#!/usr/bin/env bash
set -uo pipefail
cd /srv/github/lx-doc-deploy || exit 0
export GIT_SSH_COMMAND="ssh -F /root/.ssh/config"
git fetch -q origin main 2>/dev/null || true
git add -A
if ! git diff --cached --quiet; then
  git commit -q -m "auto: $(date '+%F %T') 自动同步文档" || exit 0
  git push -q origin main && echo "$(date '+%F %T') pushed" || echo "$(date '+%F %T') push failed"
else
  echo "$(date '+%F %T') no change"
fi
