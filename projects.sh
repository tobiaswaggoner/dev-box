#!/usr/bin/env bash
# =============================================================================
# projects.sh — Projekte verwalten (hinzufuegen/entfernen)
# =============================================================================
# Bearbeitet die Projektliste in group_vars/all.yml ohne die
# Vault-verschluesselten Secrets zu beruehren.
#
# Voraussetzung: configure.sh muss vorher gelaufen sein.
# =============================================================================

set -euo pipefail

# --- Shared Helpers ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/common.sh"

# --- Paths ---
ALL_YML="${SCRIPT_DIR}/group_vars/all.yml"
INVENTORY_INI="${SCRIPT_DIR}/inventory.ini"

# --- State ---
# Each entry: "name|stack|description"
projects=()
has_changes=false

# --- Trap ---
trap 'echo ""; echo -e "${RED}Abgebrochen.${NC}"; exit 1' INT

# =============================================================================
# YAML Parsing — Read projects from all.yml
# =============================================================================

parse_projects() {
    projects=()

    if [[ ! -f "${ALL_YML}" ]]; then
        error "group_vars/all.yml nicht gefunden!"
        info "Fuehre zuerst ./configure.sh aus."
        exit 1
    fi

    local in_projects=false
    local current_name="" current_stack="" current_desc=""

    while IFS= read -r line; do
        # Detect start of projects section
        if [[ "${line}" =~ ^projects: ]]; then
            in_projects=true
            continue
        fi

        # Detect end of projects section (next top-level key or section comment)
        if ${in_projects}; then
            if [[ "${line}" =~ ^[a-z_] ]] || [[ "${line}" =~ ^"# ===" ]]; then
                # Flush last project
                if [[ -n "${current_name}" ]]; then
                    projects+=("${current_name}|${current_stack}|${current_desc}")
                fi
                in_projects=false
                break
            fi

            # Parse project fields
            if [[ "${line}" =~ ^[[:space:]]*-[[:space:]]*name:[[:space:]]*(.+) ]]; then
                # Flush previous project if any
                if [[ -n "${current_name}" ]]; then
                    projects+=("${current_name}|${current_stack}|${current_desc}")
                fi
                current_name="${BASH_REMATCH[1]}"
                current_name="${current_name%\"}" ; current_name="${current_name#\"}"
                current_stack="standard"
                current_desc=""
            elif [[ "${line}" =~ ^[[:space:]]*stack:[[:space:]]*(.+) ]]; then
                current_stack="${BASH_REMATCH[1]}"
                current_stack="${current_stack%\"}" ; current_stack="${current_stack#\"}"
            elif [[ "${line}" =~ ^[[:space:]]*description:[[:space:]]*(.+) ]]; then
                current_desc="${BASH_REMATCH[1]}"
                current_desc="${current_desc%\"}" ; current_desc="${current_desc#\"}"
            fi
        fi
    done < "${ALL_YML}"

    # Handle case where projects section is at end of file
    if ${in_projects} && [[ -n "${current_name}" ]]; then
        projects+=("${current_name}|${current_stack}|${current_desc}")
    fi
}

# =============================================================================
# YAML Writing — Surgical edit of projects section only
# =============================================================================

write_projects() {
    local prefix="" suffix="" projects_yaml=""
    local state="prefix"

    # Split the file into prefix (before projects:), and suffix (after projects section)
    while IFS= read -r line; do
        case "${state}" in
            prefix)
                if [[ "${line}" =~ ^projects: ]]; then
                    state="projects"
                else
                    prefix+="${line}"$'\n'
                fi
                ;;
            projects)
                # End of projects section: next section comment or top-level key
                if [[ "${line}" =~ ^"# ===" ]] || [[ "${line}" =~ ^[a-z_] ]]; then
                    suffix+="${line}"$'\n'
                    state="suffix"
                fi
                # Skip all lines in projects section (we regenerate it)
                ;;
            suffix)
                suffix+="${line}"$'\n'
                ;;
        esac
    done < "${ALL_YML}"

    # Build new projects YAML block
    projects_yaml="projects:"$'\n'
    for p in "${projects[@]}"; do
        local name stack desc
        IFS='|' read -r name stack desc <<< "$p"
        projects_yaml+="  - name: ${name}"$'\n'
        projects_yaml+="    stack: ${stack}"$'\n'
        if [[ -n "${desc}" ]]; then
            projects_yaml+="    description: \"${desc}\""$'\n'
        fi
        projects_yaml+=$'\n'
    done

    # Write: prefix + projects block + suffix
    printf '%s' "${prefix}${projects_yaml}${suffix}" > "${ALL_YML}"
}

# =============================================================================
# TUI — Menu
# =============================================================================

