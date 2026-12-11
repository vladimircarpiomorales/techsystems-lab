# m11 · Servicios de archivos

**Objetivo:** montar y probar los servicios de archivos de TechSystems en SRV1 y SRV2: shares con permisos NTFS y
de share combinados, Access-Based Enumeration, firma y cifrado SMB, **SMB over QUIC**, cuotas y filtros con FSRM,
y un namespace DFS con replicación. Cada permiso se comprueba entrando como un usuario real desde el cliente.

## Qué se montó

Un guion, [`practica-m11.sh`](practica-m11.sh), con las fases `preparar`, `shares`, `smb`, `quic`, `fsrm`,
`dfsn`, `dfsr` y `extras`.

1. **Volumen `E:` «Datos»** de 20 GB en SRV1 y SRV2, con `E:\Compartido\{Contabilidad, Departamentos, Marketing,
   Plantillas}`. Permisos con el modelo AGDLP del m04 (`GG-Contabilidad`, `DL-Contabilidad-RW`...).
2. **Shares**: permisos efectivos, *Deny* explícito, ABE en `Departamentos`, copiar frente a mover y shares
   ocultos. Se ve la sesión SMB con `Get-SmbSession`.
3. **SMB**: firma, cifrado en `Contabilidad`, dialectos (cliente SMB 3.0 contra servidor con mínimo 3.1.1), el
   limitador de autenticación y `BlockNTLM`.
4. **SMB over QUIC** en SRV1: certificado autofirmado, `New-SmbServerCertificateMapping`, UDP 443, puerto
   alternativo y control de acceso de clientes con certificado de cliente.
5. **FSRM** en SRV1: cuotas (dura, blanda y auto apply), file screens activo y pasivo, clasificación y una
   tarea de caducidad que mueve ficheros a `E:\Archivo`, e informes.
6. **DFS Namespaces**: raíz de dominio `\\techsystems.internal\Empresa` con SRV1 y SRV2, carpetas `Contabilidad` y
   `Plantillas`, failover de targets, prioridad de referral y ABE.
7. **DFS Replication**: grupo `RG-Plantillas` entre SRV1 (primary) y SRV2 (solo lectura), conflictos y un informe
   de salud.
8. **Shadow copies** de `E:` y restauración del fichero `balance.txt` desde la sombra.

## Esquemas

![Permiso efectivo por red: se cruzan share y NTFS y gana el más restrictivo](img/m11-permisos-efectivos.svg)

*Permiso efectivo por red: se cruzan share y NTFS y gana el más restrictivo*

![SMB sobre TCP 445 frente a SMB over QUIC](img/m11-smb-quic.svg)

*SMB sobre TCP 445 frente a SMB over QUIC*

![DFS-N elige a quién vas; DFS-R mantiene las copias iguales](img/m11-dfs-namespace-replica.svg)

*DFS-N elige a quién vas; DFS-R mantiene las copias iguales*

## Capturas

![DFS Management: el namespace de dominio `\\techsystems.internal\Empresa` con las carpetas Contabilidad y Plantillas.](capturas/dfs-namespace.png)

*DFS Management: el namespace de dominio `\\techsystems.internal\Empresa` con las carpetas Contabilidad y Plantillas.*

![La carpeta Plantillas con dos folder targets, en SRV1 y en SRV2, ambos en el site Madrid.](capturas/dfs-plantillas.png)

*La carpeta Plantillas con dos folder targets, en SRV1 y en SRV2, ambos en el site Madrid.*

## Salidas reales

Firma y cifrado SMB: el share cifrado no necesita firma, porque el cifrado ya da integridad
([`salidas/25-conexion-cifrada.txt`](salidas/25-conexion-cifrada.txt)):

```
ServerName ShareName     Dialect Signed Encrypted
---------- ---------     ------- ------ ---------
srv1       Contabilidad  3.1.1    False      True
srv1       Departamentos 3.1.1     True     False
```

SMB over QUIC con certificado de cliente ([`salidas/47-con-cert-cliente.txt`](salidas/47-con-cert-cliente.txt)):
la conexión sale por el puerto 443.

```
Status RemotePath
------ ----------
    OK \\srv1.techsystems.internal\Departamentos
...
30832 The SMB connection was successfully established. | Server name: srv1.techsystems.internal | Server socket address: 192.168.80.21:443
```

