#!/bin/bash
# m10 · Almacenamiento: discos y volúmenes, NTFS/ReFS, Storage Spaces, dedup, BitLocker, Storage Replica,
# iSCSI (target en DC2), failover cluster SRV1+SRV2 (aplazado de m09) y Storage Spaces Direct.
# Fases: bash practica-m10.sh discos | spaces | dedup | bitlocker | replica | iscsi | cluster | s2d  [paso]
# `paso VM` = el comando en la VM como SYSTEM (agente QEMU). `admin` = en DC1 como TECHSYSTEMS\Administrator.
# `adm1`/`adm2` = en SRV1/SRV2 como TECHSYSTEMS\Administrator. `linux` = en el portátil (el host KVM).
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
h1() { paso az802-srv1 "$@"; }
adm2() { como Administrator az802-srv2 "$@"; }
adm1() { como Administrator az802-srv1 "$@"; }   # en SRV1 como TECHSYSTEMS\Administrator (sesión con credenciales)
reiniciar() { # vm: reinicia y espera a que vuelva el agente (no deja salida)
  [ -n "$SOLO" ] && return
  "$PS" $1 'Restart-Computer -Force' >/dev/null 2>&1; sleep 90
  until "$PS" $1 'hostname' >/dev/null 2>&1; do sleep 10; done; sleep 30; echo "== $1 reiniciada"; }
