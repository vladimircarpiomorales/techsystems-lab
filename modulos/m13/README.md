# m13 · Seguridad de AD

**Objetivo:** endurecer el dominio `techsystems.internal` desde dentro: contraseñas por grupo (FGPP), cuentas
privilegiadas y AdminSDHolder, Protected Users, silos de autenticación para Tier 0, delegación Kerberos, PAM,
tipos de cifrado, la clave `krbtgt` y el uso de NTLM. Cada control se comprueba con un ataque o un fallo
provocado, y se mira el error y el evento que deja.

## Qué se montó

Un guion, [`practica-m13.sh`](practica-m13.sh), con las fases `pwd`, `admins`, `protegidos`, `silos`,
`delegacion`, `kerberos`, `ntlm` y `dc`.

1. **FGPP**: OU `Administracion`, grupo `GG-Admins-T0` y cuenta `adm-portega` (Domain Admins). `PSO-Admins`
   (precedencia 10, 15 caracteres) y `PSO-Soporte` (precedencia 30, 10 caracteres), con `Get-ADUserResultantPasswordPolicy`
   para ver cuál gana. Bloqueo de cuenta y desbloqueo.
2. **Cuentas privilegiadas**: `adminCount`, SDProp lanzado a mano, el caso de `jpena` en Backup Operators y la
   plantilla AdminSDHolder.
3. **Protected Users** con `adm-portega`: TGT de 4 horas y sin NTLM.
4. **Authentication policy y silo** `Silo-Tier0` (`AP-Tier0`: TGT de 2 horas y solo desde equipos del silo) con
   DC1, DC2, SRV1 y `adm-portega`.
5. **Delegación**: auditoría de las cuentas con delegación, unconstrained en SRV2, constrained y double hop.
6. **Kerberos**: la política del dominio, `svc-web` con SPN, tipos de cifrado en el evento 4769 y doble reset de `krbtgt`.
7. **NTLM**: auditoría en DC1 y SRV1 (`AuditReceivingNTLMTraffic`) y luego bloqueo en SRV1
   (`RestrictReceivingNTLMTraffic`).
8. **Controladores de dominio**: LDAP signing y channel binding, simple bind, Spooler parado en DC1 y DC2, firma
   SMB y derechos de inicio de sesión.
9. **PAM**: pertenencia temporal a Schema Admins con `-MemberTimeToLive`.

## Esquemas

![FGPP: la directiva que recibe cada usuario, con la PSO directa, las de grupo y la de dominio](img/m13-fgpp.svg)

*FGPP: la directiva que recibe cada usuario, con la PSO directa, las de grupo y la de dominio*

![AdminSDHolder y SDProp: la ACL plantilla pisa la delegación de Soporte; la cuenta huérfana y su arreglo](img/m13-adminsdholder.svg)

*AdminSDHolder y SDProp: la ACL plantilla pisa la delegación de Soporte; la cuenta huérfana y su arreglo*

![Silo Tier 0: adm-portega entra desde DC1, DC2 y SRV1 con FAST y es rechazado desde CLI con el evento 105](img/m13-silo-tier0.svg)

*Silo Tier 0: adm-portega entra desde DC1, DC2 y SRV1 con FAST y es rechazado desde CLI con el evento 105*

## Capturas

![Authentication policy silo `Silo-Tier0` en modo enforce: `adm-portega` solo puede iniciar sesión en DC1, DC2 y SRV1.](capturas/silo-tier0.png)

*Authentication policy silo `Silo-Tier0` en modo enforce: `adm-portega` solo puede iniciar sesión en DC1, DC2 y SRV1.*

## Salidas reales

La política de contraseñas resultante de cada usuario ([`salidas/06-resultante.txt`](salidas/06-resultante.txt)):

```
--- adm-portega
Name              : PSO-Admins
Precedence        : 10
MinPasswordLength : 15
LockoutThreshold  : 3
```

Protected Users: por IP (NTLM) no entra y por nombre (Kerberos) sí
([`salidas/28b-despues-ntlm.txt`](salidas/28b-despues-ntlm.txt)):

```
--- por IP (NTLM):
System error 1327 has occurred.
--- por nombre (Kerberos):
The command completed successfully.
```

El silo Tier 0 rechaza al admin desde un equipo fuera del silo
([`salidas/33c-netuse-desde-cli.txt`](salidas/33c-netuse-desde-cli.txt) y
[`salidas/34-eventos-silo.txt`](salidas/34-eventos-silo.txt)):

