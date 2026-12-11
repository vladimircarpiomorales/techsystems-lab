# m06 · DNS

**Objetivo:** dominar el DNS de un bosque de AD. Zonas integradas y su replicación, registros, zonas secundarias,
stub zones, conditional forwarders, DNS policies con zone scopes, DNSSEC, GlobalNames y scavenging. Cada
característica se prueba preguntando desde el cliente CLI, desde SRV1 o directamente a DC1 y DC2.

## Qué se montó

Un guion, [`practica-m06.sh`](practica-m06.sh), con las fases `zonas`, `registros`, `secundaria`, `reenvio`,
`politicas`, `dnssec` y `extras`.

1. **Zonas integradas en AD**: `techsystems.internal` (partición `DomainDnsZones`, ámbito Domain) y
   `_msdcs.techsystems.internal` (ámbito Forest). Dos zonas inversas nuevas, `80.168.192.in-addr.arpa` y
   `90.168.192.in-addr.arpa`, con actualización dinámica segura.
2. **Registros**: A, CNAME (`www`), MX (`correo`), SRV (`_intranet._tcp`), TXT y PTR. Round robin con `app`
   (SRV1 y SRV2). Se lee el SOA con `nslookup -debug` y `dnscmd`.
3. **Zona secundaria en SRV1**: transferencia denegada por defecto, `TransferToSecureServers` con NOTIFY, y
   cambios que llegan por IXFR.
4. **Stub zone y conditional forwarder** para `socios.internal`; forwarders del servidor (`1.1.1.1`, `9.9.9.9`) y
   root hints.
5. **DNS policies**: `client subnet` + **zone scope** `Puestos` para que los clientes vean otra IP de
   `intranet`; políticas `DENY` e `IGNORE`; **recursion scope** `SinInternet` para los servidores.
6. **DNSSEC** en `tienda.internal`: firma, claves KSK y ZSK, trust anchors distribuidos al bosque y una regla
   **NRPT** en el cliente. También la zona **GlobalNames**.
7. **Scavenging** (aging de 7 + 7 días) y diagnóstico: `Test-DnsServer`, `dcdiag /test:dns` y el log Audit.

## Esquemas

![Ámbitos de replicación de una zona integrada en AD sobre DC1, DC2 y SRV1 de TechSystems: Forest y Domain llegan a los DNS de los DCs, la zona de fichero de SRV1 necesita transferencia, y el ámbito Custom solo a los enlisted](img/dns-ambitos.svg)

*Ámbitos de replicación de una zona integrada en AD sobre DC1, DC2 y SRV1 de TechSystems: Forest y Domain llegan a los DNS de los DCs, la zona de fichero de SRV1 necesita transferencia, y el ámbito Custom solo a los enlisted*

![Secundaria, stub zone y conditional forwarder comparados: qué guarda cada uno, de dónde lo obtiene y qué pasa si el servidor del socio cambia de IP](img/dns-secundaria-stub-cf.svg)

*Secundaria, stub zone y conditional forwarder comparados: qué guarda cada uno, de dónde lo obtiene y qué pasa si el servidor del socio cambia de IP*

![Una zona, dos zone scopes: los clientes de la subred Puestos (CLI, 192.168.80.50) reciben la intranet de SRV2 (192.168.80.22) y los servidores la de SRV1 (192.168.80.21), según la directiva de nivel zona](img/dns-policy-scope.svg)

*Una zona, dos zone scopes: los clientes de la subred Puestos (CLI, 192.168.80.50) reciben la intranet de SRV2 (192.168.80.22) y los servidores la de SRV1 (192.168.80.21), según la directiva de nivel zona*

## Capturas

![DNS Manager: zonas integradas en AD, la zona GlobalNames y `tienda.internal` firmada con DNSSEC (DC1 como Key Master).](capturas/dns-zonas.png)

*DNS Manager: zonas integradas en AD, la zona GlobalNames y `tienda.internal` firmada con DNSSEC (DC1 como Key Master).*

![Registros de la zona `techsystems.internal`: los DC, el clúster CLU1, el rol FS-CLU1, MX, SPF y un CNAME.](capturas/dns-registros.png)

*Registros de la zona `techsystems.internal`: los DC, el clúster CLU1, el rol FS-CLU1, MX, SPF y un CNAME.*

## Salidas reales

DC2 tarda hasta 180 segundos (polling interval) en ver una zona nueva de DC1
([`salidas/05b-dc2-sondeo.txt`](salidas/05b-dc2-sondeo.txt)):

