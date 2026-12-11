# m07 · DHCP

**Objetivo:** montar el servicio DHCP de TechSystems. Se instala y autoriza el rol en AD, se crean los scopes de
Madrid y Valencia, el cliente pasa de IP fija a DHCP y al final se protege el servicio con **DHCP failover** entre
DC1 y SRV2, en los dos modos (load balance y hot standby).

## Qué se montó

Un guion, [`practica-m07.sh`](practica-m07.sh), con las fases `rol`, `ambitos`, `cliente`, `politicas`,
`failover`, `averias` y `copias`.

1. **Rol y autorización**: `Install-WindowsFeature DHCP` en DC1, grupos de seguridad DHCP y `Add-DhcpServerInDC`.
2. **Scopes**:
   - `Madrid - Puestos`: `192.168.80.100-199`, con la exclusión `.100-.109` y lease de 8 horas.
   - Opciones: router (3), DNS (6) y dominio (15). El scope `Valencia - Puestos` es `192.168.90.100-199`.
   - Un superscope de prueba, creado y borrado.
3. **Cliente CLI a DHCP**: se ve el DORA en el log del servidor, se crea una **reservation** para su MAC
   (`192.168.80.50`) y se configura el DNS dinámico en nombre del cliente con una credencial propia.
4. **Policies y filtros**: una policy por MAC (`Portatiles`, lease de 2 horas y otro sufijo DNS) y un filtro
   **Deny** que deja al cliente sin dirección.
5. **Failover** con SRV2 como partner: `DC1-SRV2` en load balance 50/50 y después en **hot standby** (DC1 activo,
   SRV2 standby con el 10 % reservado). Se para DC1 para ver al partner atender al cliente.
6. **Averías de IP y copias**: conflict detection, cliente sin IP, `Export-DhcpServer` y backup de la base.

## Esquemas

![Los cuatro niveles de opciones DHCP, de servidor a reservation, con los valores del lab: gana el nivel más específico](img/dhcp-opciones.svg)

*Los cuatro niveles de opciones DHCP, de servidor a reservation, con los valores del lab: gana el nivel más específico*

![DORA entre CLI y DC1 y la renovación al 50 % (T1) y al 87,5 % (T2) del lease](img/dhcp-dora.svg)

*DORA entre CLI y DC1 y la renovación al 50 % (T1) y al 87,5 % (T2) del lease*

![Failover de DHCP entre DC1 y SRV2: load balance y hot standby, lo que se replica y lo que no](img/dhcp-failover.svg)

*Failover de DHCP entre DC1 y SRV2: load balance y hot standby, lo que se replica y lo que no*

## Capturas

![Consola DHCP: los scopes de Madrid y Valencia; el de Madrid con la failover relationship `DC1-SRV2`.](capturas/dhcp-failover.png)

*Consola DHCP: los scopes de Madrid y Valencia; el de Madrid con la failover relationship `DC1-SRV2`.*

## Salidas reales

El cliente recién pasado a DHCP coge la primera dirección libre tras la exclusión
([`salidas/12-lease-en-el-servidor.txt`](salidas/12-lease-en-el-servidor.txt)):

```
IPAddress      ClientId          HostName                 AddressState LeaseExpiryTime
---------      --------          --------                 ------------ ---------------
192.168.80.110 52-54-00-5a-cb-80 CLI.techsystems.internal Active       08/12/2026 23:17:11
```

Con el filtro Deny, el cliente no consigue lease y se queda con una dirección APIPA
([`salidas/24-cli-denegado.txt`](salidas/24-cli-denegado.txt)):

```
An error occurred while renewing interface Ethernet : unable to contact your DHCP server. Request has timed out.
...
169.254.143.208    WellKnown    Preferred
```

El failover en load balance justo tras crearlo ([`salidas/30-failover-loadbalance.txt`](salidas/30-failover-loadbalance.txt)):

```
Name                : DC1-SRV2
PartnerServer       : srv2.techsystems.internal
Mode                : LoadBalance
LoadBalancePercent  : 50
MaxClientLeadTime   : 01:00:00
StateSwitchInterval : 00:10:00
State               : Startup
```

Cambio de modo a hot standby: cada servidor con su rol ([`salidas/38-hot-standby.txt`](salidas/38-hot-standby.txt)):

```
Mode           : HotStandby
ServerRole     : Active
ReservePercent : 10
State          : Normal
...
Mode           : HotStandby
ServerRole     : Standby
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| Al arrancar, el servicio DHCP no sirve: eventos 1059 y 1046 «not authorized to start» ([salida 04b](salidas/04b-eventos-autorizacion.txt)) | En un dominio, un servidor DHCP tiene que estar autorizado en AD | `Add-DhcpServerInDC`: pasa al evento 1044 «authorized to start. It is servicing clients now» (también sale el 1056 por no haber credencial de DNS dinámico) |
| La fase del cliente se repitió entera: el agente QEMU de CLI se caía | No consta la causa | Se deshicieron reservation, lease, registro A y credencial DNS y se volvió a la instantánea `fin-m06` |
| `Add-DhcpServerv4Failover` se queda colgado | Sin `-Force` espera una confirmación que nadie da. Además, lanzado por remoting no puede salir a otro servidor (double hop) | Con `-Force`, ejecutado en una tarea programada como Administrator (así lo hace el guion) |
| Cambiar el lease de DC1 a 1 día no llega a SRV2: DC1 muestra `1.00:00:00` y SRV2 `08:00:00` ([salida 32](salidas/32-cambio-sin-replicar.txt)) | El failover no replica solo los cambios del scope | `Invoke-DhcpServerv4FailoverReplication -Force` ([salida 33](salidas/33-replicar.txt)) |
| Con DC1 parado, CLI renueva en SRV2 pero sin servidores DNS: `Resolve-DnsName` da timeout ([salida 35b](salidas/35b-cli-sin-dns.txt)) | Las **opciones de servidor** (las de nivel servidor, como DNS y dominio) no se replican por el failover | Ponerlas también en SRV2 ([salida 38b](salidas/38b-opciones-en-srv2.txt)) |

## Lo aprendido

- **DORA:** Discover, Offer, Request, Acknowledge. Un servidor DHCP en un dominio solo sirve si está autorizado
  en AD. Una **reservation** liga una IP a una MAC, y la IP puede estar fuera del rango del scope.
- **Orden de las opciones:** reservation, policy, scope y servidor, del más específico al más general. Una policy
  puede dar otro lease y otro sufijo DNS según la MAC o el fabricante.
- **Failover:** load balance reparte la carga (50/50 por defecto). Hot standby tiene un servidor activo y un standby
  con un porcentaje reservado. Tras cortarse la comunicación, el estado pasa a `CommunicationInterrupted`.
  `Set-DhcpServerv4Failover -Mode` permite cambiar de modo.
- **Lo que no se replica solo:** las opciones de servidor y los cambios de scope hasta que se fuerza la
  replicación. Después de montar el failover hay que comprobar los dos servidores.

**Siguiente:** [m08 · Gestión remota](../m08/): Windows Admin Center, PowerShell remoting, double hop, JEA y OpenSSH.