Cuota dura de 50 MB: el cliente ve como espacio libre lo que queda de cuota
([`salidas/53-cliente-ve-la-cuota.txt`](salidas/53-cliente-ve-la-cuota.txt)):

```
               1 File(s)     46.137.344 bytes
               2 Dir(s)       6.287.360 bytes free
--- escribir 10 MB más:
Exception calling "WriteAllBytes" with "2" argument(s): "There is not enough space on the disk.
```

ABE en el namespace DFS: cada usuario ve solo lo que puede abrir
([`salidas/72-abe-cliente.txt`](salidas/72-abe-cliente.txt)):

```
--- lromero ve:
Contabilidad
Plantillas
--- portega ve:
Plantillas
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| El disco nuevo de SRV1 y SRV2 no aparece en `Get-Disk` y sale en `Get-PhysicalDisk` como `CanPool True` | Con S2D activo, el storage bus del clúster se apropia de cualquier disco SCSI nuevo, aunque `AutoPool.Enabled` esté en False ([salida 01](salidas/01-autopool-off.txt)) | Enchufar el disco como virtio-blk (`vdc`), que S2D no considera apto ([salida 02](salidas/02-discos-datos.txt)) |
| Tras activar ABE, `lromero` y `portega` seguían viendo todas las carpetas | `net use * /delete` no cierra la sesión SMB, y `FolderEnumerationMode` solo vale para conexiones nuevas | `Close-SmbSession` en SRV1 ([salida 16](salidas/16-abe.txt), [17](salidas/17-con-abe.txt)) |
| `Set-SmbClientConfiguration -Smb2DialectMax None` deja al cliente sin conectar a nada por SMB2: «System error 64» ([salida 28](salidas/28-trampa-none.txt)) | Escribe `MaxSmb2Dialect = 65536` en el registro | `Remove-ItemProperty ... MaxSmb2Dialect` y reiniciar `LanmanWorkstation` ([salida 28c](salidas/28c-arreglo-cliente.txt)) |
| `New-SmbServerAlternativePort -TransportType TCP` da error de enum | En Windows Server 2025 solo admite `QUIC` ([salida 31](salidas/31-puerto-alternativo-tcp.txt)) | Usar QUIC con `-EnableInstances Default -Force` |
| Una tarea de caducidad de FSRM por fecha (`File.DateLastModified` y otras) da «0x80070057, The parameter is incorrect» | Causa sin aclarar: falla en todas las combinaciones probadas | Se usa una condición de clasificación (`Confidencial = 1`): la expiración mueve el fichero a `E:\Archivo` ([salida 62](salidas/62-tarea-caducidad.txt)). La caducidad por antigüedad queda solo en teoría |
| Las Previous Versions por SMB (`@GMT-...`) no funcionan, ni desde CLI ni desde el propio SRV1 | Causa sin aclarar, aun probando hora local y UTC y una segunda copia | Restaurar como administrador montando la shadow copy con `mklink /d` y copiando el fichero ([salida 82](salidas/82-restaurar-de-la-sombra.txt)) |

## Lo aprendido

- **Permisos efectivos:** gana lo más restrictivo entre el share y NTFS, y un *Deny* explícito gana al *Modify* del
  grupo. Mover dentro del mismo volumen conserva los permisos. Copiar hereda los del destino.
- **SMB:** el cifrado de un share da también integridad, por eso `Signed` sale en False. Con `BlockNTLM`, por IP
  falla con el error 1937 y por nombre (Kerberos) entra. El cliente prueba TCP 445 y QUIC 443 a la vez, y si el 445
  está bloqueado se conecta por QUIC.
- **FSRM:** una cuota dura corta la escritura (error 112) y escribe el evento 12325 al llegar al umbral. Un file
  screen activo bloquea también el renombrado `informe.docx` a `.mp3`. El pasivo solo registra el evento.
- **DFS-N y DFS-R:** el namespace se sirve por referrals con TTL y prioridad. En DFS-R el miembro no primario pierde
  lo que no coincide (va a `PreExisting`) y, ante un conflicto, gana la última escritura.

**Siguiente:** [m12 · Seguridad del sistema](../m12/): firewall e IPsec, Windows LAPS, App Control, Credential
Guard y el baseline de OSConfig.
