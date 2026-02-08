#!/usr/bin/env bash
# =============================================================================
# lib/common.sh — Shared helpers for configure.sh and projects.sh
# =============================================================================
# Colors, formatting, prompts, and validation functions.
# Source this file: source "$(dirname "${BASH_SOURCE[0]}")/../lib/common.sh"
# =============================================================================

# Guard against double-sourcing
[[ -n "${_LIB_COMMON_LOADED:-}" ]] && return 0
_LIB_COMMON_LOADED=1

# --- Colors & Formatting ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m' # No Color

# --- Output Helpers ---

header() {
    echo ""
    echo -e "${BOLD}${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BOLD}${BLUE}  $1${NC}"
    echo -e "${BOLD}${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
}

info() {
    echo -e "${DIM}  $1${NC}"
}

success() {
    echo -e "  ${GREEN}✓${NC} $1"
}

warn() {
    echo -e "  ${YELLOW}!${NC} $1"
}

error() {
    echo -e "  ${RED}✗${NC} $1"
}

prompt() {
    echo -en "${YELLOW}  → ${NC}$1: "
}

prompt_secret() {
    echo -en "${YELLOW}  → ${NC}$1: "
    read -rs REPLY
    echo ""
}

confirm() {
    echo -en "${YELLOW}  → ${NC}$1 ${DIM}[j/n]${NC}: "
    local answer
    read -r answer
    [[ "${answer}" =~ ^[jJyY]$ ]]
}

# --- Validation ---

validate_username() {
    [[ "$1" =~ ^[a-z][a-z0-9_-]{0,31}$ ]]
}

validate_email() {
    [[ "$1" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]
}

validate_project_name() {
    [[ "$1" =~ ^[a-z][a-z0-9-]*$ ]]
}

validate_ip() {
    local ip="$1"
    local IFS='.'
    local -a octets
    read -ra octets <<< "$ip"
    [[ ${#octets[@]} -eq 4 ]] || return 1
    for octet in "${octets[@]}"; do
        [[ "$octet" =~ ^[0-9]+$ ]] || return 1
        (( octet >= 0 && octet <= 255 )) || return 1
    done
    return 0
}
