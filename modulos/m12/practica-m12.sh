#!/bin/bash
# m12 · Seguridad del sistema: Windows Defender Firewall (perfiles, reglas, registro, GPO), connection security
# rules (IPsec), Windows LAPS, Credential Guard/VBS, exploit protection, App Control for Business, SmartScreen,
# OSConfig (security baseline) y Microsoft Defender Antivirus.
# Fases: bash practica-m12.sh firewall | ipsec | laps | vbs | exploit | appcontrol | smartscreen | osconfig | defender  [paso]
# `paso VM` = el comando en la VM como SYSTEM (agente QEMU). `admin` = en DC1 como TECHSYSTEMS\Administrator.
# `adm1`/`adm2` = en SRV1/SRV2 como TECHSYSTEMS\Administrator. `c1` = en el cliente CLI como SYSTEM.
# `d1` = en DC1 como SYSTEM. `linux` = en el portátil (el host KVM).
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
SOLO=$2
paso() { # vm fichero comando-que-se-muestra [comando-real]
  [ -n "$SOLO" ] && [[ "$2" != $SOLO* ]] && return
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
como() { # usuario vm fichero comando: tarea programada como TECHSYSTEMS\usuario, salida a fichero
  b64=$(printf '%s' "\$ProgressPreference='SilentlyContinue'; & { $4 } *>&1 | Out-String -Width 200 | Set-Content -Encoding UTF8 C:\\Users\\Public\\lab-t.txt" | iconv -t UTF-16LE | base64 -w0)
  paso "$2" "$3" "$4" "Remove-Item C:\\Users\\Public\\lab-t.txt -ErrorAction SilentlyContinue
\$a = New-ScheduledTaskAction -Execute powershell.exe -Argument '-NoProfile -EncodedCommand $b64'
Register-ScheduledTask -TaskName lab-t -Action \$a -User 'TECHSYSTEMS\\$1' -Password 'Pa55w.rd' -RunLevel Highest -Force | Out-Null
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
GF="techsystems.internal\\TS-Equipos-Firewall"

case $1 in
firewall)
  h1 01-perfiles 'Get-NetConnectionProfile | Format-Table InterfaceAlias,Name,NetworkCategory -AutoSize
Get-NetFirewallProfile | Format-Table Name,Enabled,DefaultInboundAction,DefaultOutboundAction,AllowLocalFirewallRules,LogBlocked -AutoSize'
  h1 02-reglas 'Get-NetFirewallRule | Group-Object Direction,Enabled | Format-Table Count,Name -AutoSize
Get-NetFirewallRule -DisplayGroup "File and Printer Sharing" -Direction Inbound | Where-Object Enabled -eq True | Format-Table DisplayName,Profile,Action -AutoSize'
  h1 03-iis 'Install-WindowsFeature Web-Server | Format-Table Success,RestartNeeded,ExitCode -AutoSize
"SRV1 - intranet de TechSystems" | Set-Content C:\inetpub\wwwroot\index.html
Get-NetFirewallRule -DisplayGroup "World Wide Web Services (HTTP)" | Format-Table DisplayName,Enabled,Profile,Direction -AutoSize'
  c1 04-cli-ve-la-web '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing).Content'
  h1 05-regla-propia 'Disable-NetFirewallRule -DisplayGroup "World Wide Web Services (HTTP)"
New-NetFirewallRule -DisplayName "TS-Intranet-HTTP" -Direction Inbound -Protocol TCP -LocalPort 80 -RemoteAddress 192.168.80.50 -Profile Domain -Action Allow | Format-List DisplayName,Enabled,Profile,Action,PrimaryStatus
Get-NetFirewallRule -DisplayName "TS-Intranet-HTTP" | Get-NetFirewallAddressFilter | Format-List LocalAddress,RemoteAddress
Get-NetFirewallRule -DisplayName "TS-Intranet-HTTP" | Get-NetFirewallPortFilter | Format-List Protocol,LocalPort,RemotePort'
  c1 06a-cli-si '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 5).StatusCode'
  d1 06b-dc1-no '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 5).StatusCode'
  h1 06c-quien-abre-el-80 'Get-NetFirewallPortFilter -Protocol TCP | Where-Object LocalPort -contains "80" | Get-NetFirewallRule | Where-Object Enabled -eq True | Format-Table DisplayName,Action,Profile -AutoSize
Set-NetFirewallRule -DisplayName "Hyper-V Replica HTTP Listener (TCP-In)" -RemoteAddress 192.168.80.22
Get-NetFirewallRule -DisplayName "Hyper-V Replica HTTP Listener (TCP-In)" | Get-NetFirewallAddressFilter | Format-List RemoteAddress'
  d1 06d-dc1-ya-no '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 5).StatusCode'
  h1 07-block-y-log 'Set-NetFirewallProfile -Profile Domain -LogBlocked True -LogMaxSizeKilobytes 4096
New-NetFirewallRule -DisplayName "TS-Bloquear-CLI" -Direction Inbound -Protocol TCP -LocalPort 80 -RemoteAddress 192.168.80.50 -Action Block | Format-List DisplayName,Action,Profile
Get-NetFirewallProfile Domain | Format-List LogBlocked,LogFileName,LogMaxSizeKilobytes'
  c1 08-cli-bloqueado '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 5).StatusCode'
  h1 09-leer-log '$f = "$env:SystemRoot\System32\LogFiles\Firewall\pfirewall.log"
Get-Content $f -TotalCount 5
"..."; Start-Sleep 60   # el servicio escribe el log con retraso
Select-String -Path $f -Pattern "DROP TCP 192.168.80.50 192.168.80.21 \d+ 80 " | Select-Object -Last 3 | ForEach-Object Line'
  h1 10-quitar-block 'Remove-NetFirewallRule -DisplayName "TS-Bloquear-CLI"
Get-NetFirewallRule -DisplayName "TS-*" | Format-Table DisplayName,Action,Enabled -AutoSize'
  h1 11-salida-por-programa 'New-NetFirewallRule -DisplayName "TS-Sin-curl" -Direction Outbound -Program "%SystemRoot%\System32\curl.exe" -Action Block | Out-Null
"--- curl.exe:"; curl.exe -s -m 5 -o NUL -w "%{http_code}\n" http://example.com; "exit $LASTEXITCODE"
"--- PowerShell (otro programa):"; (Invoke-WebRequest http://example.com -UseBasicParsing -TimeoutSec 5).StatusCode
Remove-NetFirewallRule -DisplayName "TS-Sin-curl"'
  c1 12-ping-regla-local 'New-NetFirewallRule -DisplayName "TS-Local-Ping" -Direction Inbound -Protocol ICMPv4 -IcmpType 8 -Profile Domain -Action Allow | Out-Null
Get-NetFirewallRule -DisplayName "TS-Local-Ping" | Format-Table DisplayName,Enabled,PolicyStoreSource -AutoSize'
  d1 13-dc1-ping-cli 'Test-Connection CLI -Count 2 | Format-Table Address,IPV4Address,ResponseTime -AutoSize'
  admin 14-gpo-sin-locales "\$s = Open-NetGPO -PolicyStore '$GF' -DomainController DC1   # todo en DC1: CLI (Madrid) lee de DC1
Set-NetFirewallProfile -GPOSession \$s -Profile Domain -AllowLocalFirewallRules False -LogBlocked True
Get-NetFirewallProfile -GPOSession \$s -Profile Domain | Format-List Name,AllowLocalFirewallRules,LogBlocked
Save-NetGPO -GPOSession \$s
Get-NetFirewallRule -PolicyStore '$GF' | Format-Table DisplayName,Enabled,Profile -AutoSize"
  c1 15-cli-aplica 'gpupdate /target:computer /force | Out-Null
Get-NetFirewallProfile -PolicyStore ActiveStore -Profile Domain | Format-List Name,AllowLocalFirewallRules
"--- reglas TS-Local-Ping:"; Get-NetFirewallRule -PolicyStore ActiveStore -DisplayName "TS-Local-Ping" -ErrorAction SilentlyContinue | Format-Table DisplayName,Enabled -AutoSize
Get-NetFirewallRule -PolicyStore ActiveStore | Group-Object PolicyStoreSourceType | Format-Table Count,Name -AutoSize'
  d1 16-dc1-ping-falla 'Test-Connection CLI -Count 2 -ErrorAction Continue | Format-Table Address,ResponseTime -AutoSize'
  admin 17-regla-en-gpo "\$s = Open-NetGPO -PolicyStore '$GF' -DomainController DC1
New-NetFirewallRule -GPOSession \$s -DisplayName 'TS-GPO-Ping' -Direction Inbound -Protocol ICMPv4 -IcmpType 8 -Profile Domain -RemoteAddress 192.168.80.0/24 -Action Allow | Format-List DisplayName,Enabled,Profile
Set-NetFirewallProfile -GPOSession \$s -Profile Domain -AllowLocalFirewallRules NotConfigured
Get-NetFirewallProfile -GPOSession \$s -Profile Domain | Format-List Name,AllowLocalFirewallRules,LogBlocked
Save-NetGPO -GPOSession \$s"
  c1 18-cli-vuelve 'gpupdate /target:computer /force | Out-Null
Get-NetFirewallRule -PolicyStore ActiveStore -DisplayName "TS-*" | Format-Table DisplayName,PolicyStoreSourceType,Enabled -AutoSize'
  d1 19-dc1-ping-ok 'Test-Connection CLI -Count 2 | Format-Table Address,ResponseTime -AutoSize'
  ;;
ipsec)
  h1 20-ipsec-srv1 'New-NetIPsecRule -DisplayName "TS-IPsec-Intranet" -Protocol TCP -LocalPort 80 -InboundSecurity Require -OutboundSecurity Request | Format-List DisplayName,Mode,InboundSecurity,OutboundSecurity,Phase1AuthSet,Phase2AuthSet,QuickModeCryptoSet,PrimaryStatus
Get-NetIPsecPhase1AuthSet -PolicyStore ActiveStore | Format-Table DisplayName,PolicyStoreSource -AutoSize'
  c1 21-cli-sin-ipsec '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 8).StatusCode'
  c1 22-ipsec-cli 'New-NetIPsecRule -DisplayName "TS-IPsec-Intranet" -Protocol TCP -RemoteAddress 192.168.80.21 -RemotePort 80 -InboundSecurity Request -OutboundSecurity Request | Format-List DisplayName,InboundSecurity,OutboundSecurity,PrimaryStatus
(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 8).Content'
  c1 23-sa 'Get-NetIPsecMainModeSA | Format-List LocalEndpoint,RemoteEndpoint,@{n="Autenticacion";e={$_.LocalFirstId.AuthenticationMethod}},@{n="Yo";e={$_.LocalFirstId.Identity}},@{n="El";e={$_.RemoteFirstId.Identity}},CipherAlgorithm,HashAlgorithm,KeyModule
Get-NetIPsecQuickModeSA | Format-Table Direction,EncapsulationMode,FirstTransformType,FirstIntegrityAlgorithm,FirstCipherAlgorithm,RemotePort,TransportLayerFilterName -AutoSize'
  h1 24-exigir-cifrado 'Set-NetFirewallRule -DisplayName "TS-Intranet-HTTP" -Authentication Required -Encryption Required
Get-NetFirewallRule -DisplayName "TS-Intranet-HTTP" | Get-NetFirewallSecurityFilter | Format-List Authentication,Encryption,RemoteMachine,OverrideBlockRules
Get-NetIPsecQuickModeSA | Remove-NetIPsecQuickModeSA -ErrorAction SilentlyContinue; Get-NetIPsecMainModeSA | Remove-NetIPsecMainModeSA -ErrorAction SilentlyContinue'
  c1 25-solo-integridad-no-vale '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 8).StatusCode
Get-NetIPsecQuickModeSA | Format-Table Direction,FirstTransformType,FirstIntegrityAlgorithm,FirstCipherAlgorithm,RemotePort -AutoSize'
  for v in h1 c1; do
  $v 26-crypto-set-$v '$p = New-NetIPsecQuickModeCryptoProposal -Encapsulation ESP -ESPHash SHA256 -Encryption AES256
$c = New-NetIPsecQuickModeCryptoSet -DisplayName "TS-ESP-AES256" -Proposal $p
Set-NetIPsecRule -DisplayName "TS-IPsec-Intranet" -QuickModeCryptoSet $c.Name
Get-NetIPsecRule -DisplayName "TS-IPsec-Intranet" | Format-List DisplayName,QuickModeCryptoSet
Get-NetIPsecQuickModeSA | Remove-NetIPsecQuickModeSA -ErrorAction SilentlyContinue; Get-NetIPsecMainModeSA | Remove-NetIPsecMainModeSA -ErrorAction SilentlyContinue'
  done
  c1 27-cifrado-ok '(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 8).StatusCode
Get-NetIPsecQuickModeSA | Format-Table Direction,FirstTransformType,FirstIntegrityAlgorithm,FirstCipherAlgorithm,RemotePort -AutoSize'
  h2 28-srv2-entra-sin-ipsec '"--- SRV2 no tiene ninguna regla IPsec:"; Get-NetIPsecRule -PolicyStore ActiveStore -ErrorAction SilentlyContinue | Measure-Object | Format-List Count
(Invoke-WebRequest http://srv1/index.html -UseBasicParsing -TimeoutSec 8).StatusCode'
  h1 28b-por-que 'Get-NetFirewallPortFilter -Protocol TCP | Where-Object LocalPort -contains "80" | Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object Enabled -eq True | ForEach-Object { [pscustomobject]@{Regla=$_.DisplayName; Remoto=($_ | Get-NetFirewallAddressFilter).RemoteAddress -join ","; Autenticacion=($_ | Get-NetFirewallSecurityFilter).Authentication} } | Format-Table -AutoSize'
  admin 29-gpo-aislamiento '$g = New-GPO -Name "TS-Aislamiento-Dominio" -Comment "Domain isolation: IPsec en modo Request entre miembros, DCs exentos"
$s = "techsystems.internal\TS-Aislamiento-Dominio"
New-NetIPsecRule -PolicyStore $s -DisplayName "TS-Aislamiento (Request)" -InboundSecurity Request -OutboundSecurity Request -Profile Domain | Out-Null
New-NetIPsecRule -PolicyStore $s -DisplayName "TS-Exentos-DC" -RemoteAddress 192.168.80.10,192.168.80.11 -InboundSecurity None -OutboundSecurity None -Profile Domain | Out-Null
Get-NetIPsecRule -PolicyStore $s | Format-Table DisplayName,InboundSecurity,OutboundSecurity,@{n="Remoto";e={($_ | Get-NetFirewallAddressFilter).RemoteAddress}} -AutoSize
"OU=Servidores,OU=TechSystems","OU=Equipos,OU=Madrid,OU=TechSystems" | ForEach-Object { New-GPLink -Guid $g.Id -Target "$_,DC=techsystems,DC=internal" | Out-Null }
(Get-GPInheritance "OU=Servidores,OU=TechSystems,DC=techsystems,DC=internal").GpoLinks | Format-Table DisplayName,Order -AutoSize'
  h1 30a-srv1-aplica 'gpupdate /target:computer /force | Out-Null; Get-NetIPsecRule -PolicyStore ActiveStore | Format-Table DisplayName,InboundSecurity,OutboundSecurity,PolicyStoreSourceType -AutoSize'
  c1 30b-cli-winrm-con-sa 'gpupdate /target:computer /force | Out-Null
Get-NetIPsecMainModeSA | Remove-NetIPsecMainModeSA -ErrorAction SilentlyContinue
Test-NetConnection srv1 -Port 5985 -InformationLevel Quiet
Test-NetConnection dc1 -Port 389 -InformationLevel Quiet
Get-NetIPsecMainModeSA | Format-Table RemoteEndpoint,@{n="El";e={$_.RemoteFirstId.Identity}},@{n="Autenticacion";e={$_.RemoteFirstId.AuthenticationMethod}} -AutoSize
Get-NetIPsecQuickModeSA | Format-Table Direction,RemoteEndpoint,RemotePort,FirstTransformType,TransportLayerFilterName -AutoSize'
  h1 31-cluster-sigue 'Get-ClusterNode -Cluster CLU1 | Format-Table Name,State -AutoSize
Get-NetIPsecMainModeSA | Format-Table RemoteEndpoint,@{n="El";e={$_.RemoteFirstId.Identity}} -AutoSize'
  admin 32-quitar-aislamiento '"OU=Servidores,OU=TechSystems","OU=Equipos,OU=Madrid,OU=TechSystems" | ForEach-Object { Remove-GPLink -Name "TS-Aislamiento-Dominio" -Target "$_,DC=techsystems,DC=internal" | Out-Null }
Get-GPO "TS-Aislamiento-Dominio" | Format-List DisplayName,GpoStatus; "Enlaces quitados (la GPO se queda para consultarla)"'
  for v in h1 c1; do
  $v 33-limpiar-$v 'gpupdate /target:computer /force | Out-Null
Remove-NetIPsecRule -DisplayName "TS-IPsec-Intranet"; Get-NetIPsecQuickModeCryptoSet -DisplayName "TS-ESP-AES256" | Remove-NetIPsecQuickModeCryptoSet
Get-NetFirewallRule -DisplayName "TS-Intranet-HTTP" -ErrorAction SilentlyContinue | Set-NetFirewallRule -Authentication NotRequired -Encryption NotRequired
"Reglas IPsec activas: $((Get-NetIPsecRule -PolicyStore ActiveStore -ErrorAction SilentlyContinue | Measure-Object).Count)"'
  done
  ;;
laps)
  # 40a-esquema-falla-tras-arrancar.txt es una salida REAL guardada: Update-LapsADSchema lanzado nada más arrancar las VMs
  # (DC1 aún sin initial synchronization: el rol de schema master no es válido → «An operation error occurred»).
  admin 40b-fsmo-sin-validar 'Get-WinEvent -LogName "Directory Service" -MaxEvents 500 | Where-Object Id -eq 2092 | Select-Object -First 1 | Format-List TimeCreated,Id,@{n="Mensaje";e={($_.Message -split "`n")[1..9] -join "`n"}}
netdom query fsmo
repadmin /syncall DC1 /AdeP | Select-Object -Last 3
repadmin /showrepl DC1 /csv | ConvertFrom-Csv | Select-Object -First 4 | Format-Table "Naming Context","Source DSA","Number of Failures","Last Success Time" -AutoSize'
  admin 40-esquema '$v = Update-LapsADSchema -Confirm:$false -Verbose 4>&1   # sin Select -First: cortaría la tubería y el esquema a medias
$v | Select-Object -First 4; "..."; $v | Select-Object -Last 4
Get-ADObject -SearchBase (Get-ADRootDSE).schemaNamingContext -LDAPFilter "(name=ms-LAPS-*)" | Sort-Object Name | Format-Table Name -AutoSize'
  admin 41-permiso-propio '$ous = "OU=Servidores,OU=TechSystems","OU=Equipos,OU=Madrid,OU=TechSystems","OU=Domain Controllers" | ForEach-Object { "$_,DC=techsystems,DC=internal" }
$ous | ForEach-Object { Set-LapsADComputerSelfPermission -Identity $_ } | Format-Table Name,DistinguishedName -AutoSize
Find-LapsADExtendedRights -Identity $ous[1] | Format-List ObjectDN,ExtendedRightHolders'
  admin 42-gpo-laps '$g = New-GPO -Name "TS-LAPS" -Comment "Windows LAPS: contraseña del Administrator local en AD, cifrada"
$k = "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS"
@{BackupDirectory=2; PasswordComplexity=4; PasswordLength=20; PasswordAgeDays=30; ADPasswordEncryptionEnabled=1; ADEncryptedPasswordHistorySize=3}.GetEnumerator() | ForEach-Object { Set-GPRegistryValue -Guid $g.Id -Key $k -ValueName $_.Key -Type DWord -Value $_.Value | Out-Null }
"OU=Servidores,OU=TechSystems","OU=Equipos,OU=Madrid,OU=TechSystems" | ForEach-Object { New-GPLink -Guid $g.Id -Target "$_,DC=techsystems,DC=internal" | Out-Null }
Get-GPRegistryValue -Guid $g.Id -Key $k | Sort-Object ValueName | Format-Table ValueName,Type,Value -AutoSize'
  h1 43-srv1-procesa 'gpupdate /target:computer /force | Out-Null
$v = Invoke-LapsPolicyProcessing -Verbose 4>&1; $v | Select-Object -Last 3
Get-WinEvent -LogName Microsoft-Windows-LAPS/Operational -MaxEvents 30 | Where-Object Id -in 10018,10020,10021,10022,10029,10051,10052 | Select-Object -First 4 | Format-Table TimeCreated,Id,Message -AutoSize -Wrap'
  admin 44-leer-password 'Get-LapsADPassword -Identity SRV1 -AsPlainText | Format-List ComputerName,DistinguishedName,Account,Password,PasswordUpdateTime,ExpirationTimestamp,Source,DecryptionStatus,AuthorizedDecryptor
Get-ADComputer SRV1 -Properties msLAPS-EncryptedPassword,msLAPS-PasswordExpirationTime | Format-List Name,@{n="msLAPS-EncryptedPassword";e={"{0} bytes" -f $_."msLAPS-EncryptedPassword".Length}},msLAPS-PasswordExpirationTime'
  c1 45-cli-procesa 'gpupdate /target:computer /force | Out-Null
Invoke-LapsPolicyProcessing
Get-WinEvent -LogName Microsoft-Windows-LAPS/Operational -MaxEvents 20 | Where-Object Id -in 10018,10020,10029 | Select-Object -First 2 | Format-Table TimeCreated,Id,Message -AutoSize -Wrap'
  c1 46a-batch-para-soporte '# Solo para el lab: la tarea programada necesita «Log on as a batch job». En la vida real portega abre PowerShell en su puesto.
$sid = (New-Object Security.Principal.NTAccount("TECHSYSTEMS\GG-Soporte")).Translate([Security.Principal.SecurityIdentifier]).Value
secedit /export /cfg C:\Windows\Temp\sec.inf /areas USER_RIGHTS | Out-Null
$l = Get-Content C:\Windows\Temp\sec.inf | Where-Object { $_ -like "SeBatchLogonRight*" }; $l
@("[Unicode]","Unicode=yes","[Version]","signature=`"`$CHICAGO`$`"","Revision=1","[Privilege Rights]","$l,*$sid") | Set-Content C:\Windows\Temp\batch.inf -Encoding Unicode
secedit /configure /db C:\Windows\Temp\batch.sdb /cfg C:\Windows\Temp\batch.inf /areas USER_RIGHTS | Select-String "completed|error"'
  como portega az802-cli 46b-portega-sin-permiso 'whoami
Get-LapsADPassword -Identity CLI -AsPlainText | Format-List ComputerName,Account,Password,Source,DecryptionStatus
"(nada: portega no puede leer los atributos msLAPS-* de CLI)"'
  admin 46c-permiso-lectura 'Set-LapsADReadPasswordPermission -Identity "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -AllowedPrincipals "TECHSYSTEMS\GG-Soporte" | Format-List
Find-LapsADExtendedRights -Identity "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Format-List ObjectDN,ExtendedRightHolders'
  como portega az802-cli 46d-portega-lee-pero-no-descifra 'Get-LapsADPassword -Identity CLI -AsPlainText | Format-List ComputerName,Account,Password,Source,DecryptionStatus,AuthorizedDecryptor'
  admin 47-gpo-clientes '$g = New-GPO -Name "TS-LAPS-Clientes" -Comment "LAPS en clientes: cuenta propia TSAdmin, passphrase, descifra GG-Soporte, acciones tras usarla"
$k = "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS"
@{AutomaticAccountManagementEnabled=1; AutomaticAccountManagementTarget=1; AutomaticAccountManagementEnableAccount=1; PasswordComplexity=6; PassphraseLength=4; PostAuthenticationResetDelay=1; PostAuthenticationActions=3}.GetEnumerator() | ForEach-Object { Set-GPRegistryValue -Guid $g.Id -Key $k -ValueName $_.Key -Type DWord -Value $_.Value | Out-Null }
Set-GPRegistryValue -Guid $g.Id -Key $k -ValueName AutomaticAccountManagementNameOrPrefix -Type String -Value "TSAdmin" | Out-Null
Set-GPRegistryValue -Guid $g.Id -Key $k -ValueName ADPasswordEncryptionPrincipal -Type String -Value "TECHSYSTEMS\GG-Soporte" | Out-Null
New-GPLink -Guid $g.Id -Target "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Order 1 | Out-Null
Get-GPRegistryValue -Guid $g.Id -Key $k | Sort-Object ValueName | Format-Table ValueName,Type,Value -AutoSize'
  c1 48-cli-tsadmin 'gpupdate /target:computer /force | Out-Null
Invoke-LapsPolicyProcessing
Get-LocalUser | Format-Table Name,Enabled,Description -AutoSize
Get-LocalGroupMember Administrators | Format-Table Name,PrincipalSource -AutoSize'
  como portega az802-cli 49a-portega-descifra 'Get-LapsADPassword -Identity CLI -AsPlainText | Format-List Account,Password,PasswordUpdateTime,Source,DecryptionStatus,AuthorizedDecryptor'
  admin 49b-domain-admins-no 'Get-LapsADPassword -Identity CLI -AsPlainText | Format-List Account,Password,Source,DecryptionStatus,AuthorizedDecryptor'
  admin 50-rotar-e-historial 'Set-LapsADPasswordExpirationTime -Identity SRV1 | Format-List
Invoke-Command -ComputerName SRV1 { Invoke-LapsPolicyProcessing }
Start-Sleep 3
Get-LapsADPassword -Identity SRV1 -AsPlainText -IncludeHistory | Format-Table Account,Password,PasswordUpdateTime,Source -AutoSize'
  c1 51-reset-local '$t = Get-Date; $v = Reset-LapsPassword -Verbose 4>&1; $v | Select-Object -Last 3; Start-Sleep 8   # el reset va en segundo plano
Get-WinEvent -LogName Microsoft-Windows-LAPS/Operational -MaxEvents 30 | Where-Object { $_.TimeCreated -ge $t -and $_.Id -in 10014,10018,10020 } | Sort-Object TimeCreated | Format-Table TimeCreated,Id,@{n="Mensaje";e={($_.Message -split "`n")[0..1] -join " "}} -AutoSize -Wrap'
  como portega az802-cli 51b-historial 'Get-LapsADPassword -Identity CLI -AsPlainText -IncludeHistory | Format-Table Account,Password,PasswordUpdateTime,Source -AutoSize'
  # 53: usar la cuenta gestionada (logon batch como CLI\TSAdmin con la contraseña que lee portega) → a la hora LAPS la rota sola
  if [ -z "$SOLO" ] || [[ 53 == $SOLO* ]]; then
  como portega az802-cli 53a-leer-para-usar 'Get-LapsADPassword -Identity CLI -AsPlainText | Format-List Account,Password'
  PW=$(grep -a "^Password" salidas/53a-leer-para-usar.txt | tail -1 | sed 's/^Password *: //' | tr -d '\r ')
  c1 53b-usar-tsadmin "\$t = Get-Date
\$a = New-ScheduledTaskAction -Execute cmd.exe -Argument '/c whoami > C:\\Users\\Public\\tsadmin.txt'
Register-ScheduledTask -TaskName lab-tsadmin -Action \$a -User 'CLI\\TSAdmin' -Password '$PW' -Force | Out-Null; Start-ScheduledTask lab-tsadmin; Start-Sleep 2; while ((Get-ScheduledTask lab-tsadmin).State -eq 'Running') { Start-Sleep 1 }; Start-Sleep 2
Get-Content C:\\Users\\Public\\tsadmin.txt; Unregister-ScheduledTask lab-tsadmin -Confirm:\$false
Get-WinEvent -LogName Microsoft-Windows-LAPS/Operational -MaxEvents 10 | Where-Object TimeCreated -ge \$t | Format-Table TimeCreated,Id,@{n='Mensaje';e={(\$_.Message -split \"\`n\")[0..3] -join ' '}} -AutoSize -Wrap"
  fi
  # 53c: una hora después de 53b (PostAuthenticationResetDelay=1)
  c1 53c-una-hora-despues 'Get-WinEvent -LogName Microsoft-Windows-LAPS/Operational -MaxEvents 80 | Where-Object Id -in 10041,10042,10043,10044,10014,10015,10020 | Select-Object -First 6 | Sort-Object TimeCreated | Format-Table TimeCreated,Id,@{n="Mensaje";e={($_.Message -split "`n")[0..2] -join " "}} -AutoSize -Wrap'
  admin 52-dsrm '$g = New-GPO -Name "TS-LAPS-DC" -Comment "Windows LAPS en los DC: copia de la contraseña DSRM (solo cifrada)"
$k = "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\LAPS"
@{BackupDirectory=2; ADPasswordEncryptionEnabled=1; ADBackupDSRMPassword=1; PasswordAgeDays=30}.GetEnumerator() | ForEach-Object { Set-GPRegistryValue -Guid $g.Id -Key $k -ValueName $_.Key -Type DWord -Value $_.Value | Out-Null }
New-GPLink -Guid $g.Id -Target "OU=Domain Controllers,DC=techsystems,DC=internal" | Out-Null
gpupdate /target:computer /force | Out-Null; Invoke-LapsPolicyProcessing
Get-LapsADPassword -Identity DC1 -AsPlainText | Format-List ComputerName,Account,Password,Source,DecryptionStatus
Get-ADComputer DC1 -Properties msLAPS-EncryptedDSRMPassword | Format-List Name,@{n="msLAPS-EncryptedDSRMPassword";e={"{0} bytes" -f $_."msLAPS-EncryptedDSRMPassword".Length}}'
  ;;
vbs)
  h1 60-srv1-vbs 'Get-CimInstance Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard | Format-List VirtualizationBasedSecurityStatus,@{n="Disponible";e={$_.AvailableSecurityProperties -join ","}},@{n="Configurado";e={$_.SecurityServicesConfigured -join ","}},@{n="EnMarcha";e={$_.SecurityServicesRunning -join ","}}
Get-Process LsaIso -ErrorAction SilentlyContinue | Format-Table Name,Id,StartTime -AutoSize
"--- LsaCfgFlags (sin valor = activado por defecto):"; Get-ItemProperty HKLM:\SYSTEM\CurrentControlSet\Control\Lsa -Name LsaCfgFlags -ErrorAction SilentlyContinue | Format-List LsaCfgFlags
Get-WinEvent -FilterHashtable @{LogName="System"; ProviderName="Microsoft-Windows-Wininit"} -MaxEvents 5 | Where-Object Id -in 13,14,15,16,17 | Select-Object -First 2 | Format-Table TimeCreated,Id,Message -AutoSize -Wrap'
  d1 61-dc1-vbs 'Get-CimInstance Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard | Format-List VirtualizationBasedSecurityStatus,@{n="Disponible";e={$_.AvailableSecurityProperties -join ","}},@{n="Configurado";e={$_.SecurityServicesConfigured -join ","}},@{n="EnMarcha";e={$_.SecurityServicesRunning -join ","}}
Get-Process LsaIso -ErrorAction SilentlyContinue | Measure-Object | Format-List Count
(Get-CimInstance Win32_ComputerSystem).DomainRole'
  c1 62-cli-hvci-antes 'Get-CimInstance Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard | Format-List VirtualizationBasedSecurityStatus,@{n="Disponible";e={$_.AvailableSecurityProperties -join ","}},@{n="Configurado";e={$_.SecurityServicesConfigured -join ","}},@{n="EnMarcha";e={$_.SecurityServicesRunning -join ","}}
$k = "HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity"
New-Item $k -Force | Out-Null; Set-ItemProperty $k -Name Enabled -Value 1 -Type DWord
Get-ItemProperty $k | Format-List Enabled
Restart-Computer -Force'
  [ -z "$SOLO" ] && esperar az802-cli
  c1 63-cli-hvci-despues 'Get-CimInstance Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard | Format-List VirtualizationBasedSecurityStatus,@{n="Disponible";e={$_.AvailableSecurityProperties -join ","}},@{n="Configurado";e={$_.SecurityServicesConfigured -join ","}},@{n="EnMarcha";e={$_.SecurityServicesRunning -join ","}}
Get-CimInstance Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard | Format-List CodeIntegrityPolicyEnforcementStatus,UsermodeCodeIntegrityPolicyEnforcementStatus'
  ;;
exploit)
  h1 70-sistema '$m = Get-ProcessMitigation -System
[pscustomobject]@{DEP=$m.Dep.Enable; ASLR_ForceRelocate=$m.Aslr.ForceRelocateImages; ASLR_BottomUp=$m.Aslr.BottomUp; ASLR_HighEntropy=$m.Aslr.HighEntropy; CFG=$m.Cfg.Enable; SEHOP=$m.SEHOP.Enable; HeapTerminate=$m.Heap.TerminateOnError} | Format-List
"--- programas con ajustes propios: $((Get-ProcessMitigation | Measure-Object).Count)"'
  h1 71-auditar-hijos 'New-Item -ItemType Directory C:\Lab -Force | Out-Null; Copy-Item C:\Windows\System32\cmd.exe C:\Lab\prueba.exe
Set-ProcessMitigation -Name prueba.exe -Enable AuditChildProcess
Get-ProcessMitigation -Name prueba.exe | Select-Object -ExpandProperty ChildProcess | Format-List
C:\Lab\prueba.exe /c whoami; Start-Sleep 2
Get-WinEvent -LogName Microsoft-Windows-Security-Mitigations/KernelMode -MaxEvents 3 -ErrorAction SilentlyContinue | Format-Table TimeCreated,Id,Message -AutoSize -Wrap'
  h1 72-bloquear-hijos 'Set-ProcessMitigation -Name prueba.exe -Enable DisallowChildProcessCreation -Disable AuditChildProcess
Get-ProcessMitigation -Name prueba.exe | Select-Object -ExpandProperty ChildProcess | Format-List
C:\Lab\prueba.exe /c whoami; "exit $LASTEXITCODE"; Start-Sleep 2
Get-WinEvent -LogName Microsoft-Windows-Security-Mitigations/KernelMode -MaxEvents 2 -ErrorAction SilentlyContinue | Format-Table TimeCreated,Id,Message -AutoSize -Wrap'
  h1 73-exportar-xml 'Get-ProcessMitigation -RegistryConfigFilePath C:\Lab\exploit-protection.xml
Get-Content C:\Lab\exploit-protection.xml | Select-String -Context 0,2 "prueba.exe"
"--- -Remove NO lo devuelve a NOTSET en WS2025 (el bit sigue en IFEO); -Disable lo deja en OFF explícito:"
Set-ProcessMitigation -Name prueba.exe -Disable DisallowChildProcessCreation
Get-ProcessMitigation -Name prueba.exe | Select-Object -ExpandProperty ChildProcess | Format-List DisallowChildProcessCreation
"--- importar el XML (lo que haría la GPO «Use a common set of exploit protection settings»):"
Set-ProcessMitigation -PolicyFilePath C:\Lab\exploit-protection.xml
Get-ProcessMitigation -Name prueba.exe | Select-Object -ExpandProperty ChildProcess | Format-List DisallowChildProcessCreation'
  h1 74-quitar '$k = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\prueba.exe"
(Get-Item $k).Property
Remove-Item $k -Recurse; Remove-Item C:\Lab\prueba.exe
Get-ProcessMitigation -Name prueba.exe | Select-Object -ExpandProperty ChildProcess | Format-List DisallowChildProcessCreation'
  ;;
appcontrol)
  h1 80-app-sin-firmar 'Add-Type -OutputType ConsoleApplication -OutputAssembly C:\Lab\hola.exe -TypeDefinition "public class P { public static void Main() { System.Console.WriteLine(""Hola desde una app sin firmar de TechSystems""); } }"
Get-AuthenticodeSignature C:\Lab\hola.exe | Format-Table Status,Path -AutoSize
C:\Lab\hola.exe'
  h1 81-base-auditoria '$x = "C:\Lab\TS-Base.xml"; Copy-Item C:\Windows\schemas\CodeIntegrity\ExamplePolicies\DefaultWindows_Audit.xml $x
$id = Set-CIPolicyIdInfo -FilePath $x -PolicyName "TS-Base" -ResetPolicyID; $id
Set-RuleOption -FilePath $x -Option 17   # Enabled:Allow Supplemental Policies
([xml](Get-Content $x)).SiPolicy.Rules.Rule.Option
$g = ([xml](Get-Content $x)).SiPolicy.PolicyID; $g | Set-Content C:\Lab\base-id.txt
ConvertFrom-CIPolicy -XmlFilePath $x -BinaryFilePath "C:\Lab\$g.cip" | Out-Null
CiTool --update-policy "C:\Lab\$g.cip" -json | ConvertFrom-Json | Format-List
(CiTool -lp -json | ConvertFrom-Json).Policies | Where-Object FriendlyName -like "TS-*" | Format-Table FriendlyName,PolicyID,IsEnforced,IsAuthorized,IsOnDisk -AutoSize'
  h1 82-auditoria-deja 'C:\Lab\hola.exe; Start-Sleep 2
Get-WinEvent -LogName Microsoft-Windows-CodeIntegrity/Operational -MaxEvents 20 | Where-Object { $_.Id -in 3076,3077 -and $_.Message -like "*hola.exe*" } | Select-Object -First 1 | Format-List TimeCreated,Id,Message'
  h1 83-forzar '$x = "C:\Lab\TS-Base.xml"; $g = Get-Content C:\Lab\base-id.txt
Set-RuleOption -FilePath $x -Option 3 -Delete   # quitar Enabled:Audit Mode
ConvertFrom-CIPolicy -XmlFilePath $x -BinaryFilePath "C:\Lab\$g.cip" | Out-Null
CiTool --update-policy "C:\Lab\$g.cip" -json | ConvertFrom-Json | Format-List
(CiTool -lp -json | ConvertFrom-Json).Policies | Where-Object FriendlyName -like "TS-*" | Format-Table FriendlyName,IsEnforced -AutoSize
"--- hola.exe:"; C:\Lab\hola.exe; Start-Sleep 2
Get-WinEvent -LogName Microsoft-Windows-CodeIntegrity/Operational -MaxEvents 20 | Where-Object { $_.Id -eq 3077 -and $_.Message -like "*hola.exe*" } | Select-Object -First 1 | Format-List TimeCreated,Id,Message'
  # 83b-agente-qemu-falla.txt: salida REAL al intentar el paso siguiente por el agente QEMU (guest-exec ya no puede lanzar nada).
  admin 83c-que-bloqueo 'Invoke-Command -ComputerName SRV1 { Get-WinEvent -LogName Microsoft-Windows-CodeIntegrity/Operational -MaxEvents 200 | Where-Object { $_.Id -eq 3077 -and $_.Message -notlike "*hola.exe*" } | ForEach-Object { if ($_.Message -match "process \((.+?)\) attempted to load (.+?) that") { "{0} -> {1}" -f (Split-Path $Matches[1] -Leaf),$Matches[2] } } | Group-Object | Format-Table Count,Name -AutoSize -Wrap }'
  admin 84-suplementaria 'Invoke-Command -ComputerName SRV1 {
"Modo del lenguaje en SRV1: $($ExecutionContext.SessionState.LanguageMode)"
$g = Get-Content C:\Lab\base-id.txt; $x = "C:\Lab\TS-Supl-Lab.xml"
New-CIPolicy -FilePath $x -ScanPath C:\Lab -Level Hash -UserPEs -MultiplePolicyFormat 3>$null
New-CIPolicy -FilePath C:\Lab\qga.xml -ScanPath "C:\Program Files\Qemu-ga" -Level Hash -UserPEs -MultiplePolicyFormat 3>$null
Merge-CIPolicy -PolicyPaths $x,C:\Lab\qga.xml -OutputFilePath $x | Out-Null
Set-CIPolicyIdInfo -FilePath $x -PolicyName "TS-Supl-Lab" -SupplementsBasePolicyID $g | Out-Null
$t = Select-String -Path $x -Pattern "<PolicyType>|<BasePolicyID>|<PolicyID>" | ForEach-Object { $_.Line.Trim() }; $t
$id = ((Select-String -Path $x -Pattern "<PolicyID>(.+)</PolicyID>").Matches[0].Groups[1].Value)
ConvertFrom-CIPolicy -XmlFilePath $x -BinaryFilePath "C:\Lab\$id.cip" | Out-Null
CiTool --update-policy "C:\Lab\$id.cip" -json | ConvertFrom-Json | Format-List
(CiTool -lp -json | ConvertFrom-Json).Policies | Where-Object FriendlyName -like "TS-*" | Format-Table FriendlyName,IsEnforced,BasePolicyID -AutoSize
"--- hola.exe:"; C:\Lab\hola.exe }'
  h1 84b-agente-vuelve '"El agente QEMU vuelve a lanzar procesos (gspawn-win64-helper.exe en la suplementaria)"; hostname'
  admin 85-quitar-politicas 'Invoke-Command -ComputerName SRV1 {
(CiTool -lp -json | ConvertFrom-Json).Policies | Where-Object FriendlyName -like "TS-*" | Sort-Object { $_.FriendlyName -eq "TS-Base" } | ForEach-Object { $r = CiTool --remove-policy $_.PolicyID -json | ConvertFrom-Json; "{0}: OperationResult {1}" -f $_.FriendlyName,$r.OperationResult }
(CiTool -lp -json | ConvertFrom-Json).Policies | Where-Object FriendlyName -like "TS-*" | Measure-Object | Format-List Count
"Modo del lenguaje: $($ExecutionContext.SessionState.LanguageMode)" }
Invoke-Command -ComputerName SRV1 { "Nueva sesión: $($ExecutionContext.SessionState.LanguageMode)"; C:\Lab\hola.exe }'
  ;;
