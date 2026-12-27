#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONTAINERS=(web-ubuntu-01 db-ubuntu-01 web-rocky-01 web-rocky-02)
SSH_KEY_PATH="$HOME/.ssh/id_lab_ed25519"
VAULT_PASS_FILE=".vault_pass"
VAULT_FILE="group_vars/all/vault.yml"
VAULT_PASS='ChangeMeLabVaultPass123!'

cd "$SCRIPT_DIR"

echo "=== 1. Creating project directories ==="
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

echo "=== 3. Ensuring SSH keypair exists ==="
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
if [ ! -f "$SSH_KEY_PATH" ]; then
  ssh-keygen -t ed25519 -N "" -f "$SSH_KEY_PATH"
fi
PUB_KEY="$(cat "${SSH_KEY_PATH}.pub")"

echo "=== 4. Setting up .vault_pass and encrypted vault.yml ==="
if [ ! -f "$VAULT_PASS_FILE" ]; then
  printf '%s\n' "$VAULT_PASS" > "$VAULT_PASS_FILE"
  chmod 600 "$VAULT_PASS_FILE"
fi
touch .gitignore
grep -qxF "$VAULT_PASS_FILE" .gitignore || echo "$VAULT_PASS_FILE" >> .gitignore

if [ ! -f "$VAULT_FILE" ]; then
  cat <<'EOF' > "$VAULT_FILE"
vault_db_admin_user: "app_admin"
vault_db_admin_password: "StrongDbPassword!2026"
vault_deploy_user_password: "StrongUserPassword!2026"
EOF
fi

if ! head -n 1 "$VAULT_FILE" | grep -q '^\$ANSIBLE_VAULT;'; then
  ansible-vault encrypt --vault-password-file "$VAULT_PASS_FILE" "$VAULT_FILE"
fi

echo "=== 5. Detecting container IPs on cluster_net ==="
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

IP_WEB_UBUNTU_01="$(get_ip web-ubuntu-01)"
IP_WEB_ROCKY_01="$(get_ip web-rocky-01)"
IP_WEB_ROCKY_02="$(get_ip web-rocky-02)"
IP_DB_UBUNTU_01="$(get_ip db-ubuntu-01)"

echo "=== 6. Writing inventory/hosts.yml ==="
cat <<EOF > inventory/hosts.yml
all:
  vars:
    ansible_connection: ssh
    ansible_user: ansible
    ansible_ssh_private_key_file: $SSH_KEY_PATH
    ansible_ssh_common_args: "-o StrictHostKeyChecking=no -o LogLevel=ERROR"
    db_admin_user: "{{ vault_db_admin_user }}"
    db_admin_password: "{{ vault_db_admin_password }}"
    deploy_user_password: "{{ vault_deploy_user_password }}"
  children:
    webservers:
      hosts:
        web-ubuntu-01:
          ansible_host: $IP_WEB_UBUNTU_01
        web-rocky-01:
          ansible_host: $IP_WEB_ROCKY_01
        web-rocky-02:
          ansible_host: $IP_WEB_ROCKY_02
    dbservers:
      hosts:
        db-ubuntu-01:
          ansible_host: $IP_DB_UBUNTU_01
    ubuntu:
      hosts:
        web-ubuntu-01:
        db-ubuntu-01:
    rocky:
      hosts:
        web-rocky-01:
        web-rocky-02:
EOF

echo "=== 7. Writing security_hardening handler, tasks, and hardening.yml ==="
cat <<'EOF' > roles/security_hardening/handlers/main.yml
---
- name: Ensure sshd daemon is running with updated config
  ansible.builtin.shell: |
    set -e
    mkdir -p /var/run/sshd
    /usr/sbin/sshd -t
    if ! pgrep -x sshd >/dev/null 2>&1; then
      nohup /usr/sbin/sshd >/var/log/sshd_ansible.log 2>&1 </dev/null &
    else
      kill -HUP "$(pgrep -o -x sshd)" || true
    fi
  args:
    executable: /bin/bash
EOF

cat <<EOF > roles/security_hardening/tasks/main.yml
---
- name: Ensure unprivileged ansible user exists
  ansible.builtin.user:
    name: ansible
    shell: /bin/bash
    groups: "{{ 'sudo' if ansible_facts['os_family'] == 'Debian' else 'wheel' }}"
    append: true
    create_home: true
    state: present

- name: Configure authorized_keys for ansible user
  ansible.posix.authorized_key:
    user: ansible
    state: present
    key: "$PUB_KEY"

