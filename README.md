# Agentic Cloud Dev Environment

Ansible-basiertes Setup fuer eine Cloud-Entwicklungsumgebung mit mehreren parallelen Claude Code Instanzen, projektspezifischen Toolchains via Devbox + direnv, und Zellij als Terminal-Multiplexer.

## Architektur

```
┌─────────────────────────────────────────────────────────────┐
│  Hetzner CCX (Ubuntu 24.04)                                 │
│                                                             │
│  ┌─────────────────────────────────────────────────────┐    │
│  │  Zellij (Agent Warroom)                             │    │
│  │  ┌──────────┬──────────┬──────────┬──────────┐      │    │
│  │  │ project-a│ project-b│ project-c│ project-d│ ...  │    │
│  │  │          │          │          │          │      │    │
│  │  │ claude ↕ │ claude ↕ │ claude ↕ │ claude ↕ │      │    │
│  │  │ Node+Py  │ .NET+Node│ Node+Py  │ .NET     │      │    │
│  │  │ (Devbox) │ (Devbox) │ (Devbox) │ (Devbox) │      │    │
│  │  └──────────┴──────────┴──────────┴──────────┘      │    │
│  └─────────────────────────────────────────────────────┘    │
│                                                             │
│  ┌──────────┐  ┌──────────┐  ┌──────────┐                  │
│  │  Docker  │  │Tailscale │  │   ttyd   │                  │
│  │  (DBs)   │  │  (VPN)   │  │(Web Term)│                  │
│  └──────────┘  └──────────┘  └──────────┘                  │
│                                                             │
│  UFW Firewall: Nur SSH + Tailscale offen                    │
└─────────────────────────────────────────────────────────────┘
```

**Schluesselkonzept:** Jedes Projekt hat ein eigenes `devbox.json` mit den passenden Runtimes. Dank direnv wird die Umgebung automatisch aktiviert, sobald du in das Verzeichnis wechselst. Claude Code erbt die Umgebung und hat Zugriff auf die richtigen Tools.

## Voraussetzungen

### Auf deinem lokalen Rechner

1. **SSH-Key** — falls noch nicht vorhanden:
   ```bash
   ssh-keygen -t ed25519
   # Einfach Enter druecken bei allen Fragen (Default-Pfad ist OK)
   ```

2. **Ansible** installieren:
   ```bash
   # macOS
   brew install ansible

   # Linux / WSL (Homebrew empfohlen — pip/pipx kann unter WSL in den Windows-Pfad installieren)
   brew install ansible
   ```

3. **Ansible Collection** installieren (wird fuer SSH-Key-Generierung gebraucht):
   ```bash
   ansible-galaxy collection install community.crypto
   ```

4. **Hetzner CLI** installieren:
   ```bash
   # macOS
   brew install hcloud

   # Linux / WSL — siehe https://github.com/hetznercloud/cli/releases
   ```

5. **Tailscale** muss auf deinem lokalen Rechner laufen und eingeloggt sein.
   Das Setup von Tailscale lokal ist hier nicht beschrieben — siehe https://tailscale.com/download

### Accounts & Tokens die du brauchst

Besorge dir **vor dem Start** folgende Zugaenge:

| Was | Wo bekommst du es |
|-----|-------------------|
| **Hetzner Cloud API Token** | https://console.hetzner.cloud → Projekt waehlen → Security → API Tokens → "Generate API Token" (Read & Write) |
| **Tailscale Auth Key** | https://login.tailscale.com/admin/settings/keys → "Generate auth key" → **"Reusable" aktivieren** |
| **Anthropic API Key** | Wird spaeter auf dem Server via `claude auth` eingerichtet (kein Vorab-Token noetig) |

---

## Schnellstart

### Schritt 1: Hetzner CLI einrichten

```bash
# API Token setzen (den Token von oben einfuegen)
hcloud context create dev-cloud
# → Fragt nach dem API Token. Einfuegen und Enter.

# Deinen lokalen SSH-Key bei Hetzner registrieren
hcloud ssh-key create --name mein-key --public-key-from-file ~/.ssh/id_ed25519.pub
```

### Schritt 2: Server erstellen

```bash
hcloud server create \
  --name dev-cloud \
  --type ccx33 \
  --image ubuntu-24.04 \
  --ssh-key mein-key \
  --location nbg1

# Server-IP notieren — brauchst du gleich
hcloud server ip dev-cloud
```

