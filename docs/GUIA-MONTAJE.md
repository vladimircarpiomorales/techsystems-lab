# Guía de montaje del lab, paso a paso

Esta guía monta TechSystems desde cero en un Linux con KVM. Cada servidor se crea en el módulo que lo
necesita, así que el lab crece igual que la empresa ficticia.

## 1. Requisitos del host

| Recurso | Mínimo | Notas |
|---|---|---|
| CPU | Intel VT-x o AMD-V, 8 hilos | Para Hyper-V (m09) hace falta **virtualización anidada** |
| RAM | 32 GB | Con todo encendido: DC1 3 + DC2 3 + SRV1 6 + SRV2 12 + CLI 4 GB |
| Disco | 250 GB libres, mejor SSD | Los clones solo guardan diferencias, pero las instantáneas `fin-mNN` crecen |
| Software | `libvirt`, `qemu-kvm`, `virt-install`, `xorriso`, `python3` | En Debian/Ubuntu: `apt install qemu-system-x86 libvirt-daemon-system virtinst xorriso` |

Comprueba la virtualización anidada (debe salir `Y` o `1`):

```bash
cat /sys/module/kvm_intel/parameters/nested     # en AMD: /sys/module/kvm_amd/parameters/nested
```

## 2. Descargar las ISO (gratis)

Guárdalas en la carpeta de discos (por defecto `/var/lib/libvirt/images`, o la que pongas en `LAB_DIR`)
con estos nombres:

| Fichero | De dónde |
|---|---|
| `WS2025-eval-en-us.iso` | Windows Server 2025 Evaluation (180 días), Microsoft Evaluation Center |
| `Win11-Ent-eval-en-us.iso` | Windows 11 Enterprise Evaluation (90 días), Microsoft Evaluation Center |
| `virtio-win-0.1.285.iso` | Drivers virtio y agente QEMU, [virtio-win](https://github.com/virtio-win/virtio-win-pkg-scripts) |

## 3. Plantilla y primer servidor (m01)

```bash
export LAB_DIR=/var/lib/libvirt/images
cd infra
./crear-plantilla.sh                              # crea la red az802 e instala WS2025 sin intervención
virsh -c qemu:///system domstate az802-plantilla  # esperar a «shut off» (~25 min): ya tiene sysprep
./crear-vm.sh az802-dc1 192.168.80.10 3072        # primer clon: nombre DC1, IP fija
./ps.sh az802-dc1 'hostname; Get-NetIPAddress -AddressFamily IPv4 | ft IPAddress'
```

La plantilla **no se vuelve a arrancar**: es el disco base de todos los clones.

`ps.sh` ejecuta PowerShell dentro de la VM a través del agente QEMU. Funciona sin red ni RDP, y es lo que usan
todos los guiones de práctica.

## 4. Orden de los módulos

Cada módulo es un guion con **fases**. Se lanza una fase entera o un paso suelto (2.º argumento), y la salida
real queda en `modulos/mNN/salidas/`.

| Módulo | Antes de empezar | Guion |
|---|---|---|
| m01 | DC1 creado (paso 3) | `bash modulos/m01/practica.sh` |
| m02 | `./crear-vm.sh az802-dc2 192.168.80.11 3072` | `practica-dc1.sh` (promover DC1) y luego `practica-dc2.sh` |
| m03 | `./crear-vm.sh az802-srv1 192.168.80.21 6144` | `practica-m03.sh` (SRV1 hace de segundo bosque y luego se limpia) |
| m04 | `./crear-vm.sh az802-srv2 192.168.80.22 8192` | `practica-m04.sh` (une SRV1 y SRV2 al dominio) |
| m05 | `./crear-cli.sh` (Windows 11, ~25 min) | `practica-m05.sh` |
| m06 – m08 | — | `practica-m06.sh`, `practica-m07.sh`, `practica-m08.sh` |
| m09 | SRV2 a 12 GB y 4 vCPU (ver abajo) | `practica-m09.sh host` y siguientes fases |
| m10 – m14 | — | Los discos extra los añade el propio guion (`attach-disk`) |

Para preparar SRV2 antes del m09 (con la VM apagada):

```bash
C="virsh -c qemu:///system"
$C setmaxmem az802-srv2 12G --config && $C setmem az802-srv2 12G --config
$C setvcpus az802-srv2 4 --config --maximum && $C setvcpus az802-srv2 4 --config
$C attach-interface az802-srv2 network az802 --model virtio --config    # repetir: SRV2 lleva 3 NICs
```

## 5. Instantáneas

Al terminar cada módulo, guarda el estado en todas las VMs. Tienen que estar **apagadas**, porque con UEFI y
NVRAM en formato raw libvirt no admite instantáneas en caliente:

```bash
for v in az802-dc1 az802-dc2 az802-srv1 az802-srv2 az802-cli; do
  virsh -c qemu:///system snapshot-create-as $v fin-m05
done
virsh -c qemu:///system snapshot-revert az802-dc1 fin-m04   # volver atrás
```

## 6. Si algo falla

| Problema | Qué mirar |
|---|---|
| `ps.sh`: «Guest agent is not responding» | El servicio `QEMU-GA` puede estar parado tras arrancar. Arráncalo desde otra VM por remoting: `Invoke-Command -ComputerName SRV1 -Credential … { Start-Service QEMU-GA }` |
| Un clon no encuentra el dominio | Su DNS tiene que ser **solo** el del DC (`192.168.80.10`), sin un DNS externo de secundario |
| La instantánea falla | Apaga la VM antes (`virsh shutdown`) |
| Windows 11 se queda en «Press any key to boot from CD» | Vuelve a lanzar `crear-cli.sh`: envía la tecla durante los primeros 15 s |
| App Control deja la VM sin agente (m12) | Recupérala por PowerShell remoting desde DC1 |
| SRV2 da pantallazos azules 0x00020001 al arrancar | Pasa con Hyper-V anidado; vuelve a arrancarla |

Cada README de módulo tiene su propia tabla de **Problemas encontrados** con las averías reales de ese módulo.
