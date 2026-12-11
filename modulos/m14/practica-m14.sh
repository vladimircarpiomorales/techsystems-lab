#!/bin/bash
# m14 · Monitorización y troubleshooting: rendimiento (contadores, data collector sets, System Insights), event logs y
# suscripciones, red y nombres, hora, arranque y actualizaciones, AD (Recycle Bin, snapshots, DSRM, replicación, SYSVOL),
# secure channel y Kerberos. Fases: bash practica-m14.sh rendimiento | eventos | red | hora | ad | replicacion | canal | arranque  [paso]
# `paso VM` = el comando en la VM como SYSTEM (agente QEMU). `admin` = en DC1 como TECHSYSTEMS\Administrator.
# `adm1`/`adm2` = en SRV1/SRV2 como TECHSYSTEMS\Administrator. `c1` = en el cliente CLI como SYSTEM.
# `d1` = en DC1 como SYSTEM. `linux` = en el portátil (el host KVM).
cd "$(dirname "$0")"; mkdir -p salidas
QV=${LAB_DIR:-/var/lib/libvirt/images}
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
SOLO=$2
paso() { # vm fichero comando-que-se-muestra [comando-real]
  [ -n "$SOLO" ] && [[ "$2" != $SOLO* ]] && return
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
como() { # usuario vm fichero comando: tarea programada como TECHSYSTEMS\usuario, salida a fichero
  b64=$(printf '%s' "\$ProgressPreference='SilentlyContinue'; & { $4 } *>&1 | Out-String -Width 200 | Set-Content -Encoding UTF8 C:\\Users\\Public\\lab-t.txt" | iconv -t UTF-16LE | base64 -w0)
  paso "$2" "$3" "$4" "Remove-Item C:\\Users\\Public\\lab-t.txt -ErrorAction SilentlyContinue
\$a = New-ScheduledTaskAction -Execute powershell.exe -Argument '-NoProfile -EncodedCommand $b64'
Register-ScheduledTask -TaskName lab-t -Action \$a -User 'TECHSYSTEMS\\$1' -Password '${CLAVE:-Pa55w.rd}' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask lab-t; Start-Sleep 2
while ((Get-ScheduledTask lab-t).State -eq 'Running') { Start-Sleep 1 }
Unregister-ScheduledTask lab-t -Confirm:\$false; Get-Content C:\\Users\\Public\\lab-t.txt"; }
admin() { como Administrator az802-dc1 "$@"; }
adm1() { como Administrator az802-srv1 "$@"; }
adm2() { como Administrator az802-srv2 "$@"; }
linux() { # fichero comando
  [ -n "$SOLO" ] && [[ "$1" != $SOLO* ]] && return
  f="salidas/$1.txt"; { echo "lab@host:~\$ $2"; bash -c "$2"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
h1() { paso az802-srv1 "$@"; }
h2() { paso az802-srv2 "$@"; }
c1() { # en CLI como SYSTEM; errores y texto mezclados en su orden real
  paso az802-cli "$1" "$2" "& { $2 } *>&1 | Out-String -Width 200"; }
# Probar como un usuario desde CLI: net use con sus credenciales, el bloque, y borrar la conexión
U='net use * /delete /y 2>&1 | Out-Null'
d1() { paso az802-dc1 "$1" "$2" "& { $2 } *>&1 | Out-String -Width 200"; }
esperar() { # vm: espera a que el agente conteste tras un reinicio
  sleep 40; for i in $(seq 60); do timeout 20 "$PS" $1 hostname >/dev/null 2>&1 && return; sleep 10; done; echo "esperar: $1 no vuelve"; }

# Carga de CPU de prueba: un PowerShell aparte que gira 60 s (se ve como otra instancia «powershell#N»)
CARGA='$b = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes("`$t=(Get-Date).AddSeconds(60); while((Get-Date) -lt `$t){ [math]::Sqrt(7) | Out-Null }"))
$q = Start-Process powershell.exe -ArgumentList "-NoProfile -EncodedCommand $b" -WindowStyle Hidden -PassThru; Start-Sleep 5'

case $1 in
rendimiento)
  h1 01-contadores-base 'Get-Counter "\Processor(_Total)\% Processor Time","\System\Processor Queue Length","\Memory\Available MBytes","\Memory\Pages/sec","\Memory\% Committed Bytes In Use","\PhysicalDisk(_Total)\Avg. Disk sec/Transfer","\PhysicalDisk(_Total)\Current Disk Queue Length","\Network Interface(*)\Bytes Total/sec" -SampleInterval 2 -MaxSamples 1 | % CounterSamples | Format-Table Path,@{n="Valor";e={[math]::Round($_.CookedValue,3)}} -AutoSize | Out-String -Width 200'
  h1 02-conjuntos 'Get-Counter -ListSet Processor,Memory,PhysicalDisk,LogicalDisk,"Network Interface",System | Format-Table CounterSetName,CounterSetType,@{n="Contadores";e={$_.Counter.Count}} -AutoSize
(Get-Counter -ListSet Processor).Paths'
  h1 03-quien-gasta-cpu "$CARGA"'
"--- % Processor Time total y procesos (100 = un núcleo entero):"
Get-Counter "\Processor(_Total)\% Processor Time","\Process(*)\% Processor Time" -SampleInterval 5 | % CounterSamples | ? { $_.InstanceName -notin "idle" } | Sort CookedValue -Desc | Select -First 6 | Format-Table Path,@{n="CPU %";e={[math]::Round($_.CookedValue,1)}} -AutoSize | Out-String -Width 200
"--- y su PID para pararlo:"; Get-Counter "\Process(powershell*)\ID Process" | % CounterSamples | Format-Table InstanceName,CookedValue -AutoSize
Stop-Process -Id $q.Id; "Parado el PID $($q.Id)"'
  h1 04-memoria 'Get-Counter "\Memory\Available MBytes","\Memory\Committed Bytes","\Memory\Commit Limit","\Memory\Pages/sec","\Memory\Page Faults/sec","\Memory\Pool Nonpaged Bytes" -SampleInterval 2 -MaxSamples 1 | % CounterSamples | Format-Table Path,@{n="Valor";e={[math]::Round($_.CookedValue)}} -AutoSize
"--- los 5 procesos con más memoria (working set, MB):"
Get-Process | Sort WorkingSet64 -Desc | Select -First 5 Name,Id,@{n="WS MB";e={[int]($_.WorkingSet64/1MB)}},@{n="Privada MB";e={[int]($_.PrivateMemorySize64/1MB)}} | Format-Table -AutoSize'
  h1 05-disco 'Start-Job { $f=[IO.File]::OpenWrite("C:\carga.bin"); $b=New-Object byte[] 1MB; 1..1500 | % { $f.Write($b,0,$b.Length); $f.Flush($true) }; $f.Close() } | Out-Null
Start-Sleep 3
Get-Counter "\PhysicalDisk(*)\Disk Writes/sec","\PhysicalDisk(*)\Avg. Disk sec/Write","\PhysicalDisk(*)\Current Disk Queue Length","\PhysicalDisk(*)\% Idle Time" -SampleInterval 3 | % CounterSamples | ? InstanceName -eq "0 c:" | Format-Table Path,@{n="Valor";e={[math]::Round($_.CookedValue,4)}} -AutoSize | Out-String -Width 200
Get-Job | Wait-Job | Remove-Job; Remove-Item C:\carga.bin'
  h1 06-dcs-crear 'logman create counter TS-Base -c "\Processor(_Total)\% Processor Time" "\Memory\Available MBytes" "\PhysicalDisk(_Total)\Avg. Disk sec/Transfer" "\Network Interface(*)\Bytes Total/sec" -si 00:00:05 -f bincirc -max 100 -o C:\PerfLogs\TS-Base
logman start TS-Base
logman query TS-Base'
  h1 07-dcs-con-carga 'Remove-Item C:\PerfLogs\TS-Base*,C:\PerfLogs\ts-base.csv -EA SilentlyContinue; logman start TS-Base
'"$CARGA"'
Start-Sleep 30; logman stop TS-Base; Stop-Process -Id $q.Id -EA SilentlyContinue
$blg = Get-ChildItem C:\PerfLogs -Filter *.blg -Recurse | Sort LastWriteTime | Select -Last 1
$blg | Format-Table FullName,Length -AutoSize | Out-String -Width 200
relog $blg.FullName -f csv -o C:\PerfLogs\ts-base.csv -y | Select -Last 3
"--- columnas:"; (Import-Csv C:\PerfLogs\ts-base.csv)[0].psobject.Properties.Name
Import-Csv C:\PerfLogs\ts-base.csv | Select -Skip 1 | % { $v=@($_.psobject.Properties.Value); [pscustomobject]@{Hora=$v[0].Substring(11,8); "Mem MB"=$v[1]; "Red B/s"=[int]$v[2]; "Disco s"=[math]::Round([double]$v[3],4); "CPU %"=[math]::Round([double]$v[4],1)} } | Format-Table -AutoSize'
  h1 08-alerta 'logman create alert TS-CPU-Alta -th "\Processor(_Total)\% Processor Time>80" -si 00:00:05 2>&1
logman query TS-CPU-Alta 2>&1'
  admin 09-remoto 'Get-Counter -ComputerName SRV1,SRV2 "\Processor(_Total)\% Processor Time","\Memory\Available MBytes" -MaxSamples 1 | % CounterSamples | Format-Table Path,@{n="Valor";e={[math]::Round($_.CookedValue,1)}} -AutoSize | Out-String -Width 200'
  h1 10-insights-instalar 'Install-WindowsFeature System-Insights -IncludeManagementTools | Format-Table Success,RestartNeeded,ExitCode -AutoSize
Get-InsightsCapability | Format-Table Name,State,Status,LastRunTime -AutoSize | Out-String -Width 200'
  h1 11-insights-invocar 'Invoke-InsightsCapability -Name "CPU capacity forecasting" -Confirm:$false
Start-Sleep 20
Get-InsightsCapabilityResult -Name "CPU capacity forecasting" | Format-List
Get-InsightsCapabilitySchedule -Name "CPU capacity forecasting" | Format-List'
  ;;
eventos)
  h1 12-registros 'Get-WinEvent -ListLog Application,System,Security,Setup,ForwardedEvents,"Microsoft-Windows-GroupPolicy/Operational" | Format-Table LogName,@{n="MaxMB";e={$_.MaximumSizeInBytes/1MB}},LogMode,RecordCount,IsEnabled -AutoSize | Out-String -Width 200
"--- cuántos registros hay (clásicos y de Applications and Services):"; (Get-WinEvent -ListLog *).Count
wevtutil gl Security | Select-String "retention|autoBackup|maxSize"'
  h1 13-tamano 'Limit-EventLog -LogName Application -MaximumSize 64MB -OverflowAction OverwriteAsNeeded
wevtutil sl Security /ms:209715200
Get-WinEvent -ListLog Application,Security | Format-Table LogName,@{n="MaxMB";e={$_.MaximumSizeInBytes/1MB}},LogMode -AutoSize'
  h2 13b-quien-manda '"--- SRV2 (mismo baseline; en SRV1 OSConfig sigue con «system is busy» desde m12)"; Limit-EventLog -LogName Application -MaximumSize 64MB; "Limit-EventLog 64MB -> " + (Get-WinEvent -ListLog Application).MaximumSizeInBytes/1MB + " MB"
"--- la directiva:"; Get-ItemProperty HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\Application | Format-List MaxSize,Retention
"--- quién la pone (no hay GPO de dominio que lo toque; es la baseline de OSConfig):"
Get-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer | ? Name -like "EventLogMaxSize*" | Format-Table Name,Value -AutoSize
Set-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer -Setting EventLogMaxSizeApplication -Value 65536
Start-Sleep 5
"--- después de cambiarlo en OSConfig:"; Get-WinEvent -ListLog Application | Format-Table LogName,@{n="MaxMB";e={$_.MaximumSizeInBytes/1MB}} -AutoSize
(Get-ItemProperty HKLM:\SOFTWARE\Policies\Microsoft\Windows\EventLog\Application).MaxSize'
  # 13c (SRV2, a mano: salida en salidas/13c-aplicar-tamano.txt): esperar 60 s y gpupdate NO cambian el tamaño; Restart-Service EventLog -Force sí
  h1 14-filtrar 'Get-WinEvent -FilterHashtable @{LogName="System"; Level=1,2; StartTime=(Get-Date).AddDays(-1)} -MaxEvents 8 | Format-Table TimeCreated,Id,ProviderName,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -AutoSize | Out-String -Width 220
"--- lo mismo con XPath (lo que guarda una custom view):"
Get-WinEvent -LogName System -FilterXPath "*[System[(Level=1 or Level=2) and TimeCreated[timediff(@SystemTime) <= 86400000]]]" -MaxEvents 3 | Format-Table TimeCreated,Id,ProviderName -AutoSize
"--- arranques y apagados (6005/6006/6008/1074):"
Get-WinEvent -FilterHashtable @{LogName="System"; Id=6005,6006,6008,1074} -MaxEvents 6 | Format-Table TimeCreated,Id,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -AutoSize | Out-String -Width 220'
  h1 15-colector-qc 'wecutil qc /q
Get-Service Wecsvc | Format-Table Name,Status,StartType -AutoSize'
  c1 16-origen-permiso 'Add-LocalGroupMember -Group "Event Log Readers" -Member "TECHSYSTEMS\SRV1$"
Get-LocalGroupMember "Event Log Readers"
Get-Service WinRM | Format-Table Name,Status,StartType -AutoSize'
  paso az802-dc2 16b-origen-dc2 'Add-ADGroupMember "Event Log Readers" -Members (Get-ADComputer SRV1)
Get-ADGroupMember "Event Log Readers" | Format-Table Name,objectClass -AutoSize'
  h1 17-suscripcion 'wecutil ds TS-Avisos 2>$null
$x = @"
<Subscription xmlns="http://schemas.microsoft.com/2006/03/windows/events/subscription">
  <SubscriptionId>TS-Avisos</SubscriptionId>
  <SubscriptionType>CollectorInitiated</SubscriptionType>
  <Description>Errores y avisos de CLI y DC2</Description>
  <Enabled>true</Enabled>
  <Uri>http://schemas.microsoft.com/wbem/wsman/1/windows/EventLog</Uri>
  <ConfigurationMode>MinLatency</ConfigurationMode>
  <Query><![CDATA[<QueryList><Query Id="0"><Select Path="Application">*[System[(Level=1 or Level=2 or Level=3)]]</Select><Select Path="System">*[System[(Level=1 or Level=2)]]</Select></Query></QueryList>]]></Query>
  <ReadExistingEvents>false</ReadExistingEvents>
  <TransportName>http</TransportName>
  <ContentFormat>RenderedText</ContentFormat>
  <Locale Language="en-US"/>
  <LogFile>ForwardedEvents</LogFile>
  <EventSources>
    <EventSource Enabled="true"><Address>CLI.techsystems.internal</Address></EventSource>
    <EventSource Enabled="true"><Address>DC2.techsystems.internal</Address></EventSource>
  </EventSources>
</Subscription>
"@
$x | Set-Content C:\Users\Public\ts-avisos.xml
wecutil cs C:\Users\Public\ts-avisos.xml
Start-Sleep 30
wecutil gs TS-Avisos | Select-String "SubscriptionId|ConfigurationMode|DeliveryMode|MaxLatencyTime|HeartbeatInterval|Credentials"
"--- estado:"; wecutil gr TS-Avisos'
  h1 17b-diagnostico-winrm '$s = Get-Date; wecutil rs TS-Avisos; Start-Sleep 30
Get-WinEvent -FilterHashtable @{LogName="Microsoft-Windows-WinRM/Operational"; StartTime=$s} | Sort TimeCreated | ? Id -in 145,138,161,142 | Format-Table @{n="Hora";e={$_.TimeCreated.ToString("HH:mm:ss.fff")}},Id,@{n="Mensaje";e={($_.Message -replace "\s+"," ").Substring(0,[Math]::Min(110,$_.Message.Length))}} -AutoSize | Out-String -Width 200
"--- ¿llega al 5985 por la red? (como Test-NetConnection)"; (Test-NetConnection CLI.techsystems.internal -Port 5985 -WarningAction SilentlyContinue).TcpTestSucceeded'
  h1 17c-pktmon 'pktmon filter remove | Out-Null
pktmon filter add CLI -i 192.168.80.50
pktmon filter add DC2 -i 192.168.80.11
pktmon start --capture --comp nics --file-name C:\Users\Public\wec.etl
wecutil rs TS-Avisos; Start-Sleep 30
pktmon stop
pktmon etl2pcap C:\Users\Public\wec.etl -o C:\Users\Public\wec.pcapng
pktmon filter remove'
  [ -z "$SOLO" ] || [[ 17d == $SOLO* ]] && "$PS" az802-srv1 '[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\Users\Public\wec.pcapng"))' | tr -d '\r\n' | base64 -d > /tmp/wec.pcapng
  linux 17d-tshark 'tshark -r /tmp/wec.pcapng -Y "tcp.flags.syn==1" -T fields -e frame.time_relative -e ip.src -e ip.dst -e tcp.dstport -e tcp.flags.str 2>/dev/null | sort -u -k2,4 | head; echo "--- paquetes al 5985:"; tshark -r /tmp/wec.pcapng -Y "tcp.port==5985" 2>/dev/null | wc -l'
  h1 17e-ayuda-puerto 'wecutil ss /? | Select-String -Pattern "TRANSPORTPORT" -Context 0,3
"--- y lo que dice el cliente WinRM:"; winrm get winrm/config/client/DefaultPorts'
  h1 17f-arreglo 'wecutil ss TS-Avisos /tp:5985
wecutil rs TS-Avisos; Start-Sleep 40
wecutil gs TS-Avisos | Select-String "TransportName|TransportPort"
"--- estado:"; wecutil gr TS-Avisos'
  c1 18a-evento-cli 'eventcreate /ID 777 /L APPLICATION /T WARNING /SO TSLab /D "Prueba de reenvio desde CLI"'
  paso az802-dc2 18b-evento-dc2 'eventcreate /ID 778 /L APPLICATION /T ERROR /SO TSLab /D "Prueba de reenvio desde DC2"'
  h1 19-recibidos 'Start-Sleep 60
Get-WinEvent -LogName ForwardedEvents -MaxEvents 10 | Format-Table TimeCreated,MachineName,Id,ProviderName,@{n="Texto";e={if ($_.Message) { ($_.Message -split "`n")[0] } else { $_.Properties[0].Value }}} -AutoSize | Out-String -Width 220'
  ;;
red)
  c1 20-ipconfig 'Get-NetIPConfiguration | Format-List InterfaceAlias,IPv4Address,IPv4DefaultGateway,DNSServer,NetProfile
ipconfig /all | Select-String "Host Name|Primary Dns Suffix|DHCP Enabled|IPv4 Address|Lease Obtained|DHCP Server|DNS Servers|Connection-specific DNS Suffix  "'
  c1 21-puertos-dc 'foreach ($p in 53,88,135,389,445,636,3268,9389) { $t = Test-NetConnection DC1 -Port $p -WarningAction SilentlyContinue; "DC1:{0,-5} {1}" -f $p,$t.TcpTestSucceeded }
"--- con -InformationLevel Detailed y -TraceRoute:"
Test-NetConnection 1.1.1.1 -TraceRoute -Hops 4 -WarningAction SilentlyContinue | Format-List ComputerName,RemoteAddress,PingSucceeded,TraceRoute
Test-NetConnection SRV1 -CommonTCPPort SMB -InformationLevel Detailed | Format-List ComputerName,RemoteAddress,RemotePort,NameResolutionResults,InterfaceAlias,SourceAddress,TcpTestSucceeded'
  c1 22-resolver 'Resolve-DnsName srv2.techsystems.internal | Format-Table Name,Type,IPAddress,Section -AutoSize
"--- preguntando a un servidor concreto (sin caché ni hosts):"; Resolve-DnsName srv2.techsystems.internal -Server 192.168.80.11 -DnsOnly | Format-Table Name,Type,IPAddress -AutoSize
"--- nombre corto: lo completa el sufijo"; Resolve-DnsName srv2 | Format-Table Name,IPAddress -AutoSize
"--- caché del cliente:"; Get-DnsClientCache | ? Entry -like "*techsystems*" | Select -First 6 | Format-Table Entry,Type,Data,TimeToLive -AutoSize
Get-DnsClientGlobalSetting | Format-List SuffixSearchList,UseDevolution'
  c1 23-averia-hosts 'Add-Content C:\Windows\System32\drivers\etc\hosts "`r`n192.168.80.99`tsrv2.techsystems.internal"
Clear-DnsClientCache
"--- el usuario dice: no puedo entrar en SRV2"; Test-NetConnection srv2.techsystems.internal -Port 445 -WarningAction SilentlyContinue | Format-List RemoteAddress,TcpTestSucceeded
"--- Resolve-DnsName normal:"; Resolve-DnsName srv2.techsystems.internal | Format-Table Name,IPAddress,Section -AutoSize
"--- solo DNS:"; Resolve-DnsName srv2.techsystems.internal -DnsOnly | Format-Table Name,IPAddress -AutoSize
"--- la caché lo delata (Section Answer, Data .99, sin consultar DNS):"; Get-DnsClientCache srv2.techsystems.internal | Format-Table Entry,Data,TimeToLive,Section -AutoSize
"--- culpable:"; Select-String srv2 C:\Windows\System32\drivers\etc\hosts | % Line
(Get-Content C:\Windows\System32\drivers\etc\hosts) | ? { $_ -notmatch "srv2" } | Set-Content C:\Windows\System32\drivers\etc\hosts
Clear-DnsClientCache; "--- arreglado:"; (Resolve-DnsName srv2.techsystems.internal).IPAddress'
  c1 24-dc-locator 'nltest /dsgetdc:techsystems.internal
"--- registros SRV que usa el DC locator:"; Resolve-DnsName _ldap._tcp.Madrid._sites.dc._msdcs.techsystems.internal -Type SRV | ? Type -eq SRV | Format-Table NameTarget,Port,Priority,Weight -AutoSize
nltest /dsgetsite
nltest /sc_query:techsystems.internal'
  c1 25-averia-dns-externo '$i = (Get-NetAdapter | ? Status -eq Up).ifIndex; $antes = (Get-DnsClientServerAddress -InterfaceIndex $i -AddressFamily IPv4).ServerAddresses
Set-DnsClientServerAddress -InterfaceIndex $i -ServerAddresses 1.1.1.1; Clear-DnsClientCache
"--- DNS del equipo = 1.1.1.1 (error típico: «para que vaya internet más rápido»)"
"--- internet:"; (Resolve-DnsName www.microsoft.com -Type A -EA SilentlyContinue | ? Type -eq A | Select -First 1).IPAddress
"--- el dominio:"; nltest /dsgetdc:techsystems.internal /force
Resolve-DnsName _ldap._tcp.dc._msdcs.techsystems.internal -Type SRV -EA Continue | Select -First 1
gpupdate /target:computer /force
Set-DnsClientServerAddress -InterfaceIndex $i -ServerAddresses $antes; Clear-DnsClientCache
"--- vuelto a " + ($antes -join ", "); nltest /dsgetdc:techsystems.internal /force | Select-String "DC:|Address:"'
  h1 26-quien-escucha 'Get-NetTCPConnection -State Listen | ? LocalPort -in 80,443,445,3389,5985,5986,22,135 | Sort LocalPort -Unique | Format-Table LocalAddress,LocalPort,OwningProcess,@{n="Proceso";e={(Get-Process -Id $_.OwningProcess).Name}} -AutoSize
"--- y las conexiones establecidas con DC1:"; Get-NetTCPConnection -State Established -RemoteAddress 192.168.80.10 | Group-Object RemotePort | Format-Table Name,Count -AutoSize'
  ;;
hora)
  admin 27-jerarquia 'foreach ($h in "DC1","DC2","SRV1","CLI") { "--- $h"; w32tm /query /computer:$h /source }
