#!/bin/bash
# m06 · DNS: zonas integradas en AD y particiones, zona inversa, registros, secundaria y stub,
# forwarders y conditional forwarders, caché, DNS policies, DNSSEC con NRPT, GlobalNames, aging/scavenging.
# Fases: bash practica-m06.sh zonas | registros | secundaria | reenvio | politicas | dnssec | extras
# `adm VM` = el comando dentro de Invoke-Command -ComputerName <VM> -Credential TECHSYSTEMS\Administrator
# (ps.sh corre como SYSTEM). La salida muestra solo el comando de dentro.
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
CRED='$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force));'
SOLO=$2  # opcional: solo los pasos cuyo fichero empieza por esto (p. ej. 05b)
paso() { # vm fichero comando-que-se-muestra [comando-real]
  [ -n "$SOLO" ] && [[ "$2" != $SOLO* ]] && return
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
adm() { # vm fichero comando  (como Domain Admin en esa VM)
  h=$(echo "${1#az802-}" | tr a-z A-Z)
  paso "$1" "$2" "$3" "$CRED Invoke-Command -ComputerName $h -Credential \$c -ScriptBlock { $3 } 2>&1 | Out-String -Width 200"; }
dc1() { adm az802-dc1 "$@"; }
dc2() { adm az802-dc2 "$@"; }
srv1() { adm az802-srv1 "$@"; }
srv2() { adm az802-srv2 "$@"; }
cli() { paso az802-cli "$@"; }

case $1 in
zonas)
  dc1 01-zonas-iniciales 'Get-DnsServerZone | Format-Table ZoneName,ZoneType,IsDsIntegrated,ReplicationScope,DirectoryPartitionName,IsAutoCreated,DynamicUpdate -AutoSize'
  dc1 02-particiones 'Get-DnsServerDirectoryPartition | Format-Table DirectoryPartitionName,State,Flags,@{n="Zonas";e={$_.Zones -join ", "}} -AutoSize
Get-DnsServerDirectoryPartition -Name DomainDnsZones.techsystems.internal | Format-List DirectoryPartitionName,ReplicaCount,Replicas
Get-ADObject -SearchBase "DC=DomainDnsZones,DC=techsystems,DC=internal" -LDAPFilter "(objectClass=dnsZone)" | Format-Table Name,DistinguishedName -AutoSize'
  dc1 03-nodos-en-ad 'Get-ADObject -SearchBase "DC=techsystems.internal,CN=MicrosoftDNS,DC=DomainDnsZones,DC=techsystems,DC=internal" -LDAPFilter "(objectClass=dnsNode)" -SearchScope OneLevel | Select-Object -First 15 Name,DistinguishedName | Format-Table -AutoSize
(Get-ADObject -SearchBase "DC=techsystems.internal,CN=MicrosoftDNS,DC=DomainDnsZones,DC=techsystems,DC=internal" -LDAPFilter "(objectClass=dnsNode)").Count'
  dc1 04-zona-inversa 'Add-DnsServerPrimaryZone -NetworkId "192.168.80.0/24" -ReplicationScope Domain -DynamicUpdate Secure -PassThru | Format-List ZoneName,ZoneType,IsDsIntegrated,ReplicationScope,DynamicUpdate
Add-DnsServerPrimaryZone -NetworkId "192.168.90.0/24" -ReplicationScope Domain -DynamicUpdate Secure -PassThru | Format-Table ZoneName,ZoneType,ReplicationScope -AutoSize'
  dc2 05-dc2-ve-la-inversa 'repadmin /syncall DC2 /Ade | Select-Object -Last 2
Start-Sleep 20
Get-DnsServerZone -Name 80.168.192.in-addr.arpa | Format-List ZoneName,ZoneType,IsDsIntegrated,ReplicationScope'
  dc2 05b-dc2-sondeo '(Get-DnsServerDsSetting).PollingInterval
Get-ADObject -Server DC2 -SearchBase "CN=MicrosoftDNS,DC=DomainDnsZones,DC=techsystems,DC=internal" -LDAPFilter "(objectClass=dnsZone)" | Format-Table Name -AutoSize
Start-Sleep 180
Get-DnsServerZone | Where-Object IsReverseLookupZone | Where-Object IsDsIntegrated | Format-Table ZoneName,ZoneType,IsDsIntegrated,ReplicationScope -AutoSize'
  [ -z "$SOLO" ] && { for v in dc1 dc2 srv1 srv2 cli; do "$PS" az802-$v "ipconfig /registerdns" >/dev/null; done; sleep 60; }
  dc1 06-ptr-registrados 'Get-DnsServerResourceRecord -ZoneName 80.168.192.in-addr.arpa -RRType Ptr | Format-Table HostName,RecordType,Timestamp,@{n="Apunta a";e={$_.RecordData.PtrDomainName}} -AutoSize'
  dc1 06b-ptr-dc2-multimaestro 'foreach ($dns in "192.168.80.10","192.168.80.11") { "--- preguntando a $dns"; Resolve-DnsName 11.80.168.192.in-addr.arpa -Type PTR -Server $dns -DnsOnly 2>&1 | Out-String -Width 120 }
