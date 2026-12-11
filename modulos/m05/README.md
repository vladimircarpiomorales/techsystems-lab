# m05 · Group Policy

**Objetivo:** unir el cliente Windows 11 al dominio y gobernarlo con GPOs: creación y enlace, orden de
aplicación (LSDOU), Enforced y Block Inheritance, filtros de seguridad y WMI, loopback, preferences y copias de
seguridad. Cada efecto se comprueba en el cliente con `gpresult` y leyendo el registro.

## Qué se montó

Un guion de 45 pasos, [`practica-m05.sh`](practica-m05.sh), en fases (`equipo`, `crear`, `aplicar`, `herencia`,
`filtrado`, `preferencias`, `copias`). Las cmdlets de GroupPolicy corren por `Invoke-Command` en DC1, porque no
aceptan `-Credential`.

1. **Cliente CLI** (Windows 11 Enterprise, 192.168.80.50) unido con `Add-Computer -OUPath` a
   `OU=Equipos,OU=Madrid`. Se copia la *central store* de plantillas a SYSVOL.
2. **GPOs base**:
   - `TS-Equipos-Base`: sin pantalla de bloqueo y sin mostrar el último usuario.
   - `TS-Usuarios-Escritorio`: salvapantallas con contraseña a los 10 minutos y sin Panel de control.
   - Se enlazan con `New-GPLink` a las OUs de Madrid y se comprueban las versiones en AD y en SYSVOL.
3. **Aplicación remota**: `Invoke-GPUpdate` falla hasta que una GPO `TS-Equipos-Firewall` activa las reglas de
   Remote Scheduled Tasks Management y WMI.
4. **Herencia**: `TS-Dominio-Salvapantallas` (15 minutos) enlazada al dominio, con y sin **Enforced**, y
   **Block Inheritance** en `OU=Valencia`.
5. **Filtros**:
   - Security filtering: `TS-Usuarios-Contabilidad` con *Apply* solo para `GG-Contabilidad`.
   - WMI filter «Solo clientes (ProductType 1)» para `TS-Clientes-Experiencias`.
6. **Loopback** (`TS-Equipos-Loopback`, modo merge), **preferences** con `Set-GPPrefRegistryValue`, y el efecto
   *tattooing* al quitar el enlace.
7. **Copias**: `Backup-GPO`, `Remove-GPO` y `Restore-GPO`, `Get-GPOReport`, `Import-GPO`, `Copy-GPO` y una
   Starter GPO.

## Esquemas

![Una GPO en dos sitios: el GPC (objeto de AD con displayName, versionNumber y gPCFileSysPath) y el GPT (carpeta en SYSVOL con GPT.INI, Machine y User); gPLink de la OU apunta al GUID](img/gpo-gpc-gpt.svg)

*Una GPO en dos sitios: el GPC (objeto de AD con displayName, versionNumber y gPCFileSysPath) y el GPT (carpeta en SYSVOL con GPT.INI, Machine y User); gPLink de la OU apunta al GUID*

![Orden LSDOU con Enforced y Block Inheritance sobre las OUs de TechSystems: Domain con TS-Dominio-Salvapantallas Enforced, OU TechSystems, Madrid Usuarios con dos GPO, Valencia con Block Inheritance](img/gpo-lsdou.svg)

*Orden LSDOU con Enforced y Block Inheritance sobre las OUs de TechSystems: Domain con TS-Dominio-Salvapantallas Enforced, OU TechSystems, Madrid Usuarios con dos GPO, Valencia con Block Inheritance*

![Tres columnas: sin loopback solo se aplican las GPO de usuario de la OU del usuario; en Merge se aplican las de su OU y después las de la OU del equipo, que ganan; en Replace solo las de usuario de la OU del equipo](img/gpo-loopback.svg)

*Tres columnas: sin loopback solo se aplican las GPO de usuario de la OU del usuario; en Merge se aplican las de su OU y después las de la OU del equipo, que ganan; en Replace solo las de usuario de la OU del equipo*

## Capturas

![Group Policy Management: las 20 GPO del lab, una con filtro WMI («Solo clientes») y otras con la parte de usuario desactivada.](capturas/gpmc-gpos.png)

*Group Policy Management: las 20 GPO del lab, una con filtro WMI («Solo clientes») y otras con la parte de usuario desactivada.*

## Salidas reales