smartscreen)
  admin 90-gpo-smartscreen '$g = New-GPO -Name "TS-Clientes-SmartScreen" -Comment "SmartScreen de Windows (Explorer) y de Edge en modo bloquear"
Set-GPRegistryValue -Guid $g.Id -Key "HKLM\Software\Policies\Microsoft\Windows\System" -ValueName EnableSmartScreen -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Guid $g.Id -Key "HKLM\Software\Policies\Microsoft\Windows\System" -ValueName ShellSmartScreenLevel -Type String -Value Block | Out-Null
Set-GPRegistryValue -Guid $g.Id -Key "HKLM\Software\Policies\Microsoft\Edge" -ValueName SmartScreenEnabled -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Guid $g.Id -Key "HKLM\Software\Policies\Microsoft\Edge" -ValueName SmartScreenPuaEnabled -Type DWord -Value 1 | Out-Null
New-GPLink -Guid $g.Id -Target "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Out-Null
"HKLM\Software\Policies\Microsoft\Windows\System","HKLM\Software\Policies\Microsoft\Edge" | ForEach-Object { Get-GPRegistryValue -Guid $g.Id -Key $_ } | Format-Table KeyPath,ValueName,Value -AutoSize'
  c1 91-cli-aplica 'gpupdate /target:computer /force | Out-Null
