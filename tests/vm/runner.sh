#!/usr/bin/env bash
# Installs what vm.mk needs on a GitHub Actions runner (Ubuntu, KVM).
set -euo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "ERROR: changes the machine it runs on; GitHub Actions only" >&2; exit 1; }
VAGRANT_VERSION=2.4.9-1
VAGRANT_LIBVIRT_VERSION=0.12.2

curl -fsSL --retry 5 --retry-all-errors https://apt.releases.hashicorp.com/gpg | sudo tee /etc/apt/keyrings/hashicorp.asc >/dev/null
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/hashicorp.asc] https://apt.releases.hashicorp.com $(lsb_release -cs) main" \
  | sudo tee /etc/apt/sources.list.d/hashicorp.list >/dev/null
sudo apt-get update
# The second line builds the plugin.
sudo DEBIAN_FRONTEND=noninteractive apt-get install --yes --no-install-recommends \
  "vagrant=$VAGRANT_VERSION" qemu-system-x86 qemu-utils libvirt-daemon-system libvirt-clients dnsmasq-base \
  gcc g++ make pkg-config libvirt-dev
for attempt in 1 2 3; do
  vagrant plugin install vagrant-libvirt --plugin-version "$VAGRANT_LIBVIRT_VERSION" && break
  [ "$attempt" -lt 3 ] || exit 1
  sleep 10
done

# Group membership would need a new login.
sudo systemctl start libvirtd.socket
sudo chmod 0666 /dev/kvm /run/libvirt/libvirt-sock

# Docker's FORWARD policy cuts the VMs off from the network.
sudo iptables -P FORWARD ACCEPT
