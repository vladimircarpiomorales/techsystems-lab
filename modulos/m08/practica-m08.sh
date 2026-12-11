#!/bin/bash
# m08 · Gestión remota: PowerShell remoting (WinRM), fan-out y sesiones, TrustedHosts, double hop
# (RBCD, CredSSP, $using:), Remote Management Users, JEA, WinRM por HTTPS, OpenSSH, RDP y Windows Admin Center.
# Fases: bash practica-m08.sh remoting | doblesalto | permisos | jea | https | ssh | rdp | wac  [paso]
# `paso VM` = el comando en la VM como SYSTEM (agente QEMU): para configurar la propia máquina.
# `admin` = el comando en DC1 en una tarea programada como TECHSYSTEMS\Administrator con contraseña: es
#   lo mismo que estar sentado en DC1 con sesión iniciada (credenciales en memoria → el primer salto funciona).
# `como USUARIO VM fichero comando` = en una tarea programada de la VM como TECHSYSTEMS\USUARIO.
# `linux` = el comando en el portátil (Debian), que está en la red del lab como 192.168.80.1.
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
SOLO=$2
KEY=${LAB_SSH_DIR:-$HOME/.ssh}/az802_ed25519
paso() { # vm fichero comando-que-se-muestra [comando-real]
  [ -n "$SOLO" ] && [[ "$2" != $SOLO* ]] && return
  f="salidas/$2.txt"; { echo "PS C:\\> $3"; "$PS" $1 "${4:-$3}"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
como() { # usuario vm fichero comando: tarea programada como TECHSYSTEMS\usuario, salida a fichero
  b64=$(printf '%s' "\$ProgressPreference='SilentlyContinue'; & { $4 } *>&1 | Out-String -Width 200 | Set-Content -Encoding UTF8 C:\\lab-t.txt" | iconv -t UTF-16LE | base64 -w0)
  paso "$2" "$3" "$4" "Remove-Item C:\\lab-t.txt -ErrorAction SilentlyContinue
\$a = New-ScheduledTaskAction -Execute powershell.exe -Argument '-NoProfile -EncodedCommand $b64'
Register-ScheduledTask -TaskName lab-t -Action \$a -User 'TECHSYSTEMS\\$1' -Password 'Pa55w.rd' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask lab-t; Start-Sleep 2
while ((Get-ScheduledTask lab-t).State -eq 'Running') { Start-Sleep 1 }
Unregister-ScheduledTask lab-t -Confirm:\$false; Get-Content C:\\lab-t.txt"; }
admin() { como Administrator az802-dc1 "$@"; }
H='$h = New-Object PSCredential("TECHSYSTEMS\portega",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force));'
portega() { paso az802-dc1 "$1" "$2" "$H $2"; } # en DC1, con -Credential $h (Pablo Ortega, de GG-Soporte)
linux() { # fichero comando
  [ -n "$SOLO" ] && [[ "$1" != $SOLO* ]] && return
  f="salidas/$1.txt"; { echo "lab@host:~\$ $2"; bash -c "$2"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }

case $1 in
remoting)
  paso az802-srv1 01-winrm-en-servidor 'Get-Service WinRM | Format-Table Name,Status,StartType -AutoSize
winrm enumerate winrm/config/listener
Get-PSSessionConfiguration | Format-Table Name,PSVersion,Permission -AutoSize -Wrap
Get-NetFirewallRule -DisplayGroup "Windows Remote Management" | Format-Table DisplayName,Enabled,Profile -AutoSize'
  paso az802-cli 02-winrm-en-cliente 'Get-Service WinRM | Format-Table Name,Status,StartType -AutoSize
Test-WSMan -ComputerName localhost
Get-NetConnectionProfile | Format-Table InterfaceAlias,Name,NetworkCategory -AutoSize'
  paso az802-cli 03-enable-psremoting 'Enable-PSRemoting -Force
Get-Service WinRM | Format-Table Name,Status,StartType -AutoSize
Test-WSMan -ComputerName localhost'
  admin 04-fan-out 'Invoke-Command -ComputerName DC2,SRV1,SRV2,CLI -ScriptBlock {
  [PSCustomObject]@{ Equipo = $env:COMPUTERNAME; SO = (Get-CimInstance Win32_OperatingSystem).Caption; Arranque = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime }
} | Sort-Object Equipo | Format-Table Equipo,SO,Arranque,PSComputerName -AutoSize'
  admin 05-sesion-persistente '$s = New-PSSession -ComputerName SRV1
Invoke-Command -Session $s { $inicio = Get-Date; $n = (Get-Process).Count }
Start-Sleep 3
Invoke-Command -Session $s { "Procesos al empezar: $n; han pasado $([int]((Get-Date) - $inicio).TotalSeconds) s" }
Get-PSSession | Format-Table Id,Name,ComputerName,State,ConfigurationName,Availability -AutoSize
Copy-Item C:\Windows\System32\drivers\etc\hosts -Destination C:\Users\Public\hosts-dc1.txt -ToSession $s
Invoke-Command -Session $s { Get-Item C:\Users\Public\hosts-dc1.txt | Format-Table Name,Length,LastWriteTime -AutoSize }
Remove-PSSession $s; Get-PSSession'
  admin 06-implicit-remoting '$s = New-PSSession -ComputerName SRV2
Import-PSSession -Session $s -Module DhcpServer -Prefix SRV2 | Format-Table Name,ExportedCommands -AutoSize | Out-String -Width 120
Get-SRV2DhcpServerv4Scope | Format-Table ScopeId,Name,State -AutoSize
Remove-PSSession $s'
  admin 07-por-ip '"--- por nombre:"; Invoke-Command -ComputerName SRV1 { hostname }
"--- por IP:"; Invoke-Command -ComputerName 192.168.80.21 { hostname }'
  admin 08-trustedhosts 'Get-Item WSMan:\localhost\Client\TrustedHosts
Set-Item WSMan:\localhost\Client\TrustedHosts -Value "192.168.80.21" -Force
Get-Item WSMan:\localhost\Client\TrustedHosts
"--- por IP sin credenciales:"; Invoke-Command -ComputerName 192.168.80.21 { hostname }
"--- por IP con -Credential:"; $c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
Invoke-Command -ComputerName 192.168.80.21 -Credential $c { hostname }
Clear-Item WSMan:\localhost\Client\TrustedHosts -Force'
  paso az802-srv1 10-config-winrm 'winrm get winrm/config/service
Get-ChildItem WSMan:\localhost\Shell | Format-Table Name,Value -AutoSize
Get-NetTCPConnection -LocalPort 5985 -State Listen | Format-Table LocalAddress,LocalPort,State,OwningProcess -AutoSize'
  ;;
doblesalto)
  admin 11-doble-salto-falla '"--- primer salto (DC1 -> SRV1):"
Invoke-Command -ComputerName SRV1 { hostname; Get-ChildItem C:\ | Select-Object -First 3 Name }
"--- segundo salto (DC1 -> SRV1 -> DC2):"
Invoke-Command -ComputerName SRV1 { Get-ChildItem \\DC2\SYSVOL }
Invoke-Command -ComputerName SRV1 { Get-ADUser portega -Server dc2.techsystems.internal | Select-Object Name }'
  admin 12-por-que-klist 'Invoke-Command -ComputerName SRV1 { whoami; klist }'
  # Arreglo 1: resource-based constrained delegation (RBCD): lo configura el recurso (DC2), no el intermedio
  admin 13-rbcd 'Set-ADComputer DC2 -PrincipalsAllowedToDelegateToAccount (Get-ADComputer SRV1)
Get-ADComputer DC2 -Properties PrincipalsAllowedToDelegateToAccount | Format-List Name,PrincipalsAllowedToDelegateToAccount
Invoke-Command -ComputerName SRV1 { klist purge -li 0x3e7 }'
  admin 14-rbcd-funciona 'Invoke-Command -ComputerName SRV1 { Get-ChildItem \\DC2\SYSVOL | Select-Object Name,LastWriteTime | Out-String; klist | Select-String "Server:" | Out-String }'
  admin 15-rbcd-solo-dc2 '"--- SRV1 -> DC1 (no está en la lista de DC1):"
Invoke-Command -ComputerName SRV1 { Get-ChildItem \\DC1\SYSVOL }
"--- quitar la delegación:"
Set-ADComputer DC2 -PrincipalsAllowedToDelegateToAccount $null
Get-ADComputer DC2 -Properties PrincipalsAllowedToDelegateToAccount | Format-List Name,PrincipalsAllowedToDelegateToAccount'
  # Arreglo 2: CredSSP (manda la contraseña al intermedio)
  paso az802-dc1 16-credssp-cliente 'Enable-WSManCredSSP -Role Client -DelegateComputer srv2.techsystems.internal -Force
Get-WSManCredSSP'
  paso az802-srv2 17-credssp-servidor 'Enable-WSManCredSSP -Role Server -Force
Get-WSManCredSSP'
  admin 18-credssp-funciona '$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
"--- sin CredSSP:"
Invoke-Command -ComputerName srv2.techsystems.internal { Get-ChildItem \\DC2\SYSVOL }
"--- con CredSSP:"
Invoke-Command -ComputerName srv2.techsystems.internal -Authentication CredSSP -Credential $c { Get-ChildItem \\DC2\SYSVOL | Select-Object Name,LastWriteTime | Out-String; klist | Select-String "Server:" | Out-String }
"--- CredSSP con el nombre corto (no está en la lista de delegación):"
Invoke-Command -ComputerName SRV2 -Authentication CredSSP -Credential $c { hostname }'
  paso az802-dc1 19-credssp-quitar 'Disable-WSManCredSSP -Role Client; Get-WSManCredSSP'
  paso az802-srv2 19b-credssp-quitar 'Disable-WSManCredSSP -Role Server; Get-WSManCredSSP'
  # Arreglo 3: pasar la credencial con $using: (sin delegar nada)
  admin 20-using-credencial '$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
Invoke-Command -ComputerName SRV1 {
  New-PSDrive -Name N -PSProvider FileSystem -Root \\DC2\SYSVOL -Credential $using:c | Out-Null
  Get-ChildItem N:\ | Format-Table Name,Length -AutoSize
  Invoke-Command -ComputerName DC2 -Credential $using:c { "Segundo salto hasta $env:COMPUTERNAME" }
}'
  ;;
permisos)
  portega 21-usuario-normal 'Invoke-Command -ComputerName SRV2 -Credential $h { hostname }'
  paso az802-srv2 22-remote-management-users 'Add-LocalGroupMember -Group "Remote Management Users" -Member "TECHSYSTEMS\GG-Soporte"