Get-ItemProperty HKLM:\Software\Policies\Microsoft\Windows\System | Format-List EnableSmartScreen,ShellSmartScreenLevel
Get-ItemProperty HKLM:\Software\Policies\Microsoft\Edge | Format-List SmartScreenEnabled,SmartScreenPuaEnabled'
  c1 92-motw '$f = "C:\Users\Public\Downloads\instalador.exe"; Copy-Item C:\Windows\System32\whoami.exe $f
"[ZoneTransfer]`r`nZoneId=3`r`nHostUrl=https://descargas.ejemplo.com/instalador.exe" | Set-Content $f -Stream Zone.Identifier
Get-Item $f -Stream * | Format-Table Stream,Length -AutoSize
Get-Content $f -Stream Zone.Identifier
"--- Unblock-File:"; Unblock-File $f; Get-Item $f -Stream * | Format-Table Stream,Length -AutoSize
"--- Invoke-WebRequest NO marca lo que baja:"; Invoke-WebRequest http://srv1/index.html -OutFile C:\Users\Public\Downloads\web.html -UseBasicParsing; Get-Item C:\Users\Public\Downloads\web.html -Stream * | Format-Table Stream -AutoSize
Remove-Item $f, C:\Users\Public\Downloads\web.html'
  ;;
osconfig)
  # 102z-srv1-ocupado.txt: salida REAL en SRV1: «system is busy» siempre (también con un solo ajuste y tras reiniciar);
  # el escenario de Defender sí entraba. En SRV2 funciona → el lab se hace en SRV2.
  h2 100-instalar 'Install-PackageProvider NuGet -MinimumVersion 2.8.5.201 -Force | Format-Table Name,Version -AutoSize
