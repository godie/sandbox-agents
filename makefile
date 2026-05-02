# Raíz de este repo (funciona con: make -f /path/to/sandbox-agents/makefile desde otro directorio)
SANDBOX_ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))

# Imagen y rutas (sobrescribe: make run SSH_KEY=~/.ssh/id_rsa)
IMAGE                 ?= sandbox-agents:latest
CONTAINER_NAME        ?= sandbox-agents
SSH_KEY               ?= $(HOME)/.ssh/id_rsa
GITHUB_TOKEN_FILE     ?= $(SANDBOX_ROOT)/githubtoken
AUTH_JSON             ?= $(HOME)/.local/share/opencode/auth.json
RUNNER                ?= opencode
SANDBOX_SKIP_BRANCH   ?= 0
SANDBOX_SKIP_PR       ?= 0
SANDBOX_MODEL         ?=
export IMAGE CONTAINER_NAME SSH_KEY GITHUB_TOKEN_FILE AUTH_JSON SANDBOX_ROOT
INSTALL_DIR           ?= $(HOME)/.local/bin
BIN_NAME              ?= sandbox-agents

.PHONY: help check-docker build run shell agent-task agent-ui install uninstall validate test

.DEFAULT_GOAL := help

help:
	@echo "sandbox-agents — sandbox Docker para agentes (OpenCode / Copilot CLI)"
	@echo ""
	@echo "  make check-docker   Comprueba que Docker esté disponible"
	@echo "  make build          Construye la imagen $(IMAGE)"
	@echo "  make run / shell    Shell interactivo; scripts en /opt/sandbox/scripts"
	@echo "  make agent-ui       Menú interactivo: ejecutor, modelo, tarea, rama/PR"
	@echo "  make agent-task     Tarea en una sola invocación (RUNNER=opencode|copilot)"
	@echo "  make install        Instala el binario $(BIN_NAME) en $(INSTALL_DIR)"
	@echo "  make uninstall      Elimina $(INSTALL_DIR)/$(BIN_NAME)"
	@echo "  make validate       Ejecuta validate_multiagent.sh (suite de integración)"
	@echo "  make test           Alias de make validate"
	@echo ""
	@echo "agent-task (desde el repo a editar):"
	@echo "  make -f $(SANDBOX_ROOT)/makefile agent-task TASK='Tu tarea'"
	@echo "  RUNNER=copilot make -f ... agent-task TASK='...'"
	@echo "  SANDBOX_SKIP_BRANCH=1 SANDBOX_SKIP_PR=1 ... agent-task TASK='...'"
	@echo "  SANDBOX_MODEL='provider/model' ...   # opencode -m; copilot --model"
	@echo ""
	@echo "agent-ui con flags hacia el menú (p. ej. sin rama desde el inicio):"
	@echo "  $(SANDBOX_ROOT)/scripts/sandbox-docker.sh agent-ui --no-branch"
	@echo "  $(BIN_NAME) agent-ui --no-branch"
	@echo ""
	@echo "Variables: WORKSPACE, RUNNER, SANDBOX_SKIP_BRANCH, SANDBOX_SKIP_PR, SANDBOX_MODEL, …"
	@echo "Token gh: GITHUB_TOKEN o gh auth token o archivo githubtoken; OPENAI_API_KEY salvo RUNNER=copilot"

check-docker:
	@command -v docker >/dev/null 2>&1 || { echo "Error: Docker no está instalado o no está en PATH"; exit 1; }
	@docker info >/dev/null 2>&1 || { echo "Error: el daemon de Docker no responde (¿Docker Desktop arrancado?)"; exit 1; }

build: check-docker
	docker build -t $(IMAGE) "$(SANDBOX_ROOT)"

run: check-docker
	@WORKSPACE="$(CURDIR)" "$(SANDBOX_ROOT)/scripts/sandbox-docker.sh" run

shell: run

agent-ui: check-docker
	@WORKSPACE="$(if $(WORKSPACE),$(WORKSPACE),$(CURDIR))" OPENAI_API_KEY="$$OPENAI_API_KEY" \
		"$(SANDBOX_ROOT)/scripts/sandbox-docker.sh" agent-ui $(AGENT_UI_FLAGS)

agent-task: check-docker
	@test -n "$(TASK)" || { echo "Error: define TASK, p. ej. make agent-task TASK='Tu descripción'"; exit 1; }
	@WORKSPACE="$(if $(WORKSPACE),$(WORKSPACE),$(CURDIR))" \
		TASK="$(TASK)" CONTEXT="$(CONTEXT)" \
		RUNNER="$(RUNNER)" \
		SANDBOX_SKIP_BRANCH="$(SANDBOX_SKIP_BRANCH)" \
		SANDBOX_SKIP_PR="$(SANDBOX_SKIP_PR)" \
		SANDBOX_MODEL="$(SANDBOX_MODEL)" \
		OPENAI_API_KEY="$$OPENAI_API_KEY" \
		"$(SANDBOX_ROOT)/scripts/sandbox-docker.sh" agent-task

install:
	@mkdir -p "$(INSTALL_DIR)"
	@install -m 0755 "$(SANDBOX_ROOT)/bin/$(BIN_NAME)" "$(INSTALL_DIR)/$(BIN_NAME)"
	@echo "Instalado en $(INSTALL_DIR)/$(BIN_NAME)"
	@echo "Asegúrate de que $(INSTALL_DIR) esté en tu PATH"

uninstall:
	@rm -f "$(INSTALL_DIR)/$(BIN_NAME)"
	@echo "Eliminado $(INSTALL_DIR)/$(BIN_NAME)"

validate:
	@"$(SANDBOX_ROOT)/validate_multiagent.sh"

test: validate