Get-LocalGroupMember -Group "Remote Management Users" | Format-Table Name,ObjectClass,PrincipalSource -AutoSize'
  portega 23-rmu-entra 'Invoke-Command -ComputerName SRV2 -Credential $h { whoami; whoami /groups | Select-String "Remote Management|Administrators" | ForEach-Object Line; Get-Service Spooler | Format-Table Name,Status -AutoSize }
Invoke-Command -ComputerName SRV2 -Credential $h { Restart-Service Spooler }'
  ;;
jea)
  portega 24-sin-jea 'Invoke-Command -ComputerName SRV1 -Credential $h { hostname }'
  paso az802-srv1 25-role-capability '$m = "C:\Program Files\WindowsPowerShell\Modules\TSSoporte"
New-Item "$m\RoleCapabilities" -ItemType Directory -Force | Out-Null
New-ModuleManifest -Path "$m\TSSoporte.psd1"
New-PSRoleCapabilityFile -Path "$m\RoleCapabilities\Soporte.psrc" `
  -VisibleCmdlets "Get-Service", @{ Name = "Restart-Service"; Parameters = @{ Name = "Name"; ValidateSet = "Spooler","W32Time" } }, "Get-SmbShare" `
  -VisibleExternalCommands "C:\Windows\System32\whoami.exe","C:\Windows\System32\ipconfig.exe" `
  -VisibleFunctions "Get-NetIPAddress"
Get-ChildItem $m -Recurse | Format-Table FullName -AutoSize
Get-Content "$m\RoleCapabilities\Soporte.psrc" | Select-String -Pattern "^\s*(Visible|ModulesToImport)"'
  paso az802-srv1 26-session-config 'New-Item C:\JEA -ItemType Directory -Force | Out-Null
New-PSSessionConfigurationFile -Path C:\JEA\TSSoporte.pssc -SessionType RestrictedRemoteServer -RunAsVirtualAccount `
  -TranscriptDirectory C:\JEA\Transcripts -RoleDefinitions @{ "TECHSYSTEMS\GG-Soporte" = @{ RoleCapabilities = "Soporte" } }
