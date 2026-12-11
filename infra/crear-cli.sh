#!/bin/bash
# Crea az802-cli: Windows 11 Enterprise Evaluation (90 días), instalación desatendida directa (sin plantilla).
# UEFI + secure boot + TPM (requisitos de Windows 11). preparar.ps1 pone drivers, agente QEMU,
# IP 192.168.80.50 y DNS 192.168.80.10, y reinicia (~20-30 min en total). DC1 debe estar encendido.
# La unión al dominio se hace en la práctica del m05:  ./ps.sh az802-cli 'Add-Computer …'
set -e
D=${LAB_DIR:-/var/lib/libvirt/images}   # discos e ISOs (export LAB_DIR=... para cambiarla)
cd "$(dirname "$0")"
xorriso -as mkisofs -quiet -J -r -V UNATTEND -o $D/az802-cli-unattend.iso unattend-cli/
virt-install --connect qemu:///system \
  --name az802-cli --osinfo win11 \
  --machine q35 --boot uefi,firmware.feature0.name=secure-boot,firmware.feature0.enabled=yes,firmware.feature1.name=enrolled-keys,firmware.feature1.enabled=yes \
  --memory 4096 --vcpus 2 --cpu host-passthrough \
  --disk path=$D/az802-cli.qcow2,size=64,format=qcow2,bus=virtio,discard=unmap \
  --disk path=$D/Win11-Ent-eval-en-us.iso,device=cdrom,bus=sata \
  --disk path=$D/virtio-win-0.1.285.iso,device=cdrom,bus=sata \
  --disk path=$D/az802-cli-unattend.iso,device=cdrom,bus=sata \
  --network network=az802,model=virtio \
  --graphics spice --video virtio \
  --channel unix,target.type=virtio,target.name=org.qemu.guest_agent.0 \
  --tpm emulator --rng /dev/urandom --sound none \
  --noautoconsole
# La ISO de Windows 11 pide «Press any key to boot from CD» unos segundos; si no, cae al menú de la UEFI.
# Solo 15 s: más tarde un espacio podría pulsar «Cancel» en el instalador.
for i in $(seq 1 15); do virsh -c qemu:///system send-key az802-cli KEY_SPACE >/dev/null 2>&1; sleep 1; done
echo "Instalando az802-cli. Cuando responda el agente: ./ps.sh az802-cli 'hostname; ipconfig'"
echo "Usuario: Administrator (o labadmin) / Pa55w.rd. Luego quitar los CD-ROM (ver README)."
