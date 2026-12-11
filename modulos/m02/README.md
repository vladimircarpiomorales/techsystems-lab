# m02 · Domain controllers

**Objetivo:** convertir DC1 en el primer domain controller del bosque `techsystems.internal`, añadir un segundo
DC (DC2), comprobar que replican y practicar los roles FSMO. Además se prepara (*staged*) la cuenta de un RODC y se
revisa su Password Replication Policy.

## Qué se montó

1. **Bosque nuevo con DC1** ([`practica-dc1.sh`](practica-dc1.sh)):
   - `Install-WindowsFeature AD-Domain-Services` instala el role. Todavía no hay dominio.
   - `Test-ADDSForestInstallation` ejecuta las comprobaciones previas sin tocar nada.
   - `Install-ADDSForest` crea `techsystems.internal` (NetBIOS `TECHSYSTEMS`) con nivel funcional **Win2025**
     de bosque y de dominio, e instala DNS.
2. **Comprobación de un DC sano**: dominio y bosque, servicios (NTDS, DNS, Netlogon, KDC, DFSR, W32Time, ADWS),
   shares SYSVOL y NETLOGON, zonas DNS integradas, registros SRV, `nltest /dsgetdc` y `dcdiag`.
3. **Segundo DC, DC2** ([`practica-dc2.sh`](practica-dc2.sh)): `Install-ADDSDomainController` con DNS, y después
   `repadmin /replsummary`, `/showrepl` y `/syncall` para ver la replicación. Los dos DC son catálogo global.
4. **FSMO**: transferencia del PDC emulator y del RID master de DC1 a DC2, con `Move-ADDirectoryServerOperationMasterRole`,
   comprobación con `netdom query fsmo` y vuelta atrás.
5. **RODC1 preparado (*staged*)**: `Add-ADDSReadOnlyDomainControllerAccount` crea la cuenta antes de tener el
   servidor. Se revisa su cuenta de equipo, sus grupos de Password Replication Policy (PRP) y su `krbtgt` propio.

## Esquemas

![TechSystems tras el módulo 2: un forest, un domain y tres DCs (DC1, DC2 y la cuenta RODC1 preparada)](img/forest-dcs.svg)

*TechSystems tras el módulo 2: un forest, un domain y tres DCs (DC1, DC2 y la cuenta RODC1 preparada)*

![Los cinco roles FSMO y cómo se mueven: transferencia ordenada entre DC1 y DC2, y seize cuando el titular no responde](img/fsmo.svg)

*Los cinco roles FSMO y cómo se mueven: transferencia ordenada entre DC1 y DC2, y seize cuando el titular no responde*

![Cómo trabaja un RODC con su PRP: el usuario inicia sesión, el RODC mira su caché, si no está pregunta al writable DC y la PRP decide si la guarda](img/rodc-prp.svg)

*Cómo trabaja un RODC con su PRP: el usuario inicia sesión, el RODC mira su caché, si no está pregunta al writable DC y la PRP decide si la guarda*

## Capturas

![OU Domain Controllers: DC1 (Madrid) y DC2 (Valencia) como Global Catalog; RODC1 como cuenta preparada (*Unoccupied DC account*) a la espera de promoverse.](capturas/domain-controllers.png)

*OU Domain Controllers: DC1 (Madrid) y DC2 (Valencia) como Global Catalog; RODC1 como cuenta preparada (*Unoccupied DC account*) a la espera de promoverse.*

## Salidas reales

El dominio recién creado, con todos los roles FSMO en DC1
([`salidas/05-addomain.txt`](salidas/05-addomain.txt)):

```
Name                 : techsystems
DNSRoot              : techsystems.internal
NetBIOSName          : TECHSYSTEMS
DomainMode           : Windows2025Domain
PDCEmulator          : DC1.techsystems.internal
RIDMaster            : DC1.techsystems.internal
InfrastructureMaster : DC1.techsystems.internal
```

