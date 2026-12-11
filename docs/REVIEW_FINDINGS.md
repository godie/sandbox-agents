# Review findings — multi-agent orchestration

> **Documento histórico** (PR #2): todos los hallazgos quedaron corregidos y
> verificados. El estado de salud actual lo emite `./validate_multiagent.sh`
> (3 suites) y las auditorías de seguridad están en
> `~/security-audit-skill/sandbox-agents/run-{1,2}/REPORT.md` (la de run-2
> revalidó los 3 hallazgos del run-1 sobre el código actual: 2 fixed,
> 1 reducido y sigue vigente como `build:unpinned-remote-execution`).

Revisión del branch `tembo/audit-multiagent-integration-tests` (PR #2) contra `main`.
Cada hallazgo se verificó leyendo el código **y** ejecutándolo (worktree aislado,
`--dry-run`, `MULTIAGENT_DISPATCH` y `docker run` real).

Cada fix va en su propio commit; el orden es por severidad.

| ID | Severidad | Archivo | Hallazgo | Estado |
|----|-----------|---------|----------|--------|
| H1 | blocker | `scripts/multiagent-orchestrator.sh:317,325` | El "worktree" por paso es un `mkdir -p` plano. Con dispatch real el wrapper monta ese directorio vacío como `/workspace` y `run-task.sh` aborta con `Error: /workspace no es un repositorio git.` → `--mode=parallel` no funciona nunca fuera de dry-run. | fixed |
| H2 | blocker | `scripts/lib/handoff.sh:44,47` | `flow_id` se interpola en la ruta y en el JSON sin validar. `--flow-id='../../escaped'` escribe `flow.json`/`inbox/`/`outbox/` fuera de `HANDOFF_ROOT` (verificado: `/tmp/escaped` apareció), y un `flow_id` con `"` corrompe `state.json`. | fixed |
| H3 | blocker | `scripts/lib/handoff.sh:124` | `handoff_set_state` hace read-modify-write sobre `state.json` compartido sin lock (`handoff_lock` existe pero no lo llama nadie). 8 pasos en paralelo terminando a la vez → 6-8 actualizaciones registradas, el resto se pierde. | fixed |
| M1 | medium | `scripts/multiagent-orchestrator.sh:360` | Sólo el camino feliz escribe estado terminal. Tras un fallo el orchestrator sale 12 pero `state.json` queda `"status":"running"` para siempre. | fixed |
| M2 | medium | `scripts/lib/handoff.sh:70,99` | `handoff_send`/`handoff_emit` escriben directo al archivo final; un lector concurrente puede leer JSON truncado. | fixed |
| M3 | medium | `scripts/multiagent-orchestrator.sh:263` | El inbox es write-only en producción: el prompt del paso nunca menciona `inbox/<step>.json` y `handoff_receive` sólo lo usan los tests. El "message bus" real es la concatenación de summaries. | fixed |
| M4 | medium | `tests/integration/03:67` | El test llamado "isolated worktrees" valida directorios planos (blinda H1) y ningún test ejercita `step_dispatch_real`, por eso el suite reporta `HEALTHY` con parallel roto. | fixed |
| L1 | low | `scripts/lib/handoff.sh:17` | La librería impone `set -euo pipefail` a quien la sourcea. | fixed |
| L2 | low | `scripts/multiagent-orchestrator.sh:145,160,166,253,344` | `echo "$FLOW_JSON" \| jq` en vez de `printf '%s'`. | fixed |
| L3 | low | `scripts/multiagent-orchestrator.sh:334` | `pids+=($!)` sin comillas (SC2206). | fixed |
| L4 | low | `scripts/multiagent-orchestrator.sh:78` | `exit 64` no está en los exit codes documentados (10/11/12). | fixed |
| L6 | low | `tests/integration/01:49` | ShellCheck SC1087 (error): `$runner(...)` se lee como indexación de array; faltan llaves. Detectado al pasar el linter al cerrar los fixes. | fixed |
| L7 | low | `validate_multiagent.sh:51` | ShellCheck SC2034: `C_DIM` se asigna y nunca se usa. | fixed |
| L5 | low | `validate_multiagent.sh:193` | `printf '%-40s %b%-6s%b %ss\n'` pasa un label ya coloreado a `%b`/`%s` → columna STATUS desalineada. | fixed |

## Descartados tras verificar

| Reportado | Por qué se descarta |
|-----------|---------------------|
| `scripts/spawn-agent.sh` con `eval` de la tarea | El archivo no existe en este branch (ni en `main`). |
| `git config --global` en Dockerfile/entrypoint del branch | Esas líneas son de `main` y este branch no las toca; no forma parte del diff. |
| `validate_multiagent.sh` sin preflight de `jq` | Sí lo hace: `for tool in bash jq mktemp date` → exit 2. |

## Cómo se verificó

```bash
git worktree add --detach /tmp/tembo-wt origin/tembo/audit-multiagent-integration-tests
/tmp/tembo-wt/validate_multiagent.sh          # 3/3 suites verdes (no detecta H1..H3)
# H1: docker run -v <workdir vacío>:/workspace ... agent-task.sh
# H2: --flow-id='../../escaped' → /tmp/escaped creado
# H3: 8 pasos paralelos con MULTIAGENT_DISPATCH + barrier → claves perdidas en state.json
```