repadmin /syncall DC2 /APed | Select-Object -Last 1
Start-Sleep 10
"--- tras repadmin /syncall DC2 /APed, en DC1:"; Resolve-DnsName 11.80.168.192.in-addr.arpa -Type PTR -Server 192.168.80.10 -DnsOnly | Format-Table Name,NameHost -AutoSize'
  dc1 07-dynamic-update 'Get-DnsServerZone techsystems.internal | Format-List ZoneName,DynamicUpdate,IsDsIntegrated
Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name CLI | Format-List HostName,RecordType,Timestamp,TimeToLive,RecordData
Import-Module ActiveDirectory; (Get-Acl "AD:DC=CLI,DC=techsystems.internal,CN=MicrosoftDNS,DC=DomainDnsZones,DC=techsystems,DC=internal").Access | Where-Object IdentityReference -like "*CLI*" | Format-Table IdentityReference,ActiveDirectoryRights,AccessControlType -AutoSize'
  ;;
registros)
  dc1 08-registros-a-cname 'Add-DnsServerResourceRecordA -ZoneName techsystems.internal -Name intranet -IPv4Address 192.168.80.21 -CreatePtr
Add-DnsServerResourceRecordCName -ZoneName techsystems.internal -Name www -HostNameAlias intranet.techsystems.internal
Add-DnsServerResourceRecordA -ZoneName techsystems.internal -Name app -IPv4Address 192.168.80.21 -TimeToLive 00:05:00
Add-DnsServerResourceRecordA -ZoneName techsystems.internal -Name app -IPv4Address 192.168.80.22 -TimeToLive 00:05:00
Get-DnsServerResourceRecord -ZoneName techsystems.internal | Where-Object HostName -in "intranet","www","app" | Format-Table HostName,RecordType,TimeToLive,@{n="Datos";e={$_.RecordData.IPv4Address,$_.RecordData.HostNameAlias -ne $null -join ""}} -AutoSize
Get-DnsServerResourceRecord -ZoneName 80.168.192.in-addr.arpa -Name 21 | Format-Table HostName,RecordType,@{n="Apunta a";e={$_.RecordData.PtrDomainName}} -AutoSize'
  dc1 09-registros-mx-srv-txt 'Add-DnsServerResourceRecordA -ZoneName techsystems.internal -Name correo -IPv4Address 192.168.80.22
Add-DnsServerResourceRecordMX -ZoneName techsystems.internal -Name "." -MailExchange correo.techsystems.internal -Preference 10
Add-DnsServerResourceRecord -ZoneName techsystems.internal -Srv -Name _intranet._tcp -DomainName intranet.techsystems.internal -Priority 0 -Weight 100 -Port 443
Add-DnsServerResourceRecord -ZoneName techsystems.internal -Txt -Name "." -DescriptiveText "v=spf1 mx -all"
Get-DnsServerResourceRecord -ZoneName techsystems.internal -RRType Mx | Format-Table HostName,RecordType,@{n="Datos";e={"$($_.RecordData.Preference) $($_.RecordData.MailExchange)"}} -AutoSize
Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name _intranet._tcp -RRType Srv | Format-Table HostName,RecordType,@{n="Datos";e={"$($_.RecordData.Priority) $($_.RecordData.Weight) $($_.RecordData.Port) $($_.RecordData.DomainName)"}} -AutoSize
Get-DnsServerResourceRecord -ZoneName techsystems.internal -RRType Txt | Format-Table HostName,RecordType,@{n="Datos";e={$_.RecordData.DescriptiveText}} -AutoSize'
  dc1 10-soa-ns 'Get-DnsServerResourceRecord -ZoneName techsystems.internal -RRType Soa | Select-Object -ExpandProperty RecordData | Format-List
Get-DnsServerResourceRecord -ZoneName techsystems.internal -RRType Ns | Format-Table HostName,RecordType,@{n="Servidor";e={$_.RecordData.NameServer}} -AutoSize'
  cli 11-cli-resolve 'Resolve-DnsName www.techsystems.internal | Format-Table Name,Type,TTL,Section,NameHost,IPAddress -AutoSize
