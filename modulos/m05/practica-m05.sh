#!/bin/bash
# m05 · Group Policy: CLI al dominio, central store, crear/vincular GPOs, aplicar y comprobar (gpresult),
# herencia (block/enforce, orden), security filtering, WMI filter, preferences, loopback, backup/restore.
# Fases: bash practica-m05.sh equipo | crear | aplicar | herencia | filtrado | preferencias | copias
# Los cmdlets de GroupPolicy no tienen -Credential: en DC1 se ejecutan con Invoke-Command como
# TECHSYSTEMS\Administrator (ps.sh corre como SYSTEM). La salida muestra solo el comando de dentro.
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
CRED='$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force)); $p = ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force;'
paso() { # vm fichero comando-que-se-muestra [comando-real]
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
# esperar VM [arranque-anterior]: hasta que el agente responda Y la hora de arranque haya cambiado
arranque() { "$PS" $1 '(Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString("o")' 2>/dev/null | tr -d '\r\n'; }
esperar() { for i in $(seq 1 120); do b=$(arranque $1); [ -n "$b" ] && [ "$b" != "$2" ] && return; sleep 5; done; echo "$1 no vuelve"; exit 1; }
pc() { paso "$1" "$2" "$3" "$CRED $3"; }
# En DC1 como administrador del dominio (para GroupPolicy)
gp() { paso az802-dc1 "$1" "$2" "$CRED Invoke-Command -ComputerName DC1 -Credential \$c -ScriptBlock { $2 } 2>&1 | Out-String -Width 200"; }
# Iniciar sesión de verdad en CLI como un usuario del dominio (autologon + reinicio): así se aplican sus directivas de usuario
sesion() { # usuario
  B=$(arranque az802-cli); "$PS" az802-cli "\$w='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Set-ItemProperty \$w AutoAdminLogon 1; Set-ItemProperty \$w DefaultUserName $1; Set-ItemProperty \$w DefaultDomainName TECHSYSTEMS
Set-ItemProperty \$w DefaultPassword Pa55w.rd; Set-ItemProperty \$w AutoLogonCount 1 -Type DWord; Restart-Computer -Force" >/dev/null
  esperar az802-cli "$B"; sleep 60; }
OUM='OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal'
OUV='OU=Valencia,OU=TechSystems,DC=techsystems,DC=internal'

case $1 in
equipo)
  paso az802-cli 01-cli-estado '(Get-CimInstance Win32_OperatingSystem).Caption; (Get-CimInstance Win32_ComputerSystem) | Format-List Name,Domain,PartOfDomain
Get-NetIPConfiguration | Format-List InterfaceAlias,IPv4Address,IPv4DefaultGateway,DNSServer
Resolve-DnsName -Type SRV _ldap._tcp.dc._msdcs.techsystems.internal | Format-Table Name,NameTarget,Port -AutoSize'
  B=$(arranque az802-cli)
  pc az802-cli 02-cli-add-computer 'Add-Computer -DomainName techsystems.internal -OUPath "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Credential $c -Restart -Force -PassThru'
  esperar az802-cli "$B"
  paso az802-cli 03-cli-dominio '(Get-CimInstance Win32_ComputerSystem) | Format-List Name,Domain,PartOfDomain
Test-ComputerSecureChannel -Verbose 4>&1
nltest /dsgetdc:techsystems.internal'
  paso az802-dc1 04-dc-ver-cli 'Get-ADComputer CLI -Properties OperatingSystem,OperatingSystemVersion,IPv4Address | Format-List Name,DistinguishedName,OperatingSystem,OperatingSystemVersion,IPv4Address'
  ;;
crear)
  gp 05-gpos-defecto 'Get-GPO -All | Format-Table DisplayName,GpoStatus,Id -AutoSize
Get-ChildItem C:\Windows\SYSVOL\sysvol\techsystems.internal\Policies | Format-Table Name,LastWriteTime -AutoSize'
  gp 06-central-store '$cs = "C:\Windows\SYSVOL\sysvol\techsystems.internal\Policies\PolicyDefinitions"
Copy-Item C:\Windows\PolicyDefinitions $cs -Recurse
"ADMX locales:  " + (Get-ChildItem C:\Windows\PolicyDefinitions -Filter *.admx).Count
"ADMX central:  " + (Get-ChildItem $cs -Filter *.admx).Count
"Idiomas (ADML): " + ((Get-ChildItem $cs -Directory).Name -join ", ")'
  gp 07-new-gpo-equipos '$g = New-GPO -Name "TS-Equipos-Base" -Comment "Equipos de TechSystems: sin pantalla de bloqueo, no mostrar el último usuario"