"--- PDC emulator:"; (Get-ADDomain).PDCEmulator
w32tm /query /status
w32tm /query /configuration | Select-String "^Type|NtpServer|AnnounceFlags|MaxPosPhaseCorrection|MaxNegPhaseCorrection|VMICTimeProvider"
"--- un miembro (SRV1):"; w32tm /query /computer:SRV1 /configuration | Select-String "^Type|NtpServer"'
  d1 28-pdc-ntp 'w32tm /config /manualpeerlist:"0.es.pool.ntp.org,0x8 1.es.pool.ntp.org,0x8" /syncfromflags:manual /reliable:yes /update
Restart-Service w32time; Start-Sleep 3; w32tm /resync /rediscover; Start-Sleep 10
w32tm /query /source; w32tm /query /status | Select-String "Stratum|Source|Last Successful|Leap"
"--- desfase con el pool:"; w32tm /stripchart /computer:0.es.pool.ntp.org /samples:3 /dataonly'
  d1 29-monitor 'w32tm /monitor /domain:techsystems.internal'
  c1 30-averia-hora 'Stop-Service w32time
Set-Date (Get-Date).AddMinutes(12) | Out-Null
"--- hora de CLI: " + (Get-Date -f T) + "   hora de DC1: " + (w32tm /stripchart /computer:DC1 /samples:1 /dataonly | Select -Last 1)
klist purge -li 0x3e7 | Out-Null
"--- pedir un ticket nuevo (cuenta de equipo):"; klist get cifs/SRV1.techsystems.internal -li 0x3e7
"--- y con un usuario (net use):"; net use \\SRV1\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd; net use * /delete /y | Out-Null
"--- eventos Kerberos en System:"; Get-WinEvent -LogName System -MaxEvents 300 | ? { $_.ProviderName -like "*Kerberos*" -and $_.TimeCreated -gt (Get-Date).AddMinutes(-3) } | Select -First 2 | Format-List TimeCreated,Id,Message'
  c1 31-arreglo-hora 'Start-Service w32time; w32tm /resync /force
