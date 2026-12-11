# m10 · Almacenamiento

**Objetivo:** cubrir el almacenamiento de Windows Server de abajo arriba: discos y volúmenes, Storage Spaces,
deduplicación, BitLocker, Storage Replica, iSCSI y, sobre ello, un **failover cluster** con CSV y **Storage
Spaces Direct** (S2D). Los discos son virtuales (qcow2 de KVM), así que algunas averías se provocan sacando un
disco en caliente.

## Qué se montó

Un guion, [`practica-m10.sh`](practica-m10.sh), con las fases `discos`, `spaces`, `dedup`, `bitlocker`,
`replica`, `iscsi`, `cluster` y `s2d`.

1. **Discos y volúmenes**: MBR y GPT, MBR a GPT, ampliar y reducir, ReFS con integrity streams, mount point,
   VHDX como disco y `Repair-Volume`.
2. **Storage Spaces** en SRV1: pool `Pool1` con discos de 16 GB y tres virtual disks: `Rapido` (Simple, thin),
   `Paridad` (Parity) y `Espejo` (Mirror). Se saca un disco y se repara el pool con otro nuevo.
3. **Deduplicación**: NTFS clásica en `Q:` y ReFS dedup (nuevo en WS2025) en `M:`.
4. **BitLocker** en un volumen de datos con la clave de recuperación guardada en AD, y GPO para permitirlo.
5. **Storage Replica**: `Test-SRTopology`, `New-SRPartnership` entre SRV1 y SRV2 (`G:` y `L:`), cambio de sentido.
6. **iSCSI**: DC2 como target (`CLU1` con tres LUN: `Testigo`, `Archivos`, `VMs`) y SRV1 y SRV2 como initiators.
7. **Failover cluster `CLU1`** (SRV1 y SRV2, `192.168.80.30`): CSV `VMs`, rol File Server `FS-CLU1`, una VM
   altamente disponible (`VMHA01`), live migration, un apagón real de un nodo y un file share witness.
8. **S2D**: se deshace `Pool1`, se activa S2D y se crea el volumen `Vol-S2D`, con modo mantenimiento.

## Esquemas

![De los discos al volumen: las capas de Storage Spaces con Simple, Mirror y Parity](img/m10-capas-storage.svg)

*De los discos al volumen: las capas de Storage Spaces con Simple, Mirror y Parity*

![El clúster CLU1: iSCSI de DC2, CSV, witness y el apagón de SRV2 con sus dos relojes](img/m10-cluster-clu1.svg)

*El clúster CLU1: iSCSI de DC2, CSV, witness y el apagón de SRV2 con sus dos relojes*

![Storage Spaces Direct: discos locales, un pool y una copia por nodo](img/m10-s2d-nodos.svg)

*Storage Spaces Direct: discos locales, un pool y una copia por nodo*

## Capturas

![Failover Cluster Manager: CLU1 con 2 nodos, 4 roles y el file share witness en `\\DC1\Testigo-CLU1`.](capturas/cluster-resumen.png)

*Failover Cluster Manager: CLU1 con 2 nodos, 4 roles y el file share witness en `\\DC1\Testigo-CLU1`.*

![Roles del clúster: el file server FS-CLU1 en SRV1 y la VM de alta disponibilidad VMHA01 en SRV2.](capturas/cluster-roles.png)

*Roles del clúster: el file server FS-CLU1 en SRV1 y la VM de alta disponibilidad VMHA01 en SRV2.*

## Salidas reales

Tres virtual disks con protección distinta sobre el mismo pool
([`salidas/14-virtual-disks.txt`](salidas/14-virtual-disks.txt)):

```
FriendlyName ResiliencySettingName ProvisioningType NumberOfDataCopies NumberOfColumns PhysicalDiskRedundancy  GB EnPoolGB
------------ --------------------- ---------------- ------------------ --------------- ----------------------  -- -------
Espejo       Mirror                Fixed                             2               2                      1   8  16,5
Paridad      Parity                Fixed                             1               3                      1   8  14,5
Rapido       Simple                Thin                              1               4                      0 100       4
```

Deduplicación NTFS: 1848 ficheros optimizados y un 57 % de ahorro ([`salidas/25-dedup-optimizar.txt`](salidas/25-dedup-optimizar.txt)):

```
OptimizedFilesCount           : 1848
SavedGB                       : 0,52
Volume SavingsRate SavedGB
------ ----------- -------
Q:              57    0,52
```

Un apagón real de SRV2 (`virsh destroy`): los roles de archivos pasan en segundos, pero `VMHA01` espera los 240 s
de `ResiliencyDefaultPeriod` ([`salidas/62b-cuando-se-movio-la-vm.txt`](salidas/62b-cuando-se-movio-la-vm.txt)):

```
08/12/2026 23:31:44 1135 Cluster node 'SRV2' was removed from the active failover cluster membership. ...
08/12/2026 23:31:44 1681 Virtual machines on node 'SRV2' have entered an unmonitored state. ...
08/12/2026 23:31:44 1673 Cluster node 'SRV2' has entered the isolated state.
08/12/2026 23:35:44 1682 Virtual machine 'VMHA01' which was unmonitored on the isolated node ...
```

