#!/bin/bash
# m07 · DHCP: rol y autorización en AD, scopes y opciones, el cliente pasa a DHCP, reservation,
# DNS dinámico en nombre del cliente, policies y filters, failover (load balance / hot standby),
# averías de IP y copias de la base de datos.
# Fases: bash practica-m07.sh rol | ambitos | cliente | politicas | failover | averias | copias  [paso]
# `adm VM` = el comando dentro de Invoke-Command -ComputerName <VM> -Credential TECHSYSTEMS\Administrator
# (ps.sh corre como SYSTEM). `tarea VM` = el comando en una tarea programada como TECHSYSTEMS\Administrator
# (para lo que sale de la VM hacia otra: failover; Invoke-Command no delega credenciales, el double hop de m08).
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
CRED='$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force));'
SOLO=$2
MAC_CLI=52-54-00-5a-cb-80
paso() { # vm fichero comando-que-se-muestra [comando-real]
  [ -n "$SOLO" ] && [[ "$2" != $SOLO* ]] && return
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
adm() {
  h=$(echo "${1#az802-}" | tr a-z A-Z)
  paso "$1" "$2" "$3" "$CRED Invoke-Command -ComputerName $h -Credential \$c -ScriptBlock { $3 } 2>&1 | Out-String -Width 200"; }
tarea() { # vm fichero comando: tarea programada como Domain Admin, salida a fichero
  b64=$(printf '%s' "\$ProgressPreference='SilentlyContinue'; & { $3 } *>&1 | Out-String -Width 200 | Set-Content -Encoding UTF8 C:\\lab-t.txt" | iconv -t UTF-16LE | base64 -w0)
  paso "$1" "$2" "$3" "Remove-Item C:\\lab-t.txt -ErrorAction SilentlyContinue
\$a = New-ScheduledTaskAction -Execute powershell.exe -Argument '-NoProfile -EncodedCommand $b64'
Register-ScheduledTask -TaskName lab-t -Action \$a -User 'TECHSYSTEMS\\Administrator' -Password 'Pa55w.rd' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask lab-t; Start-Sleep 2
while ((Get-ScheduledTask lab-t).State -eq 'Running') { Start-Sleep 1 }
Unregister-ScheduledTask lab-t -Confirm:\$false; Get-Content C:\\lab-t.txt"; }
dc1() { adm az802-dc1 "$@"; }
dc2() { adm az802-dc2 "$@"; }
srv1() { adm az802-srv1 "$@"; }
srv2() { adm az802-srv2 "$@"; }
cli() { paso az802-cli "$@"; }

case $1 in
rol)
  dc1 01-instalar-rol 'Install-WindowsFeature DHCP -IncludeManagementTools | Format-List Success,RestartNeeded,ExitCode,FeatureResult
Get-Service DHCPServer | Format-Table Name,Status,StartType -AutoSize'
  dc1 02-no-autorizado 'Get-DhcpServerInDC
Get-WinEvent -LogName "Microsoft-Windows-Dhcp-Server/Operational" -MaxEvents 5 2>&1 | Format-Table TimeCreated,Id,Message -Wrap'
  dc1 03-grupos-y-autorizar 'netsh dhcp add securitygroups
Restart-Service DHCPServer
Get-LocalGroup -Name "DHCP*"
Add-DhcpServerInDC -DnsName dc1.techsystems.internal -IPAddress 192.168.80.10 -PassThru
Set-ItemProperty -Path HKLM:\SOFTWARE\Microsoft\ServerManager\Roles\12 -Name ConfigurationState -Value 2'
  dc1 04-autorizado-en-ad 'Get-DhcpServerInDC
Get-ADObject -SearchBase "CN=NetServices,CN=Services,CN=Configuration,DC=techsystems,DC=internal" -Filter * | Format-Table Name,ObjectClass -AutoSize'
  dc1 04b-eventos-autorizacion 'Get-WinEvent -FilterHashtable @{LogName="System";ProviderName="Microsoft-Windows-DHCP-Server"} -MaxEvents 8 | Format-Table TimeCreated,Id,Message -Wrap | Out-String -Width 160'
  ;;
ambitos)
  dc1 05-scope-madrid 'Add-DhcpServerv4Scope -Name "Madrid - Puestos" -StartRange 192.168.80.100 -EndRange 192.168.80.199 -SubnetMask 255.255.255.0 -LeaseDuration 8:00:00 -State Active -Description "Puestos de la sede de Madrid"