show_menu() {
    clear
    echo ""
    echo -e "${BOLD}${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BOLD}${BLUE}  Dev-Box Projekte${NC}"
    echo -e "${BOLD}${BLUE}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo ""

    if [[ ${#projects[@]} -eq 0 ]]; then
        echo -e "  ${DIM}(keine Projekte)${NC}"
    else
        local i=1
        for p in "${projects[@]}"; do
            local name stack desc
            IFS='|' read -r name stack desc <<< "$p"
            local line="  ${BOLD}${i}.${NC} ${BOLD}${name}${NC}  ${DIM}(${stack})${NC}"
            if [[ -n "${desc}" ]]; then
                line+="  ${DIM}— ${desc}${NC}"
            fi
            echo -e "${line}"
            ((i++))
        done
    fi

    echo ""
    echo -e "  ${DIM}─────────────────────────────────────────${NC}"
    echo -e "  ${BOLD}[a]${NC} Projekt hinzufuegen"
    echo -e "  ${BOLD}[d]${NC} Projekt entfernen"
    if ${has_changes}; then
        echo -e "  ${BOLD}[s]${NC} ${GREEN}Aenderungen auf Server anwenden${NC} ${DIM}(ansible --tags projects)${NC}"
    fi
    echo -e "  ${BOLD}[q]${NC} Beenden"
    echo ""
}

# =============================================================================
# TUI — Add Project
# =============================================================================

add_project() {
    echo ""
    header "Projekt hinzufuegen"
    echo ""

    # Project name
    local project_name=""
    while true; do
        prompt "Projektname (z.B. my-webapp)"
        read -r project_name
        if [[ -z "${project_name}" ]]; then
            error "Projektname darf nicht leer sein"
        elif ! validate_project_name "${project_name}"; then
            error "Nur Kleinbuchstaben, Ziffern und Bindestriche (muss mit Buchstabe beginnen)"
        else
            # Check for duplicate
            local duplicate=false
            for p in "${projects[@]}"; do
                local existing_name
                IFS='|' read -r existing_name _ _ <<< "$p"
                if [[ "${existing_name}" == "${project_name}" ]]; then
                    duplicate=true
                    break
                fi
            done
            if ${duplicate}; then
                error "Projekt '${project_name}' existiert bereits"
            else
                break
            fi
        fi
    done

    # Stack
    echo ""
    info "Verfuegbare Stacks:"
    info "  ${BOLD}standard${NC}${DIM}  — Node.js + bun + Python + uv"
    info "  ${BOLD}dotnet${NC}${DIM}    — standard + .NET SDK"
    echo ""

    local project_stack=""
    while true; do
        prompt "Stack — [1] standard  [2] dotnet"
        read -r stack_choice
        case "${stack_choice}" in
            1|standard|"")
                project_stack="standard"
                break
                ;;
            2|dotnet)
                project_stack="dotnet"
                break
                ;;
            *)
                error "Bitte 1 oder 2 eingeben"
                ;;
        esac
    done

    # Description (optional)
    prompt "Beschreibung (optional, Enter zum Ueberspringen)"
    read -r project_desc

    projects+=("${project_name}|${project_stack}|${project_desc}")
    write_projects
    has_changes=true

    echo ""
    success "Projekt ${BOLD}${project_name}${NC} (${project_stack}) hinzugefuegt"
    sleep 1
}

# =============================================================================
# TUI — Remove Project
# =============================================================================

remove_project() {
    if [[ ${#projects[@]} -eq 0 ]]; then
        echo ""
        warn "Keine Projekte zum Entfernen vorhanden"
        sleep 1
        return
    fi

    echo ""
    header "Projekt entfernen"
    echo ""

    local i=1
    for p in "${projects[@]}"; do
        local name stack desc
        IFS='|' read -r name stack desc <<< "$p"
        echo -e "  ${BOLD}${i}.${NC} ${name}  ${DIM}(${stack})${NC}"
        ((i++))
    done
    echo ""

    prompt "Nummer des Projekts (oder Enter zum Abbrechen)"
    read -r choice

    if [[ -z "${choice}" ]]; then
        return
    fi

    if ! [[ "${choice}" =~ ^[0-9]+$ ]] || (( choice < 1 || choice > ${#projects[@]} )); then
        error "Ungueltige Auswahl"
        sleep 1
        return
    fi

    local idx=$((choice - 1))
    local name
    IFS='|' read -r name _ _ <<< "${projects[${idx}]}"

    if confirm "Projekt '${name}' wirklich entfernen?"; then
        # Remove from array
        local new_projects=()
        for ((j=0; j<${#projects[@]}; j++)); do
            if [[ $j -ne ${idx} ]]; then
                new_projects+=("${projects[$j]}")
            fi
        done
        projects=("${new_projects[@]}")

        write_projects
        has_changes=true

        success "Projekt '${name}' entfernt"
    else
        info "Abgebrochen"
    fi
    sleep 1
}

# =============================================================================
# TUI — Apply Changes
# =============================================================================

apply_changes() {
    echo ""
    header "Aenderungen auf Server anwenden"
    echo ""
    info "Fuehrt aus: ansible-playbook -i inventory.ini setup.yml --ask-vault-pass --tags projects"
    echo ""

    if ! confirm "Jetzt ausfuehren?"; then
        return
    fi

    echo ""
    ansible-playbook -i "${INVENTORY_INI}" "${SCRIPT_DIR}/setup.yml" \
        --ask-vault-pass --tags projects

    echo ""
    success "Fertig!"
    has_changes=false

    echo ""
    info "Druecke Enter zum Fortfahren..."
    read -r
}

# =============================================================================
# Main Loop
# =============================================================================

main() {
    parse_projects

    while true; do
        show_menu
        echo -en "${YELLOW}  → ${NC}Auswahl: "
        read -r action

        case "${action}" in
            a|A) add_project ;;
            d|D) remove_project ;;
            s|S)
                if ${has_changes}; then
                    apply_changes
                else
                    warn "Keine Aenderungen vorhanden"
                    sleep 1
                fi
                ;;
            q|Q)
                if ${has_changes}; then
                    echo ""
                    warn "Es gibt unangewendete Aenderungen in all.yml."
                    info "Fuehre spaeter aus: ansible-playbook -i inventory.ini setup.yml --ask-vault-pass --tags projects"
                    echo ""
                fi
                exit 0
                ;;
            *)
                warn "Ungueltige Eingabe"
                sleep 0.5
                ;;
        esac
    done
}

main
