# TechSystems Lab · Windows Server 2025 y Active Directory

> **English summary:** a home lab that builds, breaks and fixes the Windows Server 2025 infrastructure of a
> fictional company (*TechSystems*). Five VMs on KVM/libvirt are installed unattended. The project covers
> Active Directory with two sites and an RODC, Group Policy, DNS, DHCP failover, PowerShell remoting and JEA,
> nested Hyper-V, Storage Spaces Direct, a failover cluster, SMB over QUIC, DFS, LAPS, Kerberos hardening and
> authoritative AD restores. Every lab is a script whose real output is saved, and every real failure found
> along the way is written down with its fix.

Laboratorio propio para preparar el examen **AZ-802: Administering Windows Server** (Microsoft Certified:
Windows Server Administrator Associate). Lo más importante no es el temario, sino que **todo se ha montado
de verdad**: cada práctica es un guion que se ejecuta contra las VMs y guarda su salida real. Cuando algo
falla, se investiga y se apunta la causa (ver [Averías reales](#averías-reales-y-cómo-se-resolvieron)).

## La empresa

**TechSystems** es una empresa ficticia que crece módulo a módulo. Empieza con un servidor en
`WORKGROUP`; después tiene dominio, abre una segunda sede, añade servidores de archivos y un clúster, endurece
su seguridad y, al final, se extiende a Azure.

- Dominio de AD: `techsystems.internal` (NetBIOS `TECHSYSTEMS`). Se usa `.internal` porque ICANN lo
  reservó en 2024 para redes privadas.
- Sedes: **Madrid** (`192.168.80.0/24`) y **Valencia** (`192.168.90.0/24`).

![Red del lab: host KVM con NAT y las cinco VMs en 192.168.80.0/24](docs/img/lab.svg)

![Sites de AD: Madrid y Valencia unidos por un site link](docs/img/sites.svg)

| VM | Papel | IP |
|---|---|---|
| DC1 | Primer domain controller: AD DS, DNS, DHCP, PDC emulator | 192.168.80.10 |
| DC2 | Segundo DC (FSMO, replicación, DHCP failover, iSCSI target) | 192.168.80.11 |
| SRV1 | Servidor miembro: archivos, FSRM, DFS, SMB over QUIC, Hyper-V, nodo del clúster | 192.168.80.21 |
| SRV2 | Servidor miembro: Hyper-V anidado, Storage Replica, nodo del clúster | 192.168.80.22 |
| CLI | Cliente Windows 11 Enterprise unido al dominio | 192.168.80.50 / DHCP |

## Así se ve

| | |
|---|---|
| ![Las 20 GPO del lab en Group Policy Management](modulos/m05/capturas/gpmc-gpos.png) | ![Clúster CLU1 en Failover Cluster Manager](modulos/m10/capturas/cluster-resumen.png) |
| *Las 20 GPO del dominio (m05)* | *Clúster CLU1 con file share witness (m10)* |
| ![Zonas DNS con DNSSEC](modulos/m06/capturas/dns-zonas.png) | ![Silo de autenticación Tier 0](modulos/m13/capturas/silo-tier0.png) |
| *Zonas DNS, una firmada con DNSSEC (m06)* | *Silo Tier 0 en modo enforce (m13)* |

Cada módulo tiene sus **esquemas**, **capturas** y **salidas reales** en su README.

## Qué hay montado

| Módulo | Qué se monta y se prueba | Estado |
|---|---|---|
| [m01](modulos/m01/) Base y lab | Instalación desatendida, sysprep, linked clones, PowerShell en las VMs por el agente QEMU | ✅ |
| [m02](modulos/m02/) Domain controllers | Bosque nuevo, segundo DC, replicación, roles FSMO (transferir y devolver), cuenta de RODC preparada (*staged*) y su PRP | ✅ |
| [m03](modulos/m03/) Sites y bosques | Sites Madrid/Valencia, site links, `repadmin`, forest trust con un segundo bosque | ✅ |
| [m04](modulos/m04/) Usuarios y grupos | OUs, AGDLP, gMSA, dMSA (nuevo en 2025), delegación con `dsacls` | ✅ |
| [m05](modulos/m05/) Group Policy | 45 pasos: herencia, block/enforce, filtros WMI y de seguridad, preferences, loopback | ✅ |
| [m06](modulos/m06/) DNS | Zonas integradas en AD, stub, conditional forwarders, DNS policies y zone scopes, DNSSEC, scavenging | ✅ |
| [m07](modulos/m07/) DHCP | Scopes, reservas, opciones, **DHCP failover** (load balance y hot standby) | ✅ |
| [m08](modulos/m08/) Gestión remota | Windows Admin Center, PowerShell remoting, double hop, **JEA**, OpenSSH | ✅ |
| [m09](modulos/m09/) Hyper-V | Hyper-V **anidado**, PowerShell Direct, checkpoints, VHDX, SET, export/import, Move-VM, **Hyper-V Replica** con failover y failback | ✅ |
| [m10](modulos/m10/) Almacenamiento | Storage Spaces, dedup, BitLocker por GPO, Storage Replica, iSCSI, **failover cluster** y **S2D** | ✅ |
| [m11](modulos/m11/) Servicios de archivos | Shares y permisos efectivos, ABE, SMB signing/encryption, **SMB over QUIC**, FSRM, DFS-N y DFS-R | ✅ |
| [m12](modulos/m12/) Seguridad del sistema | Firewall e IPsec, **Windows LAPS**, App Control, Credential Guard, baseline de OSConfig | ✅ |
| [m13](modulos/m13/) Seguridad de AD | FGPP, Protected Users, AdminSDHolder, **authentication policy silos (Tier 0)**, PAM, NTLM bloqueado | ✅ |
| [m14](modulos/m14/) Troubleshooting | PerfMon, WEC, `pktmon`, hora, **AD Recycle Bin**, **DSRM y restauración autoritativa**, secure channel, replicación | ✅ |
| m15 Azure Arc | Arc, Update Manager, Azure Monitor, Defender for Servers | ⏳ teoría lista, lab pendiente |
| m16 Windows Server en Azure | VMs, VNets, DC en Azure, DNS híbrido, Azure Files y File Sync | ⏳ teoría lista, lab pendiente |

## Averías reales y cómo se resolvieron

Fallos que aparecieron al montar el lab de verdad. Cada uno está explicado en el README de su módulo.

- **GPO:** un filtro WMI con la consulta mal escrita no solo falla en su GPO: **bloquea el procesamiento de
  todas** (evento 1065). `Set-GPPrefRegistryValue` se come el último carácter del valor. *(m05)*
- **DNS:** DC2 tarda hasta **180 s** (polling interval de AD) en ver una zona nueva. Los zone scopes se
  replican por AD, pero las DNS policies no. *(m06)*
- **DHCP:** `Add-DhcpServerv4Failover` sin `-Force` **se queda colgado** esperando confirmación. Las opciones
  de servidor **no** se replican por el failover. *(m07)*
- **Gestión remota:** con TrustedHosts y sin `-Credential` la conexión va por **NTLM**. JEA quita `-PassThru`
  y rechaza bloques de varias líneas. *(m08)*
- **Hyper-V:** si el disco padre es de solo lectura, `Export-VM` falla. `Move-VM` no se lleva el disco padre.
  Con la regla SMB-In desactivada, la migración no funciona. *(m09)*
- **Almacenamiento:** con S2D activo, el clúster **se apropia de cualquier disco SCSI nuevo** (solución: usar
  virtio-blk para los discos que no sean del pool). Los discos virtuales se presentan como SSD
  (`rotation_rate=1`) para que S2D los acepte. *(m10, m11)*
- **SMB:** `-Smb2DialectMax None` equivale a 65536 y **rompe el cliente**. Con el 445 bloqueado, el cliente
  pasa solo a **SMB over QUIC**. `net use /delete` no cierra la sesión SMB, así que ABE solo se aplica en
  conexiones nuevas. *(m11)*
- **Seguridad:** la regla de Hyper-V Replica abría el puerto 80. El quick mode de IPsec por defecto solo
  firma, no cifra. **App Control en modo enforce dejó la VM sin agente de gestión**; se recuperó por
  remoting desde DC1. *(m12)*
- **AD:** `Set-ADDefaultDomainPasswordPolicy` reescribe la Default Domain Policy. Repetir la misma clave
  errónea no suma `badPwdCount`. Una cuenta de servicio con SPN recibe tickets **RC4** por defecto en
  WS2025. *(m13)*
- **Troubleshooting:** `wecutil` sin `/tp:5985` intenta el puerto 80 aunque WinRM escuche en el 5985
  (`pktmon` solo veía SYN al 80). `Test-ComputerSecureChannel` dice `True` mientras `nltest /sc_verify` da
  `0x56`. Lo borrado **antes** de activar la Recycle Bin ya no se puede recuperar con `Restore-ADObject`.
  *(m14)*

## Cómo está hecho

- **Host:** Debian con KVM/libvirt. Las VMs llevan UEFI con Secure Boot, vTPM y el agente QEMU.
- **Infraestructura como código** ([infra/](infra/)):
  - `crear-plantilla.sh`: instala Windows Server 2025 Datacenter **sin intervención** (`autounattend.xml`) y
    lo generaliza con sysprep.
  - `crear-vm.sh`: crea cada servidor como **linked clone** de la plantilla y le pone nombre, IP y DNS sin
    abrir la consola.
  - `crear-cli.sh`: instala el cliente Windows 11 Enterprise.
  - `ps.sh`: ejecuta PowerShell dentro de cualquier VM a través del agente QEMU y devuelve la salida real.
    No necesita red ni RDP, y sirve incluso con el firewall cerrado.
- **Cada módulo** tiene un `practica-mNN.sh` con pasos numerados. Se puede repetir un paso suelto y la salida
  queda en `salidas/`.
- Una **instantánea** al acabar cada módulo (`fin-m01` … `fin-m14`) permite volver a cualquier punto.

### Reproducirlo

La guía completa, con requisitos, ISOs, orden de los módulos, instantáneas y problemas típicos, está en **[docs/GUIA-MONTAJE.md](docs/GUIA-MONTAJE.md)**. Resumen:

Necesitas un Linux con KVM, virtualización anidada (para Hyper-V), unos 32 GB de RAM para tener todo
encendido y las ISO de evaluación gratuitas de Microsoft (Windows Server 2025 y Windows 11 Enterprise) y de
[virtio-win](https://github.com/virtio-win/virtio-win-pkg-scripts).

```bash
export LAB_DIR=/var/lib/libvirt/images      # discos e ISOs
cd infra
./crear-plantilla.sh                         # ~25 min, se apaga sola
./crear-vm.sh az802-dc1 192.168.80.10 3072
bash ../modulos/m02/practica-dc1.sh          # y así módulo a módulo
```

## Avisos

- **Las contraseñas de los guiones son de laboratorio** (`Pa55w.rd`, la de los cursos oficiales de
  Microsoft). Es una red aislada sin nada real. No las reutilices.
- Licencias **Evaluation** de Microsoft: 180 días para Windows Server y 90 para Windows 11.
- TechSystems, sus empleados y sus datos son inventados.

## Autor

**Vladimir Carpio**: técnico de sistemas en Madrid, con experiencia en Linux y redes, que ahora se
especializa en Windows Server y Azure.
