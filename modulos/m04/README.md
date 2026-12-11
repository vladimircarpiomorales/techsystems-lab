# m04 · Usuarios y grupos

**Objetivo:** dar a TechSystems una estructura de AD de verdad: OUs por sede, usuarios, grupos con el modelo
AGDLP, equipos unidos al dominio y cuentas de servicio gestionadas (gMSA y dMSA). Al final se delega a Soporte
el reset de contraseñas solo en una OU.

## Qué se montó

Todo sale de un único guion: [`practica-m04.sh`](practica-m04.sh), con las fases `ous`, `usuarios`, `grupos`,
`equipos`, `gmsa`, `dmsa` y `delegacion`.

1. **OUs**: `OU=TechSystems` con `Madrid` y `Valencia` (cada una con `Usuarios`, `Equipos` y `Grupos`),
   `Servidores` y `Cuentas de servicio`. Las OUs nacen protegidas contra borrado accidental.
2. **Usuarios**: uno a uno con `New-ADUser`, en lote desde un CSV con `Import-Csv` y clonando una plantilla con
   `-Instance` (`jpena`, a partir de `lromero`). También se prueba deshabilitar, resetear contraseña,
   desbloquear y mover entre OUs.
3. **Grupos con AGDLP**: usuarios en grupos globales (`GG-Contabilidad`, `GG-Soporte`), estos en grupos de
   dominio local (`DL-Contabilidad-RW`, `DL-Contabilidad-RO`) y los permisos para el grupo local. También
   `UG-Directivos` (universal) y `Lista-Madrid` (distribution).
4. **Equipos**: SRV1 se pre-crea (*prestage*) en `OU=Servidores`. SRV1 y SRV2 se unen con `Add-Computer`, con su
   DNS apuntando a DC1 y DC2.
5. **gMSA `gmsa-web`**: se crea la KDS root key y la cuenta, que pueden recuperar SRV1 y SRV2. SRV1 la instala
   (`Install-ADServiceAccount`) y se la asigna al servicio de pruebas `AppWeb`.
6. **dMSA** (nuevo en Windows Server 2025): `dmsa-informes` sustituye a la cuenta clásica `svc-informes` con
   `Start-ADServiceAccountMigration` y `Complete-ADServiceAccountMigration`.
7. **Delegación con `dsacls`**: `GG-Soporte` puede resetear contraseñas y desbloquear solo en
   `OU=Usuarios,OU=Madrid`.

## Esquemas

![Estructura de OUs de TechSystems: TechSystems con Madrid y Valencia (cada una con Usuarios, Equipos y Grupos), Servidores y Cuentas de servicio](img/ous-techsystems.svg)

*Estructura de OUs de TechSystems: TechSystems con Madrid y Valencia (cada una con Usuarios, Equipos y Grupos), Servidores y Cuentas de servicio*

![AGDLP en TechSystems: usuarios de Contabilidad en GG-Contabilidad (Global), que es miembro de DL-Contabilidad-RW (Domain Local), que tendrá el permiso sobre \\SRV1\Contabilidad](img/agdlp.svg)

*AGDLP en TechSystems: usuarios de Contabilidad en GG-Contabilidad (Global), que es miembro de DL-Contabilidad-RW (Domain Local), que tendrá el permiso sobre \\SRV1\Contabilidad*

![Ciclo de la migración de svc-informes a dmsa-informes: estado 0 creada, 1 en migración, 2 completada](img/dmsa-migracion.svg)

*Ciclo de la migración de svc-informes a dmsa-informes: estado 0 creada, 1 en migración, 2 completada*

## Capturas

![Active Directory Users and Computers: la estructura de OUs de TechSystems por sede (Equipos, Grupos, Usuarios) con los usuarios de Madrid.](capturas/aduc-usuarios.png)

*Active Directory Users and Computers: la estructura de OUs de TechSystems por sede (Equipos, Grupos, Usuarios) con los usuarios de Madrid.*

![OU de cuentas de servicio: la gMSA `gmsa-web`, la dMSA `dmsa-informes` (nueva en Windows Server 2025) y las cuentas clásicas.](capturas/aduc-cuentas-servicio.png)

*OU de cuentas de servicio: la gMSA `gmsa-web`, la dMSA `dmsa-informes` (nueva en Windows Server 2025) y las cuentas clásicas.*

