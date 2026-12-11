# m01 · Windows Server 2025 y el lab

**Objetivo:** construir la base del laboratorio sin pasar por ningún asistente. Una plantilla de Windows
Server 2025 se instala sola y se generaliza; cada servidor nace como clon con su nombre y su IP. Todo se
maneja desde el host Linux con PowerShell, sin abrir la consola de las VMs.

## Qué se montó

1. **Red aislada `az802`** (`192.168.80.0/24`, NAT por `.1`) **sin el DHCP de libvirt**: el DHCP lo dará DC1
   en el m07. Definición: [`infra/red-az802.xml`](../../infra/red-az802.xml).
2. **Plantilla desatendida** ([`infra/crear-plantilla.sh`](../../infra/crear-plantilla.sh)):
   - `autounattend.xml` elige Windows Server 2025 Datacenter (Desktop Experience), particiona en GPT y crea
     el administrador.
   - En el primer inicio de sesión, [`preparar.ps1`](../../infra/unattend-plantilla/preparar.ps1) instala los
     drivers virtio y el **agente QEMU**, abre RDP e ICMP y ejecuta
     `sysprep /generalize /oobe /shutdown` con un segundo `unattend` para los clones.
   - Resultado: un disco base que **no se vuelve a arrancar nunca**.
3. **Clones enlazados** ([`infra/crear-vm.sh`](../../infra/crear-vm.sh)):
   - `qemu-img create -b plantilla.qcow2` crea un disco que solo guarda las diferencias.
   - Por el agente QEMU se le pone IP fija, DNS, perfil de red privado y nombre (`DC1`, `SRV1`…), y se reinicia.
4. **PowerShell desde Linux** ([`infra/ps.sh`](../../infra/ps.sh)):
   - Envía el comando al agente QEMU (`guest-exec`) codificado en Base64 UTF-16LE (`-EncodedCommand`).
   - Recoge la salida y convierte los errores CLIXML de PowerShell a texto normal.
   - No necesita red, ni WinRM, ni RDP.
5. **Primer servidor, DC1**, todavía en `WORKGROUP`. El [guion de la práctica](practica.sh) lee el sistema
   en 25 pasos de solo lectura (edición, licencia, roles, red, hora, firewall, discos) y simula con
   `-WhatIf` lo que se hará en el m02.

## Esquemas

![Edición Evaluation → retail con DISM: qué se puede convertir y qué no](img/conversion.svg)

*Edición Evaluation → retail con DISM: qué se puede convertir y qué no*

![El pipeline de PowerShell: cada cmdlet recibe objetos, los filtra o transforma, y Format-Table solo se usa al final para mostrar](img/pipeline.svg)

*El pipeline de PowerShell: cada cmdlet recibe objetos, los filtra o transforma, y Format-Table solo se usa al final para mostrar*

![El lab de TechSystems: red 192.168.80.0/24, cinco VMs, gateway con NAT y el dominio techsystems.internal](img/lab.svg)

*El lab de TechSystems: red 192.168.80.0/24, cinco VMs, gateway con NAT y el dominio techsystems.internal*

## Capturas

![Server Manager en DC1 con los roles AD DS, DHCP y DNS instalados (estado final del lab).](capturas/server-manager.png)

*Server Manager en DC1 con los roles AD DS, DHCP y DNS instalados (estado final del lab).*

## Salidas reales

DC1 recién clonado: Datacenter Evaluation, build 26100, aún sin dominio
([`salidas/02-computerinfo.txt`](salidas/02-computerinfo.txt)):

```
OsName                   : Microsoft Windows Server 2025 Datacenter Evaluation
OsBuildNumber            : 26100
WindowsEditionId         : ServerDatacenterEval
CsName                   : DC1
CsDomain                 : WORKGROUP
```

Licencia de evaluación con 180 días ([`salidas/05-licencia.txt`](salidas/05-licencia.txt)):

```
Name: Windows(R), ServerDatacenterEval edition
Description: Windows(R) Operating System, TIMEBASED_EVAL channel
License Status: Licensed
Timebased activation expiration: 258780 minute(s) (180 day(s))
```

Qué instalaría AD DS sin tocar nada todavía ([`salidas/08-whatif-adds.txt`](salidas/08-whatif-adds.txt)):

```
What if: Performing installation for "[Active Directory Domain Services] Active Directory Domain Services".
What if: Performing installation for "[Remote Server Administration Tools] Active Directory module for Windows PowerShell".
What if: Performing installation for "[Group Policy Management] Group Policy Management".
...
True    Maybe          Success        {Active Directory Domain Services, Active ...
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| Los clones a veces no encontraban el dominio | Había un DNS externo de secundario y Windows lo usaba a ratos | Solo el DNS del DC en los miembros; el DC reenvía hacia fuera |
| `virsh snapshot-create-as` fallaba con la VM encendida | UEFI con NVRAM en formato raw: libvirt no admite instantáneas en caliente | Instantáneas `fin-mNN` siempre **con la VM apagada** |
| La instalación de Windows 11 se quedaba en «Press any key to boot from CD» | El arranque desde la ISO espera una tecla y no hay nadie delante | `crear-cli.sh` envía espacios por `virsh send-key` durante 15 s (no más: después un espacio pulsaría «Cancel» en el instalador) |
| Las tildes salían como `�` en las salidas | La consola de PowerShell 5.1 no escribe en UTF-8 por defecto | `ps.sh` fija `[Console]::OutputEncoding` a UTF-8 antes de cada comando |
| `ps.sh` fallaba con Hyper-V anidado en marcha | El agente QEMU tardaba más de 5 s en responder con la VM cargada | Hasta 6 reintentos con un timeout de 30 s |
| La primera orden a un clon recién creado se perdía | El primer arranque tras sysprep reinicia una vez (fase *specialize*) | `crear-vm.sh` espera al agente y reintenta hasta que acepta la orden |

## Lo aprendido

- **Ediciones:** Standard y Datacenter tienen el mismo código. Cambian los derechos de virtualización y
  funciones como S2D, Storage Replica sin límites o las shielded VMs. Una Evaluation se pasa a retail con
  `DISM /Set-Edition`, sin reinstalar.
- `.internal` está reservado por ICANN desde 2024 para redes privadas. Por eso es mejor que `.local`
  (choca con mDNS) o que un TLD inventado que alguien puede registrar.
- Una plantilla con sysprep y clones enlazados evita repetir la instalación de 25 minutos en cada servidor:
  el clon solo guarda lo que cambia respecto a la plantilla.

**Siguiente:** [m02 · Domain controllers](../m02/): DC1 se promueve a primer DC del bosque
`techsystems.internal`.