> **Tipp:** `ccx33` hat 8 vCPUs und 32GB RAM. Fuer kleinere Setups reicht `ccx23` (4 vCPU, 16GB).
> **Location:** `nbg1` = Nuernberg. Andere Optionen: `fsn1` (Falkenstein), `hel1` (Helsinki). Alle Standorte: `hcloud location list`

### Schritt 3: Konfiguration anpassen

```bash
# Repository klonen
git clone https://github.com/DEIN-USER/dev-box.git
cd dev-box/
```

#### Empfohlen: Interaktives Setup

Das Setup-Skript fuehrt dich Schritt fuer Schritt durch die Konfiguration:

```bash
./configure.sh
```

Es fragt alle noetigen Werte ab, verschluesselt Secrets automatisch mit Ansible Vault und generiert die fertigen Konfigurationsdateien. Danach weiter mit **Schritt 4**.

<details>
<summary>Alternative: Manuelle Konfiguration</summary>

#### 3a) Persoenliche Einstellungen

Oeffne `group_vars/all.yml` — alle Stellen die du aendern musst sind mit `TODO` markiert:

| Variable | Was eintragen | Beispiel |
|----------|--------------|----------|
| `dev_user` | Dein gewuenschter Linux-Username | `"max"` |
| `git_user_name` | Dein Name fuer Git Commits | `"Max Mustermann"` |
| `git_user_email` | Deine E-Mail fuer Git Commits | `"max@example.com"` |
| `projects` | Deine Projekte (Name + Stack) | Siehe Beispiele in der Datei |

#### 3b) Secrets verschluesseln

Ansible Vault verschluesselt sensible Werte. Du denkst dir ein **Vault-Passwort** aus (merken — brauchst du bei jedem Playbook-Lauf).

```bash
# Tailscale Auth Key verschluesseln
# → Ersetze tskey-auth-DEIN-KEY mit deinem echten Key aus Schritt "Accounts & Tokens"
ansible-vault encrypt_string 'tskey-auth-DEIN-KEY' --name 'tailscale_auth_key'
# → Fragt nach "New Vault password" — denk dir eins aus und merk es dir
# → Gibt einen Block aus der so aussieht:
#
#    tailscale_auth_key: !vault |
#      $ANSIBLE_VAULT;1.1;AES256
#      36306563396231653339...
```

Oeffne `group_vars/all.yml` und ersetze den bestehenden `tailscale_auth_key:` Block komplett mit dem Output von oben.

```bash
# Dasselbe fuer das ttyd Web-Terminal Passwort
# → Denk dir ein Passwort fuer den Browser-Zugang aus
ansible-vault encrypt_string 'dein-ttyd-passwort' --name 'ttyd_password'
# → WICHTIG: Dasselbe Vault-Passwort wie oben verwenden!
```

Ersetze den `ttyd_password:` Block in `group_vars/all.yml` mit dem Output.

#### 3c) Server-IP eintragen

Oeffne `inventory.ini` und ersetze `YOUR_SERVER_IP` mit der IP aus Schritt 2:

```ini
[dev_cloud]
159.69.123.456 ansible_user=root ansible_ssh_private_key_file=~/.ssh/id_ed25519
```

#### 3d) Checkliste vor dem Start

Bevor du das Playbook ausfuehrst — pruefe dass in `group_vars/all.yml`:

- [ ] `dev_user` ist gesetzt (nicht mehr `"DEIN_USERNAME"`)
- [ ] `git_user_name` und `git_user_email` sind gesetzt
- [ ] `tailscale_auth_key` ist verschluesselt (kein `PLACEHOLDER` mehr)
- [ ] `ttyd_password` ist verschluesselt (kein `PLACEHOLDER` mehr)
- [ ] `projects` enthaelt deine Projekte
- [ ] `inventory.ini` enthaelt die Server-IP

</details>

### Schritt 4: Playbook ausfuehren

Beim ersten Mal: SSH Host-Key des neuen Servers akzeptieren, damit Ansible sich verbinden kann:

```bash
# Server-IP einsetzen (einmalig noetig)
ssh-keyscan -H $(grep -oP '^\d+\.\d+\.\d+\.\d+' inventory.ini) >> ~/.ssh/known_hosts
```

Dann das Playbook starten:

```bash
ansible-playbook -i inventory.ini setup.yml --ask-vault-pass
# → Gibt das Vault-Passwort ein, das du in Schritt 3 gewaehlt hast
```

