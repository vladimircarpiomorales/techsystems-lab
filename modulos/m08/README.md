# m08 · Gestión remota

**Objetivo:** administrar servidores y clientes sin sentarse delante de ellos. PowerShell remoting en todas sus
formas (sesiones, implicit remoting, TrustedHosts, HTTPS), el problema del **double hop** y sus soluciones, JEA
para dar a Soporte solo lo que necesita, OpenSSH, RDP y Windows Admin Center.

## Qué se montó

Un guion, [`practica-m08.sh`](practica-m08.sh), con las fases `remoting`, `doblesalto`, `permisos`, `jea`,
`https`, `ssh`, `rdp` y `wac`.

1. **WinRM y remoting**: `Enable-PSRemoting` en el cliente CLI (en los servidores ya está activo),
   `Invoke-Command` a varios equipos a la vez, sesiones persistentes con `New-PSSession`, `Copy-Item -ToSession`
   e **implicit remoting** (`Import-PSSession` del módulo `DhcpServer` de SRV2).
2. **Por IP**: `CannotUseIPAddress` y TrustedHosts.
3. **Double hop** DC1 a SRV1 a DC2, con tres arreglos: **RBCD** (`PrincipalsAllowedToDelegateToAccount`),
   **CredSSP** y `$using:`.
4. **Permisos**: el grupo `GG-Soporte` en `Remote Management Users` de SRV2 entra, pero no es administrador.
5. **JEA**: rol `Soporte` (`.psrc`) y endpoint `TSSoporte` (`.pssc`) con cuenta virtual y *transcripts*. Soporte
   solo puede usar `Restart-Service` con `Spooler` y `W32Time`.
6. **HTTPS** en el listener de SRV1 (puerto 5986) con un certificado que el cliente importa.
7. **OpenSSH** en SRV1: `sshd`, regla de firewall, clave pública desde el host Linux y PowerShell como shell.
8. **RDP** en SRV2 (cerrado y abierto) y **Windows Admin Center** en SRV1, con el servicio en el puerto 443.

## Esquemas

![El double hop DC1 → SRV1 → DC2: SRV1 no tiene TGT, y los tres arreglos con lo bueno y lo malo de cada uno](img/doble-salto.svg)

*El double hop DC1 → SRV1 → DC2: SRV1 no tiene TGT, y los tres arreglos con lo bueno y lo malo de cada uno*

![JEA en SRV1: GG-Soporte entra por el endpoint TSSoporte (.pssc), el rol Soporte (.psrc) define lo visible y los comandos corren con una cuenta virtual](img/jea.svg)

*JEA en SRV1: GG-Soporte entra por el endpoint TSSoporte (.pssc), el rol Soporte (.psrc) define lo visible y los comandos corren con una cuenta virtual*

![Mapa de herramientas de gestión remota de TechSystems: WinRM, SSH, RDP y WAC, con su puerto y quién va a quién](img/herramientas-remotas.svg)

*Mapa de herramientas de gestión remota de TechSystems: WinRM, SSH, RDP y WAC, con su puerto y quién va a quién*

## Capturas

![JEA en SRV1: `portega` (de GG-Soporte) entra con una cuenta virtual, puede reiniciar Spooler y JEA le rechaza WinRM (fuera del ValidateSet) y `Stop-Computer` (no está en el rol).](capturas/jea.png)

*JEA en SRV1: `portega` (de GG-Soporte) entra con una cuenta virtual, puede reiniciar Spooler y JEA le rechaza WinRM (fuera del ValidateSet) y `Stop-Computer` (no está en el rol).*

## Salidas reales

Double hop: el primer salto funciona, el segundo no
([`salidas/11-doble-salto-falla.txt`](salidas/11-doble-salto-falla.txt)):

```
--- segundo salto (DC1 -> SRV1 -> DC2):
Cannot find path '\\DC2\SYSVOL' because it does not exist.
...
Unable to contact the server. This may be because this server does not exist, it is currently down, or it does not have the Active Directory Web Services running.
```

Con RBCD en DC2, `klist` en SRV1 enseña el ticket de servicio para DC2
([`salidas/14-rbcd-funciona.txt`](salidas/14-rbcd-funciona.txt)):

```
Name                 LastWriteTime
----                 -------------
techsystems.internal 08/12/2026 9:14:51
...
	Server: cifs/DC2 @ TECHSYSTEMS.INTERNAL
	Server: srv1$ @
	Server: HOST/SRV1 @ TECHSYSTEMS.INTERNAL
```