## Salidas reales

Los grupos por ámbito y categoría ([`salidas/12-crear-grupos.txt`](salidas/12-crear-grupos.txt)):

```
Name                GroupScope GroupCategory
----                ---------- -------------
GG-Contabilidad         Global      Security
GG-Soporte              Global      Security
DL-Contabilidad-RW DomainLocal      Security
DL-Contabilidad-RO DomainLocal      Security
UG-Directivos        Universal      Security
Lista-Madrid            Global  Distribution
```

La pertenencia anidada resuelta ([`salidas/13-agdlp.txt`](salidas/13-agdlp.txt)): el grupo local contiene un
grupo global, y con `-Recursive` salen las personas:

```
Name            objectClass
----            -----------
GG-Contabilidad group
...
Jorge Peña    jpena
Irene Navarro inavarro
Marta Gil     mgil
Lucía Romero  lromero
```

La gMSA instalada y verificada en SRV1, y el servicio que corre con ella
([`salidas/30-srv1-install-gmsa.txt`](salidas/30-srv1-install-gmsa.txt) y
[`salidas/31-srv1-servicio-gmsa.txt`](salidas/31-srv1-servicio-gmsa.txt)):

```
PS C:\> Install-ADServiceAccount gmsa-web; Test-ADServiceAccount gmsa-web
True
...
Name      : AppWeb
StartName : TECHSYSTEMS\gmsa-web$
StartMode : Manual
```

La migración de la cuenta clásica a dMSA ([`salidas/36-complete-migration.txt`](salidas/36-complete-migration.txt)):
la dMSA hereda el SPN y la cuenta antigua queda deshabilitada.

```
Name                   : dmsa-informes
msDS-DelegatedMSAState : 2
ServicePrincipalNames  : {HTTP/informes.techsystems.internal}
...
Name                               : svc-informes
Enabled                            : False
msDS-SupersededServiceAccountState : 2
```

La delegación acotada: `portega` (de `GG-Soporte`) resetea a `lromero` en Madrid
([`salidas/39-prueba-madrid.txt`](salidas/39-prueba-madrid.txt)) pero no a `inavarro` en Valencia
([`salidas/40-prueba-valencia.txt`](salidas/40-prueba-valencia.txt)):

```
lromero: contraseña cambiada
...
Set-ADAccountPassword : Access is denied
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| `Start-ADServiceAccountMigration` daba «An operation error occurred» ([salida 35a](salidas/35a-start-migration-sin-dn.txt)) | `-SupersededAccount` es un string y necesita el **distinguished name** de la cuenta antigua, no su nombre corto | Pasar `(Get-ADUser svc-informes).DistinguishedName` ([salida 35](salidas/35-start-migration.txt)): el estado pasa a 1 |

El resto de errores de las salidas son pruebas hechas a propósito para ver el mensaje: borrar una OU protegida
(`Access is denied`, [salida 04](salidas/04-borrar-protegida.txt)), meter un grupo local en uno global
(«A global group cannot have a local group as a member», [salida 15](salidas/15-anidar-mal.txt)) y cambiar un grupo
global a domain local («The request is not supported», [salida 16](salidas/16-cambiar-ambito.txt)).

## Lo aprendido

- **AGDLP:** Accounts en Global, Global en Domain Local, permisos al Domain Local. Un global no puede contener
  un local, y un global no pasa directo a domain local: hay que pasar por universal.
- **gMSA:** necesita una **KDS root key** y que el equipo esté en `PrincipalsAllowedToRetrieveManagedPassword`.
  La contraseña la rota AD sola cada 30 días. En un lab de un DC se fecha la clave 10 horas atrás; en
  producción hay que esperar a que replique.
- **dMSA:** en Windows Server 2025 reemplaza una cuenta de servicio clásica en dos pasos
  (*Start* y *Complete*), heredando su SPN. La cuenta antigua queda deshabilitada.
- **Delegación:** `dsacls` da permisos concretos (reset de contraseña, `lockoutTime`) sobre una OU y heredados a
  los usuarios. No hace falta ser Domain Admin.

**Siguiente:** [m05 · Group Policy](../m05/): el cliente Windows 11 entra al dominio y se aplican GPOs con
herencia, filtros y preferences.
