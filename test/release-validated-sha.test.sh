#!/usr/bin/env bash
# Prova (sem rede) das peças da entrega contínua no release.yml: same_tree e a parada de arm_merge quando o
# head do PR deixa de ser o SHA validado (EXPECT_HEAD).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wf="$here/../.github/workflows/release.yml"
block=$(awk '/^  ARM_MERGE: \|/{f=1;next} /^jobs:/{f=0} f' "$wf" | sed 's/^    //')
eval "$block"
GITHUB_REPOSITORY=org/repo; export GITHUB_REPOSITORY
ARM_TRIES=2
sleep() { :; }
INFO=""; FILES=""
LOG=$(mktemp); trap 'rm -f "$LOG"' EXIT
calls() { cat "$LOG"; }
gh() {
  case "$1 $2" in
    "pr view") printf '%s\n' "$INFO" ;;
    "api repos/org/repo/compare/"*) if [ "$FILES" = ERR ]; then return 1; fi; printf '%s\n' "$FILES" ;;
    *) printf '|%s' "$*" >> "$LOG" ;;
  esac
}
fail=0
ok() { echo "ok   - $1"; }
ko() { echo "FAIL - $1"; fail=1; }

FILES=0;   if same_tree main homolog; then ok "same_tree: diff vazio => mesma árvore"; else ko "same_tree vazio"; fi
FILES=3;   if same_tree main homolog; then ko "same_tree com 3 arquivos"; else ok "same_tree: 3 arquivos => tem conteúdo"; fi
FILES=ERR; if same_tree main homolog; then ko "same_tree com erro de API"; else ok "same_tree: erro de API conta como conteúdo (controle negativo)"; fi

V=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; N=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
EXPECT_HEAD=$V; : > "$LOG"
INFO="{\"state\":\"OPEN\",\"autoMergeRequest\":null,\"mergeStateStatus\":\"CLEAN\",\"headRefOid\":\"$N\"}"
if arm_merge 9 --merge --match-head-commit "$V" >/dev/null && [ -z "$(calls)" ]; then ok "head avançou: não mergeia e sai sem erro"; else ko "head avançou ($(calls))"; fi

: > "$LOG"
INFO="{\"state\":\"OPEN\",\"autoMergeRequest\":null,\"mergeStateStatus\":\"CLEAN\",\"headRefOid\":\"$V\"}"
arm_merge 9 --merge --match-head-commit "$V" >/dev/null || true
case "$(calls)" in *"pr merge 9 --repo org/repo --merge --match-head-commit $V"*) ok "head validado: merge direto com --match-head-commit" ;; *) ko "head validado ($(calls))" ;; esac

unset EXPECT_HEAD; : > "$LOG"
INFO="{\"state\":\"OPEN\",\"autoMergeRequest\":null,\"mergeStateStatus\":\"CLEAN\",\"headRefOid\":\"$N\"}"
arm_merge 9 --merge >/dev/null || true
case "$(calls)" in *"pr merge 9"*) ok "modo manual (sem EXPECT_HEAD) segue mergeando" ;; *) ko "modo manual ($(calls))" ;; esac
exit $fail