Add-DhcpServerv4ExclusionRange -ScopeId 192.168.80.0 -StartRange 192.168.80.100 -EndRange 192.168.80.109
Get-DhcpServerv4Scope | Format-List ScopeId,Name,SubnetMask,StartRange,EndRange,LeaseDuration,State,Type
Get-DhcpServerv4ExclusionRange | Format-Table -AutoSize'
  dc1 06-opciones 'Set-DhcpServerv4OptionValue -DnsServer 192.168.80.10,192.168.80.11 -DnsDomain techsystems.internal
Set-DhcpServerv4OptionValue -ScopeId 192.168.80.0 -Router 192.168.80.1
Get-DhcpServerv4OptionValue | Format-Table OptionId,Name,Value -AutoSize
Get-DhcpServerv4OptionValue -ScopeId 192.168.80.0 | Format-Table OptionId,Name,Value -AutoSize'
  dc1 07-opciones-definidas 'Get-DhcpServerv4OptionDefinition | Where-Object OptionId -in 3,6,15,42,44,46,51,66,67,81,119,121,252 | Format-Table OptionId,Name,Type,MultiValued -AutoSize'
  dc1 08-scope-valencia 'Add-DhcpServerv4Scope -Name "Valencia - Puestos" -StartRange 192.168.90.100 -EndRange 192.168.90.199 -SubnetMask 255.255.255.0 -LeaseDuration 8:00:00
Set-DhcpServerv4OptionValue -ScopeId 192.168.90.0 -Router 192.168.90.1
Get-DhcpServerv4Scope | Format-Table ScopeId,Name,StartRange,EndRange,State -AutoSize
Get-DhcpServerv4ScopeStatistics | Format-Table ScopeId,Free,InUse,Reserved,PercentageInUse -AutoSize'
  dc1 09-superscope 'Add-DhcpServerv4Superscope -SuperscopeName "TechSystems" -ScopeId 192.168.80.0,192.168.90.0
Get-DhcpServerv4Superscope | Format-Table SuperscopeName,ScopeId -AutoSize
Remove-DhcpServerv4Superscope -SuperscopeName "TechSystems" -Confirm:$false
Get-DhcpServerv4Superscope'
  ;;
cliente)
  cli 10-cli-antes 'Get-NetIPConfiguration | Format-List InterfaceAlias,IPv4Address
Get-NetIPInterface -AddressFamily IPv4 -InterfaceAlias Ethernet* | Format-Table InterfaceAlias,Dhcp -AutoSize'
  cli 11-cli-a-dhcp '$if = (Get-NetAdapter | Where-Object Status -eq Up).Name
Remove-NetRoute -InterfaceAlias $if -DestinationPrefix 0.0.0.0/0 -Confirm:$false
Remove-NetIPAddress -InterfaceAlias $if -AddressFamily IPv4 -Confirm:$false
Set-NetIPInterface -InterfaceAlias $if -Dhcp Enabled
Set-DnsClientServerAddress -InterfaceAlias $if -ResetServerAddresses
Start-Sleep 15
ipconfig /all'
  dc1 12-lease-en-el-servidor 'Get-DhcpServerv4Lease -ScopeId 192.168.80.0 | Format-Table IPAddress,ClientId,HostName,AddressState,LeaseExpiryTime -AutoSize
