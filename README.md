# pr-automation

Workflows reutilizáveis de GitHub Actions para uma esteira de PR com merge automático:

1. Um PR de branch de trabalho (`feature/*`, `feat/*`, `fix/*`, `hotfix/*`, `chore/*`, `ci/*`, `docs/*`, `refactor/*`, `release/*` e afins) para a branch de integração (ex. `develop`) recebe merge automático por merge commit (padrão; configurável com `merge_method`) assim que os checks obrigatórios passam. Branches de sincronização (`chore/sync-*`, `sync/*`, `backmerge/*`) entram com merge commit, para manter a ancestralidade.
2. Cada push na branch de integração abre, ou reaproveita, o PR integração → promoção (ex. `develop` → `homolog`) e liga o merge automático com merge commit quando os checks dele passam.

Os merges usam o token de um GitHub App (`actions/create-github-app-token`), não o `GITHUB_TOKEN`. Um merge feito com o `GITHUB_TOKEN` não dispara outros workflows, e a cadeia merge → PR de promoção → checks → merge → deploy pararia no primeiro passo.

## Como usar

1. Instale o GitHub App na conta ou organização. Ele precisa de leitura e escrita em contents, pull requests, actions e workflows, e de leitura em checks, statuses e metadata.
2. Disponibilize a variável `AUTOMATION_APP_ID` e o segredo `AUTOMATION_APP_PRIVATE_KEY`, de organização ou de repositório.
3. Ligue "Allow auto-merge" no repositório e proteja as branches de integração e de promoção com os checks de CI obrigatórios. Sem checks obrigatórios, o GitHub recusa o merge automático.
4. Copie [`examples/caller-develop-homolog.yml`](examples/caller-develop-homolog.yml) para `.github/workflows/pr-flow.yml` e ajuste as entradas.

### Entradas

| Entrada | Padrão | Descrição |
| --- | --- | --- |
| `app_id` | — | ID do GitHub App |
| `integration_branch` | — | Branch que recebe as branches de trabalho |
| `promotion_branch` | vazio | Branch que recebe a integração; vazio desliga a promoção |
| `work_branch_pattern` | `^(feature\|feat\|fix\|bugfix\|hotfix\|chore\|ci\|docs\|refactor\|perf\|test\|build\|style\|revert\|deps\|release)/` | Regex das branches com merge automático |
| `merge_method` | `merge` | Método do merge das branches de trabalho |
| `merge_commit_pattern` | `^(chore/sync-\|sync/\|back-?merge/)` | Regex das branches que entram com merge commit |

Para repositórios só com `main`, use `integration_branch: main` e deixe `promotion_branch` vazio.

Para fixar versões, use a tag `v1` (`@v1`).

### PR que já nasce com os checks verdes

Todo PR de promoção ou de release aponta para um SHA que já passou pelo CI do push na branch de origem. Nesse caso o GitHub recusa ligar o merge automático (`Pull request is in clean status`) ou tenta o merge na hora e o desliga em seguida (`Repository rule violations found`), quando o CI do `pull_request` entra pendente. Os workflows conferem o estado depois de ligar: se o PR está `CLEAN`, fazem o merge direto; se está `BLOCKED`, ligam de novo, até o merge automático ficar ligado e estável ou o PR ser mergeado. O App não é ator de bypass, então o merge direto também exige os checks obrigatórios.

## Release para produção

`.github/workflows/release.yml` sobe a branch validada (padrão `homolog`) para a de produção (padrão `main`) sob demanda: copie `examples/caller-release.yml` para o repositório e rode **Actions → release → Run workflow**. O workflow abre (ou reaproveita) o PR `homolog → main` e liga o merge automático com merge commit. O merge espera os checks obrigatórios de `main`, e o deploy de produção segue do push em `main`.

- Recusa quando `main` não exige checks, para nunca ir a produção sem CI.
- Avisa quando `main` tem commits fora de `homolog`: eles entram no merge, mas devem voltar para `homolog`.


## Congelamento (janela de produção)

O `pr-flow` respeita um congelamento da promoção (integração → promoção):

- `freeze_variable: ${{ vars.HOMOLOG_FREEZE }}` — com `true`, o PR de promoção é aberto/reaproveitado **sem** merge automático, o que já estiver armado é desarmado e o PR recebe o rótulo `freeze`.
- `hold_labels` (padrão `freeze,hold`) — PR com um desses rótulos nunca é armado nem rearmado (vale também para os PRs de branches de trabalho) e, se já estiver armado, é **desarmado**. É o jeito de segurar um PR à mão: ponha o rótulo `hold`/`freeze` e o pr-flow desliga o merge automático e não o religa em pushes seguintes. Para o desarme valer na hora (sem esperar um push), o repositório que chama precisa incluir `labeled` e `unlabeled` nos `types` do `pull_request`; tirar o rótulo re-arma sozinho.
- `dry_run: true` — só relata a decisão, sem abrir PR, armar, desarmar nem mergear.

Exemplo no repositório que chama:

```yaml
jobs:
  flow:
    uses: andersonflima/pr-automation/.github/workflows/pr-flow.yml@v1
    with:
      app_id: ${{ vars.AUTOMATION_APP_ID }}
      integration_branch: develop
      promotion_branch: homolog
      freeze_variable: ${{ vars.HOMOLOG_FREEZE }}
```

