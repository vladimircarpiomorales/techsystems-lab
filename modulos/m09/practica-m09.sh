#!/bin/bash
# m09 · Hyper-V: rol anidado en SRV2 (dentro de KVM), virtual switches (External/Internal/Private, SET y por qué no LBFO),
# VHDX desde install.wim, differencing disks, dynamic memory, PowerShell Direct, integration services, discos,
# checkpoints, export/import, resource metering, nested virtualization, Hyper-V Replica y live migration con SRV1.
# Fases: bash practica-m09.sh host | switches | invitadas | direct | discos | checkpoints | replica | migracion  [paso]
# `paso VM` = el comando en la VM como SYSTEM (agente QEMU). `admin` = en DC1 como TECHSYSTEMS\Administrator.
# `linux` = en el portátil (el host KVM que aloja a SRV2).
cd "$(dirname "$0")"; mkdir -p salidas
PS=${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh}
SOLO=$2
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
linux() { # fichero comando
  [ -n "$SOLO" ] && [[ "$1" != $SOLO* ]] && return
  f="salidas/$1.txt"; { echo "lab@host:~\$ $2"; bash -c "$2"; } > "$f" 2>&1; echo "== $f ($(wc -l < "$f") líneas)"; }
h2() { paso az802-srv2 "$@"; }
# Credencial del Administrator LOCAL de las invitadas (PowerShell Direct no usa el dominio: la VM no está unida)
G='$g = New-Object PSCredential("Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force));'
# Esperar a que la invitada conteste por PowerShell Direct (tras arrancar o reiniciar)
E='function Esperar($n) { $t = Get-Date; do { Start-Sleep 5; $ok = Invoke-Command -VMName $n -Credential $g { 1 } -ErrorAction SilentlyContinue } until ($ok -or ((Get-Date)-$t).TotalMinutes -gt 10); "$n contesta por PowerShell Direct tras $([int]((Get-Date)-$t).TotalSeconds) s" };'
vm() { h2 "$1" "$2" "$G $E $2"; }   # comando en SRV2 con $g y Esperar ya definidas
h1() { paso az802-srv1 "$@"; }
adm2() { como Administrator az802-srv2 "$@"; }
adm1() { como Administrator az802-srv1 "$@"; }   # en SRV2 como TECHSYSTEMS\Administrator (sesión con credenciales)
vm1() { h1 "$1" "$2" "$G $E $2"; }
reiniciar() { # vm: reinicia y espera a que vuelva el agente (no deja salida)
  [ -n "$SOLO" ] && return
  "$PS" $1 'Restart-Computer -Force' >/dev/null 2>&1; sleep 90
  until "$PS" $1 'hostname' >/dev/null 2>&1; do sleep 10; done; sleep 30; echo "== $1 reiniciada"; }

case $1 in
host)
  linux 01-nested-en-kvm 'cat /sys/module/kvm_intel/parameters/nested
grep -o -m1 -w vmx /proc/cpuinfo
virsh -c qemu:///system dumpxml az802-srv2 | grep -E "<cpu |<vcpu|<memory"
virsh -c qemu:///system domiflist az802-srv2'
  h2 02-cpu-visto-desde-srv2 'Get-CimInstance Win32_Processor | Select-Object -First 1 Name,NumberOfLogicalProcessors,VirtualizationFirmwareEnabled,VMMonitorModeExtensions,SecondLevelAddressTranslationExtensions | Format-List
"HypervisorPresent: " + (Get-CimInstance Win32_ComputerSystem).HypervisorPresent
Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard Win32_DeviceGuard | Format-List VirtualizationBasedSecurityStatus,SecurityServicesRunning'
  h2 03-rol-hyperv 'Get-WindowsFeature Hyper-V,RSAT-Hyper-V-Tools,Hyper-V-PowerShell,Hyper-V-Tools | Format-Table Name,DisplayName,InstallState -AutoSize
Get-Service vmms,vmcompute -ErrorAction SilentlyContinue | Format-Table Name,DisplayName,Status -AutoSize'
  h2 04-vmhost 'Get-VMHost | Format-List Name,LogicalProcessorCount,MemoryCapacity,VirtualHardDiskPath,VirtualMachinePath,NumaSpanningEnabled,EnableEnhancedSessionMode,VirtualMachineMigrationEnabled
New-Item -ItemType Directory C:\Hyper-V\VMs,C:\Hyper-V\Discos,C:\Hyper-V\Base -Force | Out-Null
Set-VMHost -VirtualMachinePath C:\Hyper-V\VMs -VirtualHardDiskPath C:\Hyper-V\Discos
Get-VMHost | Format-List VirtualHardDiskPath,VirtualMachinePath'
  ;;
switches)
  h2 05-tres-tipos 'New-VMSwitch -Name Externo -NetAdapterName "Ethernet 2" -AllowManagementOS $false | Out-Null
New-VMSwitch -Name Interno -SwitchType Internal | Out-Null
New-VMSwitch -Name Privado -SwitchType Private | Out-Null
Get-VMSwitch | Format-Table Name,SwitchType,NetAdapterInterfaceDescription,AllowManagementOS -AutoSize
"--- vNICs del host (management OS):"; Get-VMNetworkAdapter -ManagementOS | Format-Table Name,SwitchName,MacAddress -AutoSize
Get-NetAdapter | Sort-Object Name | Format-Table Name,InterfaceDescription,Status -AutoSize'
  h2 06-lbfo-no-vale 'New-NetLbfoTeam -Name EquipoLBFO -TeamMembers "Ethernet 3" -TeamingMode SwitchIndependent -Confirm:$false | Format-Table Name,TeamingMode,LoadBalancingAlgorithm,Status -AutoSize