Start-Sleep 5; "--- hora de CLI: " + (Get-Date -f T); w32tm /query /source
klist purge -li 0x3e7 | Out-Null; klist get cifs/SRV1.techsystems.internal -li 0x3e7 | Select-String "Server:|KerbTicket|Start Time"'
  h1 31b-averia-hora-servidor 'Stop-Service w32time; Set-Date (Get-Date).AddMinutes(12) | Out-Null; "SRV1 adelantado 12 min: " + (Get-Date -f T)'
  c1 31c-cliente-contra-servidor 'klist purge | Out-Null; net use * /delete /y 2>&1 | Out-Null
net use \\SRV1\IPC$ /user:TECHSYSTEMS\portega Pa55w.rd; net use * /delete /y | Out-Null
"--- eventos Kerberos en System de CLI:"; Get-WinEvent -LogName System -MaxEvents 300 | ? { $_.ProviderName -like "*Kerberos*" -and $_.TimeCreated -gt (Get-Date).AddMinutes(-3) } | Select -First 2 | Format-List TimeCreated,Id,Message'
  h1 31d-como-entro 'Get-WinEvent -FilterHashtable @{LogName="Security"; Id=4624; StartTime=(Get-Date).AddMinutes(-3)} | ? { $_.Properties[5].Value -eq "portega" } | Select -First 2 | Format-Table @{n="Hora";e={$_.TimeCreated.ToString("T")}},@{n="Usuario";e={$_.Properties[5].Value}},@{n="LogonType";e={$_.Properties[8].Value}},@{n="Paquete";e={$_.Properties[10].Value}},@{n="Origen";e={$_.Properties[18].Value}} -AutoSize