Versión de cada GPO en AD y en SYSVOL: tienen que coincidir
([`salidas/10b-versiones.txt`](salidas/10b-versiones.txt)):

```
DisplayName                       Equipo (AD/SYSVOL) Usuario (AD/SYSVOL)
-----------                       ------------------ -------------------
Default Domain Controllers Policy 1/1                0/0
Default Domain Policy             1/1                0/0
TS-Equipos-Base                   2/2                0/0
TS-Usuarios-Escritorio            0/0                4/4
```

La GPO de la OU gana a la del dominio (600 s) y, con Enforced, gana la del dominio (900 s). Valores leídos en el
registro del usuario `jpena` ([`salidas/21-gana-la-ou.txt`](salidas/21-gana-la-ou.txt) y
[`salidas/23-gana-enforced.txt`](salidas/23-gana-enforced.txt)):

```
(Get-ItemProperty "Registry::HKEY_USERS\$sid\...\Control Panel\Desktop").ScreenSaveTimeOut
600
...
900
```

Un filtro WMI mal referenciado: el cliente deja de procesar la política de equipo
([`salidas/30c-wmi-roto-cli.txt`](salidas/30c-wmi-roto-cli.txt)):

```
Computer policy could not be updated successfully. The following errors were encountered:

The processing of Group Policy failed. Windows could not evaluate the Windows Management Instrumentation (WMI) filter for the Group Policy object ...
```

Policy frente a preference tras quitar el enlace de la GPO
([`salidas/38-tatuaje.txt`](salidas/38-tatuaje.txt)): la política se retira, la preference se queda.

```
Política   NoControlPanel =
Preferencia Sede          = Madri
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| `Invoke-GPUpdate` contra CLI da «Remote Scheduled Tasks Management Firewall rules are disabled» ([salida 16](salidas/16-invoke-gpupdate-falla.txt)) | Invoke-GPUpdate crea tareas programadas remotas y esas reglas vienen desactivadas | GPO `TS-Equipos-Firewall` con las reglas de Remote Scheduled Tasks Management y WMI, copiadas a la GPO con `Copy-NetFirewallRule -NewPolicyStore` ([salida 19](salidas/19-invoke-gpupdate-bien.txt)) |
| Una GPO con filtro WMI mal escrito (`[techsystems.internal;;0]`, sin el ID del filtro) hace fallar `gpupdate` en todo el equipo, evento **1065** ([salida 30b](salidas/30b-romper-wmi.txt), [30c](salidas/30c-wmi-roto-cli.txt)) | El cliente no puede evaluar el filtro y bloquea el procesamiento de **todas** las GPO, no solo la de ese filtro | Poner el `msWMI-ID` correcto en `gPCWQLFilter` ([salida 30d](salidas/30d-arreglar-wmi.txt)) |
| `Set-GPPrefRegistryValue -Value "Madrid"` guarda `Madr` en la GPO y el cliente escribe `Madri` ([salida 35](salidas/35-gpp-registro.txt), [36](salidas/36-politica-y-preferencia.txt)) | El cmdlet pierde el último carácter del valor | Comprobar siempre el valor final en GPMC o en el `Registry.xml` de SYSVOL; si hace falta, crear la preference desde la consola |

## Lo aprendido

- **Una GPO son dos mitades:** el GPC (en AD) y el GPT (en SYSVOL). Los enlaces viven en `gPLink` del
  contenedor, no en la GPO. Si la versión de AD y la de SYSVOL no coinciden, hay un problema de replicación.
- **Orden LSDOU:** Local, Site, Domain, OU, y gana la última. **Enforced** es propiedad del enlace y gana desde
  arriba. **Block Inheritance** es propiedad del contenedor y no corta lo Enforced.
- **Security filtering:** no se quita `Authenticated Users`, se le deja *Read* (MS16-072) y el grupo objetivo
  lleva *Apply*. Un **WMI filter** se evalúa en cada refresco y, si está roto, bloquea el procesamiento.
- **Policy y preference:** las policies se retiran al dejar de aplicarse. Las preferences se quedan en el
  registro (*tattooing*). Con **loopback** los ajustes de usuario los decide el equipo (merge o replace).

**Siguiente:** [m06 · DNS](../m06/): zonas integradas, transferencias, forwarders, DNS policies, DNSSEC y
scavenging.