Start-Sleep 5
"--- switch sobre el team LBFO:"
New-VMSwitch -Name SobreLBFO -NetAdapterName EquipoLBFO -AllowManagementOS $false
Remove-NetLbfoTeam -Name EquipoLBFO -Confirm:$false'
  h2 07-set 'Remove-VMSwitch Externo -Force
New-VMSwitch -Name SET -NetAdapterName "Ethernet 2","Ethernet 3" -EnableEmbeddedTeaming $true -AllowManagementOS $false | Out-Null
Get-VMSwitch SET | Format-List Name,SwitchType,EmbeddedTeamingEnabled,NetAdapterInterfaceDescriptions
Get-VMSwitchTeam -Name SET | Format-List Name,NetAdapterInterfaceDescription,TeamingMode,LoadBalancingAlgorithm'
  h2 08-set-algoritmo 'Set-VMSwitchTeam -Name SET -LoadBalancingAlgorithm Dynamic
Get-VMSwitchTeam -Name SET | Format-List Name,TeamingMode,LoadBalancingAlgorithm
"--- intentar LACP:"; Set-VMSwitchTeam -Name SET -TeamingMode Lacp'
  ;;
invitadas)
  h2 09-vhdx-desde-wim '$vhd = "C:\Hyper-V\Base\ws2025-core.vhdx"
New-VHD -Path $vhd -SizeBytes 40GB -Dynamic | Out-Null
$d = Mount-VHD $vhd -Passthru | Initialize-Disk -PartitionStyle GPT -Passthru
New-Partition -DiskNumber $d.Number -Size 100MB -GptType "{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}" -DriveLetter S | Format-Volume -FileSystem FAT32 -NewFileSystemLabel EFI | Out-Null
New-Partition -DiskNumber $d.Number -UseMaximumSize -DriveLetter W | Format-Volume -FileSystem NTFS -NewFileSystemLabel Windows | Out-Null
Get-Partition -DiskNumber $d.Number | Format-Table PartitionNumber,DriveLetter,Size,Type -AutoSize
Expand-WindowsImage -ImagePath D:\sources\install.wim -Index 3 -ApplyPath W:\ | Out-Null
bcdboot W:\Windows /s S: /f UEFI
New-Item W:\Windows\Panther -ItemType Directory -Force | Out-Null
Set-Content W:\Windows\Panther\unattend.xml -Encoding UTF8 -Value @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <ComputerName>*</ComputerName>
      <TimeZone>Romance Standard Time</TimeZone>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-Shell-Setup" processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS">
      <UserAccounts><AdministratorPassword><Value>Pa55w.rd</Value><PlainText>true</PlainText></AdministratorPassword></UserAccounts>
      <OOBE><HideEULAPage>true</HideEULAPage><SkipMachineOOBE>true</SkipMachineOOBE></OOBE>
    </component>
  </settings>
</unattend>
"@
Dismount-VHD $vhd
Set-ItemProperty $vhd -Name IsReadOnly -Value $true
Get-VHD $vhd | Format-List Path,VhdFormat,VhdType,Size,FileSize'
  h2 10-differencing 'foreach ($n in "WEB01","APP01") { New-VHD -Path C:\Hyper-V\Discos\$n.vhdx -ParentPath C:\Hyper-V\Base\ws2025-core.vhdx -Differencing | Out-Null }
Get-VHD C:\Hyper-V\Discos\*.vhdx | Format-Table Path,VhdType,ParentPath,@{n="FileSizeMB";e={[int]($_.FileSize/1MB)}} -AutoSize'
  h2 11-new-vm 'foreach ($n in "WEB01","APP01") {
  New-VM -Name $n -Generation 2 -MemoryStartupBytes 1GB -VHDPath C:\Hyper-V\Discos\$n.vhdx -SwitchName SET | Out-Null
  Set-VMProcessor $n -Count 2
  Set-VMMemory $n -DynamicMemoryEnabled $true -MinimumBytes 512MB -StartupBytes 1GB -MaximumBytes 2GB -Buffer 20
}
Get-VM | Format-Table Name,State,Generation,Version,ProcessorCount,DynamicMemoryEnabled,MemoryStartup -AutoSize
Get-VMFirmware WEB01 | Format-List SecureBoot,SecureBootTemplate,BootOrder'
  h2 12-arranque 'Start-VM WEB01,APP01
$t = Get-Date
while ((Get-VMIntegrationService WEB01,APP01 -Name Heartbeat | Where-Object PrimaryStatusDescription -eq "OK").Count -lt 2 -and ((Get-Date)-$t).TotalMinutes -lt 15) { Start-Sleep 10 }
"Heartbeat OK de las dos tras $([int]((Get-Date)-$t).TotalSeconds) s"
Get-VM | Format-Table Name,State,CPUUsage,MemoryAssigned,MemoryDemand,Uptime,Heartbeat -AutoSize
Get-VMNetworkAdapter -VMName WEB01,APP01 | Format-Table VMName,SwitchName,MacAddress,IPAddresses -AutoSize'
  ;;
direct)
  vm 13-powershell-direct 'Invoke-Command -VMName WEB01 -Credential $g { hostname; whoami; (Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias Ethernet*).IPAddress }
"--- sin red: desconectar la vNIC de WEB01 del switch"
Disconnect-VMNetworkAdapter -VMName WEB01
Get-VMNetworkAdapter -VMName WEB01 | Format-Table VMName,SwitchName,Connected,Status -AutoSize
Invoke-Command -VMName WEB01 -Credential $g { "Sigo contestando sin red: $(hostname)"; Test-NetConnection 192.168.80.10 -WarningAction SilentlyContinue | Select-Object -ExpandProperty PingSucceeded }
Connect-VMNetworkAdapter -VMName WEB01 -SwitchName SET'
  vm 14-renombrar 'foreach ($n in "WEB01","APP01") { Invoke-Command -VMName $n -Credential $g { param($nuevo) Rename-Computer -NewName $nuevo -Force -Restart } -ArgumentList $n }
