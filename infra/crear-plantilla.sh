#!/bin/bash
# Crea la VM az802-plantilla: Windows Server 2025 Datacenter Eval (Desktop Experience), instalación
# desatendida. Al terminar, preparar.ps1 la generaliza con sysprep y se apaga sola (~20-30 min).
# Después NO se vuelve a arrancar: es el disco base (backing file) de los clones de crear-vm.sh.
set -e
D=${LAB_DIR:-/var/lib/libvirt/images}   # discos e ISOs (export LAB_DIR=... para cambiarla)
cd "$(dirname "$0")"
virsh -c qemu:///system net-info az802 >/dev/null 2>&1 || {
  virsh -c qemu:///system net-define red-az802.xml
  virsh -c qemu:///system net-autostart az802
  virsh -c qemu:///system net-start az802; }
xorriso -as mkisofs -quiet -J -r -V UNATTEND -o $D/az802-unattend.iso unattend-plantilla/
virt-install --connect qemu:///system \
  --name az802-plantilla --osinfo win2k25 \
  --machine q35 --boot uefi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=yes,firmware.feature1.name=enrolled-keys,firmware.feature1.enabled=yes \
  --memory 4096 --vcpus 4 --cpu host-passthrough \
  --disk path=$D/az802-plantilla.qcow2,size=60,format=qcow2,bus=virtio,discard=unmap \
  --disk path=$D/WS2025-eval-en-us.iso,device=cdrom,bus=sata \
  --disk path=$D/virtio-win-0.1.285.iso,device=cdrom,bus=sata \
  --disk path=$D/az802-unattend.iso,device=cdrom,bus=sata \
  --network network=az802,model=virtio \
  --graphics spice --video virtio \
  --channel unix,target.type=virtio,target.name=org.qemu.guest_agent.0 \
  --tpm emulator --rng /dev/urandom --sound none \
  --noautoconsole
echo "Instalando. Se apagará sola al acabar el sysprep. Ver: virt-manager o virsh -c qemu:///system domstate az802-plantilla"