Get-DhcpServerv4ScopeStatistics -ScopeId 192.168.80.0 | Format-List'
  dc1 13-dora-en-el-log 'Get-Content "C:\Windows\System32\dhcp\DhcpSrvLog-$((Get-Date).DayOfWeek.ToString().Substring(0,3)).log" | Select-Object -First 33
Get-Content "C:\Windows\System32\dhcp\DhcpSrvLog-$((Get-Date).DayOfWeek.ToString().Substring(0,3)).log" | Select-Object -Last 6'
  dc1 14-reservation "Add-DhcpServerv4Reservation -ScopeId 192.168.80.0 -IPAddress 192.168.80.50 -ClientId $MAC_CLI -Name CLI -Description \"Puesto de pruebas (antes IP fija)\"
Get-DhcpServerv4Reservation -ScopeId 192.168.80.0 | Format-Table IPAddress,ClientId,Name,Type,Description -AutoSize"
  cli 15-cli-renew 'ipconfig /release | Out-Null; ipconfig /renew | Out-Null
Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias Ethernet* | Format-Table IPAddress,PrefixOrigin,ValidLifetime -AutoSize
ipconfig /all | Select-String "DHCP|Lease|IPv4|Gateway|DNS Servers"'
  dc1 16-dns-dinamico 'Get-DhcpServerv4DnsSetting | Format-List
Get-DhcpServerDnsCredential 2>&1
Get-DnsServerResourceRecord -ZoneName techsystems.internal -Name CLI | Format-Table HostName,RecordType,Timestamp,@{n="IP";e={$_.RecordData.IPv4Address}} -AutoSize
Get-DnsServerResourceRecord -ZoneName 80.168.192.in-addr.arpa -Name 50 | Format-Table HostName,RecordType,Timestamp,@{n="Apunta a";e={$_.RecordData.PtrDomainName}} -AutoSize'
  dc1 17-credencial-dns 'New-ADUser -Name svc-dhcpdns -Path "OU=Cuentas de servicio,OU=TechSystems,DC=techsystems,DC=internal" -AccountPassword (ConvertTo-SecureString "Dhcp.Dns-2026!" -AsPlainText -Force) -Enabled $true -PasswordNeverExpires $true -Description "Registra en DNS los nombres de los clientes DHCP"
Set-DhcpServerDnsCredential -Credential (New-Object PSCredential("TECHSYSTEMS\svc-dhcpdns",(ConvertTo-SecureString "Dhcp.Dns-2026!" -AsPlainText -Force)))
Get-DhcpServerDnsCredential
Get-ADGroupMember DnsUpdateProxy'
  cli 17b-cli-renueva 'ipconfig /release | Out-Null; ipconfig /renew | Out-Null; Start-Sleep 20; "renovado"'
  dc1 17c-ptr-por-dhcp '$log = "C:\Windows\System32\dhcp\DhcpSrvLog-$((Get-Date).DayOfWeek.ToString().Substring(0,3)).log"
Get-Content $log | Select-Object -Last 5
Get-DnsServerResourceRecord -ZoneName 80.168.192.in-addr.arpa -Name 50 | Format-Table HostName,RecordType,Timestamp,@{n="Apunta a";e={$_.RecordData.PtrDomainName}} -AutoSize'
  ;;
politicas)
  dc1 18-policy-mac "Add-DhcpServerv4Policy -Name \"Portatiles\" -ScopeId 192.168.80.0 -Condition OR -MacAddress EQ,52-54-00-5a* -LeaseDuration 2:00:00 -Description \"Equipos de prueba: lease corto\"
Add-DhcpServerv4PolicyIPRange -Name \"Portatiles\" -ScopeId 192.168.80.0 -StartRange 192.168.80.180 -EndRange 192.168.80.199
Set-DhcpServerv4OptionValue -ScopeId 192.168.80.0 -PolicyName \"Portatiles\" -OptionId 15 -Value portatiles.techsystems.internal
Get-DhcpServerv4Policy -ScopeId 192.168.80.0 | Format-List Name,ProcessingOrder,Enabled,Condition,MacAddress,LeaseDuration,Description
Get-DhcpServerv4PolicyIPRange -ScopeId 192.168.80.0 | Format-Table -AutoSize
Get-DhcpServerv4OptionValue -ScopeId 192.168.80.0 -PolicyName Portatiles | Format-Table OptionId,Name,Value -AutoSize"
  cli 19-cli-con-policy 'ipconfig /release | Out-Null; ipconfig /renew | Out-Null