Start-Sleep 20; Esperar WEB01; Esperar APP01
Invoke-Command -VMName WEB01,APP01 -Credential $g { $env:COMPUTERNAME } | ForEach-Object { "Nombre dentro de la VM: $_" }'
  vm 15-sesion-direct '$s = New-PSSession -VMName WEB01 -Credential $g
$s | Format-Table Id,Name,ComputerName,ComputerType,State -AutoSize
Copy-Item C:\Windows\System32\drivers\etc\hosts -Destination C:\Users\Public\hosts-srv2.txt -ToSession $s
Invoke-Command -Session $s { Get-Item C:\Users\Public\hosts-srv2.txt | Format-Table Name,Length -AutoSize }
Remove-PSSession $s
"--- en cambio por la red (WinRM) a la IP de WEB01, que no está en el dominio:"
Invoke-Command -ComputerName 192.168.80.115 -Credential $g { hostname }'
  h2 16-integration-services 'Get-VMIntegrationService -VMName WEB01 | Format-Table Name,Enabled,PrimaryStatusDescription -AutoSize'
  vm 17-copy-vmfile '"--- sin Guest Service Interface:"
Copy-VMFile WEB01 -SourcePath C:\Windows\win.ini -DestinationPath C:\Temp\win.ini -CreateFullPath -FileSource Host
Enable-VMIntegrationService -VMName WEB01 -Name "Guest Service Interface"
Start-Sleep 5
"--- con Guest Service Interface:"
Copy-VMFile WEB01 -SourcePath C:\Windows\win.ini -DestinationPath C:\Temp\win.ini -CreateFullPath -FileSource Host
Invoke-Command -VMName WEB01 -Credential $g { Get-Item C:\Temp\win.ini | Format-Table FullName,Length -AutoSize }'
  vm 18-dynamic-memory 'Get-VMMemory WEB01 | Format-List DynamicMemoryEnabled,Startup,Minimum,Maximum,Buffer,Priority
Get-VM WEB01 | Format-Table Name,MemoryAssigned,MemoryDemand,MemoryStatus -AutoSize
"--- carga de memoria dentro de WEB01 (1,2 GB durante 40 s):"
Invoke-Command -VMName WEB01 -Credential $g { Start-Job { $a = New-Object byte[] (1200MB); for ($i=0; $i -lt $a.Length; $i+=4096) { $a[$i]=1 }; Start-Sleep 40 } | Out-Null; Start-Sleep 25 }
Get-VM WEB01 | Format-Table Name,MemoryAssigned,MemoryDemand,MemoryStatus -AutoSize
Start-Sleep 60
"--- al terminar la carga:"
Get-VM WEB01 | Format-Table Name,MemoryAssigned,MemoryDemand,MemoryStatus -AutoSize'
  h2 19-cambios-en-caliente '"--- subir el máximo con la VM encendida:"; Set-VMMemory WEB01 -MaximumBytes 3GB; (Get-VMMemory WEB01).Maximum/1GB
"--- bajar el mínimo:"; Set-VMMemory WEB01 -MinimumBytes 256MB; (Get-VMMemory WEB01).Minimum/1MB
"--- desactivar dynamic memory en caliente:"; Set-VMMemory WEB01 -DynamicMemoryEnabled $false
"--- cambiar el número de vCPU en caliente:"; Set-VMProcessor WEB01 -Count 1
"--- prioridad (weight) de memoria:"; Set-VMMemory WEB01 -Priority 80; (Get-VMMemory WEB01).Priority'
  h2 20-enhanced-session 'Get-VMHost | Format-List EnableEnhancedSessionMode
Set-VMHost -EnableEnhancedSessionMode $true
Get-VMHost | Format-List EnableEnhancedSessionMode
Get-VM WEB01 | Format-List Name,EnhancedSessionTransportType'
  vm 21-resource-metering 'Enable-VMResourceMetering -VMName WEB01,APP01
Invoke-Command -VMName WEB01 -Credential $g { $f = Get-Date; while (((Get-Date)-$f).TotalSeconds -lt 20) { [math]::Sqrt(12345) | Out-Null }; 1..200 | ForEach-Object { Set-Content C:\Temp\f$_.txt ("x" * 100KB) } }
Measure-VM -VMName WEB01,APP01 | Format-Table VMName,AvgCPU,AvgRAM,MaxRAM,TotalDisk,AggregatedAverageNormalizedIOPS -AutoSize
Measure-VM -VMName WEB01 | Select-Object -ExpandProperty NetworkMeteredTrafficReport | Format-Table Direction,RemoteAddress,TotalTraffic -AutoSize'
  h2 22-nested-dentro '"--- con la VM encendida:"; Set-VMProcessor WEB01 -ExposeVirtualizationExtensions $true
Stop-VM APP01 -Force
Set-VMProcessor APP01 -ExposeVirtualizationExtensions $true
Get-VMProcessor APP01 | Format-List VMName,Count,ExposeVirtualizationExtensions
"--- arrancar con dynamic memory activada:"; Start-VM APP01
Set-VMNetworkAdapter -VMName APP01 -MacAddressSpoofing On
Get-VM APP01 | Format-Table Name,State,DynamicMemoryEnabled,MemoryAssigned -AutoSize
Get-VMNetworkAdapter -VMName APP01 | Format-Table VMName,MacAddressSpoofing -AutoSize'
  ;;
discos)
  vm 23-resize-online 'Get-VMHardDiskDrive WEB01 | Format-Table VMName,ControllerType,ControllerNumber,ControllerLocation,Path -AutoSize