Resolve-DnsName techsystems.internal -Type MX | Format-Table Name,Type,NameExchange,Preference -AutoSize
Resolve-DnsName _intranet._tcp.techsystems.internal -Type SRV | Format-Table Name,Type,NameTarget,Port,Priority,Weight -AutoSize
Resolve-DnsName 192.168.80.21 | Format-Table Name,Type,NameHost -AutoSize'
  cli 12-cli-round-robin '1..4 | ForEach-Object { Clear-DnsClientCache; (Resolve-DnsName app.techsystems.internal -Type A).IPAddress -join "  " }'
  cli 13-cli-nslookup 'nslookup -type=soa techsystems.internal 2>&1
nslookup -debug intranet.techsystems.internal 2>&1 | Select-Object -First 75'
  cli 14-cli-cache 'Clear-DnsClientCache; Resolve-DnsName www.techsystems.internal | Out-Null
Get-DnsClientCache | Where-Object Entry -like "*techsystems*" | Format-Table Entry,RecordName,RecordType,Status,TimeToLive,Data -AutoSize
(ipconfig /displaydns | Out-String) -split "\n\s*\n" | Where-Object { $_ -match "Record Name . . . . . : (www|intranet).techsystems.internal" }'
  dc1 15-dnscmd 'dnscmd /enumzones
dnscmd /zoneprint techsystems.internal | Select-Object -First 45'
  ;;
secundaria)
  srv1 16-srv1-instalar-dns 'Install-WindowsFeature DNS -IncludeManagementTools | Format-List Success,RestartNeeded,ExitCode,FeatureResult
Get-DnsServerZone | Format-Table ZoneName,ZoneType,IsAutoCreated -AutoSize'
  dc1 17-transferencias-por-defecto 'Get-DnsServerZone techsystems.internal | Format-List ZoneName,SecureSecondaries,SecondaryServers,Notify,NotifyServers'
  srv1 18-secundaria-denegada 'Add-DnsServerSecondaryZone -Name techsystems.internal -ZoneFile techsystems.internal.dns -MasterServers 192.168.80.10
Start-Sleep 20
Get-DnsServerZone techsystems.internal | Format-List ZoneName,ZoneType,IsPaused,IsShutdown,MasterServers,LastZoneTransferAttempt,LastSuccessfulZoneTransfer,LastZoneTransferResult
Get-WinEvent -FilterHashtable @{LogName="DNS Server";StartTime=(Get-Date).AddMinutes(-2)} -MaxEvents 3 | Format-List TimeCreated,Id,Message'
  dc1 19-permitir-transferencia 'Set-DnsServerPrimaryZone -Name techsystems.internal -SecureSecondaries TransferToSecureServers -SecondaryServers 192.168.80.21 -Notify NotifyServers -NotifyServers 192.168.80.21 -PassThru | Format-List ZoneName,SecureSecondaries,SecondaryServers,Notify,NotifyServers'
  srv1 20-secundaria-ok 'Start-DnsServerZoneTransfer -Name techsystems.internal -FullTransfer
Start-Sleep 15
Get-DnsServerZone techsystems.internal | Format-List ZoneName,ZoneType,IsDsIntegrated,ZoneFile,MasterServers,LastSuccessfulZoneTransfer,LastZoneTransferResult
(Get-DnsServerResourceRecord -ZoneName techsystems.internal).Count
Get-ChildItem C:\Windows\System32\dns\techsystems.internal.dns | Format-Table Name,Length,LastWriteTime -AutoSize'
  dc1 21-notify-incremental 'Add-DnsServerResourceRecordA -ZoneName techsystems.internal -Name nuevo -IPv4Address 192.168.80.30
(Get-DnsServerResourceRecord -ZoneName techsystems.internal -RRType Soa).RecordData.SerialNumber
Start-Sleep 20'
  srv1 22-srv1-recibe-ixfr 'Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name nuevo | Format-Table HostName,RecordType,@{n="IP";e={$_.RecordData.IPv4Address}} -AutoSize
(Get-DnsServerResourceRecord -ZoneName techsystems.internal -RRType Soa).RecordData.SerialNumber
Get-DnsServerZone techsystems.internal | Format-List LastSuccessfulZoneTransfer,LastZoneTransferResult
Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name nuevo | Remove-DnsServerResourceRecord -ZoneName techsystems.internal -Force 2>&1'
  dc1 22b-borrar-en-el-primario 'Remove-DnsServerResourceRecord -ZoneName techsystems.internal -Name nuevo -RRType A -Force