h2() { paso az802-srv2 "$@"; }
d2() { paso az802-dc2 "$@"; }
QV=${LAB_DIR:-/var/lib/libvirt/images}
# Controladora virtio-scsi en caliente (+ en la config) para poder enchufar y quitar discos con la VM encendida
scsi() { virsh -c qemu:///system dumpxml az802-$1 | grep -q "model='virtio-scsi'" && return
  printf "<controller type='scsi' model='virtio-scsi' index='0'/>" > /tmp/ctl.xml
  virsh -c qemu:///system attach-device az802-$1 /tmp/ctl.xml --live --config; }
# disco vm nombre tamaño: crea az802-<vm>-<nombre>.qcow2 y lo enchufa en caliente con número de serie <VM>-<NOMBRE>
disco() { f=$QV/az802-$1-$2.qcow2; virsh -c qemu:///system domblklist az802-$1 | grep -q " $f$" && return; [ -f $f ] || qemu-img create -q -f qcow2 $f $3
  ser=$(echo "$1-$2" | tr a-z A-Z); dev=$(virsh -c qemu:///system dumpxml az802-$1 | grep -o "dev='sd[a-z]'" | sort | tail -1 | grep -o "sd[a-z]")
  L=bcdefghijklmnop; n=b; [ -n "$dev" ] && n=${L:$(( $(expr index "$L" ${dev:2:1}) )):1}
  virsh -c qemu:///system attach-disk az802-$1 $f sd$n --targetbus scsi --driver qemu --subdriver qcow2 --serial $ser --live --config; }

case $1 in
discos)
  linux 01-discos-en-caliente 'source <(sed -n "/^QV=/,/^case/p" practica-m10.sh | grep -v "^case")
scsi srv1; for d in d1 d2 d3 d4; do disco srv1 $d 16G; done
virsh -c qemu:///system domblklist az802-srv1'
  h1 02-discos-nuevos 'Get-Disk | Sort-Object Number | Format-Table Number,FriendlyName,SerialNumber,BusType,OperationalStatus,PartitionStyle,@{n="GB";e={$_.Size/1GB}} -AutoSize
Get-StorageSetting | Format-List NewDiskPolicy
"--- diskpart san:"; "san" | diskpart | Select-String "SAN"'
  h1 03-gpt '$d = Get-Disk | Where-Object SerialNumber -eq SRV1-D1
$d | Set-Disk -IsOffline $false
$d | Initialize-Disk -PartitionStyle GPT
$d | New-Partition -Size 8GB -DriveLetter E | Format-Volume -FileSystem NTFS -NewFileSystemLabel Datos | Format-Table DriveLetter,FileSystemLabel,FileSystem,Size -AutoSize
Get-Partition -DiskNumber $d.Number | Format-Table PartitionNumber,DriveLetter,Type,Size -AutoSize'
  h1 04-mbr '$d = Get-Disk | Where-Object SerialNumber -eq SRV1-D2
$d | Set-Disk -IsOffline $false
$d | Initialize-Disk -PartitionStyle MBR
1..5 | ForEach-Object { $d | New-Partition -Size 2GB | Out-Null }
Get-Partition -DiskNumber $d.Number | Format-Table PartitionNumber,Type,MbrType,Size -AutoSize'
  h1 04b-mbr-primarias '$d = Get-Disk | Where-Object SerialNumber -eq SRV1-D2
$d | Clear-Disk -RemoveData -Confirm:$false; $d | Initialize-Disk -PartitionStyle MBR
1..3 | ForEach-Object { $d | New-Partition -Size 2GB -MbrType IFS | Out-Null }
$d | New-Partition -Size 2GB -MbrType IFS | Out-Null; $d | New-Partition -Size 1GB -MbrType IFS | Out-Null
Get-Partition -DiskNumber $d.Number | Format-Table PartitionNumber,Type,MbrType,Size -AutoSize
"--- diskpart:"; "select disk $($d.Number)`nlist partition" | diskpart | Select-String "Partition|Primary|Extended|Logical"'
  h1 05-mbr-a-gpt '$d = Get-Disk | Where-Object SerialNumber -eq SRV1-D2
"--- con particiones:"; $d | Set-Disk -PartitionStyle GPT
$d | Clear-Disk -RemoveData -Confirm:$false
$d = Get-Disk -Number $d.Number; $d | Format-Table Number,PartitionStyle -AutoSize
$d | Initialize-Disk -PartitionStyle GPT; Get-Disk -Number $d.Number | Format-Table Number,PartitionStyle -AutoSize'
  h1 06-ampliar-reducir 'Get-PartitionSupportedSize -DriveLetter E | Format-List @{n="MinGB";e={[math]::Round($_.SizeMin/1GB,2)}},@{n="MaxGB";e={[math]::Round($_.SizeMax/1GB,2)}}
Resize-Partition -DriveLetter E -Size (Get-PartitionSupportedSize -DriveLetter E).SizeMax
Get-Volume E | Format-Table DriveLetter,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
Resize-Partition -DriveLetter E -Size 6GB
Get-Volume E | Format-Table DriveLetter,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize'
  h1 07-refs '$d = Get-Disk | Where-Object SerialNumber -eq SRV1-D3
$d | Set-Disk -IsOffline $false; $d | Initialize-Disk -PartitionStyle GPT
$d | New-Partition -Size 10GB -DriveLetter R | Format-Volume -FileSystem ReFS -NewFileSystemLabel Resiliente | Out-Null
Get-Volume E,R | Format-Table DriveLetter,FileSystemLabel,FileSystem,AllocationUnitSize,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
"--- reducir ReFS:"; Resize-Partition -DriveLetter R -Size 6GB
"--- ampliar ReFS:"; Resize-Partition -DriveLetter R -Size 12GB; Get-Volume R | Format-Table DriveLetter,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize'
  h1 08-refs-integrity 'Set-Content R:\informe.txt "Ventas Q4"; Set-Content E:\informe.txt "Ventas Q4"
Get-FileIntegrity R:\informe.txt | Format-List
"--- en NTFS:"; Get-FileIntegrity E:\informe.txt
Set-FileIntegrity R:\informe.txt -Enable $true; Get-FileIntegrity R:\informe.txt | Format-Table FileName,Enabled,Enforced -AutoSize
"--- cuotas y EFS:"; fsutil fsinfo volumeinfo R: | Select-String "Quota|Encryption|Compression|Integrity|Block Cloning|Sparse"
"--- NTFS:"; fsutil fsinfo volumeinfo E: | Select-String "Quota|Encryption|Compression|Integrity|Block Cloning|Sparse"'
  h1 09-punto-montaje '$d = Get-Disk | Where-Object SerialNumber -eq SRV1-D4
$d | Set-Disk -IsOffline $false; $d | Initialize-Disk -PartitionStyle GPT
$p = $d | New-Partition -UseMaximumSize; $p | Format-Volume -FileSystem NTFS -NewFileSystemLabel Logs | Out-Null
New-Item -ItemType Directory E:\Logs | Out-Null
$p | Add-PartitionAccessPath -AccessPath E:\Logs
Get-Partition -DiskNumber $d.Number -PartitionNumber $p.PartitionNumber | Format-List DriveLetter,AccessPaths
Get-Item E:\Logs | Format-Table Name,Attributes,LinkType -AutoSize
"--- espacio libre de E: y de E:\Logs:"; fsutil volume diskfree E: | Select-Object -First 2; fsutil volume diskfree E:\Logs | Select-Object -First 2'
  h1 10-vhdx 'New-VHD -Path E:\proyecto.vhdx -SizeBytes 2GB -Dynamic | Format-List Path,VhdFormat,VhdType,@{n="FileSizeMB";e={$_.FileSize/1MB}}
$m = Mount-VHD E:\proyecto.vhdx -Passthru | Initialize-Disk -PartitionStyle GPT -Passthru | New-Partition -UseMaximumSize -DriveLetter P | Format-Volume -FileSystem NTFS -NewFileSystemLabel Proyecto
Get-Disk | Where-Object BusType -eq "File Backed Virtual" | Format-Table Number,FriendlyName,Location,@{n="GB";e={$_.Size/1GB}} -AutoSize
Dismount-VHD E:\proyecto.vhdx; Get-Volume P -ErrorAction SilentlyContinue; "P: desmontado"'
  h1 11-repair-volume 'Repair-Volume -DriveLetter E -Scan
Repair-Volume -DriveLetter R -Scan
"--- chkdsk en ReFS:"; chkdsk R: | Select-Object -Last 3'
  ;;
spaces)
  h1 12-no-se-puede-agrupar 'Get-PhysicalDisk | Where-Object SerialNumber -like "SRV1-*" | Sort-Object SerialNumber | Format-Table SerialNumber,CanPool,CannotPoolReason -AutoSize
Get-Disk | Where-Object SerialNumber -like "SRV1-D*" | ForEach-Object { $_ | Clear-Disk -RemoveData -RemoveOEM -Confirm:$false }
"--- tras Clear-Disk:"; Get-PhysicalDisk | Where-Object SerialNumber -like "SRV1-*" | Sort-Object SerialNumber | Format-Table SerialNumber,CanPool,CannotPoolReason,@{n="GB";e={$_.Size/1GB}} -AutoSize'
  h1 13-pool '$discos = Get-PhysicalDisk -CanPool $true | Where-Object SerialNumber -like "SRV1-D*"
New-StoragePool -FriendlyName Pool1 -StorageSubSystemFriendlyName "Windows Storage*" -PhysicalDisks $discos | Format-Table FriendlyName,OperationalStatus,HealthStatus,IsPrimordial,@{n="GB";e={[math]::Round($_.Size/1GB,2)}},@{n="UsadoGB";e={[math]::Round($_.AllocatedSize/1GB,2)}} -AutoSize
Get-StoragePool | Format-Table FriendlyName,IsPrimordial,OperationalStatus -AutoSize
Get-StoragePool Pool1 | Get-PhysicalDisk | Sort-Object SerialNumber | Format-Table SerialNumber,Usage,MediaType,@{n="UsadoMB";e={$_.AllocatedSize/1MB}} -AutoSize'
  h1 14-virtual-disks 'New-VirtualDisk -StoragePoolFriendlyName Pool1 -FriendlyName Rapido -ResiliencySettingName Simple -ProvisioningType Thin -Size 100GB | Out-Null
New-VirtualDisk -StoragePoolFriendlyName Pool1 -FriendlyName Paridad -ResiliencySettingName Parity -ProvisioningType Fixed -Size 8GB | Out-Null
New-Volume -StoragePoolFriendlyName Pool1 -FriendlyName Espejo -ResiliencySettingName Mirror -ProvisioningType Fixed -Size 8GB -FileSystem ReFS -DriveLetter M | Format-Table DriveLetter,FileSystemLabel,FileSystem,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
foreach ($v in @(@("Rapido","S"),@("Paridad","Q"))) { Get-VirtualDisk $v[0] | Get-Disk | Initialize-Disk -PartitionStyle GPT -PassThru | New-Partition -UseMaximumSize -DriveLetter $v[1] | Format-Volume -FileSystem NTFS -NewFileSystemLabel $v[0] | Out-Null }
Get-VirtualDisk | Sort-Object FriendlyName | Format-Table FriendlyName,ResiliencySettingName,ProvisioningType,NumberOfDataCopies,NumberOfColumns,PhysicalDiskRedundancy,@{n="GB";e={[math]::Round($_.Size/1GB,2)}},@{n="EnPoolGB";e={[math]::Round($_.FootprintOnPool/1GB,2)}} -AutoSize'
  h1 15-thin-sobreasignado 'Get-StoragePool Pool1 | Format-List FriendlyName,@{n="TamañoGB";e={[math]::Round($_.Size/1GB,2)}},@{n="AsignadoGB";e={[math]::Round($_.AllocatedSize/1GB,2)}},@{n="ProvisionadoGB";e={[math]::Round(($_ | Get-VirtualDisk | Measure-Object Size -Sum).Sum/1GB,2)}},ThinProvisioningAlertThresholds
Get-Volume S,M,Q | Sort-Object DriveLetter | Format-Table DriveLetter,FileSystemLabel,FileSystem,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
"Contrato TechSystems 2026" | Set-Content S:\contrato.txt,M:\contrato.txt,Q:\contrato.txt; Get-Item S:\contrato.txt,M:\contrato.txt,Q:\contrato.txt | Format-Table FullName,Length -AutoSize'
  linux 16-averia-quitar-disco 'virsh -c qemu:///system detach-disk az802-srv1 sde --live --config
virsh -c qemu:///system domblklist az802-srv1 | grep srv1-d'
  h1 17-pool-degradado 'Start-Sleep 10
Get-PhysicalDisk | Where-Object SerialNumber -like "SRV1-D*" | Sort-Object SerialNumber | Format-Table SerialNumber,OperationalStatus,HealthStatus,Usage -AutoSize
Get-PhysicalDisk | Where-Object { -not $_.SerialNumber -and $_.OperationalStatus -ne "OK" } | Format-Table DeviceId,FriendlyName,OperationalStatus,HealthStatus -AutoSize
Get-VirtualDisk | Sort-Object FriendlyName | Format-Table FriendlyName,ResiliencySettingName,OperationalStatus,HealthStatus,DetachedReason -AutoSize
Get-StoragePool Pool1 | Format-Table FriendlyName,OperationalStatus,HealthStatus -AutoSize
"--- leer el contrato:"; foreach ($u in "S","M","Q") { "${u}: " + (Get-Content "${u}:\contrato.txt" -ErrorAction SilentlyContinue) }'
  linux 18-disco-nuevo 'source <(sed -n "/^QV=/,/^case/p" practica-m10.sh | grep -v "^case")
disco srv1 d5 16G
virsh -c qemu:///system domblklist az802-srv1 | grep srv1-d'
  h1 19-reparar '$nuevo = Get-PhysicalDisk -CanPool $true | Where-Object SerialNumber -eq SRV1-D5
Add-PhysicalDisk -StoragePoolFriendlyName Pool1 -PhysicalDisks $nuevo
$roto = Get-StoragePool Pool1 | Get-PhysicalDisk | Where-Object OperationalStatus -ne OK
$roto | Format-Table DeviceId,FriendlyName,OperationalStatus -AutoSize
$roto | Set-PhysicalDisk -Usage Retired
Get-VirtualDisk Espejo,Paridad | Repair-VirtualDisk -AsJob | Out-Null
Start-Sleep 5; Get-StorageJob | Where-Object Name -like "*-Repair" | Format-Table Name,JobState,PercentComplete -AutoSize
while (Get-StorageJob | Where-Object { $_.Name -like "*-Repair" -and $_.JobState -ne "Completed" -and $_.Name -ne "Rapido-Repair" }) { Start-Sleep 10 }
Get-StorageJob | Where-Object Name -like "*-Repair" | Format-Table Name,JobState,PercentComplete -AutoSize
Get-VirtualDisk | Sort-Object FriendlyName | Format-Table FriendlyName,ResiliencySettingName,OperationalStatus,HealthStatus -AutoSize'
  h1 20-quitar-disco-roto '$roto = Get-StoragePool Pool1 | Get-PhysicalDisk | Where-Object OperationalStatus -ne OK
"--- Rapido (Simple) no tiene de dónde reconstruirse: se borra"
Get-VirtualDisk Rapido | Format-Table FriendlyName,OperationalStatus,HealthStatus -AutoSize
Remove-VirtualDisk Rapido -Confirm:$false
Remove-PhysicalDisk -StoragePoolFriendlyName Pool1 -PhysicalDisks $roto -Confirm:$false
Get-StoragePool Pool1 | Get-PhysicalDisk | Sort-Object SerialNumber | Format-Table SerialNumber,OperationalStatus,Usage -AutoSize
Get-VirtualDisk | Format-Table FriendlyName,OperationalStatus,HealthStatus -AutoSize
"M: " + (Get-Content M:\contrato.txt); "Q: " + (Get-Content Q:\contrato.txt)'
  h1 22-ampliar-virtual-disk 'Get-VirtualDisk Espejo | Resize-VirtualDisk -Size 12GB
$p = Get-Partition -DriveLetter M; "Partición antes: {0:N2} GB" -f ($p.Size/1GB)
$p | Resize-Partition -Size ($p | Get-PartitionSupportedSize).SizeMax
Get-VirtualDisk Espejo | Format-Table FriendlyName,@{n="GB";e={$_.Size/1GB}},@{n="EnPoolGB";e={$_.FootprintOnPool/1GB}} -AutoSize
Get-Volume M | Format-Table DriveLetter,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize'
  ;;
dedup)
  h1 23-dedup-instalar 'Install-WindowsFeature FS-Data-Deduplication | Format-Table Success,RestartNeeded,ExitCode -AutoSize
