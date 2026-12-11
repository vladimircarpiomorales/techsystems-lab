#!/bin/bash
# Crea un clon del lab desde la plantilla (linked clone: disco qcow2 con backing file) y le pone
# nombre, IP fija y DNS con el agente QEMU.   Uso: ./crear-vm.sh <nombre> <ip> <RAM_MB> [vcpus] [dns]
# Ejemplo: ./crear-vm.sh az802-dc1 192.168.80.10 3072
set -e
N=$1; IP=$2; RAM=${3:-3072}; CPU=${4:-2}; DNS=${5:-192.168.80.10}
[ -z "$IP" ] && { sed -n 3,5p "$0"; exit 1; }
D=${LAB_DIR:-/var/lib/libvirt/images}   # discos e ISOs (export LAB_DIR=... para cambiarla)
C="virsh -c qemu:///system"
HOST=$(echo "${N#az802-}" | tr a-z A-Z)          # az802-dc1 -> DC1
qemu-img create -q -u -f qcow2 -b $D/az802-plantilla.qcow2 -F qcow2 $D/$N.qcow2 60G   # -u: la plantilla es de root
virt-install --connect qemu:///system \
  --name $N --osinfo win2k25 \
  --machine q35 --boot uefi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=yes,firmware.feature1.name=enrolled-keys,firmware.feature1.enabled=yes \
  --memory $RAM --vcpus $CPU --cpu host-passthrough \
  --disk path=$D/$N.qcow2,bus=virtio,discard=unmap \
  --network network=az802,model=virtio \
  --graphics spice --video virtio \
  --channel unix,target.type=virtio,target.name=org.qemu.guest_agent.0 \
  --tpm emulator --rng /dev/urandom --sound none \
  --import --noautoconsole
echo "Esperando al agente QEMU de $N (primer arranque tras sysprep: unos minutos)..."
until $C qemu-agent-command $N '{"execute":"guest-ping"}' >/dev/null 2>&1; do sleep 10; done
sleep 90   # que termine el OOBE
# DNS: solo el del DC (un DNS de fuera como secundario hace que a ratos no se encuentre el dominio)
PS="\$a =Get-NetAdapter | Where-Object Status -eq Up | Select-Object -First 1;
New-NetIPAddress -InterfaceIndex \$a.ifIndex -IPAddress $IP -PrefixLength 24 -DefaultGateway 192.168.80.1;
Set-DnsClientServerAddress -InterfaceIndex \$a.ifIndex -ServerAddresses $DNS;
Set-NetConnectionProfile -InterfaceIndex \$a.ifIndex -NetworkCategory Private;
Rename-Computer -NewName $HOST -Force -Restart"
B64=$(printf '%s' "$PS" | iconv -t UTF-16LE | base64 -w0)
# El primer arranque reinicia una vez (specialize): reintentar hasta que el agente acepte la orden
until $C qemu-agent-command $N "{\"execute\":\"guest-exec\",\"arguments\":{\"path\":\"powershell.exe\",\"arg\":[\"-NoProfile\",\"-EncodedCommand\",\"$B64\"]}}" 2>/dev/null; do sleep 20; done
echo; echo "$N -> $HOST $IP (se reinicia). Usuario Administrator / Pa55w.rd"