Set-GPRegistryValue -Name "TS-Equipos-Base" -Key "HKLM\SOFTWARE\Policies\Microsoft\Windows\Personalization" -ValueName NoLockScreen -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Name "TS-Equipos-Base" -Key "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" -ValueName DontDisplayLastUserName -Type DWord -Value 1 | Out-Null
Get-GPO "TS-Equipos-Base" | Format-List DisplayName,Id,GpoStatus,Description,@{n="ComputerVersion";e={$_.Computer.DSVersion}},@{n="UserVersion";e={$_.User.DSVersion}}
Get-GPRegistryValue -Name "TS-Equipos-Base" -Key "HKLM\SOFTWARE\Policies\Microsoft\Windows\Personalization" | Format-Table KeyPath,ValueName,Type,Value -AutoSize'
  gp 08-new-gpo-usuarios 'New-GPO -Name "TS-Usuarios-Escritorio" -Comment "Usuarios de TechSystems: salvapantallas con contraseña a los 10 min, sin Panel de control" | Out-Null
$k = "HKCU\Software\Policies\Microsoft\Windows\Control Panel\Desktop"
Set-GPRegistryValue -Name "TS-Usuarios-Escritorio" -Key $k -ValueName ScreenSaveActive -Type String -Value "1" | Out-Null
Set-GPRegistryValue -Name "TS-Usuarios-Escritorio" -Key $k -ValueName ScreenSaverIsSecure -Type String -Value "1" | Out-Null
Set-GPRegistryValue -Name "TS-Usuarios-Escritorio" -Key $k -ValueName ScreenSaveTimeOut -Type String -Value "600" | Out-Null
Set-GPRegistryValue -Name "TS-Usuarios-Escritorio" -Key "HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer" -ValueName NoControlPanel -Type DWord -Value 1 | Out-Null
Get-GPO "TS-Usuarios-Escritorio" | Format-List DisplayName,GpoStatus,@{n="ComputerVersion";e={$_.Computer.DSVersion}},@{n="UserVersion";e={$_.User.DSVersion}}
Get-GPRegistryValue -Name "TS-Usuarios-Escritorio" -Key $k | Format-Table ValueName,Type,Value -AutoSize'
  gp 09-gpt-gpc '$g = Get-GPO "TS-Equipos-Base"
Get-ADObject "CN={$($g.Id)},CN=Policies,CN=System,DC=techsystems,DC=internal" -Properties displayName,gPCFileSysPath,versionNumber,gPCMachineExtensionNames | Format-List displayName,gPCFileSysPath,versionNumber,gPCMachineExtensionNames
Get-Content "C:\Windows\SYSVOL\sysvol\techsystems.internal\Policies\{$($g.Id)}\GPT.INI"
Get-ChildItem "C:\Windows\SYSVOL\sysvol\techsystems.internal\Policies\{$($g.Id)}" -Recurse | Format-Table FullName,Length -AutoSize'
  gp 10-new-gplink 'New-GPLink -Name "TS-Equipos-Base" -Target "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Format-List DisplayName,Target,Enabled,Enforced,Order
New-GPLink -Name "TS-Usuarios-Escritorio" -Target "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Format-List DisplayName,Target,Enabled,Enforced,Order
Get-GPInheritance "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Format-List Name,GpoInheritanceBlocked,GpoLinks,InheritedGpoLinks'
  ;;
