#!/usr/bin/env bash
# scripts/lib/freebuff-apply.sh
# Post-processor for the freebuff runner.
# Parses and applies FILE, PATCH, and COMMAND blocks from LLM output.
set -euo pipefail

readonly SCRIPT_NAME="$(basename "${BASH_SOURCE[0]}")"

# ── Helpers ──────────────────────────────────────────────

error() { echo -e "❌ $1" >&2; }
warn()  { echo -e "⚠️  $1" >&2; }
ok()    { echo -e "✅ $1"; }
info()  { echo -e "📌 $1"; }

# ── Security ─────────────────────────────────────────────

WORK_DIR="/workspace"

# Returns 0 if path is safely inside /workspace
is_safe_path() {
    local target="$1"
    # Normalize: remove leading /workspace/ or / if present for relative check
    local rel="${target#/workspace/}"
    rel="${rel#/}"

    # Reject if still absolute (outside /workspace)
    if [[ "$rel" == /* ]]; then
        return 1
    fi
    # Reject path traversal (.. anywhere in the path)
    if [[ "$rel" == .. ]] || [[ "$rel" == */../* ]] || [[ "$rel" == */.. ]] || [[ "$rel" =~ (^|/)\.\.($|/) ]]; then
        return 1
    fi
    return 0
}

