# m14 · Troubleshooting

**Objetivo:** diagnosticar un dominio que falla. El módulo mezcla monitorización (contadores, eventos, WEC,
`pktmon`) con averías provocadas a propósito en red, hora, canal seguro y replicación, y con las herramientas de
recuperación de AD: Recycle Bin, snapshot, copia de System State y restauración autoritativa. Siempre se mira el
síntoma, se busca la causa con la herramienta adecuada y se comprueba el arreglo.

## Qué se montó

Un guion, [`practica-m14.sh`](practica-m14.sh), con las fases `rendimiento`, `eventos`, `red`, `hora`, `ad`,
`copia`, `canal`, `dsrm`, `replicacion`, `arranque` y `updates`.

1. **Rendimiento**: contadores y Data Collector Sets con `logman`, quién gasta CPU, memoria y disco, y un
   conjunto de contadores para DC1 y DC2 con alerta.
2. **Eventos**: tamaño de los registros, filtros con XPath y un **Windows Event Collector** en DC1 con una
   suscripción `TS-Avisos` que recoge errores y avisos de CLI y DC2. Se diagnostica con `pktmon` y `tshark`.
3. **Red**: `ipconfig`, puertos de un DC, resolución de nombres, el DC locator y averías de hosts y de DNS externo.
4. **Hora**: jerarquía de w32time, el PDC emulator contra `pool.ntp.org`, y desfases de 12 minutos y de 3 días.
5. **AD**: Recycle Bin, restauración de objetos y de una OU, y un snapshot de AD montado.
6. **Copia y DSRM**: `wbadmin` del System State, reinicio en DSRM, restauración y `ntdsutil authoritative restore`
   de `OU=Proyectos`.
7. **Canal seguro** de CLI roto y reparado, y SPN duplicado.
8. **Replicación**: avería por firewall, objetos *lingering* y un DFSR parado que descuadra SYSVOL.
9. **Arranque** (WinRE, `ntbtlog`, volcados) y **Windows Update** por GPO.

## Esquemas

![Suscripción collector-initiated: SRV1 conecta con CLI y DC2; el puerto 80 por defecto frente al 5985](img/m14-suscripcion-wec.svg)

*Suscripción collector-initiated: SRV1 conecta con CLI y DC2; el puerto 80 por defecto frente al 5985*

![Jerarquía de hora: pool NTP a DC1 (PDC) a DC2 a miembros, con los límites de 48 horas y sin límite](img/m14-jerarquia-hora.svg)

*Jerarquía de hora: pool NTP a DC1 (PDC) a DC2 a miembros, con los límites de 48 horas y sin límite*

![Cuatro caminos para recuperar objetos: Recycle Bin, instantánea con dsamain, restauración no autoritativa y autoritativa con +100000](img/m14-recuperar-objetos.svg)

*Cuatro caminos para recuperar objetos: Recycle Bin, instantánea con dsamain, restauración no autoritativa y autoritativa con +100000*

## Capturas

![AD Recycle Bin en el Administrative Center: objetos borrados con su último contenedor (*Last known parent*), listos para *Restore* o *Restore To*.](capturas/recycle-bin.png)

*AD Recycle Bin en el Administrative Center: objetos borrados con su último contenedor (*Last known parent*), listos para *Restore* o *Restore To*.*

## Salidas reales

La suscripción de eventos llega por el puerto 80, no por el 5985
([`salidas/17d-tshark.txt`](salidas/17d-tshark.txt)):

```
0.017205000	192.168.80.21	192.168.80.11	80	····CE····S·
0.000000000	192.168.80.21	192.168.80.50	80	····CE····S·
--- paquetes al 5985:
0
```

Un desfase de 3 días: un DC con límite de 48 horas se niega, y un miembro del dominio se corrige
([`salidas/31f-tres-dias-dc.txt`](salidas/31f-tres-dias-dc.txt)):

```
MaxPosPhaseCorrection: 172800 (Local)
--- DC2 adelantado 3 días: 12/12/2026 15:50
The computer did not resync because the required time change was too big.
--- tras /resync: 12/12/2026 15:50
```

Canal seguro: `Test-ComputerSecureChannel` dice True mientras `nltest` dice la verdad
([`salidas/43-canal-roto.txt`](salidas/43-canal-roto.txt)):

```
--- Test-ComputerSecureChannel:
True
...
Trust Verification Status = 86 0x56 ERROR_INVALID_PASSWORD
```

Restauración autoritativa: las versiones de los atributos de la OU saltan 100.000
([`salidas/40f-comprobar.txt`](salidas/40f-comprobar.txt)):