aplicar)
  gp 10b-versiones 'Get-GPO -All | Sort-Object DisplayName | Format-Table DisplayName,@{n="Equipo (AD/SYSVOL)";e={"$($_.Computer.DSVersion)/$($_.Computer.SysvolVersion)"}},@{n="Usuario (AD/SYSVOL)";e={"$($_.User.DSVersion)/$($_.User.SysvolVersion)"}} -AutoSize'
  paso az802-cli 11-cli-gpupdate 'gpupdate /force'
  paso az802-cli 12-cli-registro 'Get-ItemProperty "HKLM:\SOFTWARE\Policies\Microsoft\Windows\Personalization" | Format-List NoLockScreen
Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System" | Format-List DontDisplayLastUserName'
  paso az802-cli 13-gpresult-equipo 'gpresult /r /scope computer'
  sesion jpena
  paso az802-cli 14-gpresult-jpena 'gpresult /user TECHSYSTEMS\jpena /r /scope user'
  paso az802-cli 15-hkcu-jpena '$sid = (New-Object Security.Principal.NTAccount("TECHSYSTEMS\jpena")).Translate([Security.Principal.SecurityIdentifier]).Value
Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\Policies\Microsoft\Windows\Control Panel\Desktop" | Format-List ScreenSave*
Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer" | Format-List NoControlPanel'
  gp 16-invoke-gpupdate-falla 'Invoke-GPUpdate -Computer CLI.techsystems.internal -Force -RandomDelayInMinutes 0'
  gp 17-gpo-firewall 'New-GPO -Name "TS-Equipos-Firewall" -Comment "Reglas para administrar los equipos en remoto (Invoke-GPUpdate)" | Out-Null
$s = "techsystems.internal\TS-Equipos-Firewall"
$grupos = "Remote Scheduled Tasks Management","Windows Management Instrumentation (WMI)"
foreach ($grupo in $grupos) {
  Copy-NetFirewallRule -DisplayGroup $grupo -Direction Inbound -NewPolicyStore $s
  Set-NetFirewallRule -PolicyStore $s -DisplayGroup $grupo -Enabled True
  Set-NetFirewallRule -PolicyStore $s -DisplayGroup $grupo -Profile Domain
}
Get-NetFirewallRule -PolicyStore $s | Format-Table DisplayName,Enabled,Profile,Direction -AutoSize
New-GPLink -Name "TS-Equipos-Firewall" -Target "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Out-Null'
  paso az802-cli 18-cli-gpupdate-target 'gpupdate /target:computer /force'
  gp 19-invoke-gpupdate-bien 'Invoke-GPUpdate -Computer CLI.techsystems.internal -Force -RandomDelayInMinutes 0 -Verbose 4>&1'
  paso az802-cli 19b-tarea-gpupdate 'Get-ScheduledTask -TaskPath "\Microsoft\Windows\GroupPolicy\" | Format-Table TaskName,State,@{n="Accion";e={$_.Actions.Execute + " " + $_.Actions.Arguments}} -AutoSize -Wrap
Get-WinEvent -LogName Microsoft-Windows-GroupPolicy/Operational -MaxEvents 40 | Where-Object Id -in 4004,4005,8004,8005 | Select-Object -First 4 | Format-Table TimeCreated,Id,Message -AutoSize -Wrap'
  ;;
herencia)
  gp 20-gpo-dominio 'New-GPO -Name "TS-Dominio-Salvapantallas" -Comment "Salvapantallas a los 15 min en todo el dominio" | Out-Null
Set-GPRegistryValue -Name "TS-Dominio-Salvapantallas" -Key "HKCU\Software\Policies\Microsoft\Windows\Control Panel\Desktop" -ValueName ScreenSaveTimeOut -Type String -Value "900" | Out-Null
New-GPLink -Name "TS-Dominio-Salvapantallas" -Target "DC=techsystems,DC=internal" | Out-Null
(Get-GPInheritance "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").InheritedGpoLinks | Format-Table Order,DisplayName,Target,Enforced -AutoSize'
  sesion jpena
  paso az802-cli 21-gana-la-ou '$sid = (New-Object Security.Principal.NTAccount("TECHSYSTEMS\jpena")).Translate([Security.Principal.SecurityIdentifier]).Value
(Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\Policies\Microsoft\Windows\Control Panel\Desktop").ScreenSaveTimeOut'
  gp 22-enforced 'Set-GPLink -Name "TS-Dominio-Salvapantallas" -Target "DC=techsystems,DC=internal" -Enforced Yes | Format-List DisplayName,Target,Enforced
(Get-GPInheritance "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").InheritedGpoLinks | Format-Table Order,DisplayName,Target,Enforced -AutoSize'
  sesion jpena
  paso az802-cli 23-gana-enforced '$sid = (New-Object Security.Principal.NTAccount("TECHSYSTEMS\jpena")).Translate([Security.Principal.SecurityIdentifier]).Value
(Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\Policies\Microsoft\Windows\Control Panel\Desktop").ScreenSaveTimeOut'
  gp 24-block-inheritance 'Set-GPInheritance -Target "OU=Valencia,OU=TechSystems,DC=techsystems,DC=internal" -IsBlocked Yes | Format-List Name,GpoInheritanceBlocked
(Get-GPInheritance "OU=Usuarios,OU=Valencia,OU=TechSystems,DC=techsystems,DC=internal").InheritedGpoLinks | Format-Table Order,DisplayName,Target,Enforced -AutoSize'
  gp 25-quitar-enforced 'Set-GPLink -Name "TS-Dominio-Salvapantallas" -Target "DC=techsystems,DC=internal" -Enforced No | Out-Null
(Get-GPInheritance "OU=Usuarios,OU=Valencia,OU=TechSystems,DC=techsystems,DC=internal").InheritedGpoLinks | Format-Table Order,DisplayName,Target,Enforced -AutoSize
(Get-GPO "TS-Equipos-Base").GpoStatus = "UserSettingsDisabled"
Get-GPO -All | Sort-Object DisplayName | Format-Table DisplayName,GpoStatus -AutoSize'
  ;;
filtrado)
  gp 26-security-filtering 'New-GPO -Name "TS-Usuarios-Contabilidad" -Comment "Contabilidad: sin símbolo del sistema (los scripts sí)" | Out-Null
Set-GPRegistryValue -Name "TS-Usuarios-Contabilidad" -Key "HKCU\Software\Policies\Microsoft\Windows\System" -ValueName DisableCMD -Type DWord -Value 2 | Out-Null
Set-GPPermission -Name "TS-Usuarios-Contabilidad" -TargetName "Authenticated Users" -TargetType Group -PermissionLevel GpoRead -Replace | Out-Null
Set-GPPermission -Name "TS-Usuarios-Contabilidad" -TargetName "GG-Contabilidad" -TargetType Group -PermissionLevel GpoApply | Out-Null
Get-GPPermission -Name "TS-Usuarios-Contabilidad" -All | Format-Table @{n="Trustee";e={$_.Trustee.Name}},Permission,Denied -AutoSize
New-GPLink -Name "TS-Usuarios-Contabilidad" -Target "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Format-List DisplayName,Order'
  sesion jpena
  paso az802-cli 27-gpresult-jpena-filtrado 'gpresult /user TECHSYSTEMS\jpena /r /scope user'
  sesion portega
  paso az802-cli 28-gpresult-portega-filtrado 'gpresult /user TECHSYSTEMS\portega /r /scope user'
  # WMI filter: no hay cmdlet; es un objeto msWMI-Som en CN=SOM,CN=WMIPolicy,CN=System
  pc az802-dc1 29-wmi-filter '$id = "{" + [guid]::NewGuid().ToString().ToUpper() + "}"
$q = "SELECT * FROM Win32_OperatingSystem WHERE ProductType = 1"
$fecha = (Get-Date).ToUniversalTime().ToString("yyyyMMddHHmmss.ffffff-000")
New-ADObject -Name $id -Type msWMI-Som -Path "CN=SOM,CN=WMIPolicy,CN=System,DC=techsystems,DC=internal" -Credential $c -OtherAttributes @{
  "msWMI-Name"="Solo clientes (ProductType 1)"; "msWMI-Parm1"="Windows 10/11, no servidores"; "msWMI-ID"=$id; "msWMI-Author"="Administrator@techsystems.internal"
  "msWMI-Parm2"="1;3;10;$($q.Length);WQL;root\CIMv2;$q;"; "msWMI-CreationDate"=$fecha; "msWMI-ChangeDate"=$fecha }
Get-ADObject -SearchBase "CN=SOM,CN=WMIPolicy,CN=System,DC=techsystems,DC=internal" -LDAPFilter "(objectClass=msWMI-Som)" -Properties msWMI-Name,msWMI-Parm2 | Format-List msWMI-Name,msWMI-Parm2'
  gp 30-gpo-con-wmi 'New-GPO -Name "TS-Clientes-Experiencias" -Comment "Solo clientes: sin consumer experiences" | Out-Null
Set-GPRegistryValue -Name "TS-Clientes-Experiencias" -Key "HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent" -ValueName DisableWindowsConsumerFeatures -Type DWord -Value 1 | Out-Null
$f = Get-ADObject -SearchBase "CN=SOM,CN=WMIPolicy,CN=System,DC=techsystems,DC=internal" -LDAPFilter "(msWMI-Name=Solo clientes*)" -Properties msWMI-ID
$g = Get-GPO "TS-Clientes-Experiencias"
Set-ADObject "CN={$($g.Id)},CN=Policies,CN=System,DC=techsystems,DC=internal" -Replace @{gPCWQLFilter="[techsystems.internal;$($f."msWMI-ID");0]"}
New-GPLink -Name "TS-Clientes-Experiencias" -Target "OU=TechSystems,DC=techsystems,DC=internal" | Out-Null
(Get-GPO "TS-Clientes-Experiencias").WmiFilter | Format-List Name,Description,Path'
  # Avería real del lab: el GPO apunta a un filtro WMI que no existe (ID vacío) -> el equipo deja de procesar GPOs nuevas
  gp 30b-romper-wmi '$g = Get-GPO "TS-Clientes-Experiencias"
Set-ADObject "CN={$($g.Id)},CN=Policies,CN=System,DC=techsystems,DC=internal" -Replace @{gPCWQLFilter="[techsystems.internal;;0]"}
Get-ADObject "CN={$($g.Id)},CN=Policies,CN=System,DC=techsystems,DC=internal" -Properties gPCWQLFilter | Format-List gPCWQLFilter'
  paso az802-cli 30c-wmi-roto-cli 'gpupdate /target:computer /force
Get-WinEvent -LogName Microsoft-Windows-GroupPolicy/Operational -MaxEvents 30 | Where-Object Id -eq 1065 | Select-Object -First 1 | Format-List TimeCreated,Id,LevelDisplayName,Message'
  gp 30d-arreglar-wmi '$f = Get-ADObject -SearchBase "CN=SOM,CN=WMIPolicy,CN=System,DC=techsystems,DC=internal" -LDAPFilter "(msWMI-Name=Solo clientes*)" -Properties msWMI-ID
$g = Get-GPO "TS-Clientes-Experiencias"
Set-ADObject "CN={$($g.Id)},CN=Policies,CN=System,DC=techsystems,DC=internal" -Replace @{gPCWQLFilter="[techsystems.internal;$($f."msWMI-ID");0]"}
Get-ADObject "CN={$($g.Id)},CN=Policies,CN=System,DC=techsystems,DC=internal" -Properties gPCWQLFilter | Format-List gPCWQLFilter
(Get-GPO "TS-Clientes-Experiencias").WmiFilter | Format-List Name,Path'
  paso az802-srv1 31-srv1-wmi-denegado 'gpupdate /target:computer /force | Out-Null; gpresult /r /scope computer'
  paso az802-cli 32-cli-wmi-aplicado 'gpupdate /target:computer /force | Out-Null; gpresult /r /scope computer'
  # Loopback: la GPO de los equipos de Madrid trae también ajustes de usuario, y se aplican a quien inicie sesión en ellos
  gp 33-loopback 'New-GPO -Name "TS-Equipos-Loopback" -Comment "Equipos compartidos de Madrid: fondo fijo para cualquier usuario (loopback merge)" | Out-Null
Set-GPRegistryValue -Name "TS-Equipos-Loopback" -Key "HKLM\SOFTWARE\Policies\Microsoft\Windows\System" -ValueName UserPolicyMode -Type DWord -Value 1 | Out-Null
Set-GPRegistryValue -Name "TS-Equipos-Loopback" -Key "HKCU\Software\Microsoft\Windows\CurrentVersion\Policies\ActiveDesktop" -ValueName NoChangingWallPaper -Type DWord -Value 1 | Out-Null
New-GPLink -Name "TS-Equipos-Loopback" -Target "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Out-Null
Get-GPO "TS-Equipos-Loopback" | Format-List DisplayName,@{n="ComputerVersion";e={$_.Computer.DSVersion}},@{n="UserVersion";e={$_.User.DSVersion}}'
  "$PS" az802-cli 'gpupdate /target:computer /force' >/dev/null
  sesion inavarro
  paso az802-cli 34-loopback-inavarro 'gpresult /user TECHSYSTEMS\inavarro /r /scope user'
  ;;
preferencias)
  gp 35-gpp-registro 'Set-GPPrefRegistryValue -Name "TS-Usuarios-Escritorio" -Context User -Key "HKCU\Software\TechSystems" -ValueName Sede -Value "Madrid" -Type String -Action Update | Out-Null