(Get-DnsServerResourceRecord -ZoneName techsystems.internal -RRType Soa).RecordData.SerialNumber'
  srv1 23-socios-primaria-fichero 'Add-DnsServerPrimaryZone -Name socios.internal -ZoneFile socios.internal.dns -DynamicUpdate None -PassThru | Format-List ZoneName,ZoneType,IsDsIntegrated,ZoneFile,DynamicUpdate
Add-DnsServerResourceRecordA -ZoneName socios.internal -Name portal -IPv4Address 192.168.80.21
Get-DnsServerZone socios.internal | Format-List SecureSecondaries,SecondaryServers
Get-Content C:\Windows\System32\dns\socios.internal.dns -EA SilentlyContinue | Select-Object -First 5; "(el fichero se escribe al guardar la zona:)"; dnscmd /zonewriteback socios.internal | Out-Null
Get-Content C:\Windows\System32\dns\socios.internal.dns | Where-Object { $_ -and $_ -notmatch "^;" }'
  dc1 24-stub-zone 'Add-DnsServerStubZone -Name socios.internal -MasterServers 192.168.80.21 -ReplicationScope Forest -PassThru | Format-List ZoneName,ZoneType,IsDsIntegrated,ReplicationScope,MasterServers
Start-Sleep 20
Get-DnsServerZone socios.internal | Format-List ZoneName,ZoneType,LastZoneTransferAttempt,LastSuccessfulZoneTransfer,LastZoneTransferResult
Start-DnsServerZoneTransfer -Name socios.internal; Start-Sleep 15
Get-DnsServerZone socios.internal | Format-List ZoneName,ZoneType,LastZoneTransferAttempt,LastSuccessfulZoneTransfer,LastZoneTransferResult
Get-DnsServerResourceRecord -ZoneName socios.internal | Format-Table HostName,RecordType,@{n="Datos";e={$_.RecordData.NameServer,$_.RecordData.IPv4Address,$_.RecordData.PrimaryServer -ne $null -join ""}} -AutoSize
Resolve-DnsName portal.socios.internal -Server 127.0.0.1 -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize'
  ;;
reenvio)
  dc1 25-forwarders-actuales 'Get-DnsServerForwarder | Format-List IPAddress,UseRootHint,Timeout,EnableReordering'
  cli 26-cli-resuelve-internet 'Resolve-DnsName www.microsoft.com | Format-Table Name,Type,TTL,NameHost,IPAddress -AutoSize'
  dc2 27b-dc2-forwarders-sin-cambiar 'Get-DnsServerForwarder | Format-List IPAddress,UseRootHint,Timeout'
  dc1 27-set-forwarders 'Set-DnsServerForwarder -IPAddress 1.1.1.1,9.9.9.9 -UseRootHint $true -Timeout 3 -PassThru | Format-List IPAddress,UseRootHint,Timeout
Clear-DnsServerCache -Force
Resolve-DnsName www.debian.org -Server 127.0.0.1 -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize'
  dc1 28-root-hints '(Get-DnsServerRootHint).Count
Get-DnsServerRootHint | Select-Object -First 3 | ForEach-Object { "{0}  {1}" -f $_.NameServer.RecordData.NameServer, (($_.IPAddress.RecordData | ForEach-Object { "$($_.IPv4Address)$($_.IPv6Address)" }) -join ", ") }
Get-DnsServerRecursion | Format-List Enable,Timeout,AdditionalTimeout,RetryInterval,SecureResponse'
  dc1 29-stub-a-conditional 'Remove-DnsServerZone -Name socios.internal -Force
Add-DnsServerConditionalForwarderZone -Name socios.internal -MasterServers 192.168.80.21 -ReplicationScope Forest -PassThru | Format-List ZoneName,ZoneType,IsDsIntegrated,ReplicationScope,MasterServers,ForwarderTimeout
Get-DnsServerZone | Where-Object ZoneType -eq Forwarder | Format-Table ZoneName,ZoneType,IsDsIntegrated,ReplicationScope -AutoSize'
  dc2 30-dc2-tiene-el-conditional 'repadmin /syncall DC2 /Aed | Select-Object -Last 1
Start-Sleep 190
Get-DnsServerZone socios.internal | Format-List ZoneName,ZoneType,IsDsIntegrated,ReplicationScope,MasterServers
Resolve-DnsName portal.socios.internal -Server 127.0.0.1 -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize'
  cli 31-cli-socios 'Clear-DnsClientCache; Resolve-DnsName portal.socios.internal | Format-Table Name,Type,TTL,IPAddress -AutoSize'
  dc1 32-cache-servidor 'Get-DnsServerCache | Format-List MaxTTL,MaxNegativeTTL,LockingPercent,EnablePollutionProtection,StoreEmptyAuthenticationResponse
