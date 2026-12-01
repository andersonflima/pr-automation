#!/usr/bin/env bash
# Prova (sem rede) da regra de congelamento do pr-flow: extrai a função hold_reason do workflow e a roda com um `gh` falso.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wf="$here/../.github/workflows/pr-flow.yml"

# Bloco ARM_MERGE: do "ARM_MERGE: |" até a linha "jobs:", sem a indentação de 4 espaços.
block=$(awk '/^  ARM_MERGE: \|/{f=1;next} /^jobs:/{f=0} f' "$wf" | sed 's/^    //')
eval "$block"

GITHUB_REPOSITORY=org/repo
export GITHUB_REPOSITORY
LABELS=""
gh() { # gh pr view <n> --repo r --json labels --jq <expr>  -> devolve os rótulos já no formato "a,b"
  printf '%s\n' "$LABELS"
}

fail=0
check() { # nome, esperado (hold|go), FREEZE_VAR, HOLD_LABELS, rótulos do PR
  local name=$1 want=$2 got=go
  FREEZE_VAR=$3 HOLD_LABELS=$4 LABELS=$5
  if out=$(hold_reason 7); then got=hold; fi
  if [ "$got" = "$want" ]; then echo "ok   - $name ${out:+($out)}"; else echo "FAIL - $name: esperado $want, obtido $got"; fail=1; fi
}

check "sem congelamento e sem rótulo arma"            go   ""     "freeze,hold" ""
check "variável true segura"                          hold "true" "freeze,hold" ""
check "variável TRUE (caixa) segura"                  hold "TRUE" "freeze,hold" ""
check "variável false arma"                           go   "false" "freeze,hold" ""
check "rótulo freeze segura"                          hold ""     "freeze,hold" "bug,freeze"
check "rótulo hold segura"                            hold ""     "freeze,hold" "hold"
check "rótulo parecido não segura (frozen)"           go   ""     "freeze,hold" "frozen,holdup"
check "lista de rótulos personalizada"                hold ""     "pausa"       "pausa"
check "controle negativo: rótulo fora da lista arma"  go   ""     "pausa"       "freeze"

exit $fail
