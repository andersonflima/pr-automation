#!/usr/bin/env bash
# Prova (sem rede) do "verify por árvore já verificada": extrai os scripts do reuse-verified-tree.yml e da ação
# record-verified-tree e os roda contra um `gh` falso que guarda objetos git e execuções em arquivos.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 - "$here/../.github/workflows/reuse-verified-tree.yml" "$here/../.github/actions/record-verified-tree/action.yml" "$work" <<'PY'
import sys, yaml
wf, action, out = sys.argv[1:4]
steps = yaml.safe_load(open(wf))["jobs"]["lookup"]["steps"]
open(f"{out}/lookup.sh", "w").write(next(s["run"] for s in steps if s.get("id") == "decide"))
steps = yaml.safe_load(open(action))["runs"]["steps"]
open(f"{out}/record.sh", "w").write(next(s["run"] for s in steps if s.get("id") == "record"))
PY
mkdir "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
# Estado em $DB: commits/<sha> (tree), tags/<sha> (json), refs/<tree> (sha do tag), runs/<id>, jobs/<id>, checks.
printf '%s\n' "$*" >> "$DB/calls"
method=GET; url=""; jq_expr=""; declare -A F=()
args=("$@"); [ "${args[0]}" = api ] || { echo "gh falso: $*" >&2; exit 1; }
for ((i=1;i<${#args[@]};i++)); do
  case "${args[$i]}" in
    -X) method=${args[$((i+1))]}; i=$((i+1)) ;;
    --jq) jq_expr=${args[$((i+1))]}; i=$((i+1)) ;;
    -f|-F) kv=${args[$((i+1))]}; F[${kv%%=*}]=${kv#*=}; i=$((i+1)) ;;
    repos/*) url=${args[$i]#repos/o/r/} ;;
  esac
done
emit() { if [ -n "$jq_expr" ]; then jq -r "$jq_expr" <<<"$1"; else printf '%s\n' "$1"; fi; }
case "$method $url" in
  "GET git/commits/"*) s=${url#git/commits/}; [ -f "$DB/commits/$s" ] || exit 1; emit "{\"tree\":{\"sha\":\"$(cat "$DB/commits/$s")\"}}" ;;
  "POST git/tags") n=$(( $(ls "$DB/tags" | wc -l) + 1 )); s=$(printf 'e%039d' "$n")
    jq -n --arg m "${F[message]}" --arg o "${F[object]}" --arg t "${F[type]}" '{message:$m,object:{sha:$o,type:$t}}' > "$DB/tags/$s"; emit "{\"sha\":\"$s\"}" ;;
  "GET git/tags/"*) s=${url#git/tags/}; [ -f "$DB/tags/$s" ] || exit 1; emit "$(cat "$DB/tags/$s")" ;;
  "POST git/refs") t=${F[ref]#refs/verified-trees/}; [ -f "$DB/refs/$t" ] && exit 1; printf '%s' "${F[sha]}" > "$DB/refs/$t"; emit '{}' ;;
  "PATCH git/refs/verified-trees/"*) t=${url#git/refs/verified-trees/}; printf '%s' "${F[sha]}" > "$DB/refs/$t"; emit '{}' ;;
  "GET git/ref/verified-trees/"*) t=${url#git/ref/verified-trees/}; [ -f "$DB/refs/$t" ] || exit 1
    emit "{\"ref\":\"refs/verified-trees/$t\",\"object\":{\"type\":\"${REF_TYPE:-tag}\",\"sha\":\"$(cat "$DB/refs/$t")\"}}" ;;
  "GET actions/runs/"*/jobs*) id=${url#actions/runs/}; id=${id%%/*}; [ -f "$DB/jobs/$id" ] || exit 1; emit "$(cat "$DB/jobs/$id")" ;;
  "GET actions/runs/"*) id=${url#actions/runs/}; [ -f "$DB/runs/$id" ] || exit 1; emit "$(cat "$DB/runs/$id")" ;;
  "POST check-runs") n=$(( $(wc -l < "$DB/checks") + 1 )); printf '%s|%s|%s\n' "${F[name]}" "${F[head_sha]}" "${F[conclusion]}" >> "$DB/checks"; emit "{\"id\":$n}" ;;
  "PATCH check-runs/"*) printf 'PATCH %s|%s\n' "${url#check-runs/}" "${F[conclusion]}" >> "$DB/checks"; emit '{}' ;;
  *) echo "gh falso: inesperado $method $url" >&2; exit 1 ;;