Test-PSSessionConfigurationFile -Path C:\JEA\TSSoporte.pssc
Get-Content C:\JEA\TSSoporte.pssc | Select-String -Pattern "^\s*(SessionType|RunAs|Transcript|RoleDefinitions|LanguageMode)"
Register-PSSessionConfiguration -Name TSSoporte -Path C:\JEA\TSSoporte.pssc -Force | Out-Null
Get-PSSessionConfiguration -Name TSSoporte | Format-List Name,PSVersion,RunAsVirtualAccount,SessionType,LanguageMode,Permission'
  portega 27-jea-comandos 'Invoke-Command -ComputerName SRV1 -ConfigurationName TSSoporte -Credential $h { Get-Command } | Format-Table Name,CommandType -AutoSize'
  portega 28-jea-usar '$j = @{ ComputerName = "SRV1"; ConfigurationName = "TSSoporte"; Credential = $h }
Invoke-Command @j { whoami }
Invoke-Command @j { Get-Service Spooler }
Invoke-Command @j { Restart-Service Spooler -PassThru }
Invoke-Command @j { Restart-Service Spooler }
"--- un servicio fuera del ValidateSet:"
Invoke-Command @j { Restart-Service WinRM }
"--- un cmdlet que no está en el rol:"
Invoke-Command @j { Stop-Computer -Force }
"--- variables y operadores (NoLanguage):"
Invoke-Command @j { $x = 1; $x + 1 }
"--- un comando del rol pero con varias líneas:"
Invoke-Command @j {
  whoami
  ipconfig
}'
  paso az802-srv1 29-jea-capacidades 'Get-PSSessionCapability -ConfigurationName TSSoporte -Username TECHSYSTEMS\portega | Format-Table Name,CommandType -AutoSize