Install-Module Microsoft.OSConfig -Scope AllUsers -Repository PSGallery -Force
Get-Module -ListAvailable Microsoft.OSConfig | Format-Table Name,Version -AutoSize
Get-Command -Module Microsoft.OSConfig | Format-Table Name -AutoSize
Get-OSConfigMetadata | Where-Object Name -like "*2025*" | Format-Table Name,Version -AutoSize'
  h2 101-antes '$b = Get-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer -ErrorAction Continue
"Ajustes: $(($b | Measure-Object).Count)"; $b | Group-Object { $_.Compliance.Status } | Format-Table Count,Name -AutoSize'
  h2 102-aplicar 'Set-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer -Default
$b = Get-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer
"Ajustes: $(($b | Measure-Object).Count)"; $b | Group-Object { $_.Compliance.Status } | Format-Table Count,Name -AutoSize
Get-OSConfigDriftControl | Format-List
Restart-Computer -Force'
  [ -z "$SOLO" ] && esperar az802-srv2
  h2 103-despues '$b = Get-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer
$b | Group-Object { $_.Compliance.Status } | Format-Table Count,Name -AutoSize
$b | Where-Object { $_.Compliance.Status -ne "Compliant" } | Select-Object -First 10 Name,@{n="Motivo";e={$_.Compliance.Reason}} | Format-Table -AutoSize -Wrap
Get-ClusterNode -Cluster CLU1 -ErrorAction Continue | Format-Table Name,State -AutoSize' 
  adm2 104-cluster-sigue 'Get-ClusterNode -Cluster CLU1 | Format-Table Name,State -AutoSize
