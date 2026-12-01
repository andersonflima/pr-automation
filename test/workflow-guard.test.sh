#!/usr/bin/env bash
# A guarda aceita os workflows reais e REPROVA a fixture com expressao na descricao (controle negativo).
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
python3 "$here/scripts/check-workflows.py" "$here"/.github/workflows/*.yml
echo "ok   - workflows reais sem expressao em descricao"
if python3 "$here/scripts/check-workflows.py" "$here/test/fixtures/bad-description.yml" >/dev/null; then
  echo "FAIL - a guarda deixou passar a descricao com expressao"; exit 1
fi
echo "ok   - controle negativo: descricao com expressao e reprovada"