Get-Command -Module Deduplication | Measure-Object | Format-List Count
Get-Command *ReFSDedup* | Format-Table Name,Source -AutoSize'
  h1 24-datos-repetidos 'foreach ($dep in "Ventas","Compras","RRHH") { New-Item -ItemType Directory Q:\Compartido\$dep -Force | Out-Null; Copy-Item C:\Windows\System32\*.exe Q:\Compartido\$dep\ }
"{0:N0} ficheros, {1:N2} GB" -f (Get-ChildItem Q:\Compartido -Recurse -File).Count, ((Get-ChildItem Q:\Compartido -Recurse -File | Measure-Object Length -Sum).Sum/1GB)
Get-Volume Q | Format-Table DriveLetter,@{n="GB";e={[math]::Round($_.Size/1GB,2)}},@{n="LibreGB";e={[math]::Round($_.SizeRemaining/1GB,2)}} -AutoSize'
  h1 25-dedup-optimizar 'Enable-DedupVolume Q: -UsageType Default | Format-Table Volume,Enabled,UsageType -AutoSize
Get-DedupVolume Q: | Format-List MinimumFileAgeDays,MinimumFileSize,ExcludeFolder,ExcludeFileType
Set-DedupVolume Q: -MinimumFileAgeDays 0
Start-DedupJob Q: -Type Optimization -Wait | Out-Null
Get-DedupStatus Q: | Format-List Volume,OptimizedFilesCount,InPolicyFilesCount,@{n="SavedGB";e={[math]::Round($_.SavedSpace/1GB,2)}},LastOptimizationResultMessage
Get-DedupVolume Q: | Format-Table Volume,SavingsRate,@{n="SavedGB";e={[math]::Round($_.SavedSpace/1GB,2)}} -AutoSize
Get-Volume Q | Format-Table DriveLetter,@{n="LibreGB";e={[math]::Round($_.SizeRemaining/1GB,2)}} -AutoSize'
  h1 26-dedup-por-dentro '$f = Get-ChildItem Q:\Compartido\RRHH -File | Sort-Object Length -Descending | Select-Object -First 1