Get-SmbConnection | Format-Table ServerName,ShareName,Dialect,Signed,Encrypted -AutoSize'
  h2 105-drift '$s = "WindowsLogonDisableLockScreenAppNotifications"
Set-ItemProperty HKLM:\SOFTWARE\Policies\Microsoft\Windows\System -Name DisableLockScreenAppNotifications -Value 0   # alguien lo cambia a mano
Get-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer -Setting $s | Format-List Name,Value,@{n="Estado";e={$_.Compliance.Status}},@{n="Motivo";e={$_.Compliance.Reason}}
Get-OSConfigDriftControl | Format-List
"--- la corrección automática llega en el siguiente ciclo (RefreshPeriod); excepción documentada = valor propio:"
Set-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer -Setting $s -Value 0
Get-OSConfigDesiredConfiguration -Scenario SecurityBaseline\WindowsServer\2025\MemberServer -Setting $s | Format-List Name,Value,Default,@{n="Estado";e={$_.Compliance.Status}}'
  ;;
defender)
  h1 109-osconfig-defender 'Set-OSConfigDesiredConfiguration -Scenario Defender\Antivirus\WindowsServer\2025 -Default
$d = Get-OSConfigDesiredConfiguration -Scenario Defender\Antivirus\WindowsServer\2025
"Ajustes: $(($d | Measure-Object).Count)"; $d | Group-Object { $_.Compliance.Status } | Format-Table Count,Name -AutoSize
$d | Where-Object Name -match "^ASRBlockLSASS|^HideExclusions|^PUA|^AttackSurfaceReductionRules$" | Format-Table Name,Value -AutoSize'
  h1 110-estado 'Get-MpComputerStatus | Format-List AMRunningMode,AntivirusEnabled,RealTimeProtectionEnabled,BehaviorMonitorEnabled,IsTamperProtected,AntivirusSignatureVersion,AntivirusSignatureLastUpdated,QuickScanEndTime
