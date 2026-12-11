# Preparación del cliente del lab AZ-802 (az802-cli, Windows 11 Enterprise Eval). Se ejecuta UNA vez, en el
# primer inicio de sesión (FirstLogonCommands). Al acabar reinicia. Registro en C:\preparar-log.txt
# La unión al dominio NO se hace aquí: es parte de la práctica (m05), con ps.sh.
Start-Transcript -Path C:\preparar-log.txt -Append
$ErrorActionPreference = 'Continue'

# 1. Drivers virtio (red incluida) + agente QEMU (lo usa ps.sh)
$virtio = Get-PSDrive -PSProvider FileSystem | Where-Object { Test-Path ($_.Root + 'virtio-win-gt-x64.msi') } | Select-Object -First 1
if ($virtio) {
    $r = $virtio.Root
    certutil -addstore -f TrustedPublisher "$r\cert\Virtio_Win_Red_Hat_CA.cer"
    certutil -addstore -f Root "$r\cert\Virtio_Win_Red_Hat_CA.cer"
    Start-Process msiexec.exe -Wait -ArgumentList "/i `"$r\virtio-win-gt-x64.msi`" /qn /norestart"
    Start-Process msiexec.exe -Wait -ArgumentList "/i `"$r\guest-agent\qemu-ga-x86_64.msi`" /qn /norestart"
} else { Write-Output 'AVISO: no encuentro la ISO de virtio' }

# 2. Red: IP fija hasta el m07 (allí pasa a DHCP de DC1). DNS solo el de DC1.
$a = $null
foreach ($i in 1..30) { $a = Get-NetAdapter | Where-Object Status -eq Up | Select-Object -First 1; if ($a) { break }; Start-Sleep 5 }
if ($a) {
    New-NetIPAddress -InterfaceIndex $a.ifIndex -IPAddress 192.168.80.50 -PrefixLength 24 -DefaultGateway 192.168.80.1
    Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses 192.168.80.10
    Set-NetConnectionProfile -InterfaceIndex $a.ifIndex -NetworkCategory Private
} else { Write-Output 'AVISO: no hay adaptador de red activo' }

# 3. Escritorio remoto, ping, contraseña que no caduca, sin pantalla de bloqueo
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 0
Enable-NetFirewallRule -DisplayGroup 'Remote Desktop'
Enable-NetFirewallRule -Name 'FPS-ICMP4-ERQ-In','FPS-ICMP6-ERQ-In' -ErrorAction SilentlyContinue
net accounts /maxpwage:unlimited
New-Item 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Force | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' EnableFirstLogonAnimation 0

# 4. Energía: nunca suspender
powercfg /change standby-timeout-ac 0
powercfg /change monitor-timeout-ac 0
powercfg /hibernate off

Stop-Transcript
Restart-Computer -Force