$f | Format-List Name,Length,Attributes
"--- tamaño en disco:"; fsutil file layout $f.FullName | Select-String "Reparse|Size on disk|Allocated" | Select-Object -First 4
Get-DedupSchedule | Format-Table Name,Type,Days,Start,DurationHours,Enabled -AutoSize
"--- la copia sigue abriendo:"; (Get-FileHash $f.FullName).Hash -eq (Get-FileHash ("C:\Windows\System32\" + $f.Name)).Hash'
  h1 27-dedup-refs '"--- dedup clásico en ReFS (M:):"; Enable-DedupVolume M: -UsageType Default | Format-Table Volume,Enabled -AutoSize
Disable-DedupVolume M: | Out-Null
"--- ReFS dedup de 2025:"; Get-Command Enable-ReFSDedup -ErrorAction SilentlyContinue | Format-Table Name,Source -AutoSize
if (Get-Command Enable-ReFSDedup -ErrorAction SilentlyContinue) { Enable-ReFSDedup -Volume M: -Type Dedup; Get-ReFSDedupStatus -Volume M: | Format-List }'
  h1 27b-refs-dedup-job '$r = New-Object byte[] (300MB); (New-Object Random).NextBytes($r); [IO.File]::WriteAllBytes("C:\grande.bin",$r)
New-Item -ItemType Directory M:\Copias -Force | Out-Null; Copy-Item C:\grande.bin M:\Copias\backup-lunes.bin; Copy-Item C:\grande.bin M:\Copias\backup-martes.bin
Get-ChildItem M:\Copias | Format-Table Name,@{n="MB";e={$_.Length/1MB}} -AutoSize
$antes = (Get-Volume M).SizeRemaining; "Libre en M: antes: {0:N0} MB" -f ($antes/1MB)
$t = (Get-ReFSDedupStatus -Volume M:).LastRunTime
Start-ReFSDedupJob -Volume M: -FullRun | Out-Null
do { Start-Sleep 10; $e = Get-ReFSDedupStatus -Volume M: } while ($e.Running -or $e.LastRunTime -eq $t)
Get-ReFSDedupStatus -Volume M: | Format-List
"Libre en M: después: {0:N0} MB" -f ((Get-Volume M).SizeRemaining/1MB)
Get-ReFSDedupSchedule -Volume M: | Format-List Volume,Enabled,Type,MinimumLastModifiedTimeHours,CompressionFormat,Days'
  ;;
bitlocker)
  h1 28-bitlocker-instalar 'Install-WindowsFeature BitLocker -IncludeAllSubFeature -IncludeManagementTools | Format-Table Success,RestartNeeded,FeatureResult -AutoSize'
  reiniciar az802-srv1
  h1 29-cifrar-datos 'New-VirtualDisk -StoragePoolFriendlyName Pool1 -FriendlyName Nominas -ResiliencySettingName Mirror -Size 4GB | Get-Disk | Initialize-Disk -PartitionStyle GPT -PassThru | New-Partition -UseMaximumSize -DriveLetter B | Format-Volume -FileSystem NTFS -NewFileSystemLabel Nominas | Out-Null
"Nóminas de diciembre" | Set-Content B:\nominas.txt
$pw = ConvertTo-SecureString "Bitlocker.2026" -AsPlainText -Force
Enable-BitLocker B: -PasswordProtector -Password $pw -EncryptionMethod XtsAes256 -UsedSpaceOnly | Out-Null
Add-BitLockerKeyProtector B: -RecoveryPasswordProtector | Out-Null
Get-BitLockerVolume B: | Format-List MountPoint,VolumeType,EncryptionMethod,VolumeStatus,EncryptionPercentage,ProtectionStatus,LockStatus,KeyProtector'
  h1 30-recovery-en-ad '$rp = (Get-BitLockerVolume B:).KeyProtector | Where-Object KeyProtectorType -eq RecoveryPassword
Backup-BitLockerKeyProtector -MountPoint B: -KeyProtectorId $rp.KeyProtectorId | Out-Null; "backup pedido"'
  admin 30b-gpo-bitlocker '$g = New-GPO -Name TS-Servidores-BitLocker -Comment "Recovery de BitLocker en AD (m10)"
$k = "HKLM\Software\Policies\Microsoft\FVE"
@{FDVRecovery=1; FDVManageDRA=1; FDVRecoveryPassword=2; FDVRecoveryKey=2; FDVHideRecoveryPage=0; FDVActiveDirectoryBackup=1; FDVActiveDirectoryInfoToStore=1; FDVRequireActiveDirectoryBackup=0}.GetEnumerator() | ForEach-Object { Set-GPRegistryValue -Name $g.DisplayName -Key $k -ValueName $_.Key -Type DWord -Value $_.Value | Out-Null }
New-GPLink -Name $g.DisplayName -Target "OU=Servidores,OU=TechSystems,DC=techsystems,DC=internal" | Format-Table DisplayName,Enabled,Target -AutoSize
Get-GPRegistryValue -Name $g.DisplayName -Key $k | Sort-Object ValueName | Format-Table ValueName,Type,Value -AutoSize'
  h1 30c-recovery-con-gpo 'gpupdate /target:computer /force | Select-String "Computer"
$rp = (Get-BitLockerVolume B:).KeyProtector | Where-Object KeyProtectorType -eq RecoveryPassword
Backup-BitLockerKeyProtector -MountPoint B: -KeyProtectorId $rp.KeyProtectorId | Out-Null; "backup hecho"
$rp | Format-List KeyProtectorId,KeyProtectorType,RecoveryPassword'
  admin 31-recovery-visto-en-dc 'Get-ADObject -LDAPFilter "(objectClass=msFVE-RecoveryInformation)" -SearchBase (Get-ADComputer SRV1).DistinguishedName -Properties msFVE-RecoveryPassword,whenCreated | Format-List Name,whenCreated,msFVE-RecoveryPassword'
  h1 32-bloquear 'Lock-BitLocker B: -ForceDismount | Out-Null
Get-BitLockerVolume B: | Format-Table MountPoint,VolumeStatus,ProtectionStatus,LockStatus -AutoSize
"--- leer bloqueado:"; Get-Content B:\nominas.txt -ErrorAction SilentlyContinue; "(nada)"
Unlock-BitLocker B: -Password (ConvertTo-SecureString "Bitlocker.2026" -AsPlainText -Force) | Out-Null
Get-Content B:\nominas.txt
"--- auto-unlock:"; Enable-BitLockerAutoUnlock B:'
  h1 33-disco-de-sistema '"--- TPM:"; Get-Tpm | Format-List TpmPresent,TpmReady
"--- cifrar C: con TPM:"; Enable-BitLocker C: -TpmProtector
manage-bde -status C: | Select-String "Conversion|Protection Status|Key Protectors|TPM" | ForEach-Object { $_.Line }
"--- deshacer (en el lab C: no se cifra):"; Disable-BitLocker C: | Out-Null; Get-BitLockerVolume C: | Format-Table MountPoint,VolumeStatus,ProtectionStatus,KeyProtector -AutoSize'
  ;;
replica)
  linux 34-discos-sr 'source <(sed -n "/^QV=/,/^case/p" practica-m10.sh | grep -v "^case")
scsi srv2; for v in srv1 srv2; do disco $v sr-datos 10G; disco $v sr-log 12G; done
for v in srv1 srv2; do virsh -c qemu:///system domblklist az802-$v | grep sr-; done'
  h1 35-instalar-sr 'Install-WindowsFeature Storage-Replica -IncludeManagementTools | Format-Table Success,RestartNeeded,FeatureResult -AutoSize'
  h2 35b-instalar-sr-srv2 'Install-WindowsFeature Storage-Replica -IncludeManagementTools | Format-Table Success,RestartNeeded,FeatureResult -AutoSize'
  reiniciar az802-srv1; reiniciar az802-srv2
  for v in 1 2; do paso az802-srv$v 36-volumenes-sr-srv$v 'foreach ($x in @(@("SR-DATOS","G","DatosSR"),@("SR-LOG","L","LogSR"))) {
  $d = Get-Disk | Where-Object SerialNumber -eq ($env:COMPUTERNAME + "-" + $x[0])
  $d | Set-Disk -IsOffline $false; $d | Initialize-Disk -PartitionStyle GPT
  $d | New-Partition -UseMaximumSize -DriveLetter $x[1] | Format-Volume -FileSystem NTFS -NewFileSystemLabel $x[2] | Out-Null }
Get-Volume G,L | Sort-Object DriveLetter | Format-Table DriveLetter,FileSystemLabel,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize'; done
  h1 37-datos-origen '"Pedido 1001 - TechSystems" | Set-Content G:\pedidos.txt; Get-ChildItem G:\ | Format-Table Name,Length -AutoSize'
  adm1 38-test-srtopology 'Test-SRTopology -SourceComputerName SRV1 -SourceVolumeName G: -SourceLogVolumeName L: -DestinationComputerName SRV2 -DestinationVolumeName G: -DestinationLogVolumeName L: -DurationInMinutes 1 -ResultPath C:\SRTest