Start-Service w32time; w32tm /resync /force | Out-Null; Start-Sleep 5; "--- SRV1 corregido: " + (Get-Date -f T)'
  c1 31e-tres-dias-miembro '"--- límite de corrección en un miembro:"; w32tm /query /configuration | Select-String "MaxPosPhaseCorrection|MaxNegPhaseCorrection"
Stop-Service w32time; Set-Date (Get-Date).AddDays(3) | Out-Null; "--- CLI adelantada 3 días: " + (Get-Date -f g)
Start-Service w32time; w32tm /resync | Out-Null; Start-Sleep 5; "--- tras arrancar w32time y /resync: " + (Get-Date -f g)'
  paso az802-dc2 31f-tres-dias-dc '"--- límite de corrección en un DC:"; w32tm /query /configuration | Select-String "MaxPosPhaseCorrection|MaxNegPhaseCorrection"
Stop-Service w32time; Set-Date (Get-Date).AddDays(3) | Out-Null; "--- DC2 adelantado 3 días: " + (Get-Date -f g)
Start-Service w32time; w32tm /resync; Start-Sleep 10; "--- tras /resync: " + (Get-Date -f g)
"--- eventos de Time-Service:"; Get-WinEvent -LogName System -MaxEvents 100 | ? { $_.ProviderName -eq "Microsoft-Windows-Time-Service" } | Select -First 3 | Format-List Id,Message'
  paso az802-dc2 31g-arreglo-dc 'Stop-Service w32time; Set-Date (Get-Date).AddDays(-3) | Out-Null; Start-Service w32time; w32tm /resync | Out-Null; Start-Sleep 5
