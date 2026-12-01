#!/usr/bin/env bash
# Prova (sem rede) do desarme: extrai disarm_merge do workflow e a roda com um `gh` falso que registra as chamadas.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wf="$here/../.github/workflows/pr-flow.yml"
block=$(awk '/^  ARM_MERGE: \|/{f=1;next} /^jobs:/{f=0} f' "$wf" | sed 's/^    //')
eval "$block"
GITHUB_REPOSITORY=org/repo; export GITHUB_REPOSITORY
INFO=""; CALLS=""
gh() { # pr view -> devolve INFO; pr merge -> registra
  if [ "$1 $2" = "pr view" ]; then printf '%s\n' "$INFO"; else CALLS="$CALLS|$*"; fi
}
fail=0
check() { # nome, esperado (disarm|none), INFO
  local name=$1 want=$2 got=none; INFO=$3; CALLS=""
  disarm_merge 7 >/dev/null
  case "$CALLS" in *"--disable-auto"*) got=disarm ;; esac
  if [ "$got" = "$want" ]; then echo "ok   - $name"; else echo "FAIL - $name: esperado $want, obtido $got ($CALLS)"; fail=1; fi
}
check "armado e aberto: desarma"                 disarm '{"state":"OPEN","autoMergeRequest":{"enabledAt":"x"}}'
check "aberto sem merge automático: não faz nada" none   '{"state":"OPEN","autoMergeRequest":null}'
check "já mergeado: não faz nada"                none   '{"state":"MERGED","autoMergeRequest":null}'
check "fechado: não faz nada"                    none   '{"state":"CLOSED","autoMergeRequest":null}'
check "controle negativo: gh sem resposta"       none   ''
exit $fail