Get-ChildItem C:\SRTest | Format-Table Name,Length -AutoSize'
  adm1 38b-test-srtopology 'New-Item -ItemType Directory C:\SRTest -Force | Out-Null
Test-SRTopology -SourceComputerName SRV1 -SourceVolumeName G: -SourceLogVolumeName L: -DestinationComputerName SRV2 -DestinationVolumeName G: -DestinationLogVolumeName L: -DurationInMinutes 1 -ResultPath C:\SRTest
Get-ChildItem C:\SRTest | Format-Table Name,Length -AutoSize'
  h2 38c-shares-srv2 'Restart-Service LanmanServer -Force; Start-Sleep 5; net share | Select-String "\$"'
  adm1 38d-test-srtopology-ok 'Remove-Item C:\SRTest\* -Force; Test-SRTopology -SourceComputerName SRV1 -SourceVolumeName G: -SourceLogVolumeName L: -DestinationComputerName SRV2 -DestinationVolumeName G: -DestinationLogVolumeName L: -DurationInMinutes 1 -ResultPath C:\SRTest
Get-ChildItem C:\SRTest | Format-Table Name,Length -AutoSize'
  h1 38e-informe-sr '$h = Get-Content (Get-ChildItem C:\SRTest\*.html).FullName -Raw
$t = ($h -replace "(?s)<script.*?</script>","" -replace "(?s)<style.*?</style>","" -replace "<[^>]+>"," ") -replace "\s+"," "
$t = $t.Substring($t.IndexOf("The following tests were attempted"))
($t -creplace "((?:[A-Z][a-z]+ ){1,4}Test:)", "`n`$1") -split "`n" | Select-Object -Skip 1 | ForEach-Object { $_.Trim().Substring(0,[math]::Min(230,$_.Trim().Length)) } | Out-String -Width 300'
  adm1 39-partnership 'New-SRPartnership -SourceComputerName SRV1 -SourceRGName RG-SRV1 -SourceVolumeName G: -SourceLogVolumeName L: -DestinationComputerName SRV2 -DestinationRGName RG-SRV2 -DestinationVolumeName G: -DestinationLogVolumeName L: -ReplicationMode Synchronous | Format-List
do { Start-Sleep 10; $r = (Get-SRGroup -ComputerName SRV2 -Name RG-SRV2).Replicas } until ($r.ReplicationStatus -eq "ContinuouslyReplicating")
Get-SRPartnership | Format-List SourceComputerName,SourceRGName,DestinationComputerName,DestinationRGName
Get-SRGroup -Name RG-SRV1 | Format-List Name,ReplicationMode,LogSizeInBytes,LogVolume,IsPrimary
$r | Format-List DataVolume,ReplicationMode,ReplicationStatus,NumOfBytesRecovered,NumOfBytesRemaining'
  h2 40-destino-inaccesible 'Get-Volume G | Format-Table DriveLetter,FileSystemLabel,FileSystem,OperationalStatus,HealthStatus -AutoSize
"--- leer G: en el destino:"; Get-ChildItem G:\'
  adm2 41-cambiar-sentido 'Set-SRPartnership -NewSourceComputerName SRV2 -SourceRGName RG-SRV2 -DestinationComputerName SRV1 -DestinationRGName RG-SRV1 -Confirm:$false
do { Start-Sleep 10; $r = (Get-SRGroup -ComputerName SRV1 -Name RG-SRV1).Replicas } until ($r.ReplicationStatus -eq "ContinuouslyReplicating")
Get-SRPartnership | Format-List SourceComputerName,DestinationComputerName
$r | Format-List DataVolume,ReplicationStatus,NumOfBytesRemaining
Get-Content G:\pedidos.txt
"Pedido 1002 - escrito en SRV2" | Add-Content G:\pedidos.txt
Write-VolumeCache -DriveLetter G; "caché de G: volcada a disco"'
  h1 42-srv1-ahora-destino '"--- leer G: en SRV1:"; Get-ChildItem G:\'
  adm1 43-quitar-sr '(Get-SRGroup -Name RG-SRV1).Replicas | Format-List DataVolume,ReplicationStatus,NumOfBytesRemaining
Get-SRPartnership | Remove-SRPartnership -Confirm:$false
Get-SRGroup | Remove-SRGroup -Confirm:$false
Invoke-Command SRV2 { Get-SRGroup | Remove-SRGroup -Confirm:$false }
"--- grupos que quedan:"; Get-SRGroup; Invoke-Command SRV2 { Get-SRGroup }; "(ninguno)"
Get-Content G:\pedidos.txt'
  ;;
iscsi)
  linux 44-disco-dc2 'source <(sed -n "/^QV=/,/^case/p" practica-m10.sh | grep -v "^case")
scsi dc2; disco dc2 iscsi 40G
virsh -c qemu:///system domblklist az802-dc2'
  d2 45-target-instalar 'Install-WindowsFeature FS-iSCSITarget-Server -IncludeManagementTools | Format-Table Success,RestartNeeded,FeatureResult -AutoSize
$d = Get-Disk | Where-Object SerialNumber -eq DC2-ISCSI
$d | Set-Disk -IsOffline $false; $d | Initialize-Disk -PartitionStyle GPT
$d | New-Partition -UseMaximumSize -DriveLetter I | Format-Volume -FileSystem NTFS -NewFileSystemLabel iSCSI | Format-Table DriveLetter,FileSystemLabel,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize'
  d2 46-luns-y-target 'New-Item -ItemType Directory I:\iSCSI | Out-Null
New-IscsiVirtualDisk -Path I:\iSCSI\Testigo.vhdx -SizeBytes 1GB | Out-Null
New-IscsiVirtualDisk -Path I:\iSCSI\Archivos.vhdx -SizeBytes 10GB | Out-Null
New-IscsiVirtualDisk -Path I:\iSCSI\VMs.vhdx -SizeBytes 20GB | Out-Null
Get-IscsiVirtualDisk | Format-Table Path,@{n="GB";e={$_.Size/1GB}},DiskType,Status -AutoSize
New-IscsiServerTarget -TargetName CLU1 -InitiatorIds "IQN:iqn.1991-05.com.microsoft:srv1.techsystems.internal","IQN:iqn.1991-05.com.microsoft:srv2.techsystems.internal" | Out-Null
"Testigo","Archivos","VMs" | ForEach-Object { Add-IscsiVirtualDiskTargetMapping -TargetName CLU1 -Path "I:\iSCSI\$_.vhdx" }
Get-IscsiServerTarget CLU1 | Format-List TargetName,TargetIqn,InitiatorIds,Status,LunMappings
Get-NetFirewallRule -DisplayGroup "iSCSI Target group" | Format-Table DisplayName,Enabled,Direction -AutoSize'
  for v in 1 2; do paso az802-srv$v 47-initiator-srv$v '"IQN de este equipo: " + (Get-InitiatorPort).NodeAddress