Get-GPPrefRegistryValue -Name "TS-Usuarios-Escritorio" -Context User -Key "HKCU\Software\TechSystems" | Format-List FullKeyPath,ValueName,Type,Value,Action
Get-GPO "TS-Usuarios-Escritorio" | Format-List DisplayName,@{n="UserVersion";e={$_.User.DSVersion}}'
  sesion jpena
  paso az802-cli 36-politica-y-preferencia '$sid = (New-Object Security.Principal.NTAccount("TECHSYSTEMS\jpena")).Translate([Security.Principal.SecurityIdentifier]).Value
"Política   NoControlPanel = " + (Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer" -ErrorAction SilentlyContinue).NoControlPanel
"Preferencia Sede          = " + (Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\TechSystems" -ErrorAction SilentlyContinue).Sede'
  gp 37-quitar-enlace 'Remove-GPLink -Name "TS-Usuarios-Escritorio" -Target "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Out-Null
(Get-GPInheritance "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").GpoLinks | Format-Table DisplayName,Order -AutoSize'
  sesion jpena
  paso az802-cli 38-tatuaje '$sid = (New-Object Security.Principal.NTAccount("TECHSYSTEMS\jpena")).Translate([Security.Principal.SecurityIdentifier]).Value
"Política   NoControlPanel = " + (Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer" -ErrorAction SilentlyContinue).NoControlPanel
"Preferencia Sede          = " + (Get-ItemProperty "Registry::HKEY_USERS\$sid\Software\TechSystems" -ErrorAction SilentlyContinue).Sede'
  gp 39-volver-a-enlazar 'New-GPLink -Name "TS-Usuarios-Escritorio" -Target "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" -Order 1 | Out-Null
(Get-GPInheritance "OU=Usuarios,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").GpoLinks | Format-Table DisplayName,Order -AutoSize'
  ;;
copias)
  gp 40-backup-gpo 'New-Item C:\GPOBackup -ItemType Directory -Force | Out-Null
Backup-GPO -All -Path C:\GPOBackup | Format-Table DisplayName,Id,BackupDirectory -AutoSize
Get-ChildItem C:\GPOBackup | Format-Table Name -AutoSize'
  gp 41-gpo-report 'Get-GPOReport -Name "TS-Usuarios-Escritorio" -ReportType Html -Path C:\GPOBackup\TS-Usuarios-Escritorio.html
[xml]$x = Get-GPOReport -Name "TS-Usuarios-Escritorio" -ReportType Xml
$x.GPO.LinksTo | Format-Table SOMName,SOMPath,Enabled,NoOverride -AutoSize
(Get-Item C:\GPOBackup\TS-Usuarios-Escritorio.html).Length'
  gp 42-borrar-y-restaurar '$b = Get-ChildItem C:\GPOBackup -Directory | ForEach-Object { [xml]$i = Get-Content "$($_.FullName)\bkupInfo.xml"; [pscustomobject]@{Nombre=$i.BackupInst.GPODisplayName."#cdata-section"; Id=$_.Name} } | Where-Object Nombre -eq "TS-Equipos-Firewall"
Remove-GPO -Name "TS-Equipos-Firewall"
Get-GPO -Name "TS-Equipos-Firewall" -ErrorAction SilentlyContinue | Measure-Object | Select-Object Count
Restore-GPO -BackupId $b.Id.Trim("{}") -Path C:\GPOBackup | Format-List DisplayName,Id,GpoStatus
(Get-GPInheritance "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal").GpoLinks | Format-Table DisplayName,Order -AutoSize'
  gp 43-relink-firewall 'New-GPLink -Name "TS-Equipos-Firewall" -Target "OU=Equipos,OU=Madrid,OU=TechSystems,DC=techsystems,DC=internal" | Format-List DisplayName,Order'
  gp 44-import-copy 'Import-GPO -BackupGpoName "TS-Usuarios-Escritorio" -Path C:\GPOBackup -TargetName "TS-Usuarios-Escritorio-Valencia" -CreateIfNeeded | Format-List DisplayName,Id
Copy-GPO -SourceName "TS-Equipos-Base" -TargetName "TS-Equipos-Base-Valencia" | Format-List DisplayName,Id
Get-GPO -All | Sort-Object DisplayName | Format-Table DisplayName,CreationTime -AutoSize'
  gp 45-starter-gpo 'New-GPStarterGPO -Name "TS-Plantilla-Usuarios" -Comment "Punto de partida para las GPO de usuario" | Format-List DisplayName,Id,StarterGpoType
Get-ChildItem C:\Windows\SYSVOL\sysvol\techsystems.internal -Directory | Format-Table Name -AutoSize'
  ;;
esac