Resize-VHD C:\Hyper-V\Discos\WEB01.vhdx -SizeBytes 50GB
Get-VHD C:\Hyper-V\Discos\WEB01.vhdx | Format-Table VhdType,@{n="SizeGB";e={$_.Size/1GB}} -AutoSize
Invoke-Command -VMName WEB01 -Credential $g {
  Update-HostStorageCache
  $max = (Get-PartitionSupportedSize -DriveLetter C).SizeMax
  Resize-Partition -DriveLetter C -Size $max
  Get-Volume C | Format-Table DriveLetter,@{n="SizeGB";e={[math]::Round($_.Size/1GB,1)}} -AutoSize }'
  vm 24-fijo-dinamico 'New-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx -SizeBytes 2GB -Dynamic | Out-Null
New-VHD C:\Hyper-V\Discos\datos-fijo.vhdx -SizeBytes 2GB -Fixed | Out-Null
Get-VHD C:\Hyper-V\Discos\datos-*.vhdx | Format-Table Path,VhdType,@{n="SizeMB";e={$_.Size/1MB}},@{n="FileSizeMB";e={[int]($_.FileSize/1MB)}},LogicalSectorSize,PhysicalSectorSize -AutoSize'
  vm 25-hot-add 'Add-VMHardDiskDrive -VMName WEB01 -ControllerType SCSI -Path C:\Hyper-V\Discos\datos-dinamico.vhdx
Get-VMHardDiskDrive WEB01 | Format-Table ControllerType,ControllerNumber,ControllerLocation,Path -AutoSize
Invoke-Command -VMName WEB01 -Credential $g {
  Get-Disk | Where-Object PartitionStyle -eq RAW | Initialize-Disk -PartitionStyle GPT -PassThru | New-Partition -UseMaximumSize -DriveLetter E | Format-Volume -FileSystem NTFS -NewFileSystemLabel Datos -Confirm:$false | Out-Null
  $b = [byte[]](1..255) * 16000; 1..150 | ForEach-Object { [IO.File]::WriteAllBytes("E:\f$_.bin", $b) }   # 150 x 4 MB
  Write-VolumeCache E
  Get-Volume E | Format-Table DriveLetter,FileSystemLabel,SizeRemaining,Size -AutoSize }
Get-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx | Format-Table @{n="FileSizeMB";e={[int]($_.FileSize/1MB)}},Attached -AutoSize'
  vm 26-convert-optimize '"--- convertir un disco conectado:"; Convert-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx -DestinationPath C:\Hyper-V\Discos\datos-convertido.vhdx -VHDType Fixed
"--- borrar los ficheros dentro de WEB01:"; Invoke-Command -VMName WEB01 -Credential $g { Remove-Item E:\*.bin }
Get-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx | Format-Table @{n="FileSizeMB";e={[int]($_.FileSize/1MB)}} -AutoSize
"--- TRIM desde dentro (Optimize-Volume -ReTrim):"; Invoke-Command -VMName WEB01 -Credential $g { Optimize-Volume -DriveLetter E -ReTrim -Verbose 4>&1 | Select-Object -Last 3; Write-VolumeCache E }
Start-Sleep 10
Get-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx | Format-Table @{n="FileSizeMB";e={[int]($_.FileSize/1MB)}} -AutoSize
Remove-VMHardDiskDrive -VMName WEB01 -ControllerType SCSI -ControllerNumber 0 -ControllerLocation 1
"--- antes de compactar:"; Get-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx | Format-Table @{n="FileSizeMB";e={[int]($_.FileSize/1MB)}} -AutoSize
Mount-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx -ReadOnly; Optimize-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx -Mode Full; Dismount-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx
"--- después de Optimize-VHD -Mode Full:"; Get-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx | Format-Table @{n="FileSizeMB";e={[int]($_.FileSize/1MB)}} -AutoSize
Convert-VHD C:\Hyper-V\Discos\datos-dinamico.vhdx -DestinationPath C:\Hyper-V\Discos\datos-convertido.vhdx -VHDType Fixed
Get-VHD C:\Hyper-V\Discos\datos-convertido.vhdx | Format-Table Path,VhdType,@{n="FileSizeMB";e={[int]($_.FileSize/1MB)}} -AutoSize
Test-VHD C:\Hyper-V\Discos\datos-convertido.vhdx
"--- de VHDX a VHD (formato antiguo):"; Convert-VHD C:\Hyper-V\Discos\datos-fijo.vhdx -DestinationPath C:\Hyper-V\Discos\datos-viejo.vhd
Get-VHD C:\Hyper-V\Discos\datos-viejo.vhd | Format-Table VhdFormat,VhdType,@{n="SizeMB";e={$_.Size/1MB}} -AutoSize'
  h2 27-cadena-y-merge 'Copy-Item C:\Hyper-V\Base\ws2025-core.vhdx C:\Hyper-V\Discos\base-copia.vhdx; Set-ItemProperty C:\Hyper-V\Discos\base-copia.vhdx IsReadOnly $false
New-VHD C:\Hyper-V\Discos\hijo.vhdx -ParentPath C:\Hyper-V\Discos\base-copia.vhdx -Differencing | Out-Null
Get-VHD C:\Hyper-V\Discos\hijo.vhdx | Format-List Path,VhdType,ParentPath
Merge-VHD -Path C:\Hyper-V\Discos\hijo.vhdx -DestinationPath C:\Hyper-V\Discos\base-copia.vhdx
"--- después de Merge-VHD:"; Test-Path C:\Hyper-V\Discos\hijo.vhdx
Get-VHD C:\Hyper-V\Discos\base-copia.vhdx | Format-List Path,VhdType,ParentPath
Remove-Item C:\Hyper-V\Discos\base-copia.vhdx,C:\Hyper-V\Discos\datos-*.vhd*'
  h2 28-vhd-set 'New-VHD C:\Hyper-V\Discos\compartido.vhds -SizeBytes 5GB -Dynamic | Out-Null