- name: Tighten SSH directory and authorized_keys permissions
  ansible.builtin.file:
    path: "{{ item.path }}"
    owner: "{{ item.owner }}"
    group: "{{ item.group }}"
    mode: "{{ item.mode }}"
  loop:
    - { path: "/root/.ssh", owner: "root", group: "root", mode: "0700" }
    - { path: "/root/.ssh/authorized_keys", owner: "root", group: "root", mode: "0600" }
    - { path: "/home/ansible/.ssh", owner: "ansible", group: "ansible", mode: "0700" }
    - { path: "/home/ansible/.ssh/authorized_keys", owner: "ansible", group: "ansible", mode: "0600" }

- name: Configure passwordless sudo for ansible user
  ansible.builtin.copy:
    dest: /etc/sudoers.d/ansible
    content: "ansible ALL=(ALL) NOPASSWD:ALL\\n"
    owner: root
    group: root
    mode: "0440"
    validate: "visudo -cf %s"

- name: Harden sshd_config settings
  ansible.builtin.lineinfile:
    path: /etc/ssh/sshd_config
    regexp: "{{ item.regexp }}"
    line: "{{ item.line }}"
    state: present
    validate: "/usr/sbin/sshd -t -f %s"
  loop:
    - { regexp: '^#?PermitRootLogin', line: 'PermitRootLogin no' }
    - { regexp: '^#?PasswordAuthentication', line: 'PasswordAuthentication no' }
    - { regexp: '^#?PubkeyAuthentication', line: 'PubkeyAuthentication yes' }
    - { regexp: '^#?X11Forwarding', line: 'X11Forwarding no' }
    - { regexp: '^#?MaxAuthTries', line: 'MaxAuthTries 3' }
    - { regexp: '^#?ClientAliveInterval', line: 'ClientAliveInterval 300' }
    - { regexp: '^#?ClientAliveCountMax', line: 'ClientAliveCountMax 2' }
  notify: Ensure sshd daemon is running with updated config

- name: Ensure /var/run/sshd exists
  ansible.builtin.file:
    path: /var/run/sshd
    state: directory
    mode: "0755"

- name: Install ufw on Ubuntu hosts if missing
  ansible.builtin.apt:
    name: ufw
    state: present
    update_cache: true
  when: ansible_facts['os_family'] == 'Debian'
  ignore_errors: true

- name: Install firewalld on Rocky hosts if missing
  ansible.builtin.dnf:
    name: firewalld
    state: present
  when: ansible_facts['os_family'] == 'RedHat'
  ignore_errors: true
EOF

cat <<'EOF' > hardening.yml
---
- name: Hardening de los clusteres
  hosts: all
  become: true
  vars_files:
    - group_vars/all/vault.yml
  roles:
    - security_hardening
EOF

echo "=== 8. Preparing /tmp, bootstrapping ansible user, and starting sshd ==="
for c in "${CONTAINERS[@]}"; do
  docker exec "$c" sh -c '
    set -e
    mkdir -p /tmp /tmp/.ansible/tmp /var/run/sshd
    chmod 1777 /tmp
    chmod 777 /tmp/.ansible/tmp
    if ! id -u ansible >/dev/null 2>&1; then
      useradd -m -s /bin/bash ansible
    fi
    if getent group sudo >/dev/null 2>&1; then
      usermod -aG sudo ansible
    elif getent group wheel >/dev/null 2>&1; then
      usermod -aG wheel ansible
    fi
    mkdir -p /home/ansible/.ssh
    printf "%s\n" "'"$PUB_KEY"'" > /home/ansible/.ssh/authorized_keys
    chown -R ansible:ansible /home/ansible/.ssh
    chmod 700 /home/ansible/.ssh
    chmod 600 /home/ansible/.ssh/authorized_keys
    printf "ansible ALL=(ALL) NOPASSWD:ALL\n" > /etc/sudoers.d/ansible
    chmod 0440 /etc/sudoers.d/ansible
    /usr/sbin/sshd -t
    if ! pgrep -x sshd >/dev/null 2>&1; then
      /usr/sbin/sshd
    fi
  '
done

echo "=== 9. Testing SSH ping and applying hardening playbook ==="
ansible all --vault-password-file "$VAULT_PASS_FILE" -m ping
ansible-playbook --vault-password-file "$VAULT_PASS_FILE" hardening.yml
ansible all --vault-password-file "$VAULT_PASS_FILE" -m ping