"--- y un Domain Admin (no está en RoleDefinitions):"
Get-PSSessionCapability -ConfigurationName TSSoporte -Username TECHSYSTEMS\Administrator | Measure-Object | Format-List Count'
  paso az802-srv1 30-jea-transcript '$t = Get-ChildItem C:\JEA\Transcripts -Recurse -File | Where-Object { Select-String -Path $_.FullName -Pattern "does not belong" -Quiet } | Sort-Object LastWriteTime | Select-Object -Last 1
"Transcripts de la sesión JEA: $((Get-ChildItem C:\JEA\Transcripts -Recurse -File).Count) (uno por cada conexión)"
$t | Format-Table Name,Length -AutoSize
Get-Content $t.FullName | Select-Object -Skip 1 -First 6
Get-Content $t.FullName | Select-String -Pattern "CommandInvocation|ParameterBinding|does not belong"'
  ;;
https)
  paso az802-srv1 31-listener-https '$cert = New-SelfSignedCertificate -DnsName srv1.techsystems.internal,srv1 -CertStoreLocation Cert:\LocalMachine\My -FriendlyName "WinRM SRV1"
$cert | Format-List Subject,DnsNameList,NotAfter,Thumbprint
New-Item -Path WSMan:\localhost\Listener -Transport HTTPS -Address * -CertificateThumbPrint $cert.Thumbprint -Force | Out-Null
New-NetFirewallRule -Name WinRM-HTTPS-In -DisplayName "Windows Remote Management (HTTPS-In)" -Direction Inbound -Protocol TCP -LocalPort 5986 -Action Allow -Profile Domain | Out-Null
winrm enumerate winrm/config/listener
Export-Certificate -Cert $cert -FilePath C:\Users\Public\srv1-winrm.cer | Out-Null'
  admin 32-https-no-confia '"--- -UseSSL sin confiar en el certificado:"
Invoke-Command -ComputerName srv1.techsystems.internal -UseSSL { hostname }
"--- saltando las comprobaciones (solo para probar):"
Invoke-Command -ComputerName srv1.techsystems.internal -UseSSL -SessionOption (New-PSSessionOption -SkipCACheck -SkipCNCheck) { hostname }'
  admin 33-https-confia '$s = New-PSSession -ComputerName SRV1
Copy-Item C:\Users\Public\srv1-winrm.cer -Destination C:\Users\Public\ -FromSession $s; Remove-PSSession $s
Import-Certificate -FilePath C:\Users\Public\srv1-winrm.cer -CertStoreLocation Cert:\LocalMachine\Root | Format-List Subject,Thumbprint
Invoke-Command -ComputerName srv1.techsystems.internal -UseSSL { "Conectado a $env:COMPUTERNAME por HTTPS" }
"--- por el nombre corto (srv1 está en el SAN):"
Invoke-Command -ComputerName SRV1 -UseSSL { hostname }
"--- por IP:"
$c = New-Object PSCredential("TECHSYSTEMS\Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
Invoke-Command -ComputerName 192.168.80.21 -UseSSL -Credential $c { hostname }
Test-NetConnection SRV1 -Port 5986 | Format-List ComputerName,RemotePort,TcpTestSucceeded'
  ;;
ssh)
  paso az802-srv1 34-openssh 'Get-WindowsCapability -Online -Name OpenSSH* | Format-Table Name,State -AutoSize
