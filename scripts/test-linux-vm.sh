#!/bin/bash
# Runs one terminal test with the Linux engine inside a Linux VM on this Mac
# (card E14). `scripts/build-linux.sh` builds the two programs first.
#
#   scripts/test-linux-vm.sh          start the VM when needed, copy, test
#   scripts/test-linux-vm.sh --stop   stop the VM and do nothing else
#
# The VM stays up at the end, so the next run is fast. To remove it:
#   limactl delete -f pitwall-test
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd -P)"
vm=pitwall-test
command -v limactl > /dev/null || { echo "test-linux-vm.sh: limactl is not installed" >&2; exit 1; }

state() { limactl list --format '{{.Name}} {{.Status}}' 2> /dev/null | awk -v vm="$vm" '$1 == vm { print $2 }'; }

if [ "${1:-}" = "--stop" ]; then
    [ "$(state)" = Running ] && limactl stop "$vm"
    exit 0
fi

out="$root/engine/target/aarch64-unknown-linux-musl/release"
for program in pitwalld pitwall; do
    [ -x "$out/$program" ] || { echo "test-linux-vm.sh: $out/$program is missing. Run scripts/build-linux.sh first" >&2; exit 1; }
done

case "$(state)" in
    Running) ;;
    "")
        echo "test-linux-vm.sh: making the VM $vm. The first start downloads an image and can take minutes"
        limactl start --name="$vm" --tty=false template://alpine
        ;;
    *)
        echo "test-linux-vm.sh: starting the VM $vm"
        limactl start "$vm"
        ;;
esac

echo "test-linux-vm.sh: copying the programs and the test into the VM"
limactl shell "$vm" sh -c 'rm -rf /tmp/pitwall-e14 && mkdir -p /tmp/pitwall-e14'
limactl copy "$out/pitwalld" "$out/pitwall" "$root/tests/linux/terminal-test.sh" "$vm:/tmp/pitwall-e14/"
limactl shell "$vm" sh -c 'cd /tmp/pitwall-e14 && chmod +x pitwalld pitwall && sh ./terminal-test.sh'
echo "test-linux-vm.sh: the VM $vm is still up. Remove it with: limactl delete -f $vm"