Descongelar: apague o rótulo `freeze`/`hold` (ou ponha `HOMOLOG_FREEZE=false`) e arme à mão (`gh pr merge N --auto --merge`) ou espere o próximo push na integração. A regra está provada por `test/hold-reason.test.sh` (workflow `test`).


## Validação e tag `v1`

Os repositórios que chamam usam `@v1`; um workflow inválido na tag derruba todos. Por isso:

- o workflow `test` valida tudo antes do merge: `actionlint` nos workflows e nos exemplos, e `scripts/check-workflows.py` (nenhuma expressão `${{ }}` em `description` de input/secret, que o GitHub avalia e rejeita), cada um com controle negativo (`test/fixtures/bad-description.yml` precisa falhar);
- a tag `v1` **só anda** pelo workflow `tag-v1`, que roda a mesma validação na `main` e só então move a tag. Não mova `v1` à mão.

## Entrega contínua (desde 2026-12-08)

Cada trabalho concluído vai para produção em sequência, sem acumular, e sem pular checks:

```
PR feature/* → develop   (pr-flow: auto-merge com checks verdes; rascunho nunca)
push develop → PR develop → homolog   (pr-flow promote; skip_same_tree: true)
push homolog → Deploy homolog (deploy + health)
Deploy homolog verde → PR homolog → main só daquele SHA   (release.yml com validated_sha; examples/caller-promote-production.yml)
push main → Deploy produção (deploy + health)
Deploy produção falhou depois de publicar → redeploy do último SHA verde + aviso   (production-guard.yml)
push main com conteúdo fora de homolog/develop → PR de back-merge   (back-merge.yml)
```

- **`release.yml`** ganhou `validated_sha` (só promove se a validada ainda está nesse SHA; merge com `--match-head-commit`; se o head do PR mudar na espera, para sem erro), `skip_same_tree`, `freeze_variable` e `hold_labels`. Sem essas entradas, o comportamento manual é o de antes.
- **`pr-flow.yml`** ganhou `skip_same_tree` na promoção.
- **`back-merge.yml`** abre `back-merge/<produção>-into-<alvo>` (fast-forward, nunca força) e arma com merge commit. Só age quando o diff da merge-base até a produção não é vazio: o merge commit de cada promoção não muda a árvore e não gera back-merge (sem ciclo).
- **`production-guard.yml`** só reage a Deploy de produção disparado por push que falhou com o passo de publicação executado. Escolhe o último Deploy verde que publicou de verdade (push, ou rollback anterior identificado por `run-name: rollback <sha40>`), dispara `workflow_dispatch` com `rollback_sha`, espera e avisa o resultado. O rollback não dispara outro rollback.
- Congelar produção sem voltar à janela: `PRODUCTION_FREEZE=true` (variável) ou rótulo `hold` no PR de release.
- Avisos: `CD_NOTIFY_URL` (variável, URL ntfy) e `CD_NOTIFY_TOKEN` (segredo); sem eles, o aviso fica no resumo do job.

Testes sem rede: `test/release-validated-sha.test.sh` , `test/production-guard.test.sh` e `test/reuse-verified-tree.test.sh`.

### Verify por árvore já verificada (promoções sem fila)

Um PR de promoção (`develop → homolog`, `homolog → main`) testa o merge commit do `pull_request`. Quando a árvore desse merge (tree SHA) é **idêntica** a uma árvore que já passou na suíte completa, rodar tudo de novo só ocupa a fila dos runners. Duas peças resolvem:

- **`.github/actions/record-verified-tree`** (último passo do job de verificação, só quando a suíte completa passou): grava `refs/verified-trees/<tree>` → tag anotado apontando para o commit testado, com `run_id`, `run_url`, `head_sha` e `tested_sha` na mensagem. Usa o token do App (contents write). O ref não é branch nem tag: não dispara workflow.
- **`.github/workflows/reuse-verified-tree.yml`** (job `reuse` em runner hospedado, sem checkout): lê o registro da árvore do merge atual e confere pela API que o tag aponta para um commit com essa árvore, que a execução existe, é deste repositório e do `ci.yml`, tem o mesmo head e que cada check pedido (`check_names`) teve job `success` nela. Só então publica cada check como `success` no head do PR (check-run do GitHub Actions, `details_url` e resumo com o link do run original) e devolve `reused=true`. O job de verificação do chamador usa `needs: reuse` e `if: ${{ !cancelled() && needs.reuse.outputs.reused != 'true' }}`: é pulado sem entrar na fila.

Garantias: qualquer arquivo diferente muda o tree SHA (sem registro → suíte normal); erro de API, registro inconsistente, job original vermelho, PR de fork ou par fora de `promotions` → suíte normal; publicação parcial desfaz os `success` já publicados (`cancelled`). Exemplo: [`examples/caller-ci-reuse-verified-tree.yml`](examples/caller-ci-reuse-verified-tree.yml). Limite de confiança: quem tem escrita no repositório pode gravar o ref, mas a conferência exige uma execução real verde do `ci.yml` com a mesma árvore no commit registrado.