Get-MpPreference | Format-List DisableRealtimeMonitoring,MAPSReporting,SubmitSamplesConsent,PUAProtection,EnableNetworkProtection,ExclusionPath'
  h1 111-eicar '$e = "X5O!P%@AP[4\PZX54(P^)7CC)7}" + "`$EICAR-STANDARD-ANTIVIRUS-TEST-FILE!`$H+H*"   # partido en dos: el fichero del guion no es una «muestra»
Set-Content C:\Lab\eicar.txt $e -NoNewline -ErrorAction Continue
"--- nada más escribirlo: $(Test-Path C:\Lab\eicar.txt)"; Start-Sleep 30
"--- 30 s después: $(Test-Path C:\Lab\eicar.txt)"
Get-MpThreatDetection | Select-Object -First 1 | Format-List InitialDetectionTime,ThreatID,ActionSuccess,Resources,ProcessName
Get-MpThreat | Select-Object -First 1 | Format-List ThreatName,SeverityID,IsActive
Get-WinEvent -LogName "Microsoft-Windows-Windows Defender/Operational" -MaxEvents 10 | Where-Object Id -in 1116,1117 | Select-Object -First 2 | Format-Table TimeCreated,Id,@{n="Mensaje";e={($_.Message -split "`n")[0]}} -AutoSize -Wrap'
  h1 112-asr-auditoria '$lsass = "9e6c4e1f-7d60-472f-ba1a-a39ef669e4b2"   # Block credential stealing from LSASS
$ver = { $p = Get-MpPreference; $i = [array]::IndexOf($p.AttackSurfaceReductionRules_Ids, $lsass); "Regla LSASS: acción $($p.AttackSurfaceReductionRules_Actions[$i])   (0 Disabled, 1 Block, 2 Audit, 6 Warn)" }
"--- ASR activas: $((Get-MpPreference).AttackSurfaceReductionRules_Ids.Count)"; & $ver
"--- Add-MpPreference (preferencia local) a Audit:"
Add-MpPreference -AttackSurfaceReductionRules_Ids $lsass -AttackSurfaceReductionRules_Actions AuditMode; & $ver
"--- por OSConfig (la directiva manda sobre la preferencia local):"
Set-OSConfigDesiredConfiguration -Scenario Defender\Antivirus\WindowsServer\2025 -Setting ASRBlockLSASSCredentialStealing -Value 2; Start-Sleep 5; & $ver
Set-OSConfigDesiredConfiguration -Scenario Defender\Antivirus\WindowsServer\2025 -Setting ASRBlockLSASSCredentialStealing -Default; Start-Sleep 5; & $ver'
  ;;
esac