Get-Service sshd,ssh-agent | Format-Table Name,Status,StartType -AutoSize
Get-NetFirewallRule -Name *OpenSSH* | Format-Table Name,DisplayName,Enabled,Profile -AutoSize'
  paso az802-srv1 35-sshd-arrancar 'Set-Service sshd -StartupType Automatic; Start-Service sshd
Get-Service sshd | Format-Table Name,Status,StartType -AutoSize
Get-NetTCPConnection -LocalPort 22 -State Listen | Format-Table LocalAddress,LocalPort,State -AutoSize
Get-NetFirewallRule -Name *OpenSSH* | Format-Table Name,Enabled,Profile -AutoSize
Get-Content C:\ProgramData\ssh\sshd_config | Select-String -Pattern "^(Match|\s+AuthorizedKeysFile|PasswordAuthentication|#PasswordAuthentication|Subsystem)"'
  linux 36-ssh-desde-linux 'ssh -i '"$KEY"' -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile='"${KEY%/*}"'/known_hosts administrator@techsystems.internal@192.168.80.21 hostname'
  paso az802-srv1 36b-firewall-domain 'Get-NetConnectionProfile | Format-Table InterfaceAlias,Name,NetworkCategory -AutoSize
Set-NetFirewallRule -Name OpenSSH-Server-In-TCP -Profile Domain,Private
Get-NetFirewallRule -Name OpenSSH-Server-In-TCP | Format-Table Name,Enabled,Profile -AutoSize'
  linux 36c-ssh-sin-clave 'ssh -o BatchMode=yes -o PubkeyAuthentication=no -o UserKnownHostsFile='"${KEY%/*}"'/known_hosts -o StrictHostKeyChecking=accept-new administrator@techsystems.internal@192.168.80.21 hostname'
  paso az802-srv1 37-authorized-keys "Set-Content C:\\ProgramData\\ssh\\administrators_authorized_keys -Value '$(cat $KEY.pub)' -Encoding ascii
icacls.exe C:\\ProgramData\\ssh\\administrators_authorized_keys /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F'
icacls.exe C:\\ProgramData\\ssh\\administrators_authorized_keys"
  linux 38-ssh-con-clave 'ssh -i '"$KEY"' -o BatchMode=yes -o UserKnownHostsFile='"${KEY%/*}"'/known_hosts administrator@techsystems.internal@192.168.80.21 "hostname & whoami & echo %COMSPEC%"'
  paso az802-srv1 39-defaultshell 'New-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -Value "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" -PropertyType String -Force | Format-List DefaultShell'
  linux 40-ssh-powershell 'ssh -i '"$KEY"' -o BatchMode=yes -o UserKnownHostsFile='"${KEY%/*}"'/known_hosts administrator@techsystems.internal@192.168.80.21 "\$PSVersionTable.PSVersion.ToString(); Get-Service sshd | Select-Object Name,Status"'
  ;;
rdp)
  paso az802-srv2 41-rdp-estado 'Get-ItemProperty "HKLM:\System\CurrentControlSet\Control\Terminal Server" | Format-List fDenyTSConnections
Get-ItemProperty "HKLM:\System\CurrentControlSet\Control\Terminal Server\WinStations\RDP-Tcp" | Format-List UserAuthentication,SecurityLayer,PortNumber
Get-NetFirewallRule -DisplayGroup "Remote Desktop" | Format-Table DisplayName,Enabled,Profile -AutoSize'
  paso az802-srv2 41b-rdp-desactivar 'Set-ItemProperty "HKLM:\System\CurrentControlSet\Control\Terminal Server" -Name fDenyTSConnections -Value 1
Disable-NetFirewallRule -DisplayGroup "Remote Desktop"
Get-ItemProperty "HKLM:\System\CurrentControlSet\Control\Terminal Server" | Format-List fDenyTSConnections
Get-NetFirewallRule -DisplayGroup "Remote Desktop" | Format-Table DisplayName,Enabled,Profile -AutoSize
Get-NetTCPConnection -LocalPort 3389 -State Listen -ErrorAction SilentlyContinue | Format-Table LocalAddress,LocalPort,State -AutoSize'
  admin 42-rdp-cerrado 'Test-NetConnection SRV2 -Port 3389 -WarningAction SilentlyContinue | Format-List ComputerName,RemotePort,TcpTestSucceeded'
  paso az802-srv2 43-rdp-activar 'Set-ItemProperty "HKLM:\System\CurrentControlSet\Control\Terminal Server" -Name fDenyTSConnections -Value 0