```
180
...
80.168.192.in-addr.arpa Primary            True Domain
90.168.192.in-addr.arpa Primary            True Domain
```

Secundaria en SRV1 con la transferencia completa hecha ([`salidas/20-secundaria-ok.txt`](salidas/20-secundaria-ok.txt)):

```
ZoneType                   : Secondary
IsDsIntegrated             : False
ZoneFile                   : techsystems.internal.dns
LastSuccessfulZoneTransfer : 08/12/2026 13:25:45
LastZoneTransferResult     : 0
```

Una DNS policy por subred: el cliente ve otra IP que el resto
([`salidas/36-cli-ve-otra-ip.txt`](salidas/36-cli-ve-otra-ip.txt) y
[`salidas/37-srv1-ve-la-normal.txt`](salidas/37-srv1-ve-la-normal.txt)):

```
intranet.techsystems.internal    A 192.168.80.22
...
intranet.techsystems.internal    A 192.168.80.21
```

NRPT exigiendo DNSSEC a una zona que no está firmada ([`salidas/54-cli-nrpt-zona-sin-firmar.txt`](salidas/54-cli-nrpt-zona-sin-firmar.txt)):

```
Resolve-DnsName : portal.socios.internal : Unsecured DNS packet
...
    + FullyQualifiedErrorId : DNS_ERROR_UNSECURE_PACKET,Microsoft.DnsClient.Commands.ResolveDnsName
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| DC2 no encuentra la zona inversa recién creada en DC1: «The zone 80.168.192.in-addr.arpa was not found on server DC2» (error 9601, [salida 05](salidas/05-dc2-ve-la-inversa.txt)) | Las zonas integradas llegan por replicación de AD y el servicio DNS sondea AD solo cada 180 s | Esperar el polling interval (`Get-DnsServerDsSetting`): tras 180 s la ve |
| DC1 contestaba «DNS name does not exist» al PTR de DC2 y DC2 sí lo tenía ([salida 06b](salidas/06b-ptr-dc2-multimaestro.txt)) | El PTR lo registró DC2 en su propia copia y aún no había llegado a DC1 | `repadmin /syncall DC2 /APed` y repetir la consulta |
| La zona secundaria nace con `IsShutdown : True` y resultado `9005`, y el evento 6525 dice que el master la rechazó ([salida 18](salidas/18-secundaria-denegada.txt)) | Una zona integrada en AD trae `SecureSecondaries = NoTransfer` ([salida 17](salidas/17-transferencias-por-defecto.txt)) | `Set-DnsServerPrimaryZone -SecureSecondaries TransferToSecureServers -SecondaryServers 192.168.80.21` ([salida 19](salidas/19-permitir-transferencia.txt)) |
| `Remove-DnsServerResourceRecord` en SRV1 falla con el error 9611 ([salida 22](salidas/22-srv1-recibe-ixfr.txt)) | Una secundaria es de solo lectura | Borrar el registro en el primario: el serial pasa de 92 a 94 ([salida 22b](salidas/22b-borrar-en-el-primario.txt)) |
| DC2 tiene el zone scope `Puestos` pero ninguna DNS policy ([salida 38](salidas/38-dc2-sin-politica.txt), [38b](salidas/38b-dc2-scope-replicado.txt)) | El zone scope vive en la zona y se replica por AD (tras otros 190 s). Las query resolution policies y las client subnets son de cada servidor | Crear las policies en cada servidor DNS |

## Lo aprendido

- **Zona integrada en AD:** multimaestro, con secure dynamic update, solo en DCs. `DomainDnsZones` usa el ámbito
  Domain y `ForestDnsZones` el ámbito Forest. Una zona nueva puede tardar hasta 180 s en llegar a otro DC.
- **Secundaria, stub y conditional forwarder:** la secundaria es una copia de solo lectura, en fichero. La stub
  solo guarda SOA y NS y se actualiza sola. El conditional forwarder no guarda registros: reenvía.
- **Los forwarders no se replican** (se ponen en cada DNS), igual que las policies y las client subnets. El zone
  scope sí, porque pertenece a la zona.
- **DNSSEC** da autenticidad e integridad, no cifra. El cliente no valida por sí mismo: una regla NRPT le exige
  validar un espacio de nombres, y si la zona no está firmada da «Unsecured DNS packet».
- **Aging y scavenging** son dos ajustes, y por defecto ninguno está activo. Los registros estáticos no se borran
  nunca, y el evento 2502 indica que no había nada que visitar.

**Siguiente:** [m07 · DHCP](../m07/): scopes, reservas, opciones y DHCP failover.