"--- DC2: " + (Get-Date -f g); w32tm /stripchart /computer:DC1 /samples:1 /dataonly | Select -Last 1'
  ;;
ad)
  admin 32-sin-papelera '$ou = "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal"
New-ADUser -Name "Tomas Prueba" -SamAccountName tprueba -Path $ou -Title "Tecnico de pruebas" -Department Soporte -OfficePhone "910000001" -Description "Usuario para borrar" -AccountPassword (ConvertTo-SecureString "Pa55w.rd.2026" -AsPlainText -Force) -Enabled $true
Add-ADGroupMember GG-Soporte -Members tprueba
"--- Recycle Bin:"; (Get-ADOptionalFeature "Recycle Bin Feature").EnabledScopes.Count
Remove-ADUser tprueba -Confirm:$false'
  admin 33-activar-papelera 'Enable-ADOptionalFeature "Recycle Bin Feature" -Scope ForestOrConfigurationSet -Target techsystems.internal -Confirm:$false
Get-ADOptionalFeature "Recycle Bin Feature" | Format-List Name,IsDisableable,EnabledScopes
"--- vidas (vacío = por defecto 180 días):"; Get-ADObject "CN=Directory Service,CN=Windows NT,CN=Services,CN=Configuration,DC=techsystems,DC=internal" -Properties tombstoneLifetime,msDS-DeletedObjectLifetime | Format-List tombstoneLifetime,msDS-DeletedObjectLifetime'
  d1 33b-borrado-antes 'Add-Type -AssemblyName System.DirectoryServices.Protocols
$c = New-Object System.DirectoryServices.Protocols.LdapConnection "DC1"
$r = New-Object System.DirectoryServices.Protocols.SearchRequest("CN=Deleted Objects,DC=techsystems,DC=internal","(sAMAccountName=tprueba)","OneLevel",$null)
$r.Controls.Add((New-Object System.DirectoryServices.Protocols.DirectoryControl("1.2.840.113556.1.4.2064",$null,$true,$true))) | Out-Null   # LDAP_SERVER_SHOW_RECYCLED
"--- Get-ADObject -IncludeDeletedObjects (control show deleted) encuentra:"; (Get-ADObject -LDAPFilter "(sAMAccountName=tprueba)" -IncludeDeletedObjects | Measure-Object).Count
"--- con el control show recycled:"
$c.SendRequest($r).Entries | % { $g = ($_.DistinguishedName -split "DEL:")[1].Substring(0,36); "=== $g"; repadmin /showobjmeta DC1 "<GUID=$g>" | Select-String "isDeleted|isRecycled|department|lastKnownParent" | % { $_.Line.Trim() } }
"--- restaurar el del paso 32 (borrado ANTES de activar la Recycle Bin):"
$g32 = ($c.SendRequest($r).Entries | ? { (repadmin /showobjmeta DC1 ("<GUID=" + ($_.DistinguishedName -split "DEL:")[1].Substring(0,36) + ">")) -match "isRecycled" } | Select -First 1).DistinguishedName
Restore-ADObject -Identity $g32 -EA Continue'
  admin 34-con-papelera 'Remove-ADUser tprueba -Confirm:$false 2>$null
$ou = "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal"
New-ADUser -Name "Tomas Prueba" -SamAccountName tprueba -Path $ou -Title "Tecnico de pruebas" -Department Soporte -OfficePhone "910000001" -Description "Usuario para borrar" -AccountPassword (ConvertTo-SecureString "Pa55w.rd.2026" -AsPlainText -Force) -Enabled $true
Add-ADGroupMember GG-Soporte -Members tprueba
Remove-ADUser tprueba -Confirm:$false
$d = Get-ADObject -LDAPFilter "(sAMAccountName=tprueba)" -IncludeDeletedObjects -Properties * | Sort whenChanged | Select -Last 1
"--- borrado (deleted object, aún con todo):"; $d | Format-List Name,isDeleted,isRecycled,lastKnownParent,title,department,msDS-LastKnownRDN
$d | Restore-ADObject
"--- restaurado:"; Get-ADUser tprueba -Properties Title,Department,OfficePhone,Description,MemberOf,Enabled | Format-List DistinguishedName,Enabled,Title,Department,OfficePhone,MemberOf'
  admin 35a-ou-borrada '$base = "OU=TechSystems,DC=techsystems,DC=internal"
New-ADOrganizationalUnit -Name Proyectos -Path $base
"Ana Uno","Luis Dos","Eva Tres" | % { $n = $_ -split " "; New-ADUser -Name $_ -SamAccountName ($n[0].Substring(0,1)+$n[1]).ToLower() -Path "OU=Proyectos,$base" -Enabled $false }
"--- borrar la OU (protegida por defecto):"; Remove-ADOrganizationalUnit "OU=Proyectos,$base" -Recursive -Confirm:$false
Set-ADOrganizationalUnit "OU=Proyectos,$base" -ProtectedFromAccidentalDeletion $false
Remove-ADOrganizationalUnit "OU=Proyectos,$base" -Recursive -Confirm:$false'
  admin 35b-ou-restaurar '$base = "OU=TechSystems,DC=techsystems,DC=internal"
"--- intentar restaurar primero un usuario:"; Get-ADObject -LDAPFilter "(sAMAccountName=auno)" -IncludeDeletedObjects | Restore-ADObject
"--- orden correcto: la OU y después lo que tenía dentro"
Get-ADObject -LDAPFilter "(msDS-LastKnownRDN=Proyectos)" -IncludeDeletedObjects | Restore-ADObject
Get-ADObject -LDAPFilter "(lastKnownParent=OU=Proyectos,$base)" -IncludeDeletedObjects | Restore-ADObject
Get-ADUser -SearchBase "OU=Proyectos,$base" -Filter * | Format-Table Name,SamAccountName,Enabled -AutoSize
Get-ADOrganizationalUnit "OU=Proyectos,$base" -Properties ProtectedFromAccidentalDeletion | Format-List DistinguishedName,ProtectedFromAccidentalDeletion'
  d1 36a-snapshot 'ntdsutil "activate instance ntds" snapshot create quit quit