ipconfig /all | Select-String "Connection-specific|Primary Dns|IPv4|Lease"'
  dc1 20-quitar-reserva-ver-policy "Remove-DhcpServerv4Reservation -ScopeId 192.168.80.0 -ClientId $MAC_CLI
Get-DhcpServerv4Lease -ScopeId 192.168.80.0 | Format-Table IPAddress,ClientId,HostName,AddressState,LeaseExpiryTime -AutoSize"
  cli 21-cli-sin-reserva 'ipconfig /release | Out-Null; ipconfig /renew | Out-Null
ipconfig /all | Select-String "Connection-specific|IPv4|Lease"'
  dc1 22-reserva-de-vuelta "Add-DhcpServerv4Reservation -ScopeId 192.168.80.0 -IPAddress 192.168.80.50 -ClientId $MAC_CLI -Name CLI -Description \"Puesto de pruebas (antes IP fija)\"
Remove-DhcpServerv4Policy -Name Portatiles -ScopeId 192.168.80.0
Get-DhcpServerv4Policy -ScopeId 192.168.80.0
Get-DhcpServerv4Reservation -ScopeId 192.168.80.0 | Format-Table IPAddress,ClientId,Name -AutoSize"
  cli 22b-cli-vuelve-a-50 'ipconfig /release | Out-Null; ipconfig /renew | Out-Null
ipconfig /all | Select-String "Connection-specific|IPv4|Lease"'
  dc1 23-filtro-deny "Set-DhcpServerv4FilterList -Deny \$true
Add-DhcpServerv4Filter -List Deny -MacAddress $MAC_CLI -Description \"Bloqueado para la prueba\"
Get-DhcpServerv4FilterList | Format-List
Get-DhcpServerv4Filter | Format-Table List,MacAddress,Description -AutoSize"
  cli 24-cli-denegado 'ipconfig /release | Out-Null; ipconfig /renew 2>&1 | Select-String -NotMatch "^\s*$"
Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias Ethernet* | Format-Table IPAddress,PrefixOrigin,AddressState -AutoSize'
  dc1 25-filtro-en-el-log 'Get-WinEvent -LogName "Microsoft-Windows-Dhcp-Server/FilterNotifications" -MaxEvents 3 | Format-List TimeCreated,Id,Message'
  dc1 26-quitar-filtro "Remove-DhcpServerv4Filter -MacAddress $MAC_CLI
Set-DhcpServerv4FilterList -Deny \$false
Get-DhcpServerv4FilterList | Format-List"
  cli 27-cli-recupera 'ipconfig /renew | Out-Null
Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias Ethernet* | Format-Table IPAddress,PrefixOrigin,AddressState -AutoSize'
  ;;
failover)
  srv2 28-srv2-instalar 'Install-WindowsFeature DHCP -IncludeManagementTools | Format-List Success,RestartNeeded,ExitCode
netsh dhcp add securitygroups; Restart-Service DHCPServer
Set-ItemProperty -Path HKLM:\SOFTWARE\Microsoft\ServerManager\Roles\12 -Name ConfigurationState -Value 2'
  dc1 29-autorizar-srv2 'Add-DhcpServerInDC -DnsName srv2.techsystems.internal -IPAddress 192.168.80.22
Get-DhcpServerInDC'
  tarea az802-dc1 30-failover-loadbalance 'Add-DhcpServerv4Failover -Name "DC1-SRV2" -PartnerServer srv2.techsystems.internal -ScopeId 192.168.80.0 -LoadBalancePercent 50 -MaxClientLeadTime 1:00:00 -SharedSecret "Fail.Over-2026" -AutoStateTransition $true -StateSwitchInterval 0:10:00 -Force -PassThru
