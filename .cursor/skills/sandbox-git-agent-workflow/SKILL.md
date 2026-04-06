---
name: sandbox-git-agent-workflow
description: >-
  Flujo estándar para agentes en el sandbox Docker (git fetch, rama opcional,
  commit, push, PR opcional con gh). Usar cuando se ejecuten tareas de código
  aisladas con OpenCode o GitHub Copilot CLI sobre /workspace.
---

# Sandbox: flujo git y pull request

## Cuándo aplicarlo

Al trabajar en **sandbox-agents** (contenedor) con el repo montado en **`/workspace`**, sigue este flujo salvo que el usuario o las variables **`SANDBOX_SKIP_BRANCH`** / **`SANDBOX_SKIP_PR`** indiquen lo contrario.

## Pasos

1. **`git fetch origin`** y detectar la rama por defecto (`main`, `master` u otra convención del repo).
2. **Rama nueva** (si no está desactivado): crear desde la rama por defecto un nombre corto y descriptivo (p. ej. `agent/resumen-tarea`).
3. Implementar la tarea con cambios **mínimos** y revisables.
4. **`git add`** y **`git commit`** con mensaje claro.
5. **`git push -u origin <rama>`** cuando corresponda (SSH/HTTPS según `origin`).
6. **Pull request** (si no está desactivado): `gh pr create --base <default> --head <rama> --title "..." --body "..."` de forma no interactiva si es posible.

## Flags del sandbox

| Variable / flag        | Efecto                                      |
| ---------------------- | ------------------------------------------- |
| `SANDBOX_SKIP_BRANCH=1` | No crear rama nueva; trabajar en la actual |
| `SANDBOX_SKIP_PR=1`     | No abrir PR                                 |
| `agent-interactive.sh --no-branch` | Mismo efecto que skip branch antes del menú |
| `agent-interactive.sh --no-pr`     | Mismo efecto que skip PR antes del menú     |

## Notas

- Si algo es ambiguo, documenta suposiciones en el cuerpo del PR o en el mensaje de commit.
- **`gh`** y **`git`** deben respetar la configuración global del contenedor (usuario, SSH, `GH_TOKEN`).

## Implementación en el repo

El texto operativo que recibe el modelo se genera en:

- `scripts/lib/workflow-instructions.sh` (fragmento incluido en el prompt)
- `scripts/run-task.sh` (ensambla tarea + contexto + workflow)

Al añadir ejecutores nuevos (además de **opencode** y **copilot**), extiende el `case` en `run-task.sh` y la lista en `agent-interactive.sh`.