```
System error 2240 has occurred.
...
Id          : 105
Message     : A Kerberos Ticket-granting-ticket (TGT) was denied because the device does not meet the access control restrictions.
```

NTLM bloqueado en SRV1: por IP falla y por nombre pasa
([`salidas/51-ntlm-denegado.txt`](salidas/51-ntlm-denegado.txt)):

```
--- por IP (NTLM):
System error 67 has occurred.
--- por nombre (Kerberos):
The command completed successfully.
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| Tras `Set-ADDefaultDomainPasswordPolicy`, la Default Domain Policy cambia sola: `LockoutBadCount` pasa de 0 a 10 y `Version` de 3 a 4 ([salida 02](salidas/02-cambiar-sin-gpo.txt)) | El cmdlet reescribe `GptTmpl.inf` de la GPO. No es un ajuste «de la directiva» aparte | Tener en cuenta que el cambio queda en la GPO y se versiona como tal |
| Tres intentos con la misma clave mala dejan `badPwdCount` en 1 ([salida 09a](salidas/09a-misma-clave-mala.txt)) y la cuenta no se bloquea | Windows no cuenta repeticiones de la misma contraseña errónea | Claves distintas en cada intento: `badPwdCount` llega a 3 y la cuenta se bloquea (error 1909, [salida 09b](salidas/09b-claves-distintas.txt)) |
| `jpena` sale de Backup Operators pero conserva `adminCount = 1` y la herencia cortada ([salida 19](salidas/19-sale-del-grupo-y-sigue.txt)). `portega` (Soporte) pudo resetearle la contraseña en la salida 16, no en la 18 (Access is denied) y sí en la 21 | SDProp pone `adminCount` pero no lo quita al salir del grupo: queda un huérfano | `Set-ADUser -Clear adminCount` y `dsacls ... /P:N` ([salida 20](salidas/20-arreglar-huerfano.txt)) |
| `Add-ADGroupMember -MemberTimeToLive` da «The parameter is incorrect» ([salida 23a](salidas/23a-ttl-sin-pam.txt)) | La Privileged Access Management Feature no está habilitada (`EnabledScopes` vacío) | Habilitarla. Es irreversible ([salida 23b](salidas/23b-activar-pam.txt)). Después la pertenencia lleva `<TTL=120>` y desaparece a los 150 s ([salida 24](salidas/24-ttl-caducado.txt)) |
| La cuenta de servicio `svc-web` con SPN recibe un ticket RC4 ([salida 42a](salidas/42a-ticket-svc-web.txt)) | Sin `msDS-SupportedEncryptionTypes`, el KDC usa RC4 para las cuentas de usuario con SPN | `Set-ADUser svc-web -KerberosEncryptionType AES128,AES256` y pedir el ticket otra vez: AES-256 ([salida 42c](salidas/42c-ticket-otra-vez.txt)) |
| Registrar una tarea programada desde CLI con `adm-portega` falla: «This user isn't allowed to sign in to this computer» ([salida 33b](salidas/33b-desde-cli.txt)) | Es la restricción del silo: CLI no pertenece al silo Tier 0 | Es el resultado esperado de la prueba, no una avería. Las pruebas se hacen desde SRV1, que sí está en el silo ([salida 33a](salidas/33a-desde-srv1.txt)) |

## Lo aprendido

- **FGPP:** `Precedence` menor gana, y una PSO asignada directamente al usuario gana a la de su grupo. No se
  puede aplicar a una OU, solo a usuarios y grupos globales.
- **adminCount y AdminSDHolder:** SDProp cierra los permisos de los miembros de los grupos privilegiados, pero no limpia
  a los que salen. Los huérfanos se arreglan a mano y se auditan con `adminCount = 1`.
- **Protected Users y silos:** Protected Users cuesta NTLM y delegación. El silo, además, limita desde dónde se
  puede iniciar sesión y deja el evento 105 en el DC. Ambos fallan con errores distintos: 1327 y 2240.
- **Kerberos y NTLM:** auditar siempre antes de bloquear (eventos 4002 en NTLM y 4769 con el tipo de cifrado).
  Una cuenta de servicio con SPN necesita el tipo de cifrado puesto de forma explícita.
- **DC:** `krbtgt` se resetea dos veces y la `kvno` sube en cada DC. LDAP signing da «Strong authentication is
  required» al simple bind en claro y el bind con Negotiate firmado entra.

**Siguiente:** [m14 · Troubleshooting](../m14/): monitorización, WEC, `pktmon`, hora, Recycle Bin y restauración de
AD.
