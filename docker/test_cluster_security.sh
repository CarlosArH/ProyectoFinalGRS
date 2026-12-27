#!/usr/bin/env bash
set -u

CONTAINERS=("web-ubuntu-01" "db-ubuntu-01" "web-rocky-01" "web-rocky-02")
SSH_KEY="${SSH_KEY:-$HOME/.ssh/id_lab_ed25519}"
SSH_USER="${SSH_USER:-root}"

echo "=== 1. Container-to-Container TCP/22 Reachability (from web-ubuntu-01) ==="
for target in "${CONTAINERS[@]}"; do
  docker exec web-ubuntu-01 bash -c \
    "timeout 2 bash -c '</dev/tcp/$target/22' 2>/dev/null && echo '  [OK] $target: TCP 22 reachable' || echo '  [WARN] $target: TCP 22 unreachable'"
done

echo ""
echo "=== 2. Host-to-Container IPs & TCP/22 Checks ==="
declare -A IPS
for c in "${CONTAINERS[@]}"; do
  ip=$(docker inspect -f '{{range.NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$c" 2>/dev/null)
  IPS["$c"]="$ip"
  if [ -z "$ip" ]; then
    echo "  [ERR] $c: no IP found"
    continue
  fi
  if timeout 2 bash -c "</dev/tcp/$ip/22" 2>/dev/null; then
    echo "  [OK] $c ($ip): Host -> TCP 22 open"
  else
    echo "  [WARN] $c ($ip): Host -> TCP 22 closed/unreachable"
  fi
done

echo ""
echo "=== 3. SSH Login & Python Runtime Checks ==="
for c in "${CONTAINERS[@]}"; do
  ip="${IPS[$c]:-}"
  [ -z "$ip" ] && continue
  echo "--- $c ($ip) ---"
  ssh -i "$SSH_KEY" \
      -o BatchMode=yes \
      -o StrictHostKeyChecking=no \
      -o ConnectTimeout=5 \
      -o LogLevel=ERROR \
      "${SSH_USER}@$ip" \
      "echo -n '  hostname: '; hostname; echo -n '  python: '; python3 --version" || \
    echo "  [ERR] SSH/Python check failed on $c ($ip)"
done

echo ""
echo "=== 4. Security & Hardening Baseline Checks (Persona 4) ==="
for c in "${CONTAINERS[@]}"; do
  ip="${IPS[$c]:-}"
  [ -z "$ip" ] && continue
  echo "--- Hardening audit: $c ($ip) ---"
  ssh -i "$SSH_KEY" \
      -o BatchMode=yes \
      -o StrictHostKeyChecking=no \
      -o ConnectTimeout=5 \
      -o LogLevel=ERROR \
      "${SSH_USER}@$ip" '
    # Check sshd process via /proc (works even without procps-ng)
    sshd_pids=""
    for p in /proc/[0-9]*/comm; do
      if [ "$(cat "$p" 2>/dev/null)" = "sshd" ]; then
        pid="${p%/comm}"
        sshd_pids="$sshd_pids ${pid##*/}"
      fi
    done
    echo "  sshd PIDs:${sshd_pids:- none}"

    # Check key SSH settings
    grep -E "^(PermitRootLogin|PasswordAuthentication|PubkeyAuthentication)" /etc/ssh/sshd_config 2>/dev/null | sed "s/^/  sshd_config: /"

    # Check .ssh and authorized_keys permissions
    for dir in /root/.ssh /home/ansible/.ssh; do
      if [ -d "$dir" ]; then
        stat -c "  perms %a %U:%G %n" "$dir"
        [ -f "$dir/authorized_keys" ] && stat -c "  perms %a %U:%G %n" "$dir/authorized_keys"
      fi
    done

    # Check non-root ansible user if present
    id ansible >/dev/null 2>&1 && echo "  user ansible: present" || echo "  user ansible: not created"

    # Check basic firewall tools/status if installed
    if command -v ufw >/dev/null 2>&1; then
      ufw status 2>/dev/null | head -n 5 | sed "s/^/  ufw: /"
    elif command -v firewall-cmd >/dev/null 2>&1; then
      echo "  firewalld state: $(firewall-cmd --state 2>/dev/null || echo inactive/unknown)"
    elif command -v nft >/dev/null 2>&1; then
      echo "  nftables ruleset count: $(nft list ruleset 2>/dev/null | wc -l) lines"
    else
      echo "  firewall tool: none installed in minimal container"
    fi
  ' || echo "  [ERR] Hardening audit failed on $c ($ip)"
done
