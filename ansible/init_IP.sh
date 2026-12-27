#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

get_ip() {
  local name="$1"
  local ip
  ip="$(docker inspect -f '{{range.NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$name" 2>/dev/null || true)"
  if [ -z "$ip" ]; then
    echo "ERROR: Container '$name' is not running or has no IP." >&2
    exit 1
  fi
  printf '%s' "$ip"
}

cat <<EOF > inventory/hosts.yml
all:
  vars:
    ansible_connection: ssh
    ansible_user: ansible
    ansible_ssh_private_key_file: ~/.ssh/id_lab_ed25519
    ansible_ssh_common_args: "-o StrictHostKeyChecking=no -o LogLevel=ERROR"
    db_admin_user: "{{ vault_db_admin_user }}"
    db_admin_password: "{{ vault_db_admin_password }}"
    deploy_user_password: "{{ vault_deploy_user_password }}"
  children:
    webservers:
      hosts:
        web-ubuntu-01:
          ansible_host: $(get_ip web-ubuntu-01)
        web-rocky-01:
          ansible_host: $(get_ip web-rocky-01)
        web-rocky-02:
          ansible_host: $(get_ip web-rocky-02)
    dbservers:
      hosts:
        db-ubuntu-01:
          ansible_host: $(get_ip db-ubuntu-01)
    ubuntu:
      hosts:
        web-ubuntu-01:
        db-ubuntu-01:
    rocky:
      hosts:
        web-rocky-01:
        web-rocky-02:
EOF