Get-DhcpServerv4Failover | Format-List'
  srv2 31-srv2-tiene-el-scope 'Get-DhcpServerv4Scope | Format-Table ScopeId,Name,StartRange,EndRange,State -AutoSize
Get-DhcpServerv4Reservation -ScopeId 192.168.80.0 | Format-Table IPAddress,ClientId,Name -AutoSize
Get-DhcpServerv4OptionValue -ScopeId 192.168.80.0 | Format-Table OptionId,Name,Value -AutoSize
Get-DhcpServerv4OptionValue | Format-Table OptionId,Name,Value -AutoSize
Get-DhcpServerv4Failover | Format-List Name,PartnerServer,Mode,State,LoadBalancePercent,MaxClientLeadTime'
  dc1 32-cambio-sin-replicar 'Set-DhcpServerv4Scope -ScopeId 192.168.80.0 -LeaseDuration 1.00:00:00
"DC1:  " + (Get-DhcpServerv4Scope -ScopeId 192.168.80.0).LeaseDuration
"SRV2: " + (Get-DhcpServerv4Scope -ScopeId 192.168.80.0 -ComputerName srv2.techsystems.internal 2>&1).LeaseDuration'
  tarea az802-dc1 33-replicar 'Invoke-DhcpServerv4FailoverReplication -ScopeId 192.168.80.0 -Force
"SRV2: " + (Get-DhcpServerv4Scope -ScopeId 192.168.80.0 -ComputerName srv2.techsystems.internal).LeaseDuration'
  dc1 34-parar-dc1 'Stop-Service DHCPServer; Get-Service DHCPServer | Format-Table Name,Status -AutoSize'
  cli 35-cli-renueva-con-srv2 'ipconfig /release | Out-Null; ipconfig /renew | Out-Null
ipconfig /all | Select-String "DHCP Server|IPv4|Lease"'
  cli 35b-cli-sin-dns 'ipconfig /all | Select-String "DHCP Server|Lease Expires|DNS Servers|Connection-specific"
Get-DnsClientServerAddress -AddressFamily IPv4 -InterfaceAlias Ethernet* | Format-Table InterfaceAlias,ServerAddresses -AutoSize
Resolve-DnsName dc1.techsystems.internal 2>&1 | Out-String'
  srv2 36-srv2-estado 'Start-Sleep 30; Get-DhcpServerv4Failover | Format-List Name,State,PartnerServer,Mode
Get-DhcpServerv4Lease -ScopeId 192.168.80.0 | Format-Table IPAddress,ClientId,HostName,AddressState -AutoSize
Get-WinEvent -LogName "Microsoft-Windows-Dhcp-Server/Operational" -MaxEvents 6 | Format-Table TimeCreated,Id,Message -Wrap'
  dc1 37-arrancar-dc1 'Start-Service DHCPServer; Start-Sleep 30
Get-DhcpServerv4Failover | Format-List Name,State,Mode
Get-DhcpServerv4Lease -ScopeId 192.168.80.0 | Format-Table IPAddress,ClientId,HostName,AddressState -AutoSize'
  tarea az802-dc1 38-hot-standby 'Remove-DhcpServerv4Failover -Name "DC1-SRV2" -Force
Add-DhcpServerv4Failover -Name "DC1-SRV2" -PartnerServer srv2.techsystems.internal -ScopeId 192.168.80.0 -ServerRole Active -ReservePercent 10 -MaxClientLeadTime 1:00:00 -SharedSecret "Fail.Over-2026" -AutoStateTransition $true -StateSwitchInterval 0:10:00 -Force
Get-DhcpServerv4Failover | Format-List Name,Mode,ServerRole,ReservePercent,State,PartnerServer
Get-DhcpServerv4Failover -ComputerName srv2.techsystems.internal | Format-List Name,Mode,ServerRole,ReservePercent,State'
  tarea az802-dc1 38b-opciones-en-srv2 'Set-DhcpServerv4OptionValue -ComputerName srv2.techsystems.internal -DnsServer 192.168.80.10,192.168.80.11 -DnsDomain techsystems.internal