Get-VHD C:\Hyper-V\Discos\compartido.vhds | Format-Table Path,VhdFormat,VhdType,@{n="SizeGB";e={$_.Size/1GB}} -AutoSize
Get-ChildItem C:\Hyper-V\Discos\compartido* | Format-Table Name,Length -AutoSize
"--- un .vhdx normal en dos VMs a la vez:"
New-VHD C:\Hyper-V\Discos\normal.vhdx -SizeBytes 1GB -Dynamic | Out-Null
Add-VMHardDiskDrive WEB01 -ControllerType SCSI -Path C:\Hyper-V\Discos\normal.vhdx
Add-VMHardDiskDrive APP01 -ControllerType SCSI -Path C:\Hyper-V\Discos\normal.vhdx
Remove-VMHardDiskDrive (Get-VMHardDiskDrive WEB01 | Where-Object Path -like *normal*)
Remove-Item C:\Hyper-V\Discos\normal.vhdx,C:\Hyper-V\Discos\compartido*'
  ;;
checkpoints)
  vm 29-checkpoint-production 'Get-VM WEB01 | Format-List Name,CheckpointType,AutomaticCheckpointsEnabled,SnapshotFileLocation
Checkpoint-VM WEB01 -SnapshotName "antes-de-cambio"
Get-VMSnapshot WEB01 | Format-Table VMName,Name,SnapshotType,IsAutomaticCheckpoint,CreationTime -AutoSize
Get-VMHardDiskDrive WEB01 | Format-Table ControllerType,Path -AutoSize'
  vm 30-cambio-y-segundo 'Invoke-Command -VMName WEB01 -Credential $g { Set-Content C:\cambio.txt "hecho después del checkpoint"; New-LocalUser temporal -NoPassword | Out-Null; Get-LocalUser temporal | Format-Table Name,Enabled -AutoSize }
Checkpoint-VM WEB01 -SnapshotName "despues-de-cambio"
Get-VMSnapshot WEB01 | Format-Table Name,ParentSnapshotName,SnapshotType -AutoSize
Get-ChildItem C:\Hyper-V\Discos\WEB01* | Format-Table Name,@{n="MB";e={[int]($_.Length/1MB)}} -AutoSize'
  vm 31-restore-production 'Restore-VMSnapshot -VMName WEB01 -Name "antes-de-cambio" -Confirm:$false
Get-VM WEB01 | Format-Table Name,State -AutoSize
Start-VM WEB01; Esperar WEB01
Invoke-Command -VMName WEB01 -Credential $g { "cambio.txt existe: $(Test-Path C:\cambio.txt)"; "usuario temporal: $([bool](Get-LocalUser temporal -ErrorAction SilentlyContinue))" }'
  vm 32-standard 'Set-VM WEB01 -CheckpointType Standard
Checkpoint-VM WEB01 -SnapshotName "standard-en-marcha"
Invoke-Command -VMName WEB01 -Credential $g { Set-Content C:\tras-standard.txt "x" }
Restore-VMSnapshot -VMName WEB01 -Name "standard-en-marcha" -Confirm:$false
Get-VM WEB01 | Format-Table Name,State,Uptime -AutoSize
Get-VMSnapshot WEB01 | Format-Table Name,SnapshotType,ParentSnapshotName -AutoSize
Invoke-Command -VMName WEB01 -Credential $g { "tras-standard.txt existe: $(Test-Path C:\tras-standard.txt)" }
Set-VM WEB01 -CheckpointType Production'
  vm 33-production-only 'Set-VM APP01 -CheckpointType ProductionOnly
"--- ProductionOnly con el servicio VSS activo:"; Checkpoint-VM APP01 -SnapshotName con-vss
Get-VMSnapshot APP01 | Format-Table Name,SnapshotType -AutoSize
Disable-VMIntegrationService -VMName APP01 -Name VSS
"--- ProductionOnly con el servicio VSS desactivado:"; Checkpoint-VM APP01 -SnapshotName sin-vss
Set-VM APP01 -CheckpointType Production
"--- Production con el servicio VSS desactivado:"; Checkpoint-VM APP01 -SnapshotName production-sin-vss
Start-Sleep 15; Get-VMSnapshot APP01 | Format-Table Name,SnapshotType -AutoSize
Enable-VMIntegrationService -VMName APP01 -Name VSS
Get-VMSnapshot APP01 | Remove-VMSnapshot
Start-Sleep 10; Get-VMIntegrationService APP01 -Name VSS | Format-Table Name,Enabled,PrimaryStatusDescription -AutoSize
"--- reiniciar el servicio de integración dentro de la invitada:"
Invoke-Command -VMName APP01 -Credential $g { Restart-Service vmicvss -Force }
Start-Sleep 10; Get-VMIntegrationService APP01 -Name VSS | Format-Table Name,Enabled,PrimaryStatusDescription -AutoSize'
  h2 34-borrar-y-merge 'Get-ChildItem C:\Hyper-V\Discos\WEB01* | Format-Table Name -AutoSize
Get-VMSnapshot WEB01 | Remove-VMSnapshot
while (Get-ChildItem C:\Hyper-V\Discos\WEB01_*.avhdx) { Start-Sleep 2 }   # el merge va en segundo plano
"--- después de borrar los checkpoints:"
Get-VMSnapshot WEB01
Get-ChildItem C:\Hyper-V\Discos\WEB01* | Format-Table Name -AutoSize
Get-VMHardDiskDrive WEB01 | Format-Table Path -AutoSize'
  h2 35-export-import '"--- exportar APP01 (encendida) con el padre en solo lectura:"; Export-VM APP01 -Path V:\Export
