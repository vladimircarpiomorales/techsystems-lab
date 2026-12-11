# m12 · Seguridad del sistema

**Objetivo:** endurecer los servidores y el cliente con las herramientas de Windows Server 2025: firewall e IPsec,
**Windows LAPS** para las contraseñas de administrador local, Credential Guard, exploit protection, **App Control**,
SmartScreen, el baseline de **OSConfig** y Defender. Cada control se prueba también rompiéndolo, para ver qué
mensaje y qué evento deja.

## Qué se montó

Un guion, [`practica-m12.sh`](practica-m12.sh), con las fases `firewall`, `ipsec`, `laps`, `vbs`, `exploit`,
`appcontrol`, `smartscreen`, `osconfig` y `defender`.

1. **Firewall** en SRV1 (con IIS): perfiles, quién abre el puerto 80, regla `TS-Intranet-HTTP` solo para CLI, Block
   frente a Allow, log de bloqueos y regla de salida por programa. GPO `TS-Equipos-Firewall` con
   `AllowLocalFirewallRules` en False.
2. **IPsec**: *connection security rule* entre CLI y SRV1 (Kerberos de equipo), cifrado con una crypto set propia
   (AES256) y **domain isolation** por GPO (`TS-Aislamiento-Dominio`) con exenciones de los DC.
3. **Windows LAPS**: esquema, permisos por OU y GPO `TS-LAPS` para Servidores y Equipos. Después `TS-LAPS-Clientes`:
   cuenta `TSAdmin` gestionada, passphrase, cifrado para `GG-Soporte`, rotación, historial, acciones
   post-authentication y la contraseña de DSRM de los DC.
4. **VBS**: Credential Guard en SRV1 y HVCI en CLI.
5. **Exploit protection** de un programa de prueba (hijos en auditoría y bloqueo) y exportación a XML.
6. **App Control**: política base en auditoría, después en enforce, y una política suplementaria.
7. **SmartScreen** por GPO y *Mark of the Web* (`Zone.Identifier`).
8. **OSConfig**: security baseline de Windows Server 2025 en SRV2 y escenario de Defender en SRV1. EICAR y
   reglas ASR.

## Esquemas

![Firewall + IPsec: CLI entra con SA cifrada y SRV2, sin regla IPsec, queda fuera aunque la regla Allow le deje pasar](img/m12-firewall-ipsec.svg)

*Firewall + IPsec: CLI entra con SA cifrada y SRV2, sin regla IPsec, queda fuera aunque la regla Allow le deje pasar*

![LAPS: la GPO manda, el equipo rota y cifra, AD guarda; el permiso de lectura y el principal de descifrado son dos puertas distintas](img/m12-laps.svg)

*LAPS: la GPO manda, el equipo rota y cifra, AD guarda; el permiso de lectura y el principal de descifrado son dos puertas distintas*

![App Control: una política base DefaultWindows (audit y luego enforce) y una suplementaria que permite el agente; sin ella, el agente queda bloqueado](img/m12-app-control.svg)

*App Control: una política base DefaultWindows (audit y luego enforce) y una suplementaria que permite el agente; sin ella, el agente queda bloqueado*

## Capturas

![Pestaña LAPS de SRV2 en Users and Computers: caducidad de la contraseña, cuenta gestionada y botón *Expire now* (la contraseña, oculta).](capturas/laps.png)

*Pestaña LAPS de SRV2 en Users and Computers: caducidad de la contraseña, cuenta gestionada y botón *Expire now* (la contraseña, oculta).*

## Salidas reales

La regla que seguía abriendo el puerto 80 ([`salidas/06c-quien-abre-el-80.txt`](salidas/06c-quien-abre-el-80.txt)):

```
DisplayName                            Action Profile
-----------                            ------ -------
TS-Intranet-HTTP                        Allow  Domain
Hyper-V Replica HTTP Listener (TCP-In)  Allow     Any
RemoteAddress : 192.168.80.22
```

IPsec con cifrado de verdad, tras crear la crypto set ([`salidas/27-cifrado-ok.txt`](salidas/27-cifrado-ok.txt)):

```
200
Direction FirstTransformType FirstIntegrityAlgorithm FirstCipherAlgorithm RemotePort
--------- ------------------ ----------------------- -------------------- ----------
  Inbound   EspAuthAndCipher                  SHA256               AES256         80
 Outbound   EspAuthAndCipher                  SHA256               AES256         80
```

LAPS: `portega` puede leer el atributo de CLI pero no descifrarlo, y tampoco un Domain Admin cuando el descifrado
es de `GG-Soporte` ([`salidas/46d-portega-lee-pero-no-descifra.txt`](salidas/46d-portega-lee-pero-no-descifra.txt)
y [`salidas/49b-domain-admins-no.txt`](salidas/49b-domain-admins-no.txt)):