Set-Service MSiSCSI -StartupType Automatic; Start-Service MSiSCSI
New-IscsiTargetPortal -TargetPortalAddress 192.168.80.11 | Format-Table TargetPortalAddress,TargetPortalPortNumber -AutoSize
Get-IscsiTarget | Format-Table NodeAddress,IsConnected -AutoSize
Get-IscsiTarget | Connect-IscsiTarget -IsPersistent $true | Format-Table TargetNodeAddress,InitiatorPortalAddress,IsPersistent -AutoSize
Start-Sleep 5; Get-Disk | Where-Object BusType -eq iSCSI | Sort-Object Size | Format-Table Number,FriendlyName,BusType,OperationalStatus,@{n="GB";e={$_.Size/1GB}} -AutoSize'; done
  h1 48-preparar-luns 'Get-Disk | Where-Object BusType -eq iSCSI | Sort-Object Size | ForEach-Object -Begin { $n = "Testigo","Archivos","VMs"; $i = 0 } -Process {
  $_ | Set-Disk -IsOffline $false; $_ | Initialize-Disk -PartitionStyle GPT
  $_ | New-Partition -UseMaximumSize | Format-Volume -FileSystem NTFS -NewFileSystemLabel $n[$i] | Out-Null; $i++ }
Get-Disk | Where-Object BusType -eq iSCSI | Get-Partition | Get-Volume | Format-Table FileSystemLabel,FileSystem,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
Get-IscsiSession | Format-Table TargetNodeAddress,InitiatorNodeAddress,IsConnected,IsPersistent,NumberOfConnections -AutoSize'
  ;;
cluster)
  for v in 1 2; do paso az802-srv$v 49-instalar-cluster-srv$v 'Install-WindowsFeature Failover-Clustering -IncludeManagementTools | Format-Table Success,RestartNeeded,FeatureResult -AutoSize'; done
  adm1 50-test-cluster '$r = Test-Cluster -Node SRV1,SRV2 -Include "Inventory","Network","Storage","System Configuration" -WarningAction SilentlyContinue
$r | Format-List Name
$h = Get-Content $r.FullName -Raw
$t = ($h -replace "(?s)<script.*?</script>","" -replace "(?s)<style.*?</style>","" -replace "<[^>]+>","|") -replace "\s+"," "
"--- resultados (Inventory, Network, Storage, System Configuration):"
[regex]::Matches($t, "\|\|\|([^|]+)\|\|\| \|\|\|\|\| \|\|(Success|Warning|Failed)\|\|") | Where-Object { $_.Groups[2].Value -ne "Success" -or $_.Groups[1].Value -like "Validate*" } | ForEach-Object { "{0,-8} {1}" -f $_.Groups[2].Value, $_.Groups[1].Value }
"--- detalle de lo que no sale Success:"
foreach ($n in "Validate Network Communication","Validate Simultaneous Failover") {
  $k = $t.IndexOf("|||$n||| ||Description:"); $f = $t.IndexOf("Back to Summary", $k)
  "## $n"; ($t.Substring($k, $f - $k) -replace "\|+"," " -replace "\s+"," ").Trim() -split "(?<=\.) " | Select-Object -Skip 1 | Where-Object { $_ -notmatch "^(Start|Stop):" } | Select-Object -First 14 }
$t -match "Overall Result\|+ \|([^|]+)" | Out-Null; "--- conclusión:"; $Matches[1]'
  adm1 51-new-cluster 'New-Cluster -Name CLU1 -Node SRV1,SRV2 -StaticAddress 192.168.80.30 -WarningAction Continue | Format-Table Name,Domain -AutoSize
Get-ClusterNode -Cluster CLU1 | Format-Table Name,State,NodeWeight -AutoSize
Get-ClusterResource -Cluster CLU1 | Format-Table Name,State,OwnerGroup,ResourceType -AutoSize
Get-ClusterQuorum -Cluster CLU1 | Format-List Cluster,QuorumResource,QuorumType'
  admin 52-cno-en-ad 'Get-ADComputer CLU1 -Properties Description,whenCreated | Format-List Name,DistinguishedName,Description,whenCreated
Resolve-DnsName clu1.techsystems.internal -Type A | Format-Table Name,IPAddress -AutoSize'
  adm1 53-discos-del-cluster '$n = @{}; Get-CimInstance -Namespace root/MSCluster -ClassName MSCluster_Resource | Where-Object Type -eq "Physical Disk" | ForEach-Object { $r = $_; $p = Get-CimAssociatedInstance $r -ResultClassName MSCluster_Disk | ForEach-Object { Get-CimAssociatedInstance $_ -ResultClassName MSCluster_DiskPartition }; $n[$r.Name] = $p.VolumeLabel }
$n.GetEnumerator() | Sort-Object Name | Format-Table @{n="Recurso";e={$_.Name}},@{n="Etiqueta";e={$_.Value}} -AutoSize
$n.GetEnumerator() | ForEach-Object { (Get-ClusterResource $_.Name).Name = $_.Value }
Get-ClusterResource | Where-Object ResourceType -eq "Physical Disk" | Format-Table Name,State,OwnerGroup,OwnerNode -AutoSize
Get-ClusterQuorum | Format-List QuorumResource,QuorumType'
  adm1 54-csv 'Add-ClusterSharedVolume -Name VMs | Format-Table Name,State,OwnerNode -AutoSize
Rename-Item C:\ClusterStorage\Volume1 VMs
Get-ClusterSharedVolume | Format-List Name,State,@{n="Ruta";e={$_.SharedVolumeInfo.FriendlyVolumeName}}
"--- desde SRV2:"; Invoke-Command SRV2 { Get-ChildItem C:\ClusterStorage | Format-Table Name,Attributes -AutoSize }
Get-Volume -FileSystemLabel VMs | Format-Table FileSystemLabel,FileSystem,FileSystemType -AutoSize'
  adm1 55-file-server-role 'Move-ClusterGroup "Available Storage" -Node SRV1 | Out-Null
Add-ClusterFileServerRole -Name FS-CLU1 -Storage Archivos -StaticAddress 192.168.80.31 | Format-Table Name,OwnerNode,State -AutoSize
Get-ClusterGroup FS-CLU1 | Get-ClusterResource | Format-Table Name,ResourceType,State -AutoSize'
  adm1 55b-evento-1194 '$o = (Get-ClusterGroup FS-CLU1).OwnerNode.Name
Invoke-Command $o { Get-WinEvent -FilterHashtable @{LogName="System"; ProviderName="Microsoft-Windows-FailoverClustering"; Id=1194} -MaxEvents 1 | Format-List TimeCreated,Id,Message }'
  admin 55c-permiso-cno 'dsacls "OU=Servidores,OU=TechSystems,DC=techsystems,DC=internal" /G "TECHSYSTEMS\CLU1`$:CC;computer" | Select-Object -Last 1
dsacls "OU=Servidores,OU=TechSystems,DC=techsystems,DC=internal" | Select-String "CLU1"'
  adm1 55d-rol-online 'Start-ClusterGroup FS-CLU1 | Format-Table Name,OwnerNode,State -AutoSize
Get-ClusterGroup FS-CLU1 | Get-ClusterResource | Format-Table Name,ResourceType,State -AutoSize
Get-ADComputer FS-CLU1 -Properties Description | Format-List DistinguishedName,Description'
  adm1 55e-share-en-el-dueno '$o = (Get-ClusterGroup FS-CLU1).OwnerNode.Name; "Dueño de FS-CLU1: $o"
