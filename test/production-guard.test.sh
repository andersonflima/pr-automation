#!/usr/bin/env bash
# Prova (sem rede) da decisão da guarda de produção: extrai o script do passo e o roda com um `gh` falso.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
wf="$here/../.github/workflows/production-guard.yml"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
python3 - "$wf" > "$work/step.sh" <<'PY'
import sys, yaml
doc = yaml.safe_load(open(sys.argv[1]))
steps = doc["jobs"]["rollback"]["steps"]
print(next(s["run"] for s in steps if s.get("name") == "Decidir e disparar o rollback"))
PY
mkdir "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
# Respostas por cenário em $FIX (arquivos JSON); registra cada chamada em $FIX/calls.
printf '%s\n' "$*" >> "$FIX/calls"
args=("$@"); jq_expr=""; url=""
for ((i=0;i<${#args[@]};i++)); do
  case "${args[$i]}" in --jq) jq_expr=${args[$((i+1))]} ;; repos/*) url=${args[$i]} ;; esac
done
case "${args[0]} ${args[1]:-}" in
  "workflow run") exit 0 ;;
esac
case "$url" in
  repos/o/r/actions/runs/100) f=run-failed ;;
  repos/o/r/actions/runs/100/jobs*) f=jobs-failed ;;
  repos/o/r/actions/workflows/7/runs\?branch=main\&status=success*) f=history ;;
  repos/o/r/actions/runs/*/jobs*) id=${url#repos/o/r/actions/runs/}; f=jobs-${id%%/*} ;;
  repos/o/r/actions/workflows/7/runs\?event=workflow_dispatch*) f=dispatched ;;
  repos/o/r/actions/runs/900) f=rollback-run ;;
  *) echo "gh falso: URL inesperada $url" >&2; exit 1 ;;
esac
[ -f "$FIX/$f" ] || f=jobs-none
if [ -n "$jq_expr" ]; then jq -r "$jq_expr" "$FIX/$f"; else cat "$FIX/$f"; fi
GH
chmod +x "$work/bin/gh"
sleep() { :; }; export -f sleep
fail=0
scenario() { # nome, esperado (rollback:<sha>|none), código esperado
  local name=$1 want=$2 code_want=$3 code got
  FIX=$work/$name; export FIX
  : > "$FIX/calls"
  set +e
  ( export PATH="$work/bin:$PATH" GITHUB_REPOSITORY=o/r GITHUB_SERVER_URL=https://github.com GITHUB_STEP_SUMMARY=$FIX/summary \
      RUN_ID=100 BRANCH=main PUBLISH_STEP='Ship and publish' NOTIFY_URL='' NOTIFY_TOKEN='' WAIT_MINUTES=1
    bash -c "sleep(){ :; }; $(cat "$work/step.sh")" ) >"$FIX/out" 2>&1
  code=$?; set -e
  got=none
  if grep -q '^workflow run' "$FIX/calls"; then got="rollback:$(sed -nE 's/^workflow run .* rollback_sha=([0-9a-f]+).*/\1/p' "$FIX/calls")"; fi
  if [ "$got" = "$want" ] && [ "$code" = "$code_want" ]; then echo "ok   - $name"; else echo "FAIL - $name: esperado $want/$code_want, obtido $got/$code"; sed 's/^/       /' "$FIX/out"; fail=1; fi
}
A=$(printf 'a%.0s' {1..40}); B=$(printf 'b%.0s' {1..40}); C=$(printf 'c%.0s' {1..40}); M=$(printf 'f%.0s' {1..40})
pub_ok='{"jobs":[{"steps":[{"name":"Ship and publish","conclusion":"success"}]}]}'
pub_fail='{"jobs":[{"steps":[{"name":"Ship and publish","conclusion":"failure"}]}]}'
pub_skip='{"jobs":[{"steps":[{"name":"Ship and publish","conclusion":"skipped"}]}]}'
mk() { # dir run-failed jobs-failed history [extra name=json...]
  local d=$work/$1; mkdir -p "$d"; printf '%s' "$2" > "$d/run-failed"; printf '%s' "$3" > "$d/jobs-failed"; printf '%s' "$4" > "$d/history"
  printf '%s' '{"jobs":[]}' > "$d/jobs-none"
  printf '%s' '{"workflow_runs":[{"id":900}]}' > "$d/dispatched"
  printf '%s' '{"status":"completed","conclusion":"success"}' > "$d/rollback-run"
  shift 4; for kv in "$@"; do printf '%s' "${kv#*=}" > "$d/${kv%%=*}"; done
}
failed_run="{\"event\":\"push\",\"head_branch\":\"main\",\"head_sha\":\"$A\",\"workflow_id\":7,\"path\":\".github/workflows/deploy.yml\",\"conclusion\":\"failure\"}"

mk antes-de-publicar "$failed_run" "$pub_skip" '{"workflow_runs":[]}'
scenario antes-de-publicar none 0

mk volta-ao-push-anterior "$failed_run" "$pub_fail" \
  "{\"workflow_runs\":[{\"id\":11,\"head_sha\":\"$B\",\"event\":\"push\",\"display_title\":\"Merge pull request #9\"}]}" "jobs-11=$pub_ok"
scenario volta-ao-push-anterior "rollback:$B" 0

mk pula-run-que-nao-publicou "$failed_run" "$pub_ok" \
  "{\"workflow_runs\":[{\"id\":11,\"head_sha\":\"$B\",\"event\":\"push\",\"display_title\":\"x\"},{\"id\":12,\"head_sha\":\"$C\",\"event\":\"push\",\"display_title\":\"y\"}]}" \
  "jobs-11=$pub_skip" "jobs-12=$pub_ok"
scenario pula-run-que-nao-publicou "rollback:$C" 0

mk rollback-anterior-pelo-titulo "$failed_run" "$pub_fail" \
  "{\"workflow_runs\":[{\"id\":11,\"head_sha\":\"$M\",\"event\":\"workflow_dispatch\",\"display_title\":\"Deploy\"},{\"id\":12,\"head_sha\":\"$M\",\"event\":\"workflow_dispatch\",\"display_title\":\"rollback $C\"}]}" \
  "jobs-11=$pub_ok" "jobs-12=$pub_ok"
scenario rollback-anterior-pelo-titulo "rollback:$C" 0

mk sem-anterior "$failed_run" "$pub_fail" '{"workflow_runs":[]}'
scenario sem-anterior none 1

mk nao-e-push "{\"event\":\"workflow_dispatch\",\"head_branch\":\"main\",\"head_sha\":\"$A\",\"workflow_id\":7,\"path\":\"x/deploy.yml\",\"conclusion\":\"failure\"}" "$pub_fail" '{"workflow_runs":[]}'
scenario nao-e-push none 0

mk rollback-falhou "$failed_run" "$pub_fail" \
  "{\"workflow_runs\":[{\"id\":11,\"head_sha\":\"$B\",\"event\":\"push\",\"display_title\":\"x\"}]}" "jobs-11=$pub_ok" \
  'rollback-run={"status":"completed","conclusion":"failure"}'
scenario rollback-falhou "rollback:$B" 1
exit $fail