Remove-Item V:\Export -Recurse -Force
Set-ItemProperty C:\Hyper-V\Base\ws2025-core.vhdx IsReadOnly $false
"--- sin el atributo de solo lectura:"; Export-VM APP01 -Path V:\Export
Set-ItemProperty C:\Hyper-V\Base\ws2025-core.vhdx IsReadOnly $true
Get-ChildItem V:\Export\APP01 -Recurse -File | Format-Table @{n="Fichero";e={$_.FullName.Replace("V:\Export\APP01\","")}},@{n="MB";e={[int]($_.Length/1MB)}} -AutoSize | Out-String -Width 160
"--- importar con el mismo Id (choca con la original):"
$cfg = (Get-ChildItem V:\Export\APP01\"Virtual Machines"\*.vmcx).FullName
Import-VM -Path $cfg
"--- importar como copia nueva:"
$vm = Import-VM -Path $cfg -Copy -GenerateNewId -VirtualMachinePath V:\VMs\APP01-copia -VhdDestinationPath V:\VMs\APP01-copia
Rename-VM $vm -NewName APP01-copia
Get-VM | Format-Table Name,State,VMId -AutoSize
Remove-VM APP01-copia -Force; Remove-Item V:\VMs,V:\Export -Recurse -Force'
  ;;
replica)
  h1 36-hyperv-en-srv1 'Install-WindowsFeature Hyper-V -IncludeManagementTools | Format-Table Success,RestartNeeded,ExitCode -AutoSize'
  reiniciar az802-srv1
  h1 37-switch-srv1 'Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias Ethernet | Format-Table InterfaceAlias,IPAddress,PrefixOrigin -AutoSize
New-VMSwitch -Name Externo -NetAdapterName Ethernet -AllowManagementOS $true | Out-Null
Start-Sleep 10
Get-VMSwitch | Format-Table Name,SwitchType,AllowManagementOS -AutoSize
Get-NetIPAddress -AddressFamily IPv4 | Where-Object InterfaceAlias -notlike Loopback* | Format-Table InterfaceAlias,IPAddress,PrefixOrigin -AutoSize
Get-DnsClientServerAddress -AddressFamily IPv4 -InterfaceAlias "vEthernet (Externo)" | Format-Table InterfaceAlias,ServerAddresses -AutoSize
New-Item V:\Hyper-V -ItemType Directory -Force | Out-Null
Set-VMHost -VirtualMachinePath V:\Hyper-V -VirtualHardDiskPath V:\Hyper-V'
  h1 38-replica-server 'Set-VMReplicationServer -ReplicationEnabled $true -AllowedAuthenticationType Kerberos -KerberosAuthenticationPort 80 -ReplicationAllowedFromAnyServer $true -DefaultStorageLocation V:\Replica
Get-VMReplicationServer | Format-List RepEnabled,AllowedAuthenticationType,KerbAuthPort,AllowedPrimaryServers,DefaultStorageLocation
Get-NetFirewallRule -DisplayName "Hyper-V Replica*" | Format-Table DisplayName,Enabled,Profile -AutoSize
Enable-NetFirewallRule -DisplayName "Hyper-V Replica HTTP Listener (TCP-In)"
Get-NetFirewallRule -DisplayName "Hyper-V Replica HTTP*" | Format-Table DisplayName,Enabled -AutoSize'
  h2 39-enable-replication 'Enable-VMReplication -VMName WEB01 -ReplicaServerName SRV1.techsystems.internal -ReplicaServerPort 80 -AuthenticationType Kerberos -ReplicationFrequencySec 30 -RecoveryHistory 2 -VSSSnapshotFrequencyHour 1
Get-VMReplication WEB01 | Format-List VMName,State,Mode,FrequencySec,PrimaryServer,ReplicaServer,AuthType,ReplicaPort
Start-VMInitialReplication -VMName WEB01
$t = Get-Date
while ((Get-VMReplication WEB01).State -ne "Replicating" -and ((Get-Date)-$t).TotalMinutes -lt 30) { Start-Sleep 15 }
"Réplica inicial terminada en $([int]((Get-Date)-$t).TotalSeconds) s"
Get-VMReplication WEB01 | Format-Table VMName,State,Health,Mode,ReplicaServer -AutoSize'
  h1 40-lado-replica 'Get-VM WEB01 | Format-Table Name,State,ReplicationState,ReplicationHealth,ReplicationMode -AutoSize
Get-VMHardDiskDrive WEB01 | Format-Table Path -AutoSize
Get-VHD (Get-VMHardDiskDrive WEB01).Path | Format-List VhdType,ParentPath,FileSize
Get-ChildItem V:\Replica -Recurse -Include *.vhdx,*.avhdx,*.hrl | Format-Table FullName,@{n="MB";e={[int]($_.Length/1MB)}} -AutoSize | Out-String -Width 200'
  vm 41-cambios-y-salud 'Invoke-Command -VMName WEB01 -Credential $g { Set-Content C:\replicado.txt "escrito en SRV2 a las $(Get-Date -Format HH:mm:ss)" }
Start-Sleep 90
Measure-VMReplication -VMName WEB01 | Format-List Name,State,Health,LReplTime,PReplSize,AvgLatency,SuccessReplCount,ReplicaServerName
Get-VMReplication WEB01 | Select-Object -ExpandProperty LastReplicationTime'
  h1 42-test-failover 'Get-VMSnapshot WEB01 | Format-Table Name,SnapshotType,CreationTime -AutoSize
Start-VMFailover -VMName WEB01 -AsTest -Confirm:$false
Get-VM WEB01* | Format-Table Name,State,ReplicationState -AutoSize
Start-VM "WEB01 - Test"; Start-Sleep 60
Get-VMNetworkAdapter -VMName "WEB01 - Test" | Format-Table VMName,SwitchName,Connected -AutoSize
Get-VM "WEB01 - Test" | Format-Table Name,State,Uptime,Heartbeat -AutoSize
Stop-VMFailover -VMName WEB01
Get-VM WEB01* | Format-Table Name,State -AutoSize'
  h2 43-planned-prepare 'Stop-VM WEB01
Start-VMFailover -VMName WEB01 -Prepare -Confirm:$false
Get-VMReplication WEB01 | Format-Table VMName,State,Mode -AutoSize'
  vm1 44-planned-failover 'Start-VMFailover -VMName WEB01 -Confirm:$false
"--- invertir la replicación (SRV1 pasa a ser el primario):"
Set-VMReplication -VMName WEB01 -Reverse
Get-VMReplication WEB01 | Format-Table VMName,State,Mode -AutoSize'
  h2 45-srv2-como-replica 'Set-VMReplicationServer -ReplicationEnabled $true -AllowedAuthenticationType Kerberos -KerberosAuthenticationPort 80 -ReplicationAllowedFromAnyServer $true -DefaultStorageLocation V:\Replica
Enable-NetFirewallRule -DisplayName "Hyper-V Replica HTTP Listener (TCP-In)"
Get-VMReplicationServer | Format-List RepEnabled,AllowedAuthenticationType,DefaultStorageLocation'
  vm1 46-reverse-y-arrancar 'Set-VMReplication -VMName WEB01 -Reverse
Get-VMReplication WEB01 | Format-Table VMName,State,Mode,PrimaryServer,ReplicaServer -AutoSize
Connect-VMNetworkAdapter -VMName WEB01 -SwitchName Externo
Start-VM WEB01; Esperar WEB01
Invoke-Command -VMName WEB01 -Credential $g { "$(hostname) arrancada en $((Get-CimInstance Win32_ComputerSystem).Manufacturer)"; Get-Content C:\replicado.txt; (Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias Ethernet*).IPAddress }'
  h2 47-srv2-ahora-replica 'Get-VM WEB01 | Format-Table Name,State,ReplicationState,ReplicationMode -AutoSize
Get-VMReplication WEB01 | Format-Table VMName,State,Health,Mode,PrimaryServer,ReplicaServer -AutoSize
(Measure-VMReplication WEB01).ReplicationHealthDetails | Format-Table Message -Wrap
Get-Volume C | Format-Table DriveLetter,@{n="LibreGB";e={[math]::Round($_.SizeRemaining/1GB,1)}} -AutoSize'
  h1 47b-srv1-primario 'Get-VMReplication WEB01 | Format-Table VMName,State,Health,Mode,PrimaryServer,ReplicaServer -AutoSize
Measure-VMReplication WEB01 | Format-List Name,State,Health,LReplTime'
  # Failback: WEB01 vuelve a SRV2 (planned failover en sentido contrario) y se quita la replicación
  vm1 48-failback-prepare 'Stop-VM WEB01
Start-VMFailover -VMName WEB01 -Prepare -Confirm:$false
Get-VMReplication WEB01 | Format-Table VMName,State,Mode -AutoSize'
  vm 49-failback 'Start-VMFailover -VMName WEB01 -Confirm:$false
Set-VMReplication -VMName WEB01 -Reverse
Start-VM WEB01; Esperar WEB01
Start-Sleep 15; Get-VMReplication WEB01 | Format-Table VMName,State,Health,Mode,PrimaryServer,ReplicaServer -AutoSize'
  h2 50-quitar-replicacion 'Remove-VMReplication -VMName WEB01
Get-VM WEB01 | Format-Table Name,State,ReplicationState -AutoSize'
  h1 50b-quitar-en-replica 'Remove-VMReplication -VMName WEB01
Remove-VM WEB01 -Force; Remove-Item "V:\Replica\Hyper-V Replica" -Recurse -Force
Get-VM; Get-ChildItem V:\Replica'
  ;;
migracion)
  h2 51-activar-migracion-srv2 'Get-VMHost | Format-List VirtualMachineMigrationEnabled,VirtualMachineMigrationAuthenticationType,VirtualMachineMigrationPerformanceOption,MaximumVirtualMachineMigrations,UseAnyNetworkForMigration
Enable-VMMigration
Add-VMMigrationNetwork 192.168.80.0/24
Set-VMHost -VirtualMachineMigrationAuthenticationType Kerberos -VirtualMachineMigrationPerformanceOption Compression -UseAnyNetworkForMigration $false
Get-VMHost | Format-List VirtualMachineMigrationEnabled,VirtualMachineMigrationAuthenticationType,VirtualMachineMigrationPerformanceOption,MaximumVirtualMachineMigrations,UseAnyNetworkForMigration
Get-VMMigrationNetwork | Format-Table Subnet,Priority -AutoSize'
  h1 52-activar-migracion-srv1 'Enable-VMMigration
Add-VMMigrationNetwork 192.168.80.0/24
Set-VMHost -VirtualMachineMigrationAuthenticationType Kerberos -VirtualMachineMigrationPerformanceOption Compression -UseAnyNetworkForMigration $false
Get-VMHost | Format-List VirtualMachineMigrationEnabled,VirtualMachineMigrationAuthenticationType,VirtualMachineMigrationPerformanceOption
Get-NetFirewallRule -DisplayGroup "Hyper-V" | Where-Object DisplayName -like "*Migration*" | Format-Table DisplayName,Enabled -AutoSize'
  adm2 53-compare-vm '$r = Compare-VM -Name APP01 -DestinationHost SRV1.techsystems.internal -IncludeStorage -DestinationStoragePath V:\Hyper-V\APP01
$r.Incompatibilities | Format-Table MessageId,Message -Wrap -AutoSize | Out-String -Width 160'
  adm2 54-move-vm-directo 'Move-VM -Name APP01 -DestinationHost SRV1.techsystems.internal -IncludeStorage -DestinationStoragePath V:\Hyper-V\APP01'
  h1 55-smb-en-srv1 'Get-NetFirewallRule -DisplayName "File and Printer Sharing (SMB-In)" | Format-Table DisplayName,Enabled,Profile -AutoSize
Enable-NetFirewallRule -DisplayName "File and Printer Sharing (SMB-In)"
Get-NetFirewallRule -DisplayName "File and Printer Sharing (SMB-In)" | Format-Table DisplayName,Enabled,Profile -AutoSize'
  adm2 56-move-vm-sin-delegacion 'Test-NetConnection SRV1 -Port 445 -WarningAction SilentlyContinue | Format-Table ComputerName,RemotePort,TcpTestSucceeded -AutoSize
Move-VM -Name APP01 -DestinationHost SRV1.techsystems.internal -IncludeStorage -DestinationStoragePath V:\Hyper-V\APP01'
  adm2 57-padre-en-destino '"--- el disco de APP01 es un differencing disk; su padre:"
Get-VHD C:\Hyper-V\Discos\APP01.vhdx | Format-List Path,VhdType,ParentPath
New-Item \\SRV1\C$\Hyper-V\Base -ItemType Directory -Force | Out-Null
$t = Get-Date; Copy-Item C:\Hyper-V\Base\ws2025-core.vhdx \\SRV1\C$\Hyper-V\Base\
"Copia del padre a SRV1 (misma ruta): $([int]((Get-Date)-$t).TotalSeconds) s"
Invoke-Command -ComputerName SRV1 { Get-Item C:\Hyper-V\Base\ws2025-core.vhdx | Format-Table FullName,IsReadOnly,@{n="MB";e={[int]($_.Length/1MB)}} -AutoSize }'
  adm2 57b-move-vm-con-informe '"Uptime antes: $((Get-VM APP01).Uptime)"
$r = Compare-VM -Name APP01 -DestinationHost SRV1.techsystems.internal -IncludeStorage -DestinationStoragePath V:\Hyper-V\APP01
$r.Incompatibilities | Format-Table MessageId,Message -AutoSize | Out-String -Width 160
"--- la VM del informe es la de destino (ComputerName SRV1): se conecta su vNIC al switch de SRV1"
$r.VM.NetworkAdapters | Connect-VMNetworkAdapter -SwitchName Externo
$r.VM.NetworkAdapters | Format-Table Name,SwitchName,ComputerName -AutoSize
$r = Compare-VM -CompatibilityReport $r
"Incompatibilidades tras arreglar el informe: $($r.Incompatibilities.Count)"
$t = Get-Date
Move-VM -CompatibilityReport $r
"Move-VM tardó $([int]((Get-Date)-$t).TotalSeconds) s"
Get-VM | Format-Table Name,State -AutoSize'
  vm1 58-app01-en-srv1 'Invoke-Command -VMName APP01 -Credential $g { "Arranque de Windows dentro de APP01: $((Get-CimInstance Win32_OperatingSystem).LastBootUpTime)" }
Get-VM APP01 | Format-Table Name,State,Uptime,Status -AutoSize
Get-VMNetworkAdapter -VMName APP01 | Format-Table VMName,SwitchName,IPAddresses -AutoSize
Get-VMHardDiskDrive APP01 | Format-Table Path -AutoSize
Get-VHD (Get-VMHardDiskDrive APP01).Path | Format-List VhdType,ParentPath'
  h2 59-storage-migration '"Antes:"; Get-VMHardDiskDrive WEB01 | Format-Table Path -AutoSize
$t = Get-Date
Move-VMStorage -VMName WEB01 -DestinationStoragePath V:\Hyper-V\WEB01
"Move-VMStorage tardó $([int]((Get-Date)-$t).TotalSeconds) s con la VM en marcha"
"Después:"; Get-VM WEB01 | Format-Table Name,State,Uptime,Path -AutoSize
Get-VMHardDiskDrive WEB01 | Format-Table Path -AutoSize
Get-VHD (Get-VMHardDiskDrive WEB01).Path | Format-List VhdType,ParentPath
Get-ChildItem C:\Hyper-V\Discos | Format-Table Name -AutoSize'
  h2 60-processor-compat 'Get-VMProcessor WEB01 | Format-List VMName,Count,CompatibilityForMigrationEnabled,CompatibilityForMigrationMode,ExposeVirtualizationExtensions
"--- con la VM encendida:"; Set-VMProcessor WEB01 -CompatibilityForMigrationEnabled $true'
  h2 61-smb-en-srv2 'Enable-NetFirewallRule -DisplayName "File and Printer Sharing (SMB-In)"
Get-NetFirewallRule -DisplayName "File and Printer Sharing (SMB-In)" | Format-Table DisplayName,Enabled -AutoSize'
  adm1 62-vuelta-a-srv2 '$g = New-Object PSCredential("Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force))
"Arranque dentro de APP01 antes: $(Invoke-Command -VMName APP01 -Credential $g { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime })"
$r = Compare-VM -Name APP01 -DestinationHost SRV2.techsystems.internal -IncludeStorage -DestinationStoragePath C:\Hyper-V\Discos
$r.Incompatibilities | Format-Table MessageId,Message -AutoSize | Out-String -Width 160
$r.VM.NetworkAdapters | Connect-VMNetworkAdapter -SwitchName SET
$r = Compare-VM -CompatibilityReport $r
"Incompatibilidades: $($r.Incompatibilities.Count)"
$t = Get-Date; Move-VM -CompatibilityReport $r; "Move-VM tardó $([int]((Get-Date)-$t).TotalSeconds) s"
Invoke-Command -ComputerName SRV2 { $g = New-Object PSCredential("Administrator",(ConvertTo-SecureString "Pa55w.rd" -AsPlainText -Force)); "Arranque dentro de APP01 después (en $env:COMPUTERNAME): $(Invoke-Command -VMName APP01 -Credential $g { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime })" }
"VMs en SRV1: $((Get-VM).Count)"'
  ;;
esac