Dauer: ca. 15-25 Minuten. Nix-Installation und Devbox-Downloads sind die Flaschenhaelse.

> **Bei Fehlern:** Das Playbook ist idempotent — einfach nochmal ausfuehren. Bereits erledigte Schritte werden uebersprungen.

### Schritt 5: Erster Login und Einrichtung

Das Playbook hat auf dem Server:
- einen **dedizierten SSH Key** fuer GitHub generiert (dein lokaler Key wird nicht kopiert)
- **Tailscale** gestartet (der Server ist jetzt im Tailnet als `dev-cloud` sichtbar)

#### 5a) Erster Login via IP

Beim allerersten Mal verbindest du dich ueber die Server-IP (Tailscale-Hostname braucht ggf. einen Moment):

```bash
# IP aus Schritt 2 verwenden, Username aus Schritt 3a
ssh DEIN_USERNAME@159.69.123.456
```

> Ab dem naechsten Mal kannst du den Tailscale-Hostnamen verwenden:
> `ssh DEIN_USERNAME@dev-cloud`

#### 5b) GitHub CLI einrichten

```bash
gh auth login
```

Der CLI zeigt dir eine URL und einen Code:

```
! First copy your one-time code: ABCD-1234
Press Enter to open github.com in your browser...
```

Da du auf einem Server ohne Browser bist: **Oeffne die angezeigte URL auf deinem lokalen Rechner**, gib den Code ein, und autorisiere. Danach Enter im Terminal druecken.

Wenn gefragt: `GitHub.com` → `SSH` → `Login with a web browser`.

#### 5c) Server-SSH-Key bei GitHub registrieren

```bash
gh ssh-key add ~/.ssh/id_ed25519.pub --title "dev-cloud"
```

Damit kann der Server Repos klonen und pushen. Der Key ist sichtbar unter https://github.com/settings/keys.

#### 5d) Claude Code einrichten

```bash
claude auth
# → Folge den Anweisungen (API Key eingeben oder OAuth)
```

#### 5e) Testen

```bash
cd ~/projects/my-webapp
git clone git@github.com:DEIN-USER/my-webapp.git .
# → Sollte ohne Passwort-Abfrage klonen
```

#### 5f) Agent Warroom starten

```bash
warroom
```

Fertig! Du siehst jetzt Zellij mit einem Tab pro Projekt. In jedem Tab: `claude` starten und loslegen.

