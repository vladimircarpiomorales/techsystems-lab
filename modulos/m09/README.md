# m09 · Hyper-V

**Objetivo:** montar Hyper-V dentro del lab, que ya corre sobre KVM (virtualización anidada). Se crean switches,
VMs desde un VHDX con differencing disks, se administran por PowerShell Direct, se prueban checkpoints y
export/import, y se protegen y mueven las VMs entre SRV2 y SRV1 con Hyper-V Replica y live migration.

## Qué se montó

Un guion, [`practica-m09.sh`](practica-m09.sh), con las fases `host`, `switches`, `invitadas`, `direct`,
`discos`, `checkpoints`, `replica` y `migracion`.

1. **Hyper-V anidado en SRV2** (12 GB, 4 vCPU, CPU `host-passthrough` en KVM, 3 NICs): rol instalado y rutas
   por defecto en `C:\Hyper-V`. Después también en **SRV1** (6 GB, switch Externo, disco `V:`).
2. **Switches**: `Externo`, `Interno` y `Privado`. Se prueba que un **LBFO team no se puede enlazar a un virtual
   switch** y se crea un **SET** (`Switch Embedded Teaming`) con dos NICs.
3. **VMs**: un VHDX base generado desde `install.wim` (`ws2025-core.vhdx`) y dos VMs, `WEB01` y `APP01`, con
   **differencing disks** hijos de esa base. Dynamic memory, cambios en caliente y resource metering.
4. **PowerShell Direct** (`Invoke-Command -VMName`), que funciona sin red. Integration services y
   `Copy-VMFile`.
5. **Discos**: redimensionar en línea, fijo, dinámico, `Convert-VHD`, cadenas de differencing con `Merge-VHD` y
   VHD Set.
6. **Checkpoints** (Standard y Production), borrado y merge, **export/import** con y sin copia.
7. **Hyper-V Replica** de `WEB01` entre SRV2 y SRV1: replicación inicial, test failover, planned failover,
   reverse y **failback**.
8. **Migración**: `Compare-VM`, `Move-VM` con almacenamiento, storage migration y live migration de `APP01`.

## Esquemas

![Los tres tipos de virtual switch y el SET de SRV2: quién habla con quién, qué NIC físicas usa cada uno y qué diferencia hay entre LBFO y SET](img/switches-set.svg)

*Los tres tipos de virtual switch y el SET de SRV2: quién habla con quién, qué NIC físicas usa cada uno y qué diferencia hay entre LBFO y SET*

![La cadena de discos de WEB01: la base de solo lectura, el diferencial WEB01.vhdx, los .avhdx de cada checkpoint, y qué hace cada operación (merge, export)](img/cadena-discos.svg)

*La cadena de discos de WEB01: la base de solo lectura, el diferencial WEB01.vhdx, los .avhdx de cada checkpoint, y qué hace cada operación (merge, export)*

![Hyper-V Replica y live migration entre SRV2 y SRV1: qué viaja, por qué puerto y qué pierdes](img/replica-migracion.svg)

*Hyper-V Replica y live migration entre SRV2 y SRV1: qué viaja, por qué puerto y qué pierdes*

## Capturas

![Hyper-V Manager conectado a SRV2 (Hyper-V anidado): VMHA01 en marcha y marcada como Clustered.](capturas/hyperv-srv2.png)

*Hyper-V Manager conectado a SRV2 (Hyper-V anidado): VMHA01 en marcha y marcada como Clustered.*

## Salidas reales

SRV2 es una VM de KVM con Hyper-V dentro: nested activado en el host y CPU en passthrough
([`salidas/01-nested-en-kvm.txt`](salidas/01-nested-en-kvm.txt)):

```
Y
vmx
  <memory unit='KiB'>12582912</memory>
  <vcpu placement='static'>4</vcpu>
  <cpu mode='host-passthrough' check='none' migratable='on'/>
```

PowerShell Direct sigue respondiendo con la vNIC desconectada
([`salidas/13-powershell-direct.txt`](salidas/13-powershell-direct.txt)):

```
VMName SwitchName Connected Status
------ ---------- --------- ------
WEB01                 False {Ok}
Sigo contestando sin red: WIN-KBG8MT1QSS4
False
```

Tras el failback, `WEB01` está otra vez en SRV2 como primaria
([`salidas/49-failback.txt`](salidas/49-failback.txt)):

