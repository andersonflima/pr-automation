#!/usr/bin/env python3
"""Guarda dos workflows: nenhuma expressao `${{ }}` em descricao de input/secret.

O GitHub avalia expressoes dentro de `description`; no contexto de workflow_call isso invalida o arquivo inteiro
("workflow file issue") e derruba todos os repositorios que chamam. Uso: check-workflows.py arquivo.yml [...]
Sai com 1 e lista cada ocorrencia.
"""
import sys
import yaml


def walk(node, path, out):
    if isinstance(node, dict):
        for key, value in node.items():
            here = f"{path}.{key}" if path else str(key)
            if key == "description" and isinstance(value, str) and "${{" in value:
                out.append(f"{here}: expressao ${{{{ }}}} na descricao")
            walk(value, here, out)
    elif isinstance(node, list):
        for i, item in enumerate(node):
            walk(item, f"{path}[{i}]", out)


def main(files):
    bad = 0
    for name in files:
        with open(name, encoding="utf-8") as fh:
            doc = yaml.safe_load(fh)
        # YAML 1.1 le a chave `on` como True
        triggers = doc.get(True, doc.get("on", {})) if isinstance(doc, dict) else {}
        out = []
        walk(triggers, "on", out)
        for line in out:
            print(f"{name}: {line}")
            bad += 1
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
