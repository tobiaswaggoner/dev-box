#!/usr/bin/env bash
# =============================================================================
# configure.sh — Interaktives Setup fuer Agentic Cloud Dev Environment
# =============================================================================
# Fuehrt dich Schritt fuer Schritt durch die Konfiguration:
#   - Persoenliche Einstellungen (Username, Git)
#   - Projekte definieren
#   - Secrets verschluesseln (Tailscale, ttyd)
#   - Server-IP eintragen
#
# Ergebnis: fertig konfigurierte group_vars/all.yml + inventory.ini
# =============================================================================

set -euo pipefail

# --- Colors & Formatting ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m' # No Color

# --- Paths ---
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ALL_YML="${SCRIPT_DIR}/group_vars/all.yml"
INVENTORY_INI="${SCRIPT_DIR}/inventory.ini"

# --- Cleanup ---
VAULT_PASS_FILE=""
cleanup() {
    if [[ -n "${VAULT_PASS_FILE}" && -f "${VAULT_PASS_FILE}" ]]; then
        rm -f "${VAULT_PASS_FILE}"
    fi
}
trap cleanup EXIT
trap 'echo ""; echo -e "${RED}Abgebrochen.${NC}"; cleanup; exit 1' INT

# =============================================================================
# Helper Functions
# =============================================================================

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

# =============================================================================
# Step 1: Welcome & Prerequisites
# =============================================================================

welcome() {
    echo ""
    echo -e "${BOLD}${BLUE}╔══════════════════════════════════════════════════════╗${NC}"
    echo -e "${BOLD}${BLUE}║                                                      ║${NC}"
    echo -e "${BOLD}${BLUE}║    Agentic Cloud Dev Environment — Setup             ║${NC}"
    echo -e "${BOLD}${BLUE}║                                                      ║${NC}"
    echo -e "${BOLD}${BLUE}╚══════════════════════════════════════════════════════╝${NC}"
    echo ""
    echo -e "  Dieses Skript konfiguriert dein Dev-Box Setup interaktiv."
    echo -e "  Am Ende hast du eine fertige ${BOLD}group_vars/all.yml${NC} und ${BOLD}inventory.ini${NC}."
    echo ""

    # Check ansible-vault
    if command -v ansible-vault &>/dev/null; then
        success "ansible-vault gefunden"
    else
        error "ansible-vault nicht gefunden!"
        echo ""
        info "Installiere Ansible zuerst:"
        info "  macOS:       brew install ansible"
        info "  Linux/WSL:   pip install ansible"
        echo ""
        exit 1
    fi

    # Check SSH key
    if [[ -f "${HOME}/.ssh/id_ed25519.pub" ]]; then
        success "SSH-Key gefunden (~/.ssh/id_ed25519.pub)"
    else
        warn "SSH-Key ~/.ssh/id_ed25519.pub nicht gefunden"
        info "Erstelle einen mit: ssh-keygen -t ed25519"
        echo ""
        if ! confirm "Trotzdem fortfahren?"; then
            exit 0
        fi
    fi

    # Check if already configured
    if [[ -f "${ALL_YML}" ]] && ! grep -q 'DEIN_USERNAME\|PLACEHOLDER' "${ALL_YML}" 2>/dev/null; then
        echo ""
        warn "group_vars/all.yml scheint bereits konfiguriert zu sein."
        if ! confirm "Neu konfigurieren?"; then
            echo ""
            info "Abgebrochen. Bestehende Konfiguration bleibt erhalten."
            exit 0
        fi
    fi

    echo ""
}

# =============================================================================
# Step 2: Personal Settings
# =============================================================================

collect_personal_settings() {
    header "1/7  Persoenliche Einstellungen"
    echo ""

    # dev_user
    while true; do
        prompt "Linux-Username auf dem Server"
        read -r dev_user
        if [[ -z "${dev_user}" ]]; then
            error "Username darf nicht leer sein"
        elif ! validate_username "${dev_user}"; then
            error "Nur Kleinbuchstaben, Ziffern, Bindestrich und Unterstrich (muss mit Buchstabe beginnen)"
        else
            success "Username: ${dev_user}"
            break
        fi
    done

    # git_user_name
    while true; do
        prompt "Dein Name fuer Git Commits"
        read -r git_user_name
        if [[ -z "${git_user_name}" ]]; then
            error "Name darf nicht leer sein"
        else
            success "Git Name: ${git_user_name}"
            break
        fi
    done

    # git_user_email
    while true; do
        prompt "Deine E-Mail fuer Git Commits"
        read -r git_user_email
        if [[ -z "${git_user_email}" ]]; then
            error "E-Mail darf nicht leer sein"
        elif ! validate_email "${git_user_email}"; then
            error "Ungueltige E-Mail-Adresse"
        else
            success "Git E-Mail: ${git_user_email}"
            break
        fi
    done
}