esac
GH
chmod +x "$work/bin/gh"
sha() { printf "$1%.0s" {1..40}; }
T=$(sha a); T2=$(sha b); X=$(sha 1); H=$(sha 2); P=$(sha 3); HP=$(sha 4)
fail=0
ok() { echo "ok   - $1"; }
ko() { echo "FAIL - $1"; sed 's/^/       /' "$DB/out" 2>/dev/null || true; fail=1; }
newdb() {
  DB=$work/db-$1; export DB; mkdir -p "$DB"/{commits,tags,refs,runs,jobs}; : > "$DB/calls"; : > "$DB/checks"
  printf '%s' "$T" > "$DB/commits/$X"     # merge commit testado no PR da feature
  printf '%s' "$T" > "$DB/commits/$P"     # merge commit do PR de promoção: mesma árvore
  printf '{"repository":{"full_name":"o/r"},"path":".github/workflows/ci.yml","head_sha":"%s","html_url":"https://github.com/o/r/actions/runs/77"}' "$H" > "$DB/runs/77"
  printf '{"jobs":[{"name":"verify","conclusion":"success"},{"name":"mobile (typecheck e testes)","conclusion":"success"}]}' > "$DB/jobs/77"
}
record() { # tested head
  ( cd "$work"; export PATH="$work/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_SERVER_URL=https://github.com GITHUB_RUN_ID=77 GITHUB_RUN_ATTEMPT=1 \
      GITHUB_OUTPUT=$DB/rec-output GITHUB_STEP_SUMMARY=$DB/summary TESTED_SHA=$1 HEAD_SHA=$2 PR_NUMBER=5 RUN_EVENT=pull_request \
      WORKFLOW_REF=o/r/.github/workflows/ci.yml@refs/pull/5/merge JOB_ID=verify
    bash "$work/record.sh" ) >"$DB/out" 2>&1
}
lookup() { # tested(merge) head_ref base_ref [checks]
  : > "$DB/output"
  ( export PATH="$work/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_OUTPUT=$DB/output GITHUB_STEP_SUMMARY=$DB/summary \
      EVENT=pull_request TESTED_SHA=$1 HEAD_SHA=$HP HEAD_REF=$2 BASE_REF=$3 HEAD_REPO=${HEAD_REPO:-o/r} \
      CHECK_NAMES=${4:-verify} WORKFLOW_FILE=ci.yml PROMOTIONS='develop:homolog,homolog:main' DRY_RUN=${DRY:-false}
    bash "$work/lookup.sh" ) >"$DB/out" 2>&1
}
reused() { grep -q '^reused=true$' "$DB/output"; }

newdb igual; record "$X" "$H"
if [ -f "$DB/refs/$T" ] && jq -r .message "$DB/tags/$(cat "$DB/refs/$T")" | grep -qx "run_id: 77"; then ok "record: refs/verified-trees/<tree> aponta para tag com run_id"; else ko "record"; fi
lookup "$P" develop homolog
if reused && grep -qx "verify|$HP|success" "$DB/checks" && grep -q 'source_run_url=https://github.com/o/r/actions/runs/77' "$DB/output"; then ok "promoção com árvore igual: verify=success publicado no head, link para o run original"; else ko "árvore igual"; fi

newdb diferente; record "$X" "$H"; printf '%s' "$T2" > "$DB/commits/$P"
lookup "$P" develop homolog
if ! reused && [ ! -s "$DB/checks" ]; then ok "promoção com árvore diferente: sem reuso, nenhum check publicado"; else ko "árvore diferente"; fi

newdb nao-promocao; record "$X" "$H"; lookup "$P" feature/x develop
if ! reused && [ ! -s "$DB/checks" ]; then ok "PR de feature: fora das promoções, sem reuso"; else ko "não promoção"; fi

newdb fork; record "$X" "$H"; HEAD_REPO=outro/r lookup "$P" develop homolog
if ! reused; then ok "PR de fork: sem reuso"; else ko "fork"; fi

