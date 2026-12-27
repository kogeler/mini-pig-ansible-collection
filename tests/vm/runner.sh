#!/usr/bin/env bash
# Makes a GitHub Actions runner the test host: runner.sh <ssh-config> <name>.
# It is then reached over SSH like a VM; a local connection is not the same.
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "ERROR: changes the machine it runs on; GitHub Actions only" >&2; exit 1; }
config=$1 name=$2
key=$HOME/.ssh/molecule-vm

# The image ships Docker; the VMs have none. Its rules and its FORWARD policy
# outlive it.
mapfile -t docker < <(dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' 2>/dev/null | awk '$1 == "ii" && $2 ~ /^(docker|moby|containerd)/ {print $2}')
sudo systemctl stop docker.socket docker.service containerd.service 2>/dev/null || true
[ ${#docker[@]} -eq 0 ] || sudo DEBIAN_FRONTEND=noninteractive apt-get purge --yes "${docker[@]}"
for ipt in iptables ip6tables; do
  command -v "$ipt" >/dev/null || continue
  sudo "$ipt" -P FORWARD ACCEPT
  for table in filter nat; do sudo "$ipt" -t "$table" -F; sudo "$ipt" -t "$table" -X; done
done
sudo ip link delete docker0 2>/dev/null || true

install -d -m 0700 "$HOME/.ssh"
[ -e "$key" ] || ssh-keygen -q -t ed25519 -N '' -C molecule-vm -f "$key"
[ -x /usr/sbin/sshd ] || { sudo apt-get update; sudo apt-get install --yes --no-install-recommends openssh-server; }
# Not in the home directory, whose mode sshd may object to.
sudo install -m 0644 "$key.pub" /etc/ssh/molecule-vm.keys
echo 'AuthorizedKeysFile .ssh/authorized_keys /etc/ssh/molecule-vm.keys' | sudo tee /etc/ssh/sshd_config.d/00-molecule-vm.conf >/dev/null
sudo systemctl restart ssh.service

mkdir -p "$(dirname "$config")"
cat >"$config" <<EOF
Host $name
  HostName 127.0.0.1
  User $(id -un)
  IdentityFile $key
  IdentitiesOnly yes
  StrictHostKeyChecking no
  UserKnownHostsFile /dev/null
  LogLevel ERROR
EOF
[ "$(ssh -n -F "$config" -o BatchMode=yes "$name" sudo -n id -u)" = 0 ]