```
62527    Valencia\DC2     61455 2026-12-09 17:37:23100001 objectClass
62530    Valencia\DC2     61455 2026-12-09 17:37:23100002 isDeleted
62529    Valencia\DC2     61455 2026-12-09 17:37:23100003 name
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| La suscripción `TS-Avisos` no recibe nada: timeout de WinRM ([salida 17b](salidas/17b-diagnostico-winrm.txt)) | `wecutil` sin `/tp:5985` usa el puerto 80, y `pktmon` muestra los SYN a 80 y 0 paquetes a 5985 ([salida 17c](salidas/17c-pktmon.txt)) | `wecutil ss TS-Avisos /tp:5985` ([salida 17f](salidas/17f-arreglo.txt)) |
| El tamaño del log Application vuelve a 32 MB tras cambiarlo con `Limit-EventLog` ([salida 13](salidas/13-tamano.txt)) | La baseline de OSConfig del m12 lo fija por directiva (`MaxSize` en `Policies\...\EventLog`) | Cambiarlo en OSConfig y reiniciar el servicio EventLog: 64 MB ([salida 13b](salidas/13b-quien-manda.txt), [13c](salidas/13c-aplicar-tamano.txt)) |
| `Test-ComputerSecureChannel` devuelve True con el canal roto ([salida 43](salidas/43-canal-roto.txt)): `gpupdate` falla con «could not resolve the computer name» | Se cambió la contraseña de `CLI$` en AD, no en el equipo ([salida 42](salidas/42-romper-canal.txt)) | `nltest /sc_verify` da 0x56 y `Test-ComputerSecureChannel -Repair` con credenciales de administrador lo arregla ([salida 45](salidas/45-reparar-canal.txt)) |
| El usuario `tprueba` borrado antes de activar la Recycle Bin no se puede restaurar ([salida 33b](salidas/33b-borrado-antes.txt)) | `Restore-ADObject` responde «Directory object not found»: el objeto borrado antes de activarla ya está reciclado (`isRecycled`) | Restaurar solo lo borrado después de activarla ([salida 34](salidas/34-con-papelera.txt)) |
| Avería provocada: una regla de entrada en DC2 bloquea a DC1. `repadmin /syncall` da el error 1722 y el usuario `rreplica` no llega a DC2 ([salida 51b](salidas/51b-sintomas.txt)) | La regla de firewall (`LAB m14 bloquear DC1`) corta el RPC. `/AdeP` solo empuja desde el servidor indicado | Quitar la regla y traer los cambios con `repadmin /syncall DC2 /Ade` ([salida 51c](salidas/51c-arreglo.txt)) |
| Con DFSR parado, la GPO `TS-Equipos-Base` queda en versión 4 en AD y 3 en SYSVOL de DC2: `dcdiag` falla DFSREvent ([salida 55b](salidas/55b-gpo-descuadrada.txt)) | SYSVOL se replica por DFSR, no por la replicación de AD | Arrancar DFSR y esperar un minuto: SYSVOL pasa a 4 ([salida 55c](salidas/55c-dfsr-arrancar.txt)) |
| SRV2 se cae con pantalla azul `0x00020001` durante el curso | Sin resolver. Dejó los eventos 1001, 41 y 6008 y minidumps ([salida 63](salidas/63-volcados.txt) muestra la configuración de volcados) | Sin arreglo; se usó para practicar el análisis de volcados |

## Lo aprendido

- **Monitorización:** los registros y contadores no sirven sin una línea base. Un Data Collector Set con una alerta
  detecta el problema antes que el usuario. Con `pktmon` se ve qué puerto se usa de verdad: ayuda cuando la
  documentación y la red no coinciden.
- **Hora:** un cliente de Windows corrige un desfase de 12 minutos y Kerberos sigue funcionando. Un DC solo corrige
  hasta 48 horas (`MaxPhaseCorrection`). Un miembro del dominio no tiene límite.
- **Canal seguro:** `Test-ComputerSecureChannel` no basta. `nltest /sc_verify` es la prueba real. El síntoma de un
  canal roto es que fallan Kerberos y las GPO.
- **Recuperación de AD:** la Recycle Bin se activa antes de necesitarla, y solo restaura lo borrado después. Con
  una OU se restaura primero la OU y luego su contenido. La restauración autoritativa sube la versión +100000 para que
  gane la copia restaurada.
- **Replicación:** AD y SYSVOL se replican por mecanismos distintos (replicación de AD y DFSR). `/AdeP` empuja,
  `/Ade` trae.

**Siguiente:** m15 y m16 (Azure Arc y Windows Server en Azure), en preparación.