> **Hinweis:** Schritte 5b-5d sind einmalig. Bei einer Server-Neuinstallation muss der alte
> SSH Key in den [GitHub SSH Settings](https://github.com/settings/keys) geloescht und
> der neue Key erneut registriert werden.

---

## Taeglicher Workflow

```bash
# Verbinden (Username den du in dev_user gesetzt hast)
ssh DEIN_USERNAME@dev-cloud

# Warroom starten oder bestehende Session wieder oeffnen
warroom                   # Neue Session
zellij attach             # Bestehende Session (falls schon laeuft)

# In jedem Projekt-Tab:
# - Devbox-Umgebung ist automatisch aktiv (dank direnv)
# - `claude` starten und loslegen
# - Rechtes Aux-Pane fuer logs, tests, docker etc.
```

---

## Projektstruktur auf dem Server

```
~/projects/
├── my-webapp/              # standard: Node + bun + Python + uv
│   ├── devbox.json         # Toolchain-Definition
│   └── .envrc              # direnv → automatische Devbox-Aktivierung
├── my-api/                 # dotnet: standard + .NET 10
│   ├── devbox.json
│   └── .envrc
└── ...                     # weitere Projekte aus group_vars/all.yml
```

## Projekte hinzufuegen/aendern

Am einfachsten mit dem interaktiven Skript:

```bash
./projects.sh
```

Es zeigt die aktuellen Projekte, laesst dich neue hinzufuegen oder bestehende entfernen, und kann die Aenderungen direkt auf den Server anwenden. Die Vault-verschluesselten Secrets in `all.yml` bleiben dabei unberuehrt.

<details>
<summary>Alternative: Manuell in all.yml bearbeiten</summary>

Neues Projekt in `group_vars/all.yml` unter `projects:` ergaenzen:

```yaml
  - name: neues-projekt
    stack: standard       # standard = Node+bun+Python+uv, dotnet = standard + .NET
    description: "Beschreibung"
```

Dann nur die Projekt-Tasks erneut ausfuehren (geht schneller als das volle Playbook):

```bash
ansible-playbook -i inventory.ini setup.yml --ask-vault-pass --tags projects
```

</details>

---

## Dateien in diesem Repo

| Datei | Beschreibung |
|-------|-------------|
| `configure.sh` | **Interaktives Setup** — konfiguriert alles Schritt fuer Schritt (empfohlen) |
| `projects.sh` | **Projektverwaltung** — Projekte hinzufuegen/entfernen ohne Secrets zu beruehren |
| `setup.yml` | Haupt-Playbook (Tags: system, security, user, tailscale, docker, nix, zellij, tools, ttyd, shell, projects, git) |
| `inventory.ini` | Server-Inventar (IP anpassen) |
| `group_vars/all.yml` | **Alle Variablen** — hier konfigurierst du alles (Projekte, User, Versionen, Secrets) |
| `templates/zshrc.j2` | Zsh-Konfiguration mit Oh My Zsh + direnv |
| `templates/agent-warroom.kdl.j2` | Zellij-Layout (generiert aus Projektliste) |
| `templates/ttyd.service.j2` | ttyd Systemd-Service (Tailscale-only) |
| `templates/devbox-standard.json.j2` | Devbox: Node + bun + Python + uv |
| `templates/devbox-dotnet.json.j2` | Devbox: standard + .NET |

---

## Troubleshooting

### Devbox-Umgebung wird nicht aktiviert
```bash
cd ~/projects/mein-projekt
direnv allow
```

### Claude Code sieht die Tools nicht
```bash
# Pruefen ob direnv aktiv ist
echo $DEVBOX_SHELL_ENABLED

# Manuell in Devbox-Shell wechseln
devbox shell
claude
```

### Nix-Installation fehlgeschlagen
```bash
sudo systemctl status nix-daemon

# Nix komplett neu installieren
curl -L https://nixos.org/nix/install | sh -s -- --daemon --yes
```

### Tailscale-Hostname hat Suffix (-1, -2)
Der alte Node wurde nicht sauber entfernt. Im Tailscale Admin Panel:
Machines → alter Server → Remove, dann Playbook erneut ausfuehren.

### `gh ssh-key add` schlaegt fehl
```bash
# Pruefen ob gh eingeloggt ist
gh auth status

# Falls nicht: erneut einloggen
gh auth login
```

### Server-IP vergessen
```bash
# Lokal ausfuehren
hcloud server ip dev-cloud
```

---

## Sicherheitshinweise

- **SSH Key Isolation:** Dein lokaler SSH Key wird **nicht** auf den Server kopiert. Stattdessen wird ein dedizierter Key generiert und via `gh ssh-key add` bei GitHub registriert
- **UFW** ist aktiv: Nur SSH (22) und Tailscale (41641) sind von aussen erreichbar
- **ttyd** lauscht nur auf dem Tailscale-Interface (nicht oeffentlich)
- **ttyd Credentials** werden via EnvironmentFile geladen (nicht in Prozessliste sichtbar)
- **Tailscale Auth Key** wird via temporaerer Datei uebergeben (nicht in Prozessliste sichtbar)
- **SSH** ist auf Key-only gehaertet (kein Passwort-Login)
- **Secrets** (Tailscale Key, ttyd Password) sind via Ansible Vault verschluesselt
- **fail2ban** schuetzt vor Brute-Force auf SSH
- **Swap** (8GB) als Safety Net fuer parallele Claude-Instanzen konfiguriert

---

## Kosten (Hetzner)

| Server | vCPU | RAM | ~Preis/h | ~Preis/Tag (10h) |
|--------|------|-----|----------|-------------------|
| CCX23  | 4    | 16GB | 0.05 EUR | 0.50 EUR |
| CCX33  | 8    | 32GB | 0.09 EUR | 0.90 EUR |
| CCX43  | 16   | 64GB | 0.17 EUR | 1.70 EUR |

**Wichtig:** Hetzner berechnet solange der Server existiert — egal ob er laeuft oder gestoppt ist. Zum Sparen: Server loeschen und bei Bedarf neu provisionieren (Playbook laeuft in ~15 Min).

```bash
# Server loeschen (Achtung: alle Daten weg!)
hcloud server delete dev-cloud

# Spaeter neu erstellen: ab Schritt 2
```