ntdsutil snapshot "list all" quit quit'
  admin 36b-montar '$o = ntdsutil snapshot "list all" quit quit | Out-String
$guid = [regex]::Matches($o, "\{[0-9a-f-]{36}\}") | Select -Last 2 | Select -First 1 | % Value
ntdsutil snapshot "mount $guid" quit quit
Set-ADUser tprueba -Description "CAMBIADO POR ERROR" -Title $null
$m = (Get-ChildItem C:\ -Directory -Filter "`$SNAP_*" | Sort CreationTime | Select -Last 1).FullName
"--- montada en $m"
$p = Start-Process dsamain -ArgumentList "-dbpath `"$m\Windows\NTDS\ntds.dit`" -ldapport 51389" -PassThru -WindowStyle Hidden; Start-Sleep 15
"--- ahora:"; Get-ADUser tprueba -Properties Description,Title | Format-List Description,Title
"--- en la instantánea (puerto 51389):"; Get-ADUser tprueba -Server DC1:51389 -Properties Description,Title | Format-List Description,Title
$v = Get-ADUser tprueba -Server DC1:51389 -Properties Description,Title; Set-ADUser tprueba -Description $v.Description -Title $v.Title
"--- recuperado:"; Get-ADUser tprueba -Properties Description,Title | Format-List Description,Title
Stop-Process -Id $p.Id; Start-Sleep 3; ntdsutil snapshot "unmount *" quit quit | Select -Last 3'
  ;;
copia)
  f=$QV/az802-dc2-copias.qcow2; [ -f $f ] || qemu-img create -q -f qcow2 $f 30G
  virsh -c qemu:///system domblklist az802-dc2 | grep -q copias || virsh -c qemu:///system attach-disk az802-dc2 $f vdb --targetbus virtio --driver qemu --subdriver qcow2 --live --config
  paso az802-dc2 37a-disco-copias 'Get-Disk | ? PartitionStyle -eq RAW | Initialize-Disk -PartitionStyle GPT -PassThru | New-Partition -DriveLetter B -UseMaximumSize | Format-Volume -FileSystem NTFS -NewFileSystemLabel Copias -Confirm:$false | Format-Table DriveLetter,FileSystemLabel,@{n="GB";e={[int]($_.Size/1GB)}} -AutoSize
Install-WindowsFeature Windows-Server-Backup | Format-Table Success,RestartNeeded,FeatureResult -AutoSize'
  paso az802-dc2 37b-copia-system-state '$s = Get-Date; wbadmin start systemstatebackup -backuptarget:B: -quiet | Select-String -NotMatch "^\s*$|Found \(|Creating a shadow|Running the consistency" | Select -Last 12
"--- duración: " + ((Get-Date) - $s).ToString("mm\:ss")'
  paso az802-dc2 37c-versiones 'wbadmin get versions
wbadmin get items -version:(wbadmin get versions | Select-String "Version identifier: (.*)" | Select -Last 1).Matches.Groups[1].Value 2>&1 | Select -First 3
Get-ChildItem B:\WindowsImageBackup -Recurse -File | Measure-Object Length -Sum | Format-List Count,@{n="GB";e={[math]::Round($_.Sum/1GB,1)}}'
  ;;
canal)
  c1 41-canal-sano 'Test-ComputerSecureChannel -Verbose 4>&1
nltest /sc_verify:techsystems.internal
"--- contraseña de equipo:"; Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon\Parameters | Format-List DisablePasswordChange,MaximumPasswordAge'
  admin 42-romper-canal '"--- pwdLastSet de CLI$ antes:"; (Get-ADComputer CLI -Properties PasswordLastSet).PasswordLastSet
Set-ADAccountPassword -Identity "CN=CLI,OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Reset -NewPassword (ConvertTo-SecureString ("X" + [guid]::NewGuid()) -AsPlainText -Force)
"--- después (contraseña cambiada en AD, no en el equipo):"; (Get-ADComputer CLI -Properties PasswordLastSet).PasswordLastSet
repadmin /syncall DC1 /AdeP | Select -Last 1'
  c1 43-canal-roto 'klist purge -li 0x3e7 | Out-Null
"--- Test-ComputerSecureChannel:"; Test-ComputerSecureChannel
"--- nltest /sc_verify:"; nltest /sc_verify:techsystems.internal
"--- Kerberos de la cuenta de equipo:"; klist get cifs/SRV1.techsystems.internal -li 0x3e7 | Select-String "Error|0x|retrieved" | Select -First 3
"--- gpupdate:"; gpupdate /target:computer /force | Select-String "could not|successfully|error" | Select -First 3'
  c1 45-reparar-canal '$cred = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
Test-ComputerSecureChannel -Repair -Credential $cred -Verbose 4>&1
nltest /sc_verify:techsystems.internal | Select-String "Status|Trusted DC"
klist purge -li 0x3e7 | Out-Null; klist get cifs/SRV1.techsystems.internal -li 0x3e7 | Select-String "retrieved"'
  admin 46-spn-duplicado 'setspn -Q HTTP/web.techsystems.internal
"--- setspn -S (comprueba antes de añadir):"; setspn -S HTTP/web.techsystems.internal TECHSYSTEMS\jpena
"--- setspn -A (en WS2025 también comprueba):"; setspn -A HTTP/web.techsystems.internal TECHSYSTEMS\jpena
"--- escribiendo el atributo directamente:"; Set-ADUser jpena -ServicePrincipalNames @{Add="HTTP/web.techsystems.internal"}
"--- buscar duplicados en el bosque:"; setspn -X -F | Select -Last 2'
  c1 47-spn-desconocido 'klist purge -li 0x3e7 | Out-Null
"--- SPN que existe:"; klist get HTTP/web.techsystems.internal -li 0x3e7 | Select-String "Error|retrieved" | Select -First 2
"--- SPN que no existe:"; klist get HTTP/nadie.techsystems.internal -li 0x3e7 | Select-String "Error|retrieved" | Select -First 2
"--- 0x6fb:"; net helpmsg 1787'
  ;;
dsrm)
  admin 38-borrar-tras-copia '$base = "OU=TechSystems,DC=techsystems,DC=internal"
"--- la copia de DC2 es de antes; ahora alguien borra la OU Proyectos (sin protección) con sus usuarios:"
Remove-ADOrganizationalUnit "OU=Proyectos,$base" -Recursive -Confirm:$false
repadmin /syncall DC1 /AdeP | Select -Last 1
"--- en DC2:"; Get-ADOrganizationalUnit -LDAPFilter "(ou=Proyectos)" -Server DC2 | Measure-Object | % Count'
  paso az802-dc2 39a-preparar-dsrm '"--- la contraseña DSRM de DC2 la gestiona Windows LAPS (TS-LAPS-DC, m12):"
Get-LapsADPassword DC2 -AsPlainText -Credential (New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))) | Format-List ComputerName,Account,Source,PasswordUpdateTime,ExpirationTimestamp
"--- para el lab: que el agente QEMU arranque también en modo seguro"
foreach ($m in "Minimal","Network") { New-Item "HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\$m\QEMU-GA" -Value Service -Force | Out-Null; New-Item "HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\$m\vioser" -Value Driver -Force | Out-Null }
"--- entrada de arranque de UN solo uso en DSRM (si algo falla, el siguiente arranque es normal):"
$o = bcdedit /copy "{current}" /d "DSRM (una vez)"; $o
$g = [regex]::Match($o, "\{[0-9a-f-]{36}\}").Value
bcdedit /set $g safeboot dsrepair
bcdedit /bootsequence $g
bcdedit /enum "{bootmgr}" | Select-String "bootsequence|default"'
  linux 39b-reiniciar 'virsh -c qemu:///system reboot az802-dc2'
  esperar az802-dc2
  paso az802-dc2 40a-en-dsrm '"--- modo de arranque: " + $env:SAFEBOOT_OPTION; (Get-CimInstance Win32_ComputerSystem).BootupState
Get-Service NTDS,DNS,Netlogon,DFSR | Format-Table Name,Status -AutoSize
"--- la base de datos no está en uso:"; ntdsutil "activate instance ntds" files info quit quit | Select-String "ntds.dit|edb"'
  paso az802-dc2 40b-restaurar 'wbadmin get versions | Select-String "Version identifier|Backup time"
$v = (wbadmin get versions | Select-String "Version identifier: (.*)" | Select -Last 1).Matches.Groups[1].Value
wbadmin start systemstaterecovery -version:$v -quiet | Select-String -NotMatch "^\s*$" | Select -Last 8'
  # OJO: al acabar, wbadmin se queda en bucle «Press [Y] to restart» (sin consola) gastando 2 núcleos: matarlo cuando salga el evento 242
  #   (Get-WinEvent Microsoft-Windows-Backup, Id 242) con Stop-Process -Name wbadmin; NO reiniciar antes del paso 40c.
  paso az802-dc2 40c-autoritativa 'ntdsutil "activate instance ntds" "authoritative restore" "restore subtree OU=Proyectos,OU=TechSystems,DC=techsystems,DC=internal" quit quit
"--- ficheros para los backlinks:"; Get-ChildItem C:\Windows\System32\ar_*, C:\Users\Public\ar_* -EA SilentlyContinue | Format-Table Name,Length -AutoSize'
  paso az802-dc2 40d-normal 'foreach ($m in "Minimal","Network") { Remove-Item "HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\$m\QEMU-GA","HKLM:\SYSTEM\CurrentControlSet\Control\SafeBoot\$m\vioser" -EA SilentlyContinue }
bcdedit /enum | Select-String "description|safeboot"'
  linux 40e-reiniciar 'virsh -c qemu:///system reboot az802-dc2'
  esperar az802-dc2
  admin 40f-comprobar 'Start-Sleep 60; repadmin /syncall DC2 /AdeP | Select -Last 1
foreach ($dc in "DC2","DC1") { "--- ${dc}:"; Get-ADUser -SearchBase "OU=Proyectos,OU=TechSystems,DC=techsystems,DC=internal" -Filter * -Server $dc -EA Continue | Format-Table Name,SamAccountName -AutoSize }
"--- versión de la OU (salto de +100000) vista en DC1:"
repadmin /showobjmeta DC1 "OU=Proyectos,OU=TechSystems,DC=techsystems,DC=internal" | Select-String "isDeleted|  ou$|name$|objectClass" | % { $_.Line.Trim() }'
  ;;
replicacion)
  admin 50-estado 'repadmin /replsummary
repadmin /showrepl DC2 | Select-String "DSA Options|Site Options|DC=|Last attempt|was successful|failed" | Select -First 12 | % { $_.Line.Trim() }
"--- copias de seguridad que conoce AD (repadmin /showbackup):"; repadmin /showbackup DC2 | Select -First 12
dcdiag /s:DC2 /test:replications /q; "--- dcdiag /q sin errores = nada que mostrar"'
  paso az802-dc2 51a-averia-firewall 'New-NetFirewallRule -DisplayName "LAB m14 bloquear DC1" -Direction Inbound -RemoteAddress 192.168.80.10 -Action Block | Format-Table DisplayName,Enabled,Action -AutoSize'
  admin 51b-sintomas 'Remove-ADUser rreplica -Confirm:$false -EA SilentlyContinue
New-ADUser -Name "Rita Replica" -SamAccountName rreplica -Path "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Enabled $false
"--- forzar replicación:"; repadmin /syncall DC1 /AdeP | Select-String "error|Error|SyncAll" | Select -First 4 | % { $_.Line.Trim() }
"--- rreplica en DC2:"; (Get-ADUser -LDAPFilter "(sAMAccountName=rreplica)" -Server DC2 -EA SilentlyContinue | Measure-Object).Count
"--- dcdiag:"; dcdiag /s:DC1 /test:replications | Select-String "failed|error|Fail" | Select -First 6 | % { $_.Line.Trim() }
"--- ping y puerto:"; Test-NetConnection DC2 -Port 135 -WarningAction SilentlyContinue | Format-List PingSucceeded,TcpTestSucceeded'
  paso az802-dc2 51c-arreglo 'Remove-NetFirewallRule -DisplayName "LAB m14 bloquear DC1"
"--- /AdeP EMPUJA desde DC2; para TRAER hacia DC2 es /Ade:"; repadmin /syncall DC2 /Ade | Select -Last 1
"--- rreplica ya en DC2:"; (Get-ADUser -LDAPFilter "(sAMAccountName=rreplica)" | Measure-Object).Count
repadmin /showrepl DC2 | Select-String "Last attempt" | Select -First 4 | % { $_.Line.Trim() }'
  admin 52-cnf 'foreach ($b in "DC=techsystems,DC=internal","DC=DomainDnsZones,DC=techsystems,DC=internal","DC=ForestDnsZones,DC=techsystems,DC=internal") { "--- $b"; Get-ADObject -SearchBase $b -LDAPFilter "(name=*CNF:*)" -IncludeDeletedObjects -Properties whenCreated,isDeleted | Format-Table @{n="Nombre";e={$_.Name -replace "\n"," "}},ObjectClass,isDeleted,whenCreated -AutoSize | Out-String -Width 200 }'
  admin 53-lingering '$g = (Get-ADDomainController DC1).InvocationId.Guid; $g = (Get-ADObject (Get-ADDomainController DC1).NTDSSettingsObjectDN -Properties objectGUID).objectGUID.Guid
"--- GUID de DSA de DC1: $g"
repadmin /removelingeringobjects DC2 $g DC=techsystems,DC=internal /advisory_mode
Start-Sleep 10; Invoke-Command DC2 { Get-WinEvent -FilterHashtable @{LogName="Directory Service"; Id=1938,1942,1946} -MaxEvents 2 -EA SilentlyContinue } | Format-List TimeCreated,Id,Message'
  admin 54-sysvol 'Invoke-Command DC1,DC2 { Install-WindowsFeature RSAT-DFS-Mgmt-Con } | Format-Table PSComputerName,Success,FeatureResult -AutoSize
dfsrmig /getglobalstate
Get-DfsrBacklog -GroupName "Domain System Volume" -FolderName "SYSVOL Share" -SourceComputerName DC1 -DestinationComputerName DC2 -EA Continue | Measure-Object | % { "Backlog DC1->DC2: " + $_.Count }
Get-SmbShare -CimSession DC2 -Name SYSVOL,NETLOGON | Format-Table Name,Path -AutoSize'
  paso az802-dc2 55a-dfsr-parado 'Stop-Service DFSR; Get-Service DFSR | Format-Table Name,Status -AutoSize'
  admin 55b-gpo-descuadrada 'Set-GPRegistryValue -Name TS-Equipos-Base -Key "HKLM\Software\TechSystems" -ValueName Lab14 -Type String -Value "prueba sysvol" | Out-Null
repadmin /syncall DC1 /AdeP | Out-Null; Start-Sleep 20
foreach ($dc in "DC1","DC2") { $g = Get-GPO TS-Equipos-Base -Server $dc; "{0}: equipo AD={1} SYSVOL={2}" -f $dc,$g.Computer.DSVersion,$g.Computer.SysvolVersion }
"--- dcdiag sysvol en DC2:"; dcdiag /s:DC2 /test:sysvolcheck /test:dfsrevent | Select-String "passed|failed" | % { $_.Line.Trim() }'
  paso az802-dc2 55c-dfsr-arrancar 'Start-Service DFSR; dfsrdiag pollad | Select -Last 1; Start-Sleep 60
$g = Get-GPO TS-Equipos-Base; "DC2: equipo AD={0} SYSVOL={1}" -f $g.Computer.DSVersion,$g.Computer.SysvolVersion'
  admin 55d-limpiar 'Remove-GPRegistryValue -Name TS-Equipos-Base -Key "HKLM\Software\TechSystems" -ValueName Lab14 | Out-Null; (Get-GPO TS-Equipos-Base).Computer | Format-List DSVersion,SysvolVersion'
  ;;
arranque)
  c1 60-winre 'reagentc /info
bcdedit /enum "{current}" | Select-String "identifier|device|path|recoverysequence|recoveryenabled|bootstatuspolicy"'
  c1 61-bootlog 'bcdedit /set "{current}" bootlog yes; Restart-Computer -Force'
  esperar az802-cli
  c1 62-ntbtlog '"--- C:\Windows\ntbtlog.txt:"; $l = Get-Content C:\Windows\ntbtlog.txt; "{0} líneas" -f $l.Count; $l | Select -First 4; "..."; $l | Select-String "Did not load" | Select -First 5
bcdedit /deletevalue "{current}" bootlog'
  c1 63-volcados 'Get-CimInstance Win32_OSRecoveryConfiguration | Format-List DebugInfoType,DebugFilePath,MiniDumpDirectory,AutoReboot,OverwriteExistingDebugFile
"--- DebugInfoType: 0 nada, 1 completo, 2 kernel, 3 small (minidump), 7 automático"
Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl | Format-List CrashDumpEnabled,DumpFile,MinidumpDir,AutoReboot'
  h2 64-pantallazos 'Get-WinEvent -FilterHashtable @{LogName="System"; Id=1001,41,6008} -MaxEvents 6 -EA SilentlyContinue | Format-Table TimeCreated,Id,ProviderName,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -AutoSize | Out-String -Width 220
Get-ChildItem C:\Windows\Minidump -EA SilentlyContinue | Format-Table Name,Length,LastWriteTime -AutoSize'
  ;;
updates)
  h1 70-historial 'Get-HotFix | Sort InstalledOn -Desc | Select -First 5 | Format-Table HotFixID,Description,InstalledOn -AutoSize
$s = New-Object -ComObject Microsoft.Update.Session; $h = $s.CreateUpdateSearcher(); $n = $h.GetTotalHistoryCount()
"--- historial de Windows Update ($n):"; $h.QueryHistory(0,[Math]::Min($n,5)) | Format-Table Date,@{n="Res";e={$_.ResultCode}},Title -AutoSize | Out-String -Width 200'
  h1 71-buscar '$s = New-Object -ComObject Microsoft.Update.Session; $r = $s.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0")
"Pendientes: " + $r.Updates.Count; $r.Updates | Format-Table @{n="KB";e={$_.KBArticleIDs -join ","}},Title -AutoSize | Out-String -Width 200
"--- directivas de WU:"; Get-ItemProperty HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU -EA SilentlyContinue | Format-List NoAutoUpdate,AUOptions,ScheduledInstallDay,UseWUServer'
  admin 72-gpo-wu 'New-GPO TS-Servidores-Updates | Out-Null
Set-GPRegistryValue -Name TS-Servidores-Updates -Key "HKLM\Software\Policies\Microsoft\Windows\WindowsUpdate\AU" -ValueName AUOptions -Type DWord -Value 3 | Out-Null
Set-GPRegistryValue -Name TS-Servidores-Updates -Key "HKLM\Software\Policies\Microsoft\Windows\WindowsUpdate\AU" -ValueName NoAutoUpdate -Type DWord -Value 0 | Out-Null
New-GPLink -Name TS-Servidores-Updates -Target "OU=Servidores,OU=TechSystems,DC=techsystems,DC=internal" | Format-Table DisplayName,Enabled,Target -AutoSize | Out-String -Width 200
Invoke-GPUpdate -Computer SRV1 -Target Computer -Force -RandomDelayInMinutes 0; Start-Sleep 20
Invoke-Command SRV1 { Get-ItemProperty HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU | Select NoAutoUpdate,AUOptions } | Format-Table NoAutoUpdate,AUOptions -AutoSize'
  admin 72b-gpupdate-remoto '"--- Invoke-GPUpdate crea una tarea programada remota; las reglas «Remote Scheduled Tasks Management» vienen desactivadas. Por remoting:"
Invoke-Command SRV1 { gpupdate /target:computer /force | Select-String "successfully"; Get-ItemProperty HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU | Format-List NoAutoUpdate,AUOptions }
Get-NetFirewallRule -CimSession SRV1 -DisplayGroup "Remote Scheduled Tasks Management" | Format-Table DisplayName,Enabled,Profile -AutoSize | Out-String -Width 200'
  h1 73-log 'Get-WindowsUpdateLog -LogPath C:\Users\Public\WindowsUpdate.log *> $null
"{0:N0} líneas" -f (Get-Content C:\Users\Public\WindowsUpdate.log).Count
Get-Content C:\Users\Public\WindowsUpdate.log | Select-String "Agent.*\*\*\*|Found \d+ updates|Exit code" | Select -Last 6 | % { $_.Line.Substring(0,[Math]::Min(180,$_.Line.Length)) }'
  ;;
esac