```
VMName       State Health    Mode PrimaryServer             ReplicaServer
------       ----- ------    ---- -------------             -------------
WEB01  Replicating Normal Primary SRV2.techsystems.internal SRV1.techsystems.internal
```

Live migration de `APP01` de SRV1 a SRV2 sin reiniciar: la hora de arranque del invitado no cambia
([`salidas/62-vuelta-a-srv2.txt`](salidas/62-vuelta-a-srv2.txt)):

```
Arranque dentro de APP01 antes: 12/08/2026 18:53:33
...
Move-VM tardó 26 s
Arranque dentro de APP01 después (en SRV2): 12/08/2026 18:53:33
VMs en SRV1: 0
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| `Export-VM` falla con «Access is denied» (0x80070005) ([salida 35](salidas/35-export-import.txt)) | El disco padre `ws2025-core.vhdx` tiene el atributo de solo lectura | Quitar `IsReadOnly` antes de exportar y volver a ponerlo |
| `Move-VM` falla con «The virtual machine 'APP01' is not compatible with physical computer 'SRV1'» y «Could not find Ethernet switch 'SET'» ([salida 53](salidas/53-compare-vm.txt), [56](salidas/56-move-vm-sin-delegacion.txt)) | El destino no tiene el switch al que está conectada la vNIC. Además, el differencing disk necesita su padre | `Compare-VM` y conectar la vNIC del informe al switch de SRV1; copiar el padre a la misma ruta en el destino ([salida 57](salidas/57-padre-en-destino.txt)) |
| `Move-VM` falla con «Failed to create folder ... The network path was not found» (0x80070035) ([salida 54](salidas/54-move-vm-directo.txt)) | La regla `File and Printer Sharing (SMB-In)` de SRV1 estaba desactivada | `Enable-NetFirewallRule` ([salida 55](salidas/55-smb-en-srv1.txt)) |
| `Set-VMReplication -Reverse` falla: «Hyper-V cannot connect to the specified Replica server 'SRV2'» ([salida 44](salidas/44-planned-failover.txt)) | SRV2 aún no estaba habilitado como Replica server (puerto 80, Kerberos) | `Set-VMReplicationServer -ReplicationEnabled $true ...` y la regla `Hyper-V Replica HTTP Listener` en SRV2 ([salida 45](salidas/45-srv2-como-replica.txt)) |
| `Copy-VMFile` falla con «The device is not ready» (0x80070015) ([salida 17](salidas/17-copy-vmfile.txt)) | El integration service `Guest Service Interface` viene desactivado | `Enable-VMIntegrationService -Name "Guest Service Interface"` |
| SRV2 tiene pantallazos azules esporádicos 0x00020001 al arrancar (el HYPERVISOR_ERROR del Hyper-V anidado) | No consta una causa cerrada. Ya pasaba antes de este módulo con la virtualización basada en seguridad (VBS) anidada | No se resolvió. Los eventos (1001, 41, 6008) y los minidumps de SRV2 se revisan en el [m14](../m14/) |

## Lo aprendido

- **Nested:** KVM tiene que exponer la virtualización a la VM (`host-passthrough`). Dentro, Hyper-V se instala
  como un rol normal. Algunas opciones de CPU, como exponer las extensiones de virtualización, solo se cambian
  con la VM apagada.
- **LBFO frente a SET:** un team LBFO no se puede enlazar a un virtual switch. El SET crea el team dentro del
  switch. En el lab solo admite el modo `SwitchIndependent`.
- **PowerShell Direct** conecta al invitado por el bus de VMs: no necesita red ni que la VM esté en el dominio.
  `Copy-VMFile` necesita el integration service Guest Service Interface.
- **Differencing disks:** el padre queda de solo lectura y `Move-VM` no se lo lleva: hay que copiarlo al destino. `Merge-VHD`
  vuelca los cambios del hijo en el padre.
- **Replica y migración:** Hyper-V Replica usa HTTP 80 con Kerberos y necesita el servidor habilitado como
  Replica server. La live migration necesita SMB (445) abierto y que el destino tenga el switch de la vNIC.

**Siguiente:** [m10 · Almacenamiento](../m10/): Storage Spaces, deduplicación, BitLocker, Storage Replica, iSCSI, un
failover cluster y S2D.