El volumen de S2D: two-way mirror, una copia por nodo ([`salidas/71-volumen-s2d.txt`](salidas/71-volumen-s2d.txt)):

```
ResiliencySettingName  : Mirror
NumberOfDataCopies     : 2
PhysicalDiskRedundancy : 1
FaultDomainAwareness   : StorageScaleUnit
...
Cluster Virtual Disk (Vol-S2D) Online SRV2      C:\ClusterStorage\Vol-S2D
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| `Remove-PhysicalDisk` del disco perdido se quedó en 85 % más de 20 minutos (y los repair jobs salen `Suspended`) | `Rapido` es Simple: no hay de dónde reconstruir sus slabs y bloquea la retirada. Los repair jobs esperan turno, se hacen de uno en uno | Borrar antes `Rapido` ([salida 20](salidas/20-quitar-disco-roto.txt)) y esperar a que todos los `*-Repair` estén `Completed` |
| `New-VirtualDisk` con `-StorageTiers` falla con «Not Supported / insufficient eligible resources» | Causa sin aclarar: pasa con `MediaType` SSD/HDD puesto a mano, incluso con un tier de 1 GB, mientras un mirror normal sí se crea | Los tiers quedan solo en teoría |
| `Test-SRTopology` da «ResultPath C:\SRTest not found» y, ya con la carpeta, «The network name cannot be found» ([salida 38](salidas/38-test-srtopology.txt), [38b](salidas/38b-test-srtopology.txt)) | La carpeta de resultados tiene que existir. En SRV2 no existían los shares administrativos `G$` y `L$` (los volúmenes se crearon después de arrancar el servicio de shares) | `Restart-Service LanmanServer` ([salida 38c](salidas/38c-shares-srv2.txt)) y repetir ([38d](salidas/38d-test-srtopology-ok.txt)) |
| Al quitar la partnership justo después de escribir en el origen, el destino tenía el fichero con su tamaño pero los bytes nuevos a cero | La escritura seguía en la caché del origen: SR replica bloques de disco | `Write-VolumeCache -DriveLetter G` y `NumOfBytesRemaining 0` antes de cambiar el sentido o quitar ([salida 41](salidas/41-cambiar-sentido.txt)) |
| `Backup-BitLockerKeyProtector` a AD falla: «Group policy does not permit the storage of recovery information to Active Directory» ([salida 30](salidas/30-recovery-en-ad.txt)) | Sin GPO, BitLocker no guarda la clave en AD | GPO de recuperación de unidades fijas ([salida 30b](salidas/30b-gpo-bitlocker.txt)); la clave queda en `msFVE-RecoveryInformation` ([salida 31](salidas/31-recovery-visto-en-dc.txt)) |
| El rol `FS-CLU1` no sube: evento 1194, «failed to create its associated computer object» ([salida 55b](salidas/55b-evento-1194.txt)) | `CLU1$` no tenía *Create Computer Objects* en `OU=Servidores` | `dsacls ... /G "TECHSYSTEMS\CLU1$:CC;computer"` ([salida 55c](salidas/55c-permiso-cno.txt)) y `Start-ClusterGroup` ([salida 55d](salidas/55d-rol-online.txt)). En PowerShell hay que escribir `` CLU1`$ `` |
| `Enable-ClusterStorageSpacesDirect` falla con «has unsupported media type» ([salida 70](salidas/70-enable-s2d.txt)) | Los discos virtuales salen con `MediaType Unspecified` y S2D solo admite SSD o HDD | Volver a presentar los discos con `rotation_rate=1` para que sean SSD ([salida 70b](salidas/70b-discos-como-ssd.txt), [70c](salidas/70c-ahora-son-ssd.txt)) |

## Lo aprendido

- **Capas de Storage Spaces:** physical disk, pool, virtual disk y volume. Un Simple no se repara y bloquea
  la retirada de discos. Mínimos: Simple 1 disco, two-way mirror 2, parity 3.
- **Dedup:** `MinimumFileAgeDays` vale 3 por defecto, así que hay que bajarlo para probarla. Con ReFS dedup en el
  lab el espacio libre de `M:` no cambió tras el job: no se afirma más de lo que se vio.
- **Storage Replica** replica bloques, no ficheros: el destino no se monta mientras replica. Antes de cambiar de
  sentido hay que volcar la caché. En Standard solo hay una partnership.
- **Cluster:** el CNO (`CLU1$`) crea los VCO de cada rol y necesita permisos en la OU. Los roles de archivos se
  recuperan en segundos y las VMs tardan 240 s (`AlwaysIsolate`). `AutoFailbackType 0`: no vuelven solos.
- **S2D** necesita discos sin particiones de tipo SSD o HDD. Con dos nodos, los volúmenes son two-way mirror y
  el mantenimiento se hace con drain y maintenance mode.

**Siguiente:** [m11 · Servicios de archivos](../m11/): shares y permisos efectivos, SMB, SMB over QUIC, FSRM,
DFS-N y DFS-R.
