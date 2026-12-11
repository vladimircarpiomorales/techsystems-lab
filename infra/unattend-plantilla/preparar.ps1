# Preparación de la plantilla del lab AZ-802 (Windows Server 2025). Se ejecuta UNA vez, en el primer
# inicio de sesión (FirstLogonCommands). Al acabar generaliza con sysprep y apaga la VM.
# Registro en C:\preparar-log.txt
Start-Transcript -Path C:\preparar-log.txt -Append
$ErrorActionPreference = 'Continue'

# 1. Drivers virtio + agente QEMU (lo usa crear-vm.sh para poner nombre e IP a cada clon)
$virtio = Get-PSDrive -PSProvider FileSystem | Where-Object { Test-Path ($_.Root + 'virtio-win-gt-x64.msi') } | Select-Object -First 1
if ($virtio) {
    $r = $virtio.Root
    certutil -addstore -f TrustedPublisher "$r\cert\Virtio_Win_Red_Hat_CA.cer"
    certutil -addstore -f Root "$r\cert\Virtio_Win_Red_Hat_CA.cer"
    Start-Process msiexec.exe -Wait -ArgumentList "/i `"$r\virtio-win-gt-x64.msi`" /qn /norestart"
    Start-Process msiexec.exe -Wait -ArgumentList "/i `"$r\guest-agent\qemu-ga-x86_64.msi`" /qn /norestart"
} else { Write-Output 'AVISO: no encuentro la ISO de virtio' }

# 2. Escritorio remoto, ping y la contraseña que no caduca (lab)
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Terminal Server' fDenyTSConnections 0
Enable-NetFirewallRule -DisplayGroup 'Remote Desktop'
Enable-NetFirewallRule -Name 'FPS-ICMP4-ERQ-In','FPS-ICMP6-ERQ-In' -ErrorAction SilentlyContinue
net accounts /maxpwage:unlimited

# 3. Energía: que no se apague la pantalla ni se suspenda
powercfg /setactive 8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c
powercfg /change monitor-timeout-ac 0

# 4. Generalizar: cada clon saldrá con SID y nombre propios
$u = Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Root + 'unattend-clon.xml' } | Where-Object { Test-Path $_ } | Select-Object -First 1
Copy-Item $u C:\Windows\System32\Sysprep\unattend-clon.xml -Force
Stop-Transcript
& C:\Windows\System32\Sysprep\sysprep.exe /generalize /oobe /shutdown /unattend:C:\Windows\System32\Sysprep\unattend-clon.xml