# Returns 0 if command only uses allowed binaries
is_safe_command() {
    local cmd="$1"
    # Reject explicitly dangerous patterns
    if [[ "$cmd" =~ rm[[:space:]]+-rf ]] || [[ "$cmd" =~ rm[[:space:]]+-r[[:space:]]+-f ]]; then
        return 1
    fi
    # Reject shell metacharacters that enable command chaining/injection
    if [[ "$cmd" =~ [\;\|\&\$\`] ]] || [[ "$cmd" =~ \$\( ]]; then
        return 1
    fi
    # Each non-empty line must start with an allowed command
    while IFS= read -r line; do
        # Skip empty lines
        [[ -z "${line// /}" ]] && continue
        if ! [[ "$line" =~ ^[[:space:]]*(git|gh|npm|pip|make|pytest|node|npx)([[:space:]]|$) ]]; then
            return 1
        fi
    done <<< "$cmd"
    return 0
}

# ── Parsing Phase ────────────────────────────────────────

INPUT_FILE="${1:-/dev/stdin}"

if [[ ! -r "$INPUT_FILE" ]]; then
    error "Cannot read input: $INPUT_FILE"
    exit 1
fi

STATE="NONE"
CURRENT_PATH=""
CURRENT_CONTENT=""

TMP_DIR="$(mktemp -d -t freebuff-apply-XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

declare -a FILES_TO_WRITE=()
declare -a PATCHES_TO_APPLY=()
declare -a COMMANDS_TO_RUN=()
FILE_IDX=0
PATCH_IDX=0
CMD_IDX=0

info "Analyzing LLM structured output..."

while IFS= read -r line || [[ -n "$line" ]]; do
    if [[ "$STATE" == "NONE" ]]; then
        if [[ "$line" =~ ^\<\<\<FILE:(.*)\>\>\>[[:space:]]*$ ]]; then
            CURRENT_PATH="${BASH_REMATCH[1]}"
            STATE="FILE"
            CURRENT_CONTENT=""
        elif [[ "$line" =~ ^\<\<\<PATCH:(.*)\>\>\>[[:space:]]*$ ]]; then
            CURRENT_PATH="${BASH_REMATCH[1]}"
            STATE="PATCH"
            CURRENT_CONTENT=""
        elif [[ "$line" =~ ^\<\<\<COMMAND\>\>\>[[:space:]]*$ ]]; then
            STATE="COMMAND"
            CURRENT_CONTENT=""
        fi
    elif [[ "$STATE" == "FILE" ]]; then
        if [[ "$line" =~ ^\<\<\<ENDFILE\>\>\>[[:space:]]*$ ]]; then
            tmpfile="$TMP_DIR/file_${FILE_IDX}"
            printf "%s" "$CURRENT_CONTENT" > "$tmpfile"
            FILES_TO_WRITE+=("$CURRENT_PATH|$tmpfile")
            ((FILE_IDX++)) || true
            STATE="NONE"
        else
            CURRENT_CONTENT+="${line}"$'\n'
        fi
    elif [[ "$STATE" == "PATCH" ]]; then
        if [[ "$line" =~ ^\<\<\<ENDPATCH\>\>\>[[:space:]]*$ ]]; then
            tmpfile="$TMP_DIR/patch_${PATCH_IDX}"
            printf "%s" "$CURRENT_CONTENT" > "$tmpfile"
            PATCHES_TO_APPLY+=("$CURRENT_PATH|$tmpfile")
            ((PATCH_IDX++)) || true
            STATE="NONE"
        else
            CURRENT_CONTENT+="${line}"$'\n'
        fi
    elif [[ "$STATE" == "COMMAND" ]]; then
        if [[ "$line" =~ ^\<\<\<ENDCOMMAND\>\>\>[[:space:]]*$ ]]; then
            tmpfile="$TMP_DIR/cmd_${CMD_IDX}"
            printf "%s" "$CURRENT_CONTENT" > "$tmpfile"
            COMMANDS_TO_RUN+=("$tmpfile")
            ((CMD_IDX++)) || true
            STATE="NONE"
        else
            CURRENT_CONTENT+="${line}"$'\n'
        fi
    fi
done < "$INPUT_FILE"

# Handle unclosed blocks
if [[ "$STATE" != "NONE" ]]; then
    warn "Unclosed <<<$STATE>>> block for path: $CURRENT_PATH — skipping"
fi

TOTAL_DETECTED=$((FILE_IDX + PATCH_IDX + CMD_IDX))
if [[ "$TOTAL_DETECTED" -eq 0 ]]; then
    warn "No parseable structured blocks (FILE/PATCH/COMMAND) detected."
    warn "The LLM response may need manual application."
    # Show the raw text so the user can review
    echo ""
    echo "━━━━━━━━━━━━━━  Raw LLM Response  ━━━━━━━━━━━━━━━━━━━━"
    cat "$INPUT_FILE"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    exit 0
fi

echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📄 Detected changes:"
for item in "${FILES_TO_WRITE[@]+"${FILES_TO_WRITE[@]}"}"; do
    path="${item%%|*}"
    echo "  - NEW/REWRITE: $path"
done
for item in "${PATCHES_TO_APPLY[@]+"${PATCHES_TO_APPLY[@]}"}"; do
    path="${item%%|*}"
    echo "  - EDIT: $path (patch)"
done
for item in "${COMMANDS_TO_RUN[@]+"${COMMANDS_TO_RUN[@]}"}"; do
    echo "  - CMD: queued command block"
done
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

# ── Application Phase ────────────────────────────────────

cd "$WORK_DIR"
echo ""
echo "🔨 Applying changes..."

# 1. Apply FILE blocks
for item in "${FILES_TO_WRITE[@]+"${FILES_TO_WRITE[@]}"}"; do
    [[ -z "$item" ]] && continue
    target_path="${item%%|*}"
    tmp_path="${item##*|}"

    if ! is_safe_path "$target_path"; then
        error "Rejected file path outside /workspace: $target_path"
        continue
    fi

    # Normalize path relative to /workspace
    target_path="${target_path#/workspace/}"
    target_path="${target_path#/}"

    mkdir -p "$(dirname "$target_path")"
    cp "$tmp_path" "$target_path"
    ok "Created: $target_path"
done

# 2. Apply PATCH blocks
for item in "${PATCHES_TO_APPLY[@]+"${PATCHES_TO_APPLY[@]}"}"; do
    [[ -z "$item" ]] && continue
    target_path="${item%%|*}"
    tmp_path="${item##*|}"

    if ! is_safe_path "$target_path"; then
        error "Rejected patch path outside /workspace: $target_path"
        continue
    fi

    target_path="${target_path#/workspace/}"
    target_path="${target_path#/}"

    if [[ ! -f "$target_path" ]]; then
        error "Cannot patch non-existent file: $target_path — skipping"
        continue
    fi

    if patch -p0 --force --no-backup-if-mismatch "$target_path" < "$tmp_path" >/dev/null 2>&1; then
        ok "Patched: $target_path"
    else
        error "Failed to apply patch to: $target_path"
        warn "Failed hunk content:"
        cat "$tmp_path" >&2
    fi
done

# 3. Execute COMMAND blocks
if [[ ${#COMMANDS_TO_RUN[@]} -gt 0 ]]; then
    echo ""
    echo "📌 Executing commands..."
    for tmp_file in "${COMMANDS_TO_RUN[@]}"; do
        [[ -z "$tmp_file" ]] && continue
        cmd="$(cat "$tmp_file")"

        if ! is_safe_command "$cmd"; then
            error "Rejected potentially dangerous command:"
            echo "  $cmd"
            continue
        fi

        info "Running: $cmd"
        # Execute each line of the command block individually for better error tracking
        while IFS= read -r cmd_line; do
            [[ -z "${cmd_line// /}" ]] && continue
            if bash -c "$cmd_line"; then
                ok "Command succeeded: $cmd_line"
            else
                err_code=$?
                error "Command failed (exit $err_code): $cmd_line"
                # If git push fails, stop — don't try PR creation
                if [[ "$cmd_line" =~ git[[:space:]]+push ]]; then
                    warn "Push failed. Aborting remaining commands."
                    break 2
                fi
                if [[ "$cmd_line" =~ gh[[:space:]]+pr[[:space:]]+create ]]; then
                    warn "PR creation failed. You can create it manually with: gh pr create"
                fi
            fi
        done <<< "$cmd"
    done
fi
