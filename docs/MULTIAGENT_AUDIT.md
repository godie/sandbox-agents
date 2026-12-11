# Auditoría de Orquestación Multi-Agente — `sandbox-agents`

> **Alcance**: revisión del estado del repositorio al momento del audit
> (pre-PR #2), cuellos de botella detectados en la comunicación entre agentes
> y recomendaciones de refactorización antes de adoptar flujos multi-agente.
>
> **Estado actual (post PR #2, #5 y #7)**: las recomendaciones de este
> documento están implementadas — existe `scripts/multiagent-orchestrator.sh`
> con el bus de handoff (`.handoff/<flow-id>/{inbox,outbox,log}` y
> `state.json`), los runners se ejecutan via `step_dispatch_real`, el roster
> es de **12 ejecutores** y la suite `./validate_multiagent.sh` (3 suites,
> 29 casos) cubre el flujo. Las auditorías de seguridad viven en
> `~/security-audit-skill/sandbox-agents/run-{1,2}/REPORT.md`.

## 1. Estado actual

`sandbox-agents` ofrece **doce ejecutores** (opencode, copilot, claude,
qwen, codex, vibe, devin, openhands, agy, hermes y ollama en modo tarea;
freebuff y freepi como TUIs interactivas). Cada uno se invoca de forma aislada a
través de:

- `bin/sandbox-<runner>` — wrapper que crea un contenedor único
  (`sandbox-<runner>-$(date +%s)`).
- `scripts/sandbox-docker.sh` — lanza Docker con límites (`--memory=4g`,
  `--cpus=2`, `--cap-drop=ALL`, `--pids-limit=512`).
- `scripts/run-task.sh` — ensambla el prompt y delega en `run_<runner>`.

Cada ejecución es **single-shot**: un único agente recibe `TASK` y opera
sobre `/workspace`. La "comunicación" implícita entre agentes es el repo
git compartido (commits, archivos staged) cuando el operador encadena
manualmente varias invocaciones.

## 2. Cuellos de botella detectados

| # | Problema | Evidencia | Impacto |
|---|----------|-----------|---------|
| 1 | **No existe orquestador**: cada agente vive en su propio contenedor sin un canal estructurado para entregar el trabajo (`handoff`) al siguiente. | `bin/sandbox-*` solo hacen `make agent-task RUNNER=...`. | Acoplamiento manual; no hay forma reproducible de encadenar agentes. |
| 2 | **El prompt del agente sucesor no recibe el output del anterior** — solo ve el estado del repo. | `scripts/run-task.sh:45-53` solo inyecta `TASK`/`CONTEXT`/`workflow_instructions`. | Pérdida de contexto entre agentes, repetición de trabajo, decisiones inconsistentes. |
| 3 | **Acoplamiento al filesystem**: la única persistencia entre agentes es `/workspace` y commits. No hay buzón ni "blackboard" formal. | No hay directorio `.handoff/`, `messages/`, ni `state/`. | Agentes paralelos pisotean cambios; no hay forma de leer instrucciones de otro agente sin ambigüedad. |
| 4 | **`exec` directo en `run_*` impide post-procesado**. Por ejemplo `run_opencode` finaliza el shell cuando termina el agente. | `scripts/run-task.sh:73,90,223,257,278`. | Imposible inyectar lógica post-ejecución (registrar handoff, validar, hacer fan-in). |
| 5 | **Errores silenciosos en runners HTTP** (Hermes/Ollama). Si la API responde HTML o `null`, `jq` devuelve `"null"` y se propaga como respuesta válida. | `scripts/run-task.sh:148,202` (`// "Error: no se pudo extraer la respuesta"`). | Un fallo de red parece éxito, contaminando un flujo multi-agente posterior. |
| 6 | **Sin verificación de prerrequisitos antes de lanzar el contenedor**. Variables como `ANTHROPIC_API_KEY` o `OPENROUTER_API_KEY` solo se validan dentro del contenedor. | `scripts/sandbox-docker.sh:117-163`. | Un fallo trivial de credenciales gasta tiempo de arranque del contenedor. |
| 7 | **Nombres de contenedor con timestamp de segundos** colisionan en flujos paralelos rápidos. | `bin/sandbox-claude:12` (`TIMESTAMP=$(date +%s)`). | En paralelo: `Conflict. The container name is already in use.` |
| 8 | **No hay tests automatizados**. Toda la verificación es manual ("revisar logs"). | Repo sin `tests/`, sin CI. | Regresiones invisibles al añadir agentes. |
| 9 | **Mezcla idiomática inconsistente** (mensajes en español + emojis ANSI dentro de stdout que luego es parseado). | `scripts/run-task.sh:125,182`. | Si otro agente consume ese stdout, los emojis y prefijos rompen parsers JSON. |
| 10 | **El workflow git asume push/PR** y deja al agente decidir cuándo ejecutar `gh pr create`. En multi-agente, sólo el último debería abrir el PR. | `scripts/lib/workflow-instructions.sh:36-48`. | Múltiples PRs duplicados, ramas sucias, race conditions con `git push`. |

## 3. Recomendaciones arquitectónicas

### 3.1 Introducir un **bus de handoff** sobre el filesystem

Crear `.sandbox/handoff/<flow-id>/` con un esquema explícito:

```
.sandbox/handoff/<flow-id>/
├── flow.json          # definición del flow (agentes, orden, modo)
├── inbox/
│   └── <step-id>.json # mensaje pendiente para el agente <step-id>
├── outbox/
│   └── <step-id>.json # output del agente <step-id> (firma, status, summary)
└── log/
    └── <step-id>.log
```

El orquestador escribe `inbox/<step>.json` con lo que entrega al paso, y
después registra `outbox/<step>.json` con el resultado (status, summary, exit
code). El orquestador transforma el outbox del paso *N* en el contexto del paso
*N+1*.

**El canal real entre agentes es el prompt, no el inbox.** El contenedor sólo
monta el workdir del paso como `/workspace`; `.sandbox/handoff/` queda fuera, así
que ningún agente puede leer `inbox/`. `inbox/` y `outbox/` son la traza
auditable del intercambio; lo que el paso *N+1* necesita saber tiene que ir
dentro del prompt que construye `build_step_prompt`.

**Ventajas**: trazabilidad, idempotencia (`if [[ -f outbox/$step.json ]]
skip`), y desacopla del runner concreto.

### 3.2 Reemplazar `exec` por `run_then_record`

Wrappear cada `run_*` en `run_task.sh` para que: (a) capture salida con
`tee` y (b) escriba un manifiesto en `outbox/`. Esto destraba el patrón
"un agente prepara contexto que el siguiente consume".

### 3.3 Orquestador (`scripts/multiagent-orchestrator.sh`)

Soportar dos modos:

- **Sequential (`--mode=sequential`)**: agente *N+1* recibe el output del
  agente *N* como `CONTEXT` extra (rama compartida, commits intermedios
  opcionales).
- **Parallel (`--mode=parallel`)**: cada agente trabaja en su propio
  worktree (`git worktree add .sandbox/work/<step>`) y un paso final hace
  *fan-in* — merge selectivo o resumen.

Worktrees evitan el problema #3 (escrituras concurrentes). Si el
hosting del agente no soporta worktrees, caer a `git clone --shared`.

### 3.4 Validación temprana de prerrequisitos

Función `preflight_runner <runner>` invocada **antes** de `docker run`,
verificando: token, modelo, conectividad (`gh auth status`, `curl
$OLLAMA_HOST/api/tags`).

### 3.5 Nombres de contenedor únicos

Usar `date +%s%N` o `uuidgen` (ambos disponibles en `coreutils`/`util-linux`).

### 3.6 Testing

Introducir suite `bash` ligera (sin dependencias) en `tests/` que valide
inicialización, handoff, y persistencia. Ver `tests/integration/` y
`validate_multiagent.sh`.

### 3.7 Internacionalizar mensajes

Mover los mensajes operacionales a stderr (`>&2`) para que stdout quede
limpio y parseable por agentes downstream. Reservar emojis a `--verbose`.

### 3.8 Coordinación de PR

El orquestador (no los agentes individuales) debe ser quien abra el PR.
Los agentes corren con `SANDBOX_SKIP_PR=1` salvo el último paso.

## 4. Cambios entregados en este PR

Este PR implementa, sin romper compatibilidad, las recomendaciones
prioritarias:

1. `scripts/multiagent-orchestrator.sh` — orquestador sequential/parallel.
2. `scripts/lib/handoff.sh` — biblioteca compartida para el bus de
   handoff sobre filesystem.
3. `bin/sandbox-multiagent` — wrapper estilo `sandbox-*`.
4. `tests/integration/*.sh` — suite de pruebas de integración.
5. `validate_multiagent.sh` — script raíz de verificación / health check.
6. Documentación en este archivo.

Lo que **no** se cambió (intencional, fuera de alcance): el flujo
`single-agent` existente, los wrappers `bin/sandbox-<runner>`, ni el
`Dockerfile`. Toda la nueva orquestación es aditiva.