Show-DnsServerCache | Where-Object HostName -match "debian|microsoft|socios" | Select-Object -First 8 | Format-Table HostName,RecordType,TimeToLive -AutoSize
Clear-DnsServerCache -Force; "Tras Clear-DnsServerCache: " + (Show-DnsServerCache | Where-Object HostName -match "debian|microsoft").Count + " entradas de debian/microsoft"'
  ;;
politicas)
  dc1 33-client-subnets 'Add-DnsServerClientSubnet -Name Puestos -IPv4Subnet 192.168.80.48/28
Add-DnsServerClientSubnet -Name Servidores -IPv4Subnet 192.168.80.0/27
Get-DnsServerClientSubnet | Format-Table Name,IPv4Subnet -AutoSize'
  dc1 34-zone-scope 'Add-DnsServerZoneScope -ZoneName techsystems.internal -Name Puestos
Get-DnsServerZoneScope -ZoneName techsystems.internal | Format-Table ZoneScope,FileName -AutoSize
Add-DnsServerResourceRecordA -ZoneName techsystems.internal -ZoneScope Puestos -Name intranet -IPv4Address 192.168.80.22
Get-DnsServerResourceRecord -ZoneName techsystems.internal -ZoneScope Puestos | Format-Table HostName,RecordType,@{n="IP";e={$_.RecordData.IPv4Address}} -AutoSize'
  dc1 35-politica-por-subred 'Add-DnsServerQueryResolutionPolicy -Name IntranetPuestos -Action ALLOW -ClientSubnet "EQ,Puestos" -FQDN "EQ,intranet.techsystems.internal" -ZoneScope "Puestos,1" -ZoneName techsystems.internal -PassThru | Format-List Name,Action,ProcessingOrder,IsEnabled,Level,Criteria,Content
Get-DnsServerQueryResolutionPolicy -ZoneName techsystems.internal | Format-Table Name,Action,ProcessingOrder,IsEnabled -AutoSize'
  cli 36-cli-ve-otra-ip 'Clear-DnsClientCache; Resolve-DnsName intranet.techsystems.internal -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize
Resolve-DnsName www.techsystems.internal -DnsOnly | Format-Table Name,Type,NameHost,IPAddress -AutoSize'
  srv1 37-srv1-ve-la-normal 'Clear-DnsClientCache; Resolve-DnsName intranet.techsystems.internal -Server 192.168.80.10 -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize'
  dc2 38-dc2-sin-politica 'Get-DnsServerQueryResolutionPolicy -ZoneName techsystems.internal
Get-DnsServerZoneScope -ZoneName techsystems.internal | Format-Table ZoneScope -AutoSize
Get-DnsServerClientSubnet'
  dc2 38b-dc2-scope-replicado 'repadmin /syncall DC2 /Aed | Select-Object -Last 1
Start-Sleep 190
Get-DnsServerZoneScope -ZoneName techsystems.internal | Format-Table ZoneScope -AutoSize
Get-DnsServerResourceRecord -ZoneName techsystems.internal -ZoneScope Puestos -EA SilentlyContinue | Format-Table HostName,RecordType,@{n="IP";e={$_.RecordData.IPv4Address}} -AutoSize'
  dc1 39-bloquear-dominio 'Add-DnsServerQueryResolutionPolicy -Name BloquearApuestas -Action DENY -FQDN "EQ,*.apuestas.example,apuestas.example" -PassThru | Format-List Name,Action,Level,Criteria
Add-DnsServerQueryResolutionPolicy -Name IgnorarTXTPuestos -Action IGNORE -ClientSubnet "EQ,Puestos" -QType "EQ,TXT" -PassThru | Format-List Name,Action,Level,Criteria'
  cli 40-cli-bloqueado 'Resolve-DnsName www.apuestas.example -DnsOnly 2>&1 | Out-String -Width 150
Resolve-DnsName techsystems.internal -Type TXT -DnsOnly -QuickTimeout 2>&1 | Out-String -Width 150'
  dc1 41-recursion-scope 'Add-DnsServerRecursionScope -Name SinInternet -EnableRecursion $false
Get-DnsServerRecursionScope | Format-Table Name,EnableRecursion,Forwarder -AutoSize
Add-DnsServerQueryResolutionPolicy -Name ServidoresSinInternet -Action ALLOW -ApplyOnRecursion -RecursionScope SinInternet -ClientSubnet "EQ,Servidores" -PassThru | Format-List Name,Action,Level,Criteria,Content'
  dc1 41b-vaciar-cache 'Clear-DnsServerCache -Force; "Caché del servidor vaciada"'
  srv2 42-srv2-sin-recursion 'Clear-DnsClientCache; Resolve-DnsName www.debian.org -Server 192.168.80.10 -DnsOnly 2>&1 | Out-String -Width 150