Invoke-Command $o {
  $v = Get-Volume -FileSystemLabel Archivos; if (-not $v.DriveLetter) { $v | Get-Partition | Set-Partition -NewDriveLetter F }
  New-Item -ItemType Directory F:\Proyectos -Force | Out-Null
  New-SmbShare -Name Proyectos -Path F:\Proyectos -ScopeName FS-CLU1 -FullAccess "TECHSYSTEMS\Domain Admins" -ChangeAccess "TECHSYSTEMS\Domain Users" | Format-Table Name,ScopeName,Path -AutoSize }
Get-SmbShare -CimSession $o -ScopeName FS-CLU1 | Format-Table Name,ScopeName,Path,ContinuouslyAvailable -AutoSize'
  admin 56-share-desde-dc1 'Resolve-DnsName fs-clu1.techsystems.internal -Type A | Format-Table Name,IPAddress -AutoSize
"Plan de proyectos 2027" | Set-Content \\FS-CLU1\Proyectos\plan.txt
Get-ChildItem \\FS-CLU1\Proyectos | Format-Table Name,Length -AutoSize
Get-SmbConnection -ServerName FS-CLU1 | Format-Table ServerName,ShareName,Dialect -AutoSize'
  adm1 57-vm-alta-disponibilidad 'New-VM -Name VMHA01 -Generation 2 -MemoryStartupBytes 512MB -Path C:\ClusterStorage\VMs -NewVHDPath C:\ClusterStorage\VMs\VMHA01\VMHA01.vhdx -NewVHDSizeBytes 1GB | Out-Null
Start-VM VMHA01
Add-ClusterVirtualMachineRole -VMName VMHA01 | Format-Table Name,OwnerNode,State -AutoSize
Get-ClusterGroup VMHA01 | Get-ClusterResource | Format-Table Name,ResourceType,State -AutoSize
Get-VM VMHA01 | Format-Table Name,State,Path,Uptime -AutoSize'
  adm1 58-live-migration 'Move-ClusterVirtualMachineRole -Name VMHA01 -Node SRV2 -MigrationType Live | Format-Table Name,OwnerNode,State -AutoSize
Get-VM -ComputerName SRV2 VMHA01 | Format-Table ComputerName,Name,State,Uptime -AutoSize
Move-ClusterGroup FS-CLU1 -Node SRV2 | Format-Table Name,OwnerNode,State -AutoSize
Get-ClusterGroup | Format-Table Name,OwnerNode,State -AutoSize'
  linux 59-apagon-srv2 'virsh -c qemu:///system destroy az802-srv2
virsh -c qemu:///system domstate az802-srv2'
  adm1 60-failover 'Start-Sleep 60
Get-ClusterNode | Format-Table Name,State -AutoSize
Get-ClusterGroup | Format-Table Name,OwnerNode,State -AutoSize
Get-VM VMHA01 | Format-Table Name,State,Uptime -AutoSize
Get-WinEvent -FilterHashtable @{LogName="System"; ProviderName="Microsoft-Windows-FailoverClustering"; StartTime=(Get-Date).AddMinutes(-3)} | Select-Object -First 8 | Format-Table TimeCreated,Id,@{n="Mensaje";e={$_.Message.Substring(0,[math]::Min(110,$_.Message.Length))}} -AutoSize -Wrap'
  admin 61-share-tras-failover 'Get-Content \\FS-CLU1\Proyectos\plan.txt'
  linux 62-srv2-vuelve 'virsh -c qemu:///system start az802-srv2; sleep 120
until ${LAB_PS:-$(git rev-parse --show-toplevel)/infra/ps.sh} az802-srv2 hostname >/dev/null 2>&1; do sleep 10; done; sleep 60'
  adm1 62b-cuando-se-movio-la-vm 'Get-ClusterNode | Format-Table Name,State -AutoSize
Get-Cluster | Format-List Name,ResiliencyLevel,ResiliencyDefaultPeriod,QuarantineThreshold,QuarantineDuration
Get-WinEvent -FilterHashtable @{LogName="Microsoft-Windows-FailoverClustering/Operational"; StartTime=(Get-Date).AddMinutes(-25)} | Where-Object { $_.Message -match "VMHA01|FS-CLU1" -and $_.Id -in 1201,1641,1153,1204 } | Sort-Object TimeCreated | Format-Table TimeCreated,Id,@{n="Mensaje";e={$_.Message.Substring(0,[math]::Min(110,$_.Message.Length))}} -AutoSize -Wrap
Get-WinEvent -FilterHashtable @{LogName="System"; ProviderName="Microsoft-Windows-FailoverClustering"; StartTime=(Get-Date).AddMinutes(-25)} | Where-Object Id -in 1135,1673,1681,1682,1069,1205 | Sort-Object TimeCreated | Format-Table TimeCreated,Id,@{n="Mensaje";e={$_.Message.Substring(0,[math]::Min(110,$_.Message.Length))}} -AutoSize -Wrap'
  adm1 63-sin-failback 'Get-ClusterGroup | Format-Table Name,OwnerNode,State -AutoSize
Get-ClusterGroup FS-CLU1 | Format-List Name,AutoFailbackType,FailoverThreshold,FailoverPeriod,FailbackWindowStart,FailbackWindowEnd
(Get-ClusterOwnerNode -Group FS-CLU1).OwnerNodes.Name'
  admin 64-share-testigo 'New-Item -ItemType Directory C:\Testigo-CLU1 | Out-Null
New-SmbShare -Name Testigo-CLU1 -Path C:\Testigo-CLU1 -FullAccess "TECHSYSTEMS\CLU1`$","TECHSYSTEMS\Domain Admins" | Format-Table Name,Path -AutoSize
icacls C:\Testigo-CLU1 /grant "TECHSYSTEMS\CLU1`$:(OI)(CI)F" | Select-Object -First 1'
  adm1 65-file-share-witness 'Set-ClusterQuorum -FileShareWitness \\DC1.techsystems.internal\Testigo-CLU1 | Format-List Cluster,QuorumResource
Get-ClusterResource "File Share Witness" | Format-Table Name,State,OwnerGroup -AutoSize
Get-Cluster | Format-List Name,DynamicQuorum,WitnessDynamicWeight
Get-ClusterNode | Format-Table Name,State,NodeWeight,DynamicWeight -AutoSize
Get-ClusterResource Testigo | Format-Table Name,OwnerGroup,State -AutoSize
"--- en DC1:"; Invoke-Command DC1 { Get-ChildItem C:\Testigo-CLU1 -Recurse | Select-Object -First 4 | Format-Table Name -AutoSize }'
  ;;
s2d)
  h1 66-deshacer-pool1 'Get-StoragePool Pool1 | Get-VirtualDisk | Format-Table FriendlyName,ResiliencySettingName -AutoSize
Get-StoragePool Pool1 | Get-VirtualDisk | Remove-VirtualDisk -Confirm:$false
Remove-StoragePool Pool1 -Confirm:$false
Get-PhysicalDisk | Where-Object SerialNumber -like "SRV1-D*" | Reset-PhysicalDisk
Get-PhysicalDisk | Where-Object SerialNumber -like "SRV1-D*" | Sort-Object SerialNumber | Format-Table SerialNumber,CanPool,MediaType,@{n="GB";e={$_.Size/1GB}} -AutoSize'
  linux 67-discos-srv2 'source <(sed -n "/^QV=/,/^case/p" practica-m10.sh | grep -v "^case")