Los dos DC y la replicación sin fallos ([`salidas/23-dcs.txt`](salidas/23-dcs.txt) y
[`salidas/24-replsummary.txt`](salidas/24-replsummary.txt)):

```
Name IPv4Address   Site                    IsGlobalCatalog IsReadOnly OperationMasterRoles
---- -----------   ----                    --------------- ---------- --------------------
DC1  192.168.80.10 Default-First-Site-Name            True      False {SchemaMaster, DomainNamingMaster, PDCEmulator...
DC2  192.168.80.11 Default-First-Site-Name            True      False {}
...
 DC1                       01m:45s    0 /   5    0
 DC2                       01m:45s    0 /   5    0
```

PDC emulator y RID master transferidos a DC2 ([`salidas/31-fsmo-despues.txt`](salidas/31-fsmo-despues.txt)):

```
Schema master               DC1.techsystems.internal
Domain naming master        DC1.techsystems.internal
PDC                         DC2.techsystems.internal
RID pool manager            DC2.techsystems.internal
Infrastructure master       DC1.techsystems.internal
```

La PRP del RODC: lo que puede cachear y lo que nunca cacheará
([`salidas/36-rodc-prp.txt`](salidas/36-rodc-prp.txt)):

```
Allowed RODC Password Replication Group
...
Denied RODC Password Replication Group
Account Operators
Server Operators
Backup Operators
Administrators
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| `repadmin /syncall` justo tras promover DC2 daba «The following server could not be reached (topology incomplete)» ([salida 26](salidas/26-syncall.txt)) | DC2 acababa de nacer y aún no estaba completo en la topología | Esperar unos minutos y repetir: después `repadmin /replsummary` salió con 0 fallos |
| `Move-ADDirectoryServerOperationMasterRole` fallaba con «Could not find attribute: 'dNSHostName'» ([salida 30a](salidas/30a-fsmo-error-sin-replicar.txt)) | A DC1 aún no le había llegado el atributo `dNSHostName` de DC2 | `repadmin /syncall DC2 /AdeP` desde DC2 antes de transferir |
| El mismo comando daba «Access is denied» ([salida 30c](salidas/30c-fsmo-error-sin-credencial.txt)) | El guion corre como SYSTEM (cuenta de equipo `DC1$`), que no es Domain Admin | Pasar `-Credential` de un administrador del dominio |
| `dcdiag /q` marcaba `failed test DFSREvent` y `SystemLog` en los dos DC ([salida 16](salidas/16-dcdiag.txt)) | Esos tests recogen eventos de error de las últimas 24 h, incluidos los de los primeros minutos tras la promoción (RID allocator `0x4102`, registro SRV de `_kpasswd` `0x168E`) | Se ignoran: los tests que importan, como `dcdiag /test:dns`, salen limpios (`exit=0`, [salida 17](salidas/17-dcdiag-test-dns.txt)) |

## Lo aprendido

- **Role no es promoción:** `Install-WindowsFeature` solo instala los binarios. Después se usa
  `Install-ADDSForest` (primer DC de un bosque), `Install-ADDSDomainController` (otro DC del mismo dominio) o
  `Install-ADDSDomain` (dominio hijo). Los `Test-ADDS…` ejecutan antes las mismas comprobaciones.
- **Transfer o seize:** con los dos DC vivos se hace siempre *transfer*. *Seize* es solo para cuando el titular
  del rol ha muerto. Se comprueba antes la replicación, y los roles se ven con `netdom query fsmo`.
- **`dcdiag` con criterio:** los tests de eventos arrastran errores antiguos. Cuentan `Connectivity`,
  `Replications`, `Services`, `DNS` y `FsmoCheck`.
- **RODC:** su PRP vacía no cachea nada, y los grupos administrativos vienen denegados de serie. Un RODC nunca
  puede tener un rol FSMO y tiene su propio `krbtgt_NNNNN`.

**Siguiente:** [m03 · Sites y bosques](../m03/): DC2 y RODC1 pasan a Valencia, y se prueba un forest trust con un
segundo bosque.