Get-DhcpServerv4OptionValue -ComputerName srv2.techsystems.internal | Format-Table OptionId,Name,Value -AutoSize'
  dc1 38c-parar-dc1-otra-vez 'Stop-Service DHCPServer; (Get-Service DHCPServer).Status'
  cli 38d-cli-con-standby 'ipconfig /release | Out-Null; ipconfig /renew | Out-Null
ipconfig /all | Select-String "DHCP Server|Lease Expires|DNS Servers|Connection-specific"
Resolve-DnsName dc1.techsystems.internal | Format-Table Name,Type,IPAddress -AutoSize'
  srv2 38e-standby-sin-partner 'Get-DhcpServerv4Failover | Format-List Name,Mode,ServerRole,State
Get-DhcpServerv4ScopeStatistics -ScopeId 192.168.80.0 | Format-List AddressesFree,AddressesInUse,AddressesFreeOnThisServer,AddressesFreeOnPartnerServer,AddressesInUseOnThisServer,AddressesInUseOnPartnerServer'
  dc1 38f-arrancar-dc1 'Start-Service DHCPServer; Start-Sleep 30; Get-DhcpServerv4Failover | Format-List Name,Mode,ServerRole,State'
  ;;
averias)
  dc1 39-estadisticas 'Get-DhcpServerv4Statistics | Format-List
Get-DhcpServerSetting | Format-List
Get-DhcpServerAuditLog | Format-List'
  dc1 40-conflict-detection 'Set-DhcpServerSetting -ConflictDetectionAttempts 1
Get-DhcpServerSetting | Format-List ConflictDetectionAttempts'
  cli 41-sin-ip 'ipconfig /release | Out-Null
"--- tras ipconfig /release:"; ipconfig | Select-String "IPv4|Gateway"
Test-NetConnection 192.168.80.10 -WarningAction SilentlyContinue | Format-List RemoteAddress,SourceAddress,PingSucceeded
ipconfig /renew | Out-Null
"--- tras ipconfig /renew:"; ipconfig | Select-String "IPv4|Gateway"'
  cli 42-herramientas 'Get-NetIPConfiguration -Detailed | Out-String -Width 160
Get-NetRoute -AddressFamily IPv4 | Format-Table DestinationPrefix,NextHop,RouteMetric,ifIndex -AutoSize
Get-NetNeighbor -AddressFamily IPv4 -State Reachable,Stale | Format-Table IPAddress,LinkLayerAddress,State -AutoSize
Test-NetConnection dc1.techsystems.internal -Port 389 | Format-List ComputerName,RemoteAddress,RemotePort,TcpTestSucceeded
Test-NetConnection www.debian.org -TraceRoute -Hops 3 | Format-List ComputerName,RemoteAddress,PingSucceeded,TraceRoute'
  ;;
copias)
  dc1 44-backup 'Get-ChildItem C:\Windows\System32\dhcp | Format-Table Name,Length,LastWriteTime -AutoSize
Get-DhcpServerDatabase | Format-List
Backup-DhcpServer -Path C:\Copias\DHCP
Get-ChildItem C:\Copias\DHCP -Recurse | Format-Table FullName,Length -AutoSize'
  dc1 45-export 'Export-DhcpServer -File C:\Copias\dhcp-dc1.xml -Leases -Force
Get-Item C:\Copias\dhcp-dc1.xml | Format-Table Name,Length -AutoSize
Select-String -Path C:\Copias\dhcp-dc1.xml -Pattern "<ScopeId>|<IPAddress>|<ClientId>|<Mode>|<PartnerServer>|<LeaseDuration>" | ForEach-Object Line'
  ;;
esac