for d in d1 d2 d3 d4; do disco srv2 $d 16G; done
virsh -c qemu:///system domblklist az802-srv2 | grep srv2-d'
  adm1 68-discos-elegibles 'Get-StorageNode | Where-Object Name -like "SRV*" | Sort-Object Name | ForEach-Object { $n = $_; Get-PhysicalDisk -StorageNode $n -PhysicallyConnected | Where-Object CanPool | Sort-Object SerialNumber | Select-Object @{n="Nodo";e={$n.Name}},SerialNumber,BusType,MediaType,@{n="GB";e={$_.Size/1GB}} } | Format-Table -AutoSize'
  adm1 69-test-cluster-s2d '$r = Test-Cluster -Node SRV1,SRV2 -Include "Storage Spaces Direct","Inventory","Network","System Configuration" -WarningAction SilentlyContinue
$h = Get-Content $r.FullName -Raw
$t = ($h -replace "(?s)<script.*?</script>","" -replace "(?s)<style.*?</style>","" -replace "<[^>]+>","|") -replace "\s+"," "
"--- pruebas de Storage Spaces Direct y las que no salen Success:"
$s = $t.IndexOf("|Storage Spaces Direct|"); $e = $t.IndexOf("|System Configuration|", $s)
[regex]::Matches($t, "\|\|\|([^|]+)\|\|\| \|\|\|\|\| \|\|(Success|Warning|Failed|Not Applicable)\|\|") | Where-Object { $_.Groups[2].Value -ne "Success" -or ($_.Index -gt $s -and $_.Index -lt $e) } | ForEach-Object { "{0,-8} {1}" -f $_.Groups[2].Value, $_.Groups[1].Value }
$t -match "Overall Result\|+ \|([^|]+)" | Out-Null; "--- conclusión:"; $Matches[1]'
  adm1 70-enable-s2d 'Enable-ClusterStorageSpacesDirect -Confirm:$false -WarningAction Continue
Get-StoragePool -IsPrimordial $false | Format-Table FriendlyName,OperationalStatus,HealthStatus,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
Get-ClusterStorageSpacesDirect | Format-List State,CacheState,CacheModeHDD,CacheModeSSD
Get-StorageSubSystem Cluster* | Get-PhysicalDisk | Sort-Object SerialNumber | Format-Table SerialNumber,Usage,MediaType,HealthStatus -AutoSize'
  linux 70b-discos-como-ssd 'for v in srv1 srv2; do for f in $(virsh -c qemu:///system domblklist az802-$v | awk "/-d[0-9].qcow2/ {print \$2}"); do
  t=$(virsh -c qemu:///system domblklist az802-$v | awk -v f=$f "\$2==f {print \$1}"); n=$(basename $f .qcow2); ser=$(echo ${n#az802-} | tr a-z A-Z)
  virsh -c qemu:///system detach-disk az802-$v $t --live --config >/dev/null
  printf "<disk type=\"file\" device=\"disk\"><driver name=\"qemu\" type=\"qcow2\"/><source file=\"%s\"/><target dev=\"%s\" bus=\"scsi\" rotation_rate=\"1\"/><serial>%s</serial></disk>" $f $t $ser > /tmp/d.xml
  virsh -c qemu:///system attach-device az802-$v /tmp/d.xml --live --config >/dev/null && echo "$v $t $ser -> rotation_rate=1 (SSD)"
done; done'
  adm1 70c-ahora-son-ssd 'Start-Sleep 20
Get-StorageNode | Where-Object Name -like "SRV*" | Sort-Object Name | ForEach-Object { $n = $_; Get-PhysicalDisk -StorageNode $n -PhysicallyConnected | Where-Object CanPool | Sort-Object SerialNumber | Select-Object @{n="Nodo";e={$n.Name}},SerialNumber,BusType,MediaType,@{n="GB";e={$_.Size/1GB}} } | Format-Table -AutoSize'
  adm1 70d-enable-s2d 'Enable-ClusterStorageSpacesDirect -Confirm:$false -WarningAction Continue 3>&1 | Select-Object -Last 3
Get-StoragePool -IsPrimordial $false | Format-Table FriendlyName,OperationalStatus,HealthStatus,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
Get-ClusterStorageSpacesDirect | Format-List State,CacheState,CacheModeHDD,CacheModeSSD
Get-StoragePool S2D* | Get-PhysicalDisk | Sort-Object SerialNumber | Format-Table SerialNumber,Usage,MediaType,HealthStatus -AutoSize'
  adm1 71-volumen-s2d 'New-Volume -StoragePoolFriendlyName "S2D on CLU1" -FriendlyName Vol-S2D -FileSystem CSVFS_ReFS -Size 10GB | Format-Table FriendlyName,FileSystem,@{n="GB";e={[math]::Round($_.Size/1GB,2)}} -AutoSize
Get-VirtualDisk Vol-S2D | Format-List FriendlyName,ResiliencySettingName,NumberOfDataCopies,PhysicalDiskRedundancy,FaultDomainAwareness,NumberOfColumns,@{n="EnPoolGB";e={$_.FootprintOnPool/1GB}}
Get-ClusterSharedVolume | Format-Table Name,State,OwnerNode,@{n="Ruta";e={$_.SharedVolumeInfo.FriendlyVolumeName}} -AutoSize
"Inventario 2027" | Set-Content C:\ClusterStorage\Vol-S2D\inventario.txt; Get-ChildItem C:\ClusterStorage\Vol-S2D | Format-Table Name,Length -AutoSize'
  adm1 72-mantenimiento-srv2 'Suspend-ClusterNode SRV2 -Drain -Wait | Format-Table Name,State,DrainStatus -AutoSize
Get-StorageScaleUnit -FriendlyName SRV2* | Enable-StorageMaintenanceMode
Get-StorageScaleUnit -FriendlyName SRV2* | Get-PhysicalDisk | Sort-Object SerialNumber | Format-Table SerialNumber,OperationalStatus,HealthStatus -AutoSize
Get-VirtualDisk Vol-S2D | Format-Table FriendlyName,OperationalStatus,HealthStatus -AutoSize
Get-ClusterGroup | Format-Table Name,OwnerNode,State -AutoSize
"Escrito con SRV2 en mantenimiento" | Add-Content C:\ClusterStorage\Vol-S2D\inventario.txt; Get-Content C:\ClusterStorage\Vol-S2D\inventario.txt'
  adm1 73-volver-y-reparar 'Get-StorageScaleUnit -FriendlyName SRV2* | Disable-StorageMaintenanceMode
Resume-ClusterNode SRV2 -Failback Immediate | Format-Table Name,State -AutoSize
Start-Sleep 15; Get-StorageJob | Where-Object JobState -ne Completed | Format-Table Name,JobState,PercentComplete -AutoSize
do { Start-Sleep 10 } while (Get-StorageJob | Where-Object { $_.JobState -eq "Running" -or $_.JobState -eq "Suspended" })
Get-VirtualDisk Vol-S2D | Format-Table FriendlyName,OperationalStatus,HealthStatus -AutoSize
Get-ClusterGroup | Format-Table Name,OwnerNode,State -AutoSize
Get-StorageSubSystem Cluster* | Get-StorageHealthReport -Count 1 | Select-Object -ExpandProperty ItemValue | Select-Object -ExpandProperty Records | Where-Object Name -in "CapacityPhysicalTotal","CapacityPhysicalUnpooled","CapacityVolumesTotal","CapacityVolumesAvailable","IOPSTotal" | Format-Table Name,Value,Units -AutoSize'
  ;;
esac