JEA: lo que el rol no permite ([`salidas/28-jea-usar.txt`](salidas/28-jea-usar.txt)):

```
Cannot validate argument on parameter 'Name'. The argument "WinRM" does not belong to the set "Spooler,W32Time" specified by the ValidateSet attribute.
...
The term 'Stop-Computer' is not recognized as the name of a cmdlet, function, script file, or operable program.
...
The syntax is not supported by this runspace. This can occur if the runspace is in no-language mode.
```

SSH desde el host Linux con clave, ya sin contraseña ([`salidas/38-ssh-con-clave.txt`](salidas/38-ssh-con-clave.txt)):

```
SRV1
techsystems\administrator
C:\WINDOWS\system32\cmd.exe
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| Con la IP de SRV1 en TrustedHosts, `Invoke-Command` funcionó también **sin** `-Credential`, aunque el error previo pedía credenciales explícitas ([salida 08](salidas/08-trustedhosts.txt)) | Por IP no hay Kerberos: WinRM usa **NTLM** con las credenciales de la sesión | No fiarse del literal del mensaje. TrustedHosts no autentica al servidor: IP concretas y vaciarla al terminar (el guion lo hace) |
| Desde SRV1 (invocado desde DC1), `Get-ChildItem \\DC2\SYSVOL` da «Cannot find path» ([salida 11](salidas/11-doble-salto-falla.txt)) | Double hop: tu identidad no se reenvía al segundo servidor y en SRV1 `klist` solo tiene `HOST/SRV1` ([salida 12](salidas/12-por-que-klist.txt)) | RBCD en DC2 más `klist purge -li 0x3e7` en SRV1 ([salida 13](salidas/13-rbcd.txt)). También funciona CredSSP ([salida 18](salidas/18-credssp-funciona.txt)), con el nombre completo (FQDN) del servidor |
| En el endpoint JEA, `Restart-Service Spooler -PassThru` falla con «A parameter cannot be found that matches parameter name 'PassThru'», y un bloque de varias líneas con «ScriptsNotAllowed» | El rol solo declara el parámetro `Name`, y el endpoint está en NoLanguage: un comando por llamada | Añadir el parámetro al rol si hace falta, o lanzar un comando en cada `Invoke-Command` |
| `ssh` a SRV1 da «Connection timed out» ([salida 36](salidas/36-ssh-desde-linux.txt)) con `sshd` ya en marcha | La regla de firewall de fábrica `OpenSSH-Server-In-TCP` es solo del perfil Private y la red está como DomainAuthenticated | `Set-NetFirewallRule OpenSSH-Server-In-TCP -Profile Domain,Private` ([salida 36b](salidas/36b-firewall-domain.txt)) |
| `-UseSSL` falla con «The SSL certificate is signed by an unknown certificate authority» ([salida 32](salidas/32-https-no-confia.txt)) | El cliente no confía en el certificado de SRV1 | Importarlo en Trusted Root del cliente ([salida 33](salidas/33-https-confia.txt)); `-SkipCACheck -SkipCNCheck` solo para pruebas |

## Lo aprendido

- **Por nombre, Kerberos. Por IP, error `CannotUseIPAddress`**, salvo con TrustedHosts o HTTPS. Aun por HTTP
  (5985) el contenido va cifrado por Kerberos o NTLM. HTTPS añade la identidad del servidor.
- **Double hop:** el síntoma es «Cannot find path» o «Unable to contact the server», no «Access denied». Se
  arregla con RBCD (decide el recurso, sin guardar credenciales), con CredSSP (la contraseña viaja al
  intermedio, hay que desactivarlo al acabar) o con `$using:`.
- **Remote Management Users** da acceso al remoting, no derechos de administrador: se puede leer un servicio,
  pero no reiniciarlo. Para tareas concretas con privilegios, **JEA**.
- **JEA:** el `.psrc` dice QUÉ (cmdlets, parámetros, `ValidateSet`), el `.pssc` dice QUIÉN y con qué cuenta
  virtual. Cada conexión deja un *transcript* con el usuario real.
- **OpenSSH** ya viene en Windows Server 2025, pero parado. Hay que arrancarlo, abrir el perfil Domain del
  firewall y, para administradores, usar `administrators_authorized_keys`.

**Siguiente:** [m09 · Hyper-V](../m09/): Hyper-V anidado en SRV1 y SRV2, PowerShell Direct, checkpoints y
Hyper-V Replica.