# =============================================================================
# Step 3: Projects
# =============================================================================

collect_projects() {
    header "2/7  Projekte"
    echo ""
    info "Definiere deine Projekte. Jedes Projekt bekommt ein eigenes Verzeichnis"
    info "mit Devbox-Toolchain auf dem Server."
    echo ""
    info "Verfuegbare Stacks:"
    info "  ${BOLD}standard${NC}${DIM}  — Node.js + bun + Python + uv"
    info "  ${BOLD}dotnet${NC}${DIM}    — standard + .NET SDK"
    echo ""

    projects=()

    while true; do
        if [[ ${#projects[@]} -gt 0 ]]; then
            echo ""
            info "Bisherige Projekte:"
            for p in "${projects[@]}"; do
                local name stack desc
                IFS='|' read -r name stack desc <<< "$p"
                echo -e "    ${GREEN}•${NC} ${BOLD}${name}${NC} ${DIM}(${stack})${NC}${desc:+ — ${desc}}"
            done
            echo ""
        fi

        if [[ ${#projects[@]} -gt 0 ]]; then
            if ! confirm "Weiteres Projekt hinzufuegen?"; then
                break
            fi
            echo ""
        fi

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
                break
            fi
        done

        # Stack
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
        success "Projekt ${BOLD}${project_name}${NC} (${project_stack}) hinzugefuegt"
    done

    if [[ ${#projects[@]} -eq 0 ]]; then
        error "Mindestens ein Projekt ist erforderlich!"
        echo ""
        collect_projects
    fi
}

# =============================================================================
# Step 4: Tailscale Auth Key
# =============================================================================

collect_tailscale_key() {
    header "3/7  Tailscale Auth Key"
    echo ""
    info "Den Auth Key bekommst du hier:"
    info "  https://login.tailscale.com/admin/settings/keys"
    info "  → 'Generate auth key' → 'Reusable' aktivieren"
    echo ""

    while true; do
        prompt_secret "Tailscale Auth Key (Eingabe versteckt)"
        tailscale_key="${REPLY}"
        if [[ -z "${tailscale_key}" ]]; then
            error "Auth Key darf nicht leer sein"
            echo ""
            info "Ohne Tailscale funktioniert der VPN-Zugang nicht."
            info "Hol dir den Key von: https://login.tailscale.com/admin/settings/keys"
            echo ""
        elif [[ ! "${tailscale_key}" =~ ^tskey- ]]; then
            warn "Key beginnt nicht mit 'tskey-' — bist du sicher?"
            if confirm "Trotzdem verwenden?"; then
                success "Tailscale Key gesetzt"
                break
            fi
        else
            success "Tailscale Key gesetzt"
            break
        fi
    done
}

# =============================================================================
# Step 5: ttyd Password
# =============================================================================

collect_ttyd_password() {
    header "4/7  ttyd Web-Terminal Passwort"
    echo ""
    info "Das ttyd-Passwort schuetzt den Browser-Zugang zum Terminal."
    info "Der Zugang ist nur via Tailscale erreichbar (nicht oeffentlich)."
    echo ""

    while true; do
        prompt_secret "ttyd Passwort (Eingabe versteckt)"
        ttyd_password="${REPLY}"
        if [[ -z "${ttyd_password}" ]]; then
            error "Passwort darf nicht leer sein"
            continue
        fi

        prompt_secret "Passwort wiederholen"
        local ttyd_password_confirm="${REPLY}"
        if [[ "${ttyd_password}" != "${ttyd_password_confirm}" ]]; then
            error "Passwoerter stimmen nicht ueberein"
            continue
        fi

        success "ttyd Passwort gesetzt"
        break
    done
}

# =============================================================================
# Step 6: Vault Password
# =============================================================================

collect_vault_password() {
    header "5/7  Ansible Vault Passwort"
    echo ""
    info "Das Vault-Passwort verschluesselt deine Secrets (Tailscale Key, ttyd Passwort)."
    info "Du brauchst es bei jedem Playbook-Lauf — also gut merken!"
    echo ""

    while true; do
        prompt_secret "Vault-Passwort (Eingabe versteckt)"
        vault_password="${REPLY}"
        if [[ -z "${vault_password}" ]]; then
            error "Vault-Passwort darf nicht leer sein"
            continue
        fi
        if [[ ${#vault_password} -lt 4 ]]; then
            error "Vault-Passwort sollte mindestens 4 Zeichen lang sein"
            continue
        fi

        prompt_secret "Vault-Passwort wiederholen"
        local vault_password_confirm="${REPLY}"
        if [[ "${vault_password}" != "${vault_password_confirm}" ]]; then
            error "Passwoerter stimmen nicht ueberein"
            continue
        fi

        success "Vault-Passwort gesetzt"
        break
    done
}

# =============================================================================
# Step 7: Server IP
# =============================================================================

collect_server_ip() {
    header "6/7  Server-IP"
    echo ""
    info "Die IP deines Hetzner-Servers. Falls du den Server noch nicht"
    info "erstellt hast, kannst du diesen Schritt ueberspringen."
    echo ""

    server_ip=""
    while true; do
        prompt "Server-IP (oder Enter zum Ueberspringen)"
        read -r server_ip
        if [[ -z "${server_ip}" ]]; then
            warn "Uebersprungen — trage die IP spaeter in inventory.ini ein"
            server_ip=""
            break
        elif ! validate_ip "${server_ip}"; then
            error "Ungueltige IP-Adresse (erwartet: z.B. 159.69.123.45)"
        else
            success "Server-IP: ${server_ip}"
            break
        fi
    done
}

# =============================================================================
# Step 8: Write Config
# =============================================================================

encrypt_string() {
    local value="$1"
    local var_name="$2"

    ansible-vault encrypt_string "${value}" --name "${var_name}" \
        --vault-password-file "${VAULT_PASS_FILE}" 2>/dev/null
}

write_config() {
    header "7/7  Konfiguration schreiben"
    echo ""

    # Create vault password temp file
    VAULT_PASS_FILE="$(mktemp)"
    chmod 600 "${VAULT_PASS_FILE}"
    echo -n "${vault_password}" > "${VAULT_PASS_FILE}"

    # Encrypt secrets
    info "Verschluessele Secrets mit Ansible Vault..."
    echo ""

    local encrypted_tailscale
    encrypted_tailscale="$(encrypt_string "${tailscale_key}" "tailscale_auth_key")"
    if [[ $? -ne 0 || -z "${encrypted_tailscale}" ]]; then
        error "Fehler beim Verschluesseln des Tailscale Keys!"
        exit 1
    fi
    success "Tailscale Auth Key verschluesselt"

    local encrypted_ttyd
    encrypted_ttyd="$(encrypt_string "${ttyd_password}" "ttyd_password")"
    if [[ $? -ne 0 || -z "${encrypted_ttyd}" ]]; then
        error "Fehler beim Verschluesseln des ttyd Passworts!"
        exit 1
    fi
    success "ttyd Passwort verschluesselt"
    echo ""

    # Build projects YAML
    local projects_yaml=""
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
    # Remove trailing newline
    projects_yaml="${projects_yaml%$'\n'}"

    # Generate all.yml
    info "Schreibe group_vars/all.yml..."
    mkdir -p "$(dirname "${ALL_YML}")"

    cat > "${ALL_YML}" <<ALLYML
---
# =============================================================================
# Konfiguration - Agentic Cloud Dev Environment
# =============================================================================
# Generiert von configure.sh am $(date +%Y-%m-%d\ %H:%M)
# Erneut konfigurieren: ./configure.sh
# =============================================================================

# --- Server & User ---
dev_user: "${dev_user}"
install_security_updates: true

# --- SSH ---
ssh_public_key_path: "~/.ssh/id_ed25519.pub"

# --- Swap ---
swap_size: "8G"

# --- Tailscale ---
${encrypted_tailscale}
tailscale_hostname: "dev-cloud"

# --- Node.js ---
node_lts_version: 24

# --- Git ---
git_user_name: "${git_user_name}"
git_user_email: "${git_user_email}"

# --- ttyd (Web Terminal) ---
ttyd_port: 7681
ttyd_user: "dev"
${encrypted_ttyd}

# =============================================================================
# Projekte
# =============================================================================
projects:
${projects_yaml}

# =============================================================================
# Stack-spezifische Versionen
# =============================================================================
devbox_versions:
  node: "24"
  python: "3.13"
  dotnet_major: "10"
  dotnet: "10.0.102"
ALLYML

    success "group_vars/all.yml geschrieben"

    # Generate inventory.ini
    info "Schreibe inventory.ini..."
    if [[ -n "${server_ip}" ]]; then
        cat > "${INVENTORY_INI}" <<INVENTORY
[dev_cloud]
${server_ip} ansible_user=root ansible_ssh_private_key_file=~/.ssh/id_ed25519
INVENTORY
        success "inventory.ini geschrieben (IP: ${server_ip})"

        # SSH Host-Key abholen, damit Ansible sich verbinden kann
        info "Hole SSH Host-Key vom Server..."
        if ssh-keyscan -H "${server_ip}" >> "${HOME}/.ssh/known_hosts" 2>/dev/null; then
            success "SSH Host-Key zu ~/.ssh/known_hosts hinzugefuegt"
        else
            warn "SSH Host-Key konnte nicht abgeholt werden (Server evtl. noch nicht erreichbar)"
            info "Spaeter manuell: ssh-keyscan -H ${server_ip} >> ~/.ssh/known_hosts"
        fi
    else
        cat > "${INVENTORY_INI}" <<INVENTORY
[dev_cloud]
# TODO: Server-IP eintragen (nach hcloud server create)
# Beispiel: 159.69.123.456
YOUR_SERVER_IP ansible_user=root ansible_ssh_private_key_file=~/.ssh/id_ed25519
INVENTORY
        warn "inventory.ini geschrieben (IP muss noch eingetragen werden)"
    fi

    # Clean up vault password file
    rm -f "${VAULT_PASS_FILE}"
    VAULT_PASS_FILE=""

    # Summary
    echo ""
    echo -e "${BOLD}  Zusammenfassung:${NC}"
    echo -e "  ─────────────────────────────────────────"
    echo -e "  User:        ${BOLD}${dev_user}${NC}"
    echo -e "  Git:         ${git_user_name} <${git_user_email}>"
    echo -e "  Projekte:    ${#projects[@]}"
    for p in "${projects[@]}"; do
        local name stack desc
        IFS='|' read -r name stack desc <<< "$p"
        echo -e "               ${GREEN}•${NC} ${name} (${stack})"
    done
    echo -e "  Tailscale:   ${GREEN}✓${NC} verschluesselt"
    echo -e "  ttyd:        ${GREEN}✓${NC} verschluesselt"
    if [[ -n "${server_ip}" ]]; then
        echo -e "  Server-IP:   ${server_ip}"
    else
        echo -e "  Server-IP:   ${YELLOW}noch nicht gesetzt${NC}"
    fi
    echo -e "  ─────────────────────────────────────────"
}

# =============================================================================
# Step 9: Next Steps
# =============================================================================

show_next_steps() {
    echo ""
    echo -e "${BOLD}${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${BOLD}${GREEN}  Konfiguration abgeschlossen!${NC}"
    echo -e "${BOLD}${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo ""

    if [[ -z "${server_ip}" ]]; then
        echo -e "  ${BOLD}Naechste Schritte:${NC}"
        echo ""
        echo -e "  1. Server erstellen:"
        echo -e "     ${DIM}hcloud server create --name dev-cloud --type ccx33 \\"
        echo -e "       --image ubuntu-24.04 --ssh-key mein-key --location fsn1${NC}"
        echo ""
        echo -e "  2. Server-IP in ${BOLD}inventory.ini${NC} eintragen:"
        echo -e "     ${DIM}hcloud server ip dev-cloud${NC}"
        echo -e "     → IP in inventory.ini eintragen oder configure.sh erneut ausfuehren"
        echo ""
        echo -e "  3. Playbook ausfuehren:"
        echo -e "     ${BOLD}ansible-playbook -i inventory.ini setup.yml --ask-vault-pass${NC}"
    else
        echo -e "  ${BOLD}Naechster Schritt:${NC}"
        echo ""
        echo -e "  Playbook ausfuehren:"
        echo -e "     ${BOLD}ansible-playbook -i inventory.ini setup.yml --ask-vault-pass${NC}"
    fi

    echo ""
    info "Das Vault-Passwort wird beim Playbook-Lauf abgefragt."
    info "Dauer: ca. 15-25 Minuten (Nix + Devbox Downloads)."
    echo ""
}

# =============================================================================
# Main
# =============================================================================

main() {
    welcome
    collect_personal_settings
    collect_projects
    collect_tailscale_key
    collect_ttyd_password
    collect_vault_password
    collect_server_ip
    write_config
    show_next_steps
}

main