Resolve-DnsName intranet.techsystems.internal -Server 192.168.80.10 -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize'
  cli 43-cli-con-recursion 'Clear-DnsClientCache; Resolve-DnsName www.debian.org -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize'
  dc1 44-quitar-politicas 'Get-DnsServerQueryResolutionPolicy | Format-Table Name,Action,Level,ProcessingOrder -AutoSize
Remove-DnsServerQueryResolutionPolicy -Name BloquearApuestas -Force; Remove-DnsServerQueryResolutionPolicy -Name IgnorarTXTPuestos -Force; Remove-DnsServerQueryResolutionPolicy -Name ServidoresSinInternet -Force
Remove-DnsServerRecursionScope -Name SinInternet -Force
Get-DnsServerQueryResolutionPolicy | Format-Table Name,Action,Level -AutoSize
Get-DnsServerQueryResolutionPolicy -ZoneName techsystems.internal | Format-Table Name,Action,Level -AutoSize'
  dc1 44b-quitar-scope 'Remove-DnsServerQueryResolutionPolicy -Name IntranetPuestos -ZoneName techsystems.internal -Force
Remove-DnsServerZoneScope -ZoneName techsystems.internal -Name Puestos -Force
Remove-DnsServerClientSubnet -Name Puestos -Force; Remove-DnsServerClientSubnet -Name Servidores -Force
Get-DnsServerZoneScope -ZoneName techsystems.internal | Format-Table ZoneScope -AutoSize
Get-DnsServerClientSubnet; "Subredes de cliente: ninguna"'
  ;;
dnssec)
  dc1 45-zona-tienda 'Add-DnsServerPrimaryZone -Name tienda.internal -ReplicationScope Forest -DynamicUpdate None -PassThru | Format-List ZoneName,ZoneType,IsDsIntegrated,ReplicationScope
Add-DnsServerResourceRecordA -ZoneName tienda.internal -Name www -IPv4Address 192.168.80.21
Add-DnsServerResourceRecordA -ZoneName tienda.internal -Name pagos -IPv4Address 192.168.80.22
Get-DnsServerResourceRecord -ZoneName tienda.internal | Format-Table HostName,RecordType -AutoSize'
  dc1 46-firmar-zona 'Invoke-DnsServerZoneSign -ZoneName tienda.internal -SignWithDefault -Force
Get-DnsServerZone tienda.internal | Format-List ZoneName,IsSigned,IsDsIntegrated
Get-DnsServerDnsSecZoneSetting -ZoneName tienda.internal | Format-List ZoneName,KeyMasterServer,IsKeyMasterServer,DenialOfExistence,NSec3HashAlgorithm,NSec3Iterations,NSec3OptOut,DistributeTrustAnchor,EnableRfc5011KeyRollover,DSRecordGenerationAlgorithm,DnsKeyRecordSetTtl,SignatureInceptionOffset'
  dc1 47-claves 'Get-DnsServerSigningKey -ZoneName tienda.internal | Format-Table KeyType,CryptoAlgorithm,KeyLength,KeyStorageProvider,CurrentState,IsRolloverEnabled,RolloverPeriod -AutoSize
Get-DnsServerResourceRecord -ZoneName tienda.internal | Group-Object RecordType | Format-Table Name,Count -AutoSize'
  dc1 48-respuesta-firmada 'Resolve-DnsName www.tienda.internal -Server 127.0.0.1 -DnssecOk -DnsOnly | Format-List Name,Type,TTL,Section,IPAddress,TypeCovered,Algorithm,Signer,Expires
Resolve-DnsName noexiste.tienda.internal -Server 127.0.0.1 -DnssecOk -DnsOnly 2>&1 | Select-Object -First 12 | Format-List Name,Type,Section,Algorithm,Signer,TypeCovered'
  dc1 49-anchors-antes 'Get-DnsServerTrustAnchor -Name tienda.internal 2>&1 | Out-String -Width 150