```
DecryptionStatus    : Unauthorized
AuthorizedDecryptor : TECHSYSTEMS\Domain Admins
...
DecryptionStatus    : Unauthorized
AuthorizedDecryptor : TECHSYSTEMS\GG-Soporte
```

App Control en enforce: lo que bloquea es el propio agente de gestión de la VM
([`salidas/83c-que-bloqueo.txt`](salidas/83c-que-bloqueo.txt)):

```
Count Name
----- ----
    2 qemu-ga.exe -> \Device\HarddiskVolume3\Program Files\Qemu-ga\gspawn-win64-helper.exe
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| Con IIS limitado a CLI, DC1 seguía entrando al puerto 80 ([salida 06b](salidas/06b-dc1-no.txt)) | La regla `Hyper-V Replica HTTP Listener (TCP-In)` del m09 abre el 80 para cualquier origen. Las reglas Allow se suman | Restringirla a SRV2 con `-RemoteAddress`. Se encuentra con `Get-NetFirewallPortFilter` ([salida 06d](salidas/06d-dc1-ya-no.txt)) |
| Con `-Encryption Required` en la regla de firewall, la conexión IPsec se cae por timeout ([salida 25](salidas/25-solo-integridad-no-vale.txt)) | El quick mode por defecto es ESP solo con integridad (`EspAuth`, `SHA1`, cifrado `None`) | Crypto set propia (ESP, SHA256, AES256) aplicada en los dos lados ([salida 26](salidas/26-crypto-set-c1.txt)) |
| `Update-LapsADSchema` falla al añadir `ms-LAPS-Password`: «An operation error occurred» ([salida 40a](salidas/40a-esquema-falla-tras-arrancar.txt)) | Recién arrancado, DC1 (schema master) no da su rol por válido hasta sincronizar con un socio: evento 2092 | `repadmin /syncall DC1 /AdeP` y esperar unos minutos ([salida 40b](salidas/40b-fsmo-sin-validar.txt)) |
| `Get-LapsADPassword -Credential portega` parecía descifrar como Domain Admins | `-Credential` solo cambia el bind LDAP. Descifra la identidad del proceso | Probar de verdad con una tarea programada como `portega`, a la que `GG-Soporte` da «Log on as a batch job» en el lab (solo lab) ([salida 46a](salidas/46a-batch-para-soporte.txt)) |
| Con App Control en enforce, SRV1 deja de aceptar órdenes del host: «Failed to execute helper program» ([salida 83b](salidas/83b-agente-qemu-falla.txt)) | El agente QEMU lanza procesos con `gspawn-win64-helper.exe`, sin firma Microsoft, y la política `DefaultWindows` lo bloquea (evento 3077) | Se recupera por PowerShell remoting desde DC1 y se añade una política suplementaria con el agente ([salida 84b](salidas/84b-agente-vuelve.txt)) |
| `Set-OSConfigDesiredConfiguration` de la baseline en SRV1: «Cannot complete the operation because the system is busy» ([salida 102z](salidas/102z-srv1-ocupado.txt)) | Sin resolver: también con un solo ajuste, con `-Force` y tras reiniciar. SRV1 venía de App Control y exploit protection | La baseline se hizo en SRV2, donde entra a la primera: de 235 `NotCompliant` pasa a 341 `Compliant` ([salida 103](salidas/103-despues.txt)) |
| `Set-ProcessMitigation -Remove` y `-Reset` dan «Invalid input parameters» o no hacen nada ([salida 73](salidas/73-exportar-xml.txt)) | En WS2025 el bit sigue en `IFEO\prueba.exe\MitigationOptions` | `-Disable` lo deja en OFF explícito. Para volver a NOTSET, borrar la clave IFEO ([salida 74](salidas/74-quitar.txt)) |

## Lo aprendido

- **Firewall:** instalar un rol habilita sus reglas con perfil `Any`. Las Allow se suman y Block gana a Allow. El
  log de bloqueos se escribe con retraso: hay que esperar unos 60 s.
- **IPsec:** la firewall rule decide si pasa, la connection security rule decide la autenticación y la protección.
  `Require` manda sobre las reglas Allow: un equipo sin IPsec queda fuera. Sin exenciones para los DC, el
  aislamiento rompe el acceso a DNS y a AD.
- **LAPS:** hay dos capas, leer el atributo y descifrarlo (`ADPasswordEncryptionPrincipal`). Sin lectura no sale
  nada. Con lectura sin descifrado, `Unauthorized`. En WS2025 el principal es solo uno.
- **Credential Guard** se activa solo en un miembro de dominio con virtualización (SRV1), pero no en un DC.
- **App Control:** auditar (evento 3076) antes de forzar (3077). Los agentes de terceros, como backup o
  monitorización, tienen que estar en la política antes de pasar a enforce.

**Siguiente:** [m13 · Seguridad de AD](../m13/): contraseñas finas, Protected Users, AdminSDHolder, silos Tier 0,
PAM y NTLM bloqueado.