Enable-NetFirewallRule -DisplayGroup "Remote Desktop"
Add-LocalGroupMember -Group "Remote Desktop Users" -Member "TECHSYSTEMS\GG-Soporte"
Get-NetFirewallRule -DisplayGroup "Remote Desktop" | Format-Table DisplayName,Enabled,Profile -AutoSize
Get-LocalGroupMember -Group "Remote Desktop Users" | Format-Table Name,ObjectClass -AutoSize
Get-CimInstance -Namespace root\cimv2\TerminalServices -ClassName Win32_TSGeneralSetting | Format-List TerminalName,UserAuthenticationRequired,SSLCertificateSHA1Hash,MinEncryptionLevel'
  admin 44-rdp-abierto 'Test-NetConnection SRV2 -Port 3389 | Format-List ComputerName,RemotePort,TcpTestSucceeded'
  linux 44b-rdp-desde-linux 'for p in Pa55w.rd mala; do flatpak run com.freerdp.FreeRDP /auth-only /v:192.168.80.22 /d:TECHSYSTEMS /u:portega /p:$p /cert:ignore 2>&1 | grep -o "exit status [A-Z_]* \[[0-9]*\]"; done'
  paso az802-srv2 45-rdp-sesiones 'qwinsta
Get-WinEvent -LogName "Microsoft-Windows-TerminalServices-LocalSessionManager/Operational" -MaxEvents 4 | Format-Table TimeCreated,Id,Message -Wrap | Out-String -Width 150'
  ;;
wac)
  paso az802-srv1 46-wac-descargar 'curl.exe -sSL -o C:\Users\Public\WindowsAdminCenter.exe https://aka.ms/WACDownload
Get-Item C:\Users\Public\WindowsAdminCenter.exe | Format-List Name,Length,@{n="Version";e={$_.VersionInfo.ProductVersion}}
Get-AuthenticodeSignature C:\Users\Public\WindowsAdminCenter.exe | Format-List Status,@{n="Firmante";e={$_.SignerCertificate.Subject}}'
  paso az802-srv1 47-wac-instalar '$t = Measure-Command { Start-Process C:\Users\Public\WindowsAdminCenter.exe -ArgumentList "/VERYSILENT","/LOG=C:\Users\Public\wac-install.log" -Wait }
"Instalado en $([int]$t.TotalMinutes) min"
Get-Service WindowsAdminCenter* | Format-Table Name,DisplayName,Status,StartType -AutoSize
Get-NetTCPConnection -LocalPort 443 -State Listen -ErrorAction SilentlyContinue | Format-Table LocalAddress,LocalPort,State,OwningProcess -AutoSize
Get-NetFirewallRule -DisplayName "*Admin Center*" | Format-Table DisplayName,Enabled,Profile,Direction -AutoSize'
  paso az802-srv1 48-wac-estado 'Get-Service WindowsAdminCenter* | Format-Table Name,Status,StartType -AutoSize
Get-NetTCPConnection -LocalPort 443 -State Listen | Format-Table LocalAddress,LocalPort,State,@{n="Proceso";e={(Get-Process -Id $_.OwningProcess).Name}} -AutoSize
Get-NetFirewallRule | Where-Object DisplayName -like "Wac*" | Format-Table DisplayName,Enabled,Profile,Direction -AutoSize
Get-ChildItem Cert:\LocalMachine\My | Format-Table Subject,Issuer,NotAfter -AutoSize
Import-Module "$env:ProgramFiles\WindowsAdminCenter\PowerShellModules\Microsoft.WindowsAdminCenter.Configuration" -ErrorAction SilentlyContinue
Get-Command -Module Microsoft.WindowsAdminCenter.Configuration | Measure-Object | Format-List Count
Get-WACHttpsPorts -ErrorAction SilentlyContinue'
  linux 49-wac-desde-linux 'curl -s -o /dev/null -w "sin -k: %{http_code} %{errormsg}\n" https://192.168.80.21/
curl -sk -o /dev/null -w "con -k: HTTP %{http_code}\n" https://192.168.80.21/
curl -sk https://192.168.80.21/ | grep -o -E "<title>[^<]*</title>|name=\"(username|password)\""'
  ;;
esac