newdb job-vermelho; record "$X" "$H"; printf '{"jobs":[{"name":"verify","conclusion":"failure"}]}' > "$DB/jobs/77"
lookup "$P" homolog main
if ! reused && [ ! -s "$DB/checks" ]; then ok "execução registrada com verify vermelho (re-run falhou): sem reuso"; else ko "job vermelho"; fi

newdb outro-workflow; record "$X" "$H"; sed -i 's#ci.yml#deploy.yml#' "$DB/runs/77"
lookup "$P" homolog main
if ! reused; then ok "registro aponta para execução de outro workflow: sem reuso"; else ko "outro workflow"; fi

newdb registro-forjado; record "$X" "$H"; printf '%s' "$T2" > "$DB/commits/$X"   # commit do tag não tem a árvore do ref
lookup "$P" develop homolog
if ! reused; then ok "tag do registro aponta para commit com outra árvore: sem reuso"; else ko "forjado"; fi

newdb ref-leve; record "$X" "$H"; REF_TYPE=commit lookup "$P" develop homolog || true
if ! reused; then ok "ref leve (sem tag anotado): sem reuso"; else ko "ref leve"; fi

newdb varios-checks; record "$X" "$H"
lookup "$P" develop homolog $'verify\nmobile (typecheck e testes)'
if reused && [ "$(wc -l < "$DB/checks")" = 2 ] && grep -qx "mobile (typecheck e testes)|$HP|success" "$DB/checks"; then ok "vários checks obrigatórios: publica todos"; else ko "vários checks"; fi

newdb check-ausente; record "$X" "$H"
lookup "$P" develop homolog $'verify\nfrontend boundaries'
if ! reused && [ ! -s "$DB/checks" ]; then ok "check pedido sem job verde na execução original: sem reuso"; else ko "check ausente"; fi

newdb publicacao-parcial; record "$X" "$H"
# primeira publicação passa, a segunda falha: simula com um contador
cat > "$work/bin/gh-wrap" <<'W'
#!/usr/bin/env bash
if [ "$1 $2 $3" = "api -X POST" ] && [ "$4" = repos/o/r/check-runs ] && [ -s "$DB/checks" ]; then exit 1; fi
exec "$(dirname "$0")/gh.real" "$@"
W
mv "$work/bin/gh" "$work/bin/gh.real"; mv "$work/bin/gh-wrap" "$work/bin/gh"; chmod +x "$work/bin/gh"
lookup "$P" develop homolog $'verify\nmobile (typecheck e testes)'
mv "$work/bin/gh.real" "$work/bin/gh"
if ! reused && grep -qx 'PATCH 1|cancelled' "$DB/checks"; then ok "publicação parcial: desfaz o success já publicado e roda a suíte"; else ko "parcial ($(cat "$DB/checks"))"; fi

newdb dry-run; record "$X" "$H"; DRY=true lookup "$P" develop homolog
if ! reused && [ ! -s "$DB/checks" ] && grep -q 'dry-run: reaproveitaria' "$DB/out"; then ok "dry-run: decide sem publicar"; else ko "dry-run"; fi

newdb regravar; record "$X" "$H"; first=$(cat "$DB/refs/$T"); record "$X" "$H"
if [ "$(cat "$DB/refs/$T")" != "$first" ] && grep -q 'Registro atualizado' "$DB/out"; then ok "record de árvore já registrada: atualiza o ref"; else ko "regravar"; fi

newdb checkout-divergente; mkdir -p "$work/repo"; ( cd "$work/repo"; git init -q; git -c user.email=t@t -c user.name=t commit -q --allow-empty -m x )
if ( cd "$work/repo"; export PATH="$work/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_SERVER_URL=https://github.com GITHUB_RUN_ID=77 GITHUB_RUN_ATTEMPT=1 \
      GITHUB_OUTPUT=$DB/rec-output GITHUB_STEP_SUMMARY=$DB/summary TESTED_SHA=$X HEAD_SHA=$H PR_NUMBER=5 RUN_EVENT=pull_request WORKFLOW_REF=w JOB_ID=verify
    bash "$work/record.sh" ) >"$DB/out" 2>&1; then ko "checkout divergente registrou"; elif [ ! -f "$DB/refs/$T" ]; then ok "record recusa quando o checkout não é a árvore testada"; else ko "checkout divergente"; fi
exit $fail
