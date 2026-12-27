#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VAULT_FILE="group_vars/all/vault.yml"
VAULT_PASS_FILE=".vault_pass"
VAULT_PASS='ChangeMeLabVaultPass123!'

cd "$SCRIPT_DIR"

echo "=== 1. Creating directory structure ==="
mkdir -p inventory group_vars/all roles/security_hardening/tasks roles/security_hardening/handlers

echo "=== 2. Writing clean UTF-8 ansible.cfg (no BOM) ==="
cat <<'EOF' > ansible.cfg
[defaults]
inventory = ./inventory/hosts.yml
roles_path = ./roles
remote_tmp = /tmp/.ansible/tmp
host_key_checking = False
retry_files_enabled = False
interpreter_python = auto_silent

[ssh_connection]
pipelining = True
EOF

echo "=== 3. Creating .vault_pass and updating .gitignore ==="
if [ ! -f "$VAULT_PASS_FILE" ]; then
  printf '%s\n' "$VAULT_PASS" > "$VAULT_PASS_FILE"
  chmod 600 "$VAULT_PASS_FILE"
  echo "  [OK] Created $VAULT_PASS_FILE (600)"
else
  echo "  [SKIP] $VAULT_PASS_FILE already exists"
fi

touch .gitignore
grep -qxF "$VAULT_PASS_FILE" .gitignore || echo "$VAULT_PASS_FILE" >> .gitignore

echo "=== 4. Creating and encrypting $VAULT_FILE ==="
if [ ! -f "$VAULT_FILE" ]; then
  cat <<'EOF' > "$VAULT_FILE"
vault_db_admin_user: "app_admin"
vault_db_admin_password: "StrongDbPassword!2026"
vault_deploy_user_password: "StrongUserPassword!2026"
EOF
fi

if head -n 1 "$VAULT_FILE" | grep -q '^\$ANSIBLE_VAULT;'; then
  echo "  [SKIP] $VAULT_FILE is already encrypted"
else
  ansible-vault encrypt --vault-password-file "$VAULT_PASS_FILE" "$VAULT_FILE"
  echo "  [OK] Encrypted $VAULT_FILE"
fi

echo "=== Done ==="
head -n 1 "$VAULT_FILE"
