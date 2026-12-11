# m03 · Sites y bosques

**Objetivo:** modelar la red física en AD con dos sites (Madrid y Valencia), ver cómo replican los DC entre
ellos y establecer un forest trust bidireccional con un segundo bosque. El segundo bosque es temporal, para
la práctica.

## Qué se montó

1. **Sites y subnets** ([`practica-m03.sh`](practica-m03.sh), fase `sitios`):
   - `Default-First-Site-Name` se renombra a **Madrid** y se crea **Valencia**.
   - Subnets `192.168.80.0/24` (Madrid, CPD) y `192.168.90.0/24` (Valencia, oficina).
   - Site link **MAD-VLC**: coste 100, replicación cada 15 minutos.
   - DC2 y la cuenta RODC1 se mueven a Valencia con `Move-ADDirectoryServer`.
2. **Replicación entre sites** (fase `replicacion`): `repadmin /kcc`, `/showrepl`, connection objects, ISTG y
   bridgeheads, y una prueba con la OU temporal `PruebaReplica` creada en DC1 y vista en DC2. Se mide con
   `repadmin /showobjmeta` y `Get-ADReplicationPartnerMetadata`. Después se activa la notification entre sites
   (`options=1` en el site link).
3. **Segundo bosque** (fase `bosque`): SRV1 pasa a ser el primer DC de
   `datacorp.internal` (NetBIOS `DATACORP`).
4. **Forest trust** (fase `trust`):
   - Conditional forwarders DNS en los dos sentidos: sin ellos, un bosque no encuentra al otro.
   - No existe un cmdlet `New-ADTrust`: el trust **bidireccional** se crea con la clase .NET `Forest`
     (`CreateTrustRelationship`).
   - Se verifica con `netdom trust` y `nltest`, se hace una consulta a un usuario del otro bosque y se activa
     **selective authentication**.
5. **Limpieza** (fase `limpiar`): se borran el trust y el forwarder, y SRV1 vuelve a su instantánea `fin-m02`.

## Esquemas

![TechSystems con dos sites: Madrid (192.168.80.0/24, DC1) y Valencia (192.168.90.0/24, DC2 y RODC1), unidos por el site link MAD-VLC](img/sites-madrid-valencia.svg)

*TechSystems con dos sites: Madrid (192.168.80.0/24, DC1) y Valencia (192.168.90.0/24, DC2 y RODC1), unidos por el site link MAD-VLC*

![Los tipos de trust dentro y entre forests: parent-child, tree-root, shortcut, forest trust y external](img/trust-tipos.svg)

*Los tipos de trust dentro y entre forests: parent-child, tree-root, shortcut, forest trust y external*

![El lab de DataCorp: dos forests con un forest trust bidireccional y un conditional forwarder en cada sentido](img/forest-trust-datacorp.svg)

*El lab de DataCorp: dos forests con un forest trust bidireccional y un conditional forwarder en cada sentido*

## Capturas

![AD Sites and Services: DC1 en el site Madrid; DC2 y RODC1 en Valencia; cada subnet asociada a su site.](capturas/sites-subnets.png)

*AD Sites and Services: DC1 en el site Madrid; DC2 y RODC1 en Valencia; cada subnet asociada a su site.*

## Salidas reales

Madrid y Valencia con su subnet ([`salidas/05-subnets.txt`](salidas/05-subnets.txt)) y DC2 ya en Valencia
([`salidas/07-mover-dc2.txt`](salidas/07-mover-dc2.txt)):

```
Name            Site                                                             Location
----            ----                                                             --------
192.168.80.0/24 CN=Madrid,CN=Sites,CN=Configuration,DC=techsystems,DC=internal   Madrid, CPD
192.168.90.0/24 CN=Valencia,CN=Sites,CN=Configuration,DC=techsystems,DC=internal Valencia, oficina

Name  Site     IsReadOnly
----  ----     ----------
DC1   Madrid        False
DC2   Valencia      False
RODC1 Valencia       True
```

La OU creada en DC1 y vista en DC2: el origen de cada atributo
([`salidas/15-objmeta.txt`](salidas/15-objmeta.txt)):

```
Loc.USN                           Originating DSA  Org.USN  Org.Time/Date        Ver Attribute
=======                           =============== ========= =============        === =========
  16524                                Madrid\DC1     16545 2026-12-08 09:45:10    1 objectClass
  16524                              Valencia\DC2     16524 2026-12-08 09:45:12    1 ou
  16524                                Madrid\DC1     16545 2026-12-08 09:45:10    1 whenCreated
...
```

El forest trust creado ([`salidas/26-get-adtrust.txt`](salidas/26-get-adtrust.txt)):

```
Name                    : datacorp.internal
Direction               : BiDirectional
TrustType               : Uplevel
ForestTransitive        : True
SelectiveAuthentication : False
IntraForest             : False
```

Verificación del trust desde DC1 ([`salidas/28-verificar.txt`](salidas/28-verificar.txt)) y selective
authentication activada ([`salidas/31-selective-auth.txt`](salidas/31-selective-auth.txt)):

```
The trust between techsystems.internal and datacorp.internal has been successfully verified
...
Name                    : datacorp.internal
SelectiveAuthentication : True
```

## Problemas encontrados

| Síntoma | Causa | Solución |
|---|---|---|
| `repadmin /replsummary` y `/showrepl` listan `58 - RODC1.techsystems.internal` como error operativo ([salida 18](salidas/18-replsummary-queue.txt)) | La cuenta RODC1 del m02 es solo una cuenta *staged*: no hay ningún servidor detrás | Es esperado mientras RODC1 no se instale: DC1 y DC2 salen con 0 fallos |

No hubo más incidencias reseñables. Lo único que el guion tiene en cuenta es el orden: DNS en los dos sentidos
antes del trust, y `repadmin /kcc` tras mover DC2 para que el KCC rehaga la topología antes de medir.

## Lo aprendido

- **Site, domain y OU son tres cosas distintas.** Un site es de red: sus subnets deciden contra qué DC se
  autentica cada cliente. Una subnet sin site es un cliente sin site.
- **Replicación:** dentro de un site va por notification y sin comprimir. Entre sites va por intervalo
  (180 minutos por defecto, mínimo 15) y comprimida. El KCC crea las conexiones y el ISTG elige los bridgeheads.
- **`repadmin /replicate DESTINO ORIGEN PARTICIÓN`**: el destino va primero. `Get-ADReplicationFailure` vacío y
  `LastReplicationResult 0` significan replicación sana, y `showobjmeta` dice qué DC cambió qué y cuándo.
- **Forest trust:** transitivo entre los dominios de los dos bosques. Con selective authentication, ningún
  usuario de fuera entra en un recurso si no se le concede el permiso explícitamente.

**Siguiente:** [m04 · Usuarios y grupos](../m04/): OUs, cuentas, grupos con AGDLP, gMSA y dMSA, y delegación.