Get-DnsServerZone | Where-Object ZoneName -eq TrustAnchors | Format-Table ZoneName,ZoneType,IsDsIntegrated,ReplicationScope -AutoSize
Resolve-DnsName tienda.internal -Type DS -Server 127.0.0.1 -DnsOnly 2>&1 | Out-String -Width 150
Get-ChildItem C:\Windows\System32\dns\dsset-* | Format-Table Name,Length -AutoSize
Get-Content C:\Windows\System32\dns\dsset-tienda.internal'
  dc1 50-distribuir-anchor 'Set-DnsServerDnsSecZoneSetting -ZoneName tienda.internal -DistributeTrustAnchor DnsKey -PassThru | Format-List ZoneName,DistributeTrustAnchor
Start-Sleep 10
Get-DnsServerZone TrustAnchors | Format-List ZoneName,ZoneType,IsDsIntegrated,ReplicationScope
Get-DnsServerTrustAnchor -Name tienda.internal | Format-Table TrustAnchorName,TrustAnchorType,TrustAnchorState,@{n="KeyTag";e={$_.TrustAnchorData.KeyTag}} -AutoSize'
  dc2 51-dc2-anchor 'repadmin /syncall DC2 /Aed | Select-Object -Last 1
Start-Sleep 190
Get-DnsServerZone tienda.internal | Format-List ZoneName,IsSigned
Get-DnsServerTrustAnchor -Name tienda.internal | Format-Table TrustAnchorName,TrustAnchorType,TrustAnchorState -AutoSize'
  cli 52-cli-sin-nrpt 'Clear-DnsClientCache; Resolve-DnsName www.tienda.internal -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize
Get-DnsClientNrptPolicy; "Reglas NRPT efectivas: " + @(Get-DnsClientNrptPolicy).Count'
  cli 53-cli-nrpt 'Add-DnsClientNrptRule -Namespace ".tienda.internal" -DnsSecEnable -DnsSecValidationRequired -Comment "DNSSEC tienda" -PassThru | Format-List Namespace,DnsSecEnabled,DnsSecValidationRequired
Get-DnsClientNrptPolicy | Format-List Namespace,DnsSecValidationRequired,QueryPolicy
Clear-DnsClientCache; Resolve-DnsName www.tienda.internal -DnsOnly 2>&1 | Out-String -Width 150'
  cli 54-cli-nrpt-zona-sin-firmar 'Add-DnsClientNrptRule -Namespace ".socios.internal" -DnsSecEnable -DnsSecValidationRequired | Out-Null
Clear-DnsClientCache; Resolve-DnsName portal.socios.internal -DnsOnly 2>&1 | Out-String -Width 150'
  cli 55-cli-quitar-nrpt 'Get-DnsClientNrptRule | Format-Table Name,Namespace,DnsSecValidationRequired -AutoSize
Get-DnsClientNrptRule | Remove-DnsClientNrptRule -Force
Clear-DnsClientCache; Resolve-DnsName portal.socios.internal -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize'
  ;;
extras)
  dc1 56-globalnames 'Add-DnsServerPrimaryZone -Name GlobalNames -ReplicationScope Forest -PassThru | Format-List ZoneName,ReplicationScope
Set-DnsServerGlobalNameZone -Enable $true -PassThru | Format-List Enable,GlobalOverLocal,PreferAaaa,SendTimeout,BlockUpdates
Add-DnsServerResourceRecordCName -ZoneName GlobalNames -Name portal -HostNameAlias intranet.techsystems.internal
Invoke-Command -ComputerName DC2 { Set-DnsServerGlobalNameZone -Enable $true }'
  cli 57-cli-nombre-corto 'Clear-DnsClientCache
foreach ($n in "portal.techsystems.internal","portal") { "--- Resolve-DnsName $n"; Resolve-DnsName $n -DnsOnly 2>&1 | Out-String -Width 150 }
"--- nslookup portal"; nslookup portal 2>&1
Get-DnsClientGlobalSetting | Format-List SuffixSearchList,UseDevolution,DevolutionLevel'
  dc1 58-registros-viejos 'Get-DnsServerResourceRecord -ZoneName techsystems.internal | Where-Object HostName -like "*Default-First-Site-Name*" | Format-Table HostName,RecordType,Timestamp,@{n="Destino";e={$_.RecordData.DomainName}} -AutoSize
Select-String "Default-First-Site-Name" C:\Windows\System32\config\netlogon.dns; "Líneas con Default-First-Site-Name en netlogon.dns: " + @(Select-String "Default-First-Site-Name" C:\Windows\System32\config\netlogon.dns).Count
Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name intranet | Format-Table HostName,RecordType,Timestamp -AutoSize'
  dc1 59-aging 'Set-DnsServerZoneAging -Name techsystems.internal -Aging $true -NoRefreshInterval 7.00:00:00 -RefreshInterval 7.00:00:00 -PassThru | Format-List ZoneName,AgingEnabled,NoRefreshInterval,RefreshInterval,ScavengeServers,AvailForScavengeTime
Set-DnsServerScavenging -ScavengingState $true -ScavengingInterval 7.00:00:00 -PassThru | Format-List ScavengingState,ScavengingInterval,LastScavengeTime
Get-DnsServerScavenging | Format-List ScavengingState,ScavengingInterval,NoRefreshInterval,RefreshInterval,LastScavengeTime'
  dc1 60-scavenge-ahora 'Start-DnsServerScavenging -Force -Verbose 4>&1
Start-Sleep 10
Get-WinEvent -FilterHashtable @{LogName="DNS Server";StartTime=(Get-Date).AddMinutes(-1)} -EA SilentlyContinue | Format-List TimeCreated,Id,Message
@(Get-DnsServerResourceRecord -ZoneName techsystems.internal | Where-Object HostName -like "*Default-First-Site-Name*").Count'
  dc1 61-borrar-viejos 'Get-DnsServerResourceRecord -ZoneName techsystems.internal | Where-Object HostName -like "*Default-First-Site-Name*" | Remove-DnsServerResourceRecord -ZoneName techsystems.internal -Force
@(Get-DnsServerResourceRecord -ZoneName techsystems.internal | Where-Object HostName -like "*Default-First-Site-Name*").Count'
  dc1 62-delegacion-msdcs 'Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name _msdcs -RRType Ns | Format-Table HostName,@{n="NS";e={$_.RecordData.NameServer}} -AutoSize
Get-DnsServerResourceRecord -ZoneName _msdcs.techsystems.internal -RRType Ns | Format-Table HostName,@{n="NS";e={$_.RecordData.NameServer}} -AutoSize
Add-DnsServerResourceRecord -ZoneName techsystems.internal -NS -Name _msdcs -NameServer dc2.techsystems.internal
Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name _msdcs -RRType Ns | Format-Table HostName,@{n="NS";e={$_.RecordData.NameServer}} -AutoSize'
  dc1 63-test-dnsserver 'Test-DnsServer -IPAddress 192.168.80.11 -ZoneName techsystems.internal | Format-Table IPAddress,Result,RoundTripTime,TcpTried,UdpTried -AutoSize
Test-DnsServer -IPAddress 192.168.80.21 -ZoneName socios.internal | Format-Table IPAddress,Result,RoundTripTime -AutoSize
Test-DnsServer -IPAddress 1.1.1.1 -Context Forwarder | Format-Table IPAddress,Result,RoundTripTime -AutoSize'
  dc1 64-dcdiag-dns 'dcdiag /test:dns /s:DC1 2>&1 | Select-Object -Last 30'
  dc1 65-diagnostico 'Get-DnsServerDiagnostics | Format-List Queries,Answers,Send,Receive,UdpPackets,TcpPackets,EnableLoggingToFile,LogFilePath,MaxMBFileSize
Get-WinEvent -ListLog "Microsoft-Windows-DNSServer/Audit","Microsoft-Windows-DNSServer/Analytical" | Format-Table LogName,IsEnabled,LogType,RecordCount -AutoSize
Get-WinEvent -LogName "Microsoft-Windows-DNSServer/Audit" -MaxEvents 4 | Format-Table TimeCreated,Id,@{n="Mensaje";e={$_.Message.Substring(0,[Math]::Min(110,$_.Message.Length))}} -AutoSize -Wrap'
  dc1 66-rrl-y-seguridad 'Get-DnsServerResponseRateLimiting | Format-List Mode,ResponsesPerSec,ErrorsPerSec,WindowInSec,LeakRate,TruncateRate
Set-DnsServerResponseRateLimiting -Mode LogOnly -Force -PassThru 2>&1 | Format-List Mode,ResponsesPerSec
Get-DnsServerSetting -All | Format-List SocketPoolSize,EnableDnsSec,EnableIPv6,ListeningIPAddress,EnableEDnsProbes,MaximumUdpPacketSize,EnableDuplicateQuerySuppression,RoundRobin,LocalNetPriority
Get-DnsServerGlobalQueryBlockList | Format-List Enable,List'
  dc1 67-doh 'Get-Command -Module DnsServer | Where-Object Name -match "Https|Encrypt|Doh" | Format-Table Name -AutoSize
Get-Command -Module DnsClient | Where-Object Name -match "Doh" | Format-Table Name -AutoSize
Get-DnsServerEncryptionProtocol 2>&1 | Out-String -Width 150
Get-DnsClientDohServerAddress | Select-Object -First 5 | Format-Table ServerAddress,DohTemplate,AutoUpgrade -AutoSize'
  ;;
esac
